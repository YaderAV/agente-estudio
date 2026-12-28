"""
Servicio "web": la puerta de entrada del panel.

Es el UNICO servicio que se publica en internet (perfil "internet" de
docker-compose). Hace tres cosas y ninguna mas:

  1. Autenticacion. Una clave (PANEL_PASSWORD) y una cookie de sesion.
     Sin sesion valida no pasa nada: ni la pagina, ni un archivo, ni
     una consulta.
  2. Sirve el panel (HTML, CSS y JavaScript estaticos, sin compilar).
  3. Reenvia /api/... a la API y /agente/... al agente, que siguen sin
     publicarse: solo se llega a ellos pasando por aqui.

A proposito NO tiene credenciales de la base de datos ni la clave del
modelo. Si alguien lograra romper este contenedor, lo que encuentra es
lo mismo que ya puede hacer un usuario con sesion. Las sesiones y los
intentos de login se guardan en PostgreSQL a traves de la API
(db/init/09_panel.sql), donde tambien vive el limite de intentos.
"""

import asyncio
import gzip
import hashlib
import hmac
import ipaddress
import os
import secrets
import time
from contextlib import asynccontextmanager
from pathlib import Path

import httpx
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, RedirectResponse, Response, StreamingResponse
from pydantic import BaseModel, Field
from starlette.background import BackgroundTask

API = os.environ.get("API_URL", "http://api:8000").rstrip("/")
AGENTE = os.environ.get("AGENTE_URL", "http://agente:8002").rstrip("/")
CLAVE = os.environ.get("PANEL_PASSWORD", "")
DIAS_SESION = int(os.environ.get("PANEL_SESION_DIAS", "30") or 30)
CLAVE_MINIMA = 12
COOKIE = "panel_sesion"
ESTATICOS = Path(__file__).parent / "static"

# Lo unico del agente que el panel necesita. El resto no se expone.
AGENTE_PERMITIDO = ("chat", "historial", "salud", "calentar", "generar")
# La API entera queda detras del login, salvo el control de acceso
# mismo (eso lo maneja este servicio y nadie mas) y las rutas del
# transcriptor: entregar el texto de una clase es cosa suya, no del
# navegador. "interno" trae las soluciones de quices sin responder.
API_PROHIBIDO = ("acceso", "transcriptor", "interno")

CSP = ("default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
       "img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self'; "
       "frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none'")

cliente: httpx.AsyncClient


@asynccontextmanager
async def lifespan(app: FastAPI):
    global cliente
    cliente = httpx.AsyncClient(timeout=httpx.Timeout(300, connect=5))
    if len(CLAVE) < CLAVE_MINIMA:
        print(f"PANEL_PASSWORD falta o tiene menos de {CLAVE_MINIMA} caracteres: "
              f"el panel NO deja entrar a nadie hasta que la pongas en .env.", flush=True)
    yield
    await cliente.aclose()


app = FastAPI(title="Panel del agente", docs_url=None, redoc_url=None, openapi_url=None,
              lifespan=lifespan)


# =============================================================
# Sesiones
# =============================================================

_validas: dict[str, float] = {}       # hash del token -> hasta cuando se da por bueno
CACHE_SEG = 45


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def ip_de(request: Request) -> str:
    """
    La IP real del visitante. El tunel (cloudflared, tailscale) corre en
    la red de Docker y la manda en una cabecera; solo se le cree si
    quien conecta es de una red privada, es decir, el tunel o este PC.
    """
    directa = request.client.host if request.client else "?"
    try:
        privada = ipaddress.ip_address(directa).is_private
    except ValueError:
        privada = False
    if privada:
        for cab in ("cf-connecting-ip", "x-real-ip", "x-forwarded-for"):
            v = request.headers.get(cab, "").split(",")[0].strip()
            if v:
                return v[:60]
    return directa


def es_https(request: Request) -> bool:
    return (request.headers.get("x-forwarded-proto", request.url.scheme) == "https"
            or "https" in request.headers.get("cf-visitor", ""))


# Las direcciones que Tailscale les da a los dispositivos de una cuenta.
TAILSCALE = [ipaddress.ip_network(r) for r in ("100.64.0.0/10", "fd7a:115c:a1e0::/48")]


def via(request: Request) -> str:
    """Por donde entra: https (el tunel), tailscale o local."""
    if es_https(request):
        return "https"
    try:
        ip = ipaddress.ip_address(ip_de(request))
    except ValueError:
        return "local"
    return "tailscale" if any(ip in red for red in TAILSCALE) else "local"


async def sesion_valida(request: Request) -> bool:
    token = request.cookies.get(COOKIE, "")
    if len(token) < 30:
        return False
    h = _hash(token)
    if _validas.get(h, 0) > time.time():
        return True
    try:
        r = await cliente.post(f"{API}/acceso/validar", json={"token_hash": h}, timeout=10)
        ok = r.status_code == 200 and r.json().get("ok") is True
    except httpx.HTTPError:
        ok = False
    if ok:
        _validas[h] = time.time() + CACHE_SEG
        if len(_validas) > 500:
            for k in [k for k, v in _validas.items() if v < time.time()]:
                _validas.pop(k, None)
    else:
        _validas.pop(h, None)
    return ok


def cabeceras_seguras(request: Request, extra: dict | None = None) -> dict:
    c = {"X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY",
         "Referrer-Policy": "no-referrer", "X-Robots-Tag": "noindex, nofollow",
         "Permissions-Policy": "camera=(), microphone=(self), geolocation=()"}   # microfono: dictar en "Explicamelo"
    if es_https(request):
        c["Strict-Transport-Security"] = "max-age=31536000"
    c.update(extra or {})
    return c


def no_autorizado(request: Request) -> Response:
    if request.method == "GET" and "text/html" in request.headers.get("accept", ""):
        return RedirectResponse("/login?a=aula" if request.url.path == "/aula" else "/login",
                                status_code=303, headers=cabeceras_seguras(request))
    return JSONResponse({"detail": "Sesion vencida. Vuelve a entrar."}, status_code=401,
                        headers=cabeceras_seguras(request))


def peticion_propia(request: Request) -> bool:
    """
    Defensa contra CSRF para todo lo que cambia algo: la cookie es
    SameSite=Strict y ademas se exige una cabecera que un formulario
    de otro sitio no puede poner. Si el navegador manda Origin, debe
    ser este mismo sitio.
    """
    if request.method in ("GET", "HEAD", "OPTIONS"):
        return True
    if request.headers.get("x-panel") != "1":
        return False
    origen = request.headers.get("origin")
    if origen:
        anfitrion = request.headers.get("x-forwarded-host") or request.headers.get("host", "")
        return origen.split("://", 1)[-1] == anfitrion
    return True


# =============================================================
# Estaticos (con gzip y revalidacion por ETag)
# =============================================================

TIPOS = {".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
         ".js": "text/javascript; charset=utf-8", ".svg": "image/svg+xml", ".woff2": "font/woff2", ".glb": "model/gltf-binary",
         ".webmanifest": "application/manifest+json", ".png": "image/png",
         ".ico": "image/x-icon", ".txt": "text/plain; charset=utf-8"}
_archivos: dict[str, tuple[float, bytes, bytes, str]] = {}


def estatico(request: Request, relativo: str, csp: bool = False) -> Response:
    ruta = (ESTATICOS / relativo).resolve()
    if ESTATICOS.resolve() not in ruta.parents or not ruta.is_file() or ruta.suffix not in TIPOS:
        return Response("No existe.", status_code=404, headers=cabeceras_seguras(request))
    mtime = ruta.stat().st_mtime
    en_cache = _archivos.get(relativo)
    if not en_cache or en_cache[0] != mtime:
        crudo = ruta.read_bytes()
        en_cache = (mtime, crudo, gzip.compress(crudo, 6),
                    '"' + hashlib.sha256(crudo).hexdigest()[:20] + '"')
        _archivos[relativo] = en_cache
    _, crudo, comprimido, etag = en_cache
    cab = cabeceras_seguras(request, {"ETag": etag, "Cache-Control": "no-cache",
                                      "Vary": "Accept-Encoding"})
    if csp:
        cab["Content-Security-Policy"] = CSP
    if request.headers.get("if-none-match") == etag:
        return Response(status_code=304, headers=cab)
    if "gzip" in request.headers.get("accept-encoding", "") and len(crudo) > 600:
        cab["Content-Encoding"] = "gzip"
        return Response(comprimido, media_type=TIPOS[ruta.suffix], headers=cab)
    return Response(crudo, media_type=TIPOS[ruta.suffix], headers=cab)


@app.get("/robots.txt", include_in_schema=False)
def robots(request: Request):
    return Response("User-agent: *\nDisallow: /\n", media_type="text/plain",
                    headers=cabeceras_seguras(request))


@app.get("/salud", include_in_schema=False)
def salud():
    return {"ok": True}


@app.get("/publico/{relativo:path}", include_in_schema=False)
def publico(relativo: str, request: Request):
    """Lo que necesita la pantalla de login: estilos, icono y su script."""
    return estatico(request, "publico/" + relativo)


@app.get("/login", include_in_schema=False)
async def pagina_login(request: Request):
    if await sesion_valida(request):
        return RedirectResponse("/aula" if request.query_params.get("a") == "aula" else "/",
                                status_code=303, headers=cabeceras_seguras(request))
    return estatico(request, "login.html", csp=True)


@app.get("/", include_in_schema=False)
async def pagina_panel(request: Request):
    if not await sesion_valida(request):
        return no_autorizado(request)
    return estatico(request, "index.html", csp=True)


@app.get("/aula", include_in_schema=False)
async def pagina_aula(request: Request):
    """El aula 3D: otra entrada a lo mismo, aparte del panel."""
    if not await sesion_valida(request):
        return no_autorizado(request)
    return estatico(request, "aula.html", csp=True)


@app.get("/static/{relativo:path}", include_in_schema=False)
async def estaticos_del_panel(relativo: str, request: Request):
    if not await sesion_valida(request):
        return no_autorizado(request)
    return estatico(request, relativo)


# =============================================================
# Entrar y salir
# =============================================================

class Credenciales(BaseModel):
    clave: str = Field(..., max_length=200)


@app.post("/auth/login", include_in_schema=False)
async def login(c: Credenciales, request: Request):
    cab = cabeceras_seguras(request, {"Cache-Control": "no-store"})
    if not peticion_propia(request):
        return JSONResponse({"detail": "Peticion rechazada."}, status_code=403, headers=cab)
    if len(CLAVE) < CLAVE_MINIMA:
        return JSONResponse({"detail": "El panel no tiene clave configurada. Pon PANEL_PASSWORD "
                             f"(minimo {CLAVE_MINIMA} caracteres) en .env y reinicia el servicio web."},
                            status_code=503, headers=cab)
    ip = ip_de(request)
    dispositivo = request.headers.get("user-agent", "")[:200]
    try:
        puede = (await cliente.post(f"{API}/acceso/puede", json={"ip": ip}, timeout=10)).json()
    except (httpx.HTTPError, ValueError):
        return JSONResponse({"detail": "La base de datos no responde. Intenta en un momento."},
                            status_code=503, headers=cab)
    if not puede.get("ok"):
        minutos = max(1, round(puede.get("espera_seg", 900) / 60))
        return JSONResponse({"detail": f"Demasiados intentos fallidos. Espera {minutos} min."},
                            status_code=429, headers=cab)

    # Se comparan los hashes en tiempo constante: ni el largo de la
    # clave ni cuantos caracteres coinciden se filtran por el reloj.
    bien = hmac.compare_digest(hashlib.sha256(c.clave.encode()).digest(),
                               hashlib.sha256(CLAVE.encode()).digest())
    await cliente.post(f"{API}/acceso/intento",
                       json={"ip": ip, "exito": bien, "dispositivo": dispositivo}, timeout=10)
    if not bien:
        await asyncio.sleep(0.6)
        return JSONResponse({"detail": "Clave incorrecta."}, status_code=401, headers=cab)

    token = secrets.token_urlsafe(40)
    r = await cliente.post(f"{API}/acceso/sesion", timeout=10, json={
        "token_hash": _hash(token), "ip": ip, "dispositivo": dispositivo, "dias": DIAS_SESION})
    if r.status_code != 200:
        return JSONResponse({"detail": "No pude abrir la sesion."}, status_code=503, headers=cab)
    resp = JSONResponse({"ok": True}, headers=cab)
    resp.set_cookie(COOKIE, token, max_age=DIAS_SESION * 86400, httponly=True,
                    samesite="strict", secure=es_https(request), path="/")
    return resp


@app.post("/auth/logout", include_in_schema=False)
async def logout(request: Request):
    token = request.cookies.get(COOKIE, "")
    if token and peticion_propia(request):
        _validas.pop(_hash(token), None)
        try:
            await cliente.post(f"{API}/acceso/cerrar", json={"token_hash": _hash(token)}, timeout=10)
        except httpx.HTTPError:
            pass
    resp = JSONResponse({"ok": True}, headers=cabeceras_seguras(request))
    resp.delete_cookie(COOKIE, path="/")
    return resp


@app.get("/auth/seguridad", include_in_schema=False)
async def seguridad(request: Request):
    """Dispositivos con sesion abierta e intentos de entrada recientes."""
    if not await sesion_valida(request):
        return no_autorizado(request)
    h = _hash(request.cookies[COOKIE])
    sesiones = (await cliente.get(f"{API}/acceso/sesiones", params={"actual": h})).json()
    intentos = (await cliente.get(f"{API}/acceso/intentos", params={"limite": 25})).json()
    return JSONResponse({"sesiones": sesiones, "intentos": intentos, "via": via(request)},
                        headers=cabeceras_seguras(request, {"Cache-Control": "no-store"}))


class Revocar(BaseModel):
    id: str | None = Field(None, pattern=r"^[0-9a-f-]{36}$")


@app.post("/auth/revocar", include_in_schema=False)
async def revocar(r: Revocar, request: Request):
    """Cierra la sesion de un dispositivo, o todas menos esta si no se da id."""
    if not await sesion_valida(request) or not peticion_propia(request):
        return no_autorizado(request)
    cuerpo = {"id": r.id} if r.id else {"excepto_hash": _hash(request.cookies[COOKIE])}
    d = (await cliente.post(f"{API}/acceso/revocar", json=cuerpo)).json()
    _validas.clear()
    return JSONResponse(d, headers=cabeceras_seguras(request))


# =============================================================
# Reenvio a la API y al agente
# =============================================================

PASAN_IDA = ("content-type", "range", "if-none-match", "if-modified-since", "accept")
PASAN_VUELTA = ("content-type", "content-length", "content-range", "accept-ranges",
                "content-disposition", "etag", "last-modified")


async def reenviar(request: Request, destino: str) -> Response:
    cab_ida = {k: request.headers[k] for k in PASAN_IDA if k in request.headers}
    try:
        pedido = cliente.build_request(request.method, destino, headers=cab_ida,
                                       params=request.query_params.multi_items(),
                                       content=await request.body())
        r = await cliente.send(pedido, stream=True)
    except httpx.HTTPError:
        return JSONResponse({"detail": "El servicio no responde. Revisa que los contenedores "
                             "esten arriba: docker compose ps"}, status_code=502,
                            headers=cabeceras_seguras(request))

    tipo = r.headers.get("content-type", "")
    cab = cabeceras_seguras(request, {k: r.headers[k] for k in PASAN_VUELTA if k in r.headers})
    cab["Cache-Control"] = "private, no-store"

    if tipo.startswith("application/json"):
        # Datos: se leen enteros y se comprimen (un tablero de 30 KB baja a 4).
        cuerpo = await r.aread()
        await r.aclose()
        cab.pop("content-length", None)
        if len(cuerpo) > 800 and "gzip" in request.headers.get("accept-encoding", ""):
            cuerpo = gzip.compress(cuerpo, 5)
            cab["Content-Encoding"] = "gzip"
            cab["Vary"] = "Accept-Encoding"
        return Response(cuerpo, status_code=r.status_code, headers=cab)

    # Archivos (PDF, audio de una clase): se pasan en flujo, sin cargarlos
    # en memoria, y con Range para poder adelantar el audio. Un archivo
    # de la carpeta del semestre nunca se ejecuta como pagina del panel.
    if "pdf" not in tipo and "attachment" not in r.headers.get("content-disposition", ""):
        cab["Content-Security-Policy"] = "default-src 'none'; img-src 'self'; media-src 'self'; " \
                                         "style-src 'unsafe-inline'; sandbox"
    cab["Cache-Control"] = "private, max-age=3600"
    return StreamingResponse(r.aiter_raw(), status_code=r.status_code, headers=cab,
                             background=BackgroundTask(r.aclose))


METODOS = ["GET", "POST", "PUT", "PATCH", "DELETE"]


def _ruta_limpia(ruta: str) -> list[str] | None:
    """Los tramos de la ruta, o None si trae algo raro (.., barras dobles, vacia)."""
    partes = ruta.split("/")
    if not ruta or any(x in ("", ".", "..") for x in partes) or "\\" in ruta:
        return None
    return partes


@app.api_route("/api/{ruta:path}", methods=METODOS, include_in_schema=False)
async def hacia_la_api(ruta: str, request: Request):
    if not await sesion_valida(request):
        return no_autorizado(request)
    partes = _ruta_limpia(ruta)
    if not peticion_propia(request) or not partes or partes[0] in API_PROHIBIDO:
        return JSONResponse({"detail": "Peticion rechazada."}, status_code=403,
                            headers=cabeceras_seguras(request))
    return await reenviar(request, f"{API}/{'/'.join(partes)}")


@app.api_route("/agente/{ruta:path}", methods=["GET", "POST"], include_in_schema=False)
async def hacia_el_agente(ruta: str, request: Request):
    if not await sesion_valida(request):
        return no_autorizado(request)
    partes = _ruta_limpia(ruta)
    if not peticion_propia(request) or not partes or partes[0] not in AGENTE_PERMITIDO:
        return JSONResponse({"detail": "Peticion rechazada."}, status_code=403,
                            headers=cabeceras_seguras(request))
    return await reenviar(request, f"{AGENTE}/{'/'.join(partes)}")


@app.exception_handler(404)
async def no_existe(request: Request, exc):
    # Nada de pistas a quien anda probando rutas sin sesion.
    return Response("No existe.", status_code=404, headers=cabeceras_seguras(request))
