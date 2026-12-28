// =============================================================
// Motor: dibuja una escena, mueve al personaje y la camara, y avisa
// que hay cerca para usar. No sabe nada de materias ni de la API.
//
// Una escena es un objeto con:
//   scene, cielo          lo que se dibuja (ponerCielo, piezas.js)
//   suelo(x, z)           altura del piso, o null si ahi no se puede pisar
//   choques               obstaculos: {x, z, r} redondos o {x, z, w, f} cajas
//   limites               {x0, x1, z0, z1}, para buscar caminos
//   puntos                lo que se puede usar: {pos, radio, alto, titulo,
//                         dice, verbo, al(), rotulo, parada}
//   inicio                {x, z, giro}
//   camara                {dist, pitch, yaw, sigue, min, max}
//   tick(dt, jugador)     animaciones propias
//   alCercano(punto)      opcional; motorIr(punto) lo pone el motor
// =============================================================

import * as T from "../lib/tres.js";
import { reloj, crearPersonaje, SOL } from "./piezas.js";

const CALIDADES = {
  alta: { px: 1.75, sombra: 2048, luces: true, muestras: 4 },
  media: { px: 1.25, sombra: 1024, luces: false, muestras: 0 },
  baja: { px: 0.8, sombra: 0, luces: false, muestras: 0 },
};
const TECLAS = { w: "n", arrowup: "n", s: "s", arrowdown: "s", a: "o", arrowleft: "o", d: "e", arrowright: "e" };
const ANCHO = 0.3;                         // radio del personaje
const giroCorto = (a) => Math.atan2(Math.sin(a), Math.cos(a));

export const hay3D = () => {
  try {
    return !!document.createElement("canvas").getContext("webgl2");
  } catch {
    return false;
  }
};

export class Motor {
  constructor({ lienzo, rotulos, aspecto, calidad = "auto", activo, alCercano, alPaso, alCalidad, tapan }) {
    Object.assign(this, { lienzo, cajaRotulos: rotulos, activo, alCercano, alPaso, alCalidad, tapan });
    this.auto = calidad === "auto";
    this.r = new T.WebGLRenderer({ canvas: lienzo, antialias: true, powerPreference: "high-performance" });
    this.r.toneMapping = T.NeutralToneMapping;
    this.r.toneMappingExposure = 1.02;
    this.r.shadowMap.type = T.PCFShadowMap;
    this.cam = new T.PerspectiveCamera(46, 1, 0.1, 900);
    this.yo = crearPersonaje(aspecto);
    this.pos = new T.Vector3();
    this.vel = new T.Vector2();
    this.giro = Math.PI;
    this.salto = 0;
    this.alturaSalto = 0;
    this.ojo = { yaw: 0, pitch: 0.5, dist: 9, x: 0, y: 0, z: 0, tocado: -9 };
    this.teclas = new Set();
    this.camino = null;
    this.cercano = null;
    this.sobre = null;
    this.pausado = false;
    this.marca = new T.Mesh(new T.RingGeometry(0.28, 0.4, 28).rotateX(-Math.PI / 2), new T.MeshBasicMaterial({ color: SOL, transparent: true, depthWrite: false }));
    this.marca.visible = false;
    this.calidad = "";
    this.ponerCalidad(this.auto ? (matchMedia("(pointer: coarse)").matches ? "media" : "alta") : calidad);
    this.escuchar();
    new ResizeObserver(() => this.medidas()).observe(lienzo.parentElement);
    this.cuadro = this.cuadro.bind(this);
  }

  // ---------- calidad y tamano ----------

  ponerCalidad(nombre, elegida = false) {
    if (elegida) this.auto = nombre === "auto";
    if (nombre === "auto") nombre = "alta";
    this.muestreo = { n: 0, t: 0 };
    if (nombre === this.calidad) return;
    this.calidad = nombre;
    this.q = CALIDADES[nombre];
    this.r.shadowMap.enabled = !!this.q.sombra;
    this.armarPases();
    if (this.escena) {
      this.sombras();
      this.escena.scene.traverse((o) => { if (o.material) o.material.needsUpdate = true; });
    }
    this.medidas();
    this.alCalidad?.(nombre);
  }

  armarPases() {
    this.pases?.dispose();
    this.pases = null;
    if (!this.q.luces || !this.escena) return;
    this.pases = new T.EffectComposer(this.r, new T.WebGLRenderTarget(4, 4, { type: T.HalfFloatType, samples: this.q.muestras }));
    this.pases.addPass(new T.RenderPass(this.escena.scene, this.cam));
    this.pases.addPass(new T.UnrealBloomPass(new T.Vector2(256, 256), 0.24, 0.55, 0.96));
    this.pases.addPass(new T.OutputPass());
  }

  sombras() {
    const sol = this.escena.cielo.sol, a = this.escena.sombra || 17;
    sol.castShadow = !!this.q.sombra;
    if (!this.q.sombra) return;
    sol.shadow.mapSize.set(this.q.sombra, this.q.sombra);
    Object.assign(sol.shadow.camera, { left: -a, right: a, top: a, bottom: -a });
    sol.shadow.camera.updateProjectionMatrix();
    sol.shadow.map?.dispose();
    sol.shadow.map = null;
  }

  medidas() {
    const w = this.lienzo.parentElement.clientWidth, a = this.lienzo.parentElement.clientHeight;
    if (!w || !a) return;
    const px = Math.min(devicePixelRatio || 1, this.q.px);
    this.r.setPixelRatio(px);
    this.r.setSize(w, a, false);
    this.pases?.setPixelRatio(px);
    this.pases?.setSize(w, a);
    this.cam.aspect = w / a;
    // En vertical se abre el angulo: si no, no se ve a los lados.
    this.cam.fov = w < a ? 62 : 46;
    this.cam.updateProjectionMatrix();
    if (this.pausado) this.dibujar();
  }

  // ---------- escenas ----------

  poner(escena) {
    this.quitar();
    this.escena = escena;
    escena.motorIr = (p) => this.irA(p);
    escena.scene.add(this.yo.raiz, this.marca);
    const { x, z, giro = Math.PI } = escena.inicio;
    this.llevar(x, z, giro);
    const c = escena.camara;
    Object.assign(this.ojo, { yaw: c.yaw || 0, pitch: c.pitch, dist: c.dist * (this.cam.aspect < 1 ? 1.12 : 1) });
    this.armarPases();
    this.sombras();
    this.medidas();
    this.mapa = null;
    this.muestreo = { n: 0, t: 0 };
    this.rotulos = new Map();
    this.cajaRotulos.replaceChildren();
    for (const p of escena.puntos) this.ponerRotulo(p);
    this.enfocar(1);
    this.r.compile(escena.scene, this.cam);
  }

  // Suelta lo de la escena anterior. Los materiales de piezas.js se comparten y se quedan.
  quitar() {
    const s = this.escena;
    if (!s) return;
    this.escena = null;
    this.yo.raiz.removeFromParent();
    this.marca.removeFromParent();
    s.salir?.();
    s.scene.traverse((o) => {
      o.geometry?.dispose();
      if (o.material?.map) { o.material.map.dispose(); o.material.dispose(); }
      if (o.isLight) o.shadow?.map?.dispose();
    });
    this.cercano = this.sobre = this.camino = null;
    this.alCercano?.(null);
  }

  llevar(x, z, giro = this.giro) {
    this.pos.set(x, this.escena.suelo(x, z) ?? 0, z);
    this.vel.set(0, 0);
    this.giro = giro;
    this.camino = null;
    this.yo.raiz.position.copy(this.pos);
    this.yo.raiz.rotation.y = giro;
    Object.assign(this.ojo, { x, y: this.pos.y + 1.2, z });
  }

  ponerRotulo(p) {
    this.rotulos.get(p)?.remove();
    if (!p.rotulo) return;
    const el = document.createElement("div");
    el.className = `rotulo ${p.rotulo.clase || ""}`;
    if (p.rotulo.color) el.style.setProperty("--c", p.rotulo.color);
    const b = document.createElement("b");
    b.textContent = p.rotulo.texto ?? p.titulo;
    el.append(b);
    if (p.rotulo.sub) {
      const s = document.createElement("span");
      s.textContent = p.rotulo.sub;
      el.append(s);
    }
    if (p.rotulo.cuenta) {
      const c = document.createElement("i");
      c.textContent = p.rotulo.cuenta;
      el.append(c);
    }
    this.cajaRotulos.append(el);
    this.rotulos.set(p, el);
  }

  // ---------- teclado, raton y dedo ----------

  escuchar() {
    const escribe = (e) => /^(input|textarea|select)$/i.test(e.target.tagName) || e.target.isContentEditable;
    addEventListener("keydown", (e) => {
      if (!this.activo() || escribe(e) || e.ctrlKey || e.metaKey || e.altKey) return;
      const k = e.key.toLowerCase(), t = TECLAS[k];
      if (t) {
        this.teclas.add(t);
        e.preventDefault();
      } else if (k === "shift") this.teclas.add("corre");
      else if (k === " " && e.target.tagName !== "BUTTON" && e.target.tagName !== "A") {
        e.preventDefault();
        if (!this.alturaSalto) this.salto = 5.2;
      } else if ((k === "e" || (k === "enter" && e.target === document.body)) && this.cercano && !e.repeat) {
        e.preventDefault();
        this.usar(this.cercano);
      }
    });
    addEventListener("keyup", (e) => { this.teclas.delete(TECLAS[e.key.toLowerCase()] || (e.key === "Shift" ? "corre" : "")); });
    addEventListener("blur", () => this.teclas.clear());

    const dedos = new Map();
    let movido = 0, desde = 0, separacion = 0;
    const l = this.lienzo;
    l.addEventListener("contextmenu", (e) => e.preventDefault());
    l.addEventListener("pointerdown", (e) => {
      if (!this.activo()) return;
      document.activeElement?.blur?.();
      l.setPointerCapture(e.pointerId);
      dedos.set(e.pointerId, [e.clientX, e.clientY]);
      if (dedos.size === 1) { movido = 0; desde = performance.now(); }
      separacion = 0;
    });
    l.addEventListener("pointermove", (e) => {
      const antes = dedos.get(e.pointerId);
      if (!antes) {
        if (e.pointerType === "mouse" && this.activo()) this.senalar(e);
        return;
      }
      const dx = e.clientX - antes[0], dy = e.clientY - antes[1];
      dedos.set(e.pointerId, [e.clientX, e.clientY]);
      movido += Math.abs(dx) + Math.abs(dy);
      if (dedos.size === 2) {
        const [a, b] = [...dedos.values()], d = Math.hypot(a[0] - b[0], a[1] - b[1]);
        if (separacion) this.acercar((separacion - d) * 0.03);
        separacion = d;
      } else if (movido > 7) {
        this.ojo.yaw -= dx * 0.0052;
        this.ojo.pitch = Math.min(1.25, Math.max(0.12, this.ojo.pitch + dy * 0.004));
        this.ojo.tocado = reloj.value;
      }
    });
    const soltar = (e) => {
      const habia = dedos.delete(e.pointerId);
      if (habia && !dedos.size && e.type === "pointerup" && movido <= 7 && performance.now() - desde < 600 && this.activo()) this.tocar(e);
    };
    l.addEventListener("pointerup", soltar);
    l.addEventListener("pointercancel", soltar);
    l.addEventListener("wheel", (e) => {
      if (!this.activo()) return;
      e.preventDefault();
      this.acercar(Math.sign(e.deltaY) * Math.min(1.4, Math.abs(e.deltaY) * 0.012));
    }, { passive: false });
  }

  acercar(d) {
    const { min = 4, max = 18 } = this.escena?.camara || {};
    this.ojo.dist = Math.min(max, Math.max(min, this.ojo.dist + d));
  }

  rayo(e) {
    const c = this.lienzo.getBoundingClientRect(), k = this.lanza ||= new T.Raycaster();
    k.setFromCamera(new T.Vector2(((e.clientX - c.left) / c.width) * 2 - 1, 1 - ((e.clientY - c.top) / c.height) * 2), this.cam);
    return k.ray;
  }

  puntoEn(rayo) {
    let mejor = null, d = Infinity;
    const v = new T.Vector3();
    for (const p of this.escena.puntos) {
      if (p.oculto) continue;
      const alto = p.alto || 1.6;
      // Tres bolas apiladas aproximan bien cualquier cosa de pie.
      for (const k of [0.2, 0.5, 0.8]) {
        v.set(p.pos.x, p.pos.y + alto * k, p.pos.z);
        const lejos = v.distanceTo(rayo.origin);
        if (rayo.distanceToPoint(v) < (p.ancho || Math.max(0.65, alto * 0.24)) && lejos < d) { d = lejos; mejor = p; }
      }
    }
    return d < 70 ? mejor : null;
  }

  senalar(e) {
    if (!this.escena) return;
    this.sobre = this.puntoEn(this.rayo(e));
    this.lienzo.style.cursor = this.sobre ? "pointer" : "";
  }

  tocar(e) {
    if (!this.escena) return;
    const rayo = this.rayo(e), p = this.puntoEn(rayo);
    if (p) return this.irA(p);
    // Donde el rayo entra al piso.
    const v = new T.Vector3();
    for (let t = 1; t < 140; t += 0.25) {
      rayo.at(t, v);
      const y = this.escena.suelo(v.x, v.z) ?? this.escena.nivelMar ?? 0;
      if (v.y > y) continue;
      if (this.caminarA(v.x, v.z)) {
        const fin = this.camino.at(-1);
        this.marca.position.set(fin.x, (this.escena.suelo(fin.x, fin.z) ?? 0) + 0.06, fin.z);
        this.marca.visible = true;
        this.marca.userData.t = 0;
      }
      return;
    }
  }

  // exacto: se usa solo desde su parada, para no tapar lo que hay ahi.
  usar(p, llego = false) {
    if (p.exacto && !llego && Math.hypot(this.pos.x - p.parada.x, this.pos.z - p.parada.z) > 0.7 && this.caminarA(p.parada.x, p.parada.z)) {
      this.alLlegar = p;
      return;
    }
    this.camino = null;
    this.teclas.clear();
    const g = Math.atan2(p.pos.x - this.pos.x, p.pos.z - this.pos.z);
    this.giro = g;
    p.al?.();
  }

  irA(p) {
    if (this.pos.distanceTo(p.pos) <= p.radio) return this.usar(p);
    const { x, z } = p.parada || p.pos;
    if (this.caminarA(x, z)) this.alLlegar = p;
  }

  // ---------- caminar ----------

  libre(x, z, desdeY = null, margen = ANCHO) {
    const y = this.escena.suelo(x, z);
    if (y == null || (desdeY != null && Math.abs(y - desdeY) > 0.75)) return null;
    for (const c of this.escena.choques) {
      if (c.r != null ? (x - c.x) ** 2 + (z - c.z) ** 2 < (c.r + margen) ** 2
        : Math.abs(x - c.x) < c.w + margen && Math.abs(z - c.z) < c.f + margen) return null;
    }
    return y;
  }

  // Busca el camino en una cuadricula (A*) y luego endereza las esquinas.
  caminarA(x, z) {
    const { x0, x1, z0, z1 } = this.escena.limites, C = 0.5;
    const W = Math.ceil((x1 - x0) / C) + 1, H = Math.ceil((z1 - z0) / C) + 1;
    if (!this.mapa) {
      this.mapa = new Uint8Array(W * H);
      for (let j = 0; j < H; j++) for (let i = 0; i < W; i++) this.mapa[j * W + i] = this.libre(x0 + i * C, z0 + j * C, null, ANCHO + 0.08) == null ? 0 : 1;
    }
    const m = this.mapa;
    const celda = (a, b) => {               // la celda libre mas cercana
      const ci = Math.round((a - x0) / C), cj = Math.round((b - z0) / C);
      for (let r = 0; r < 16; r++) {
        let mejor = -1, d = Infinity;
        for (let j = cj - r; j <= cj + r; j++) for (let i = ci - r; i <= ci + r; i++) {
          if (Math.max(Math.abs(i - ci), Math.abs(j - cj)) !== r || i < 0 || j < 0 || i >= W || j >= H || !m[j * W + i]) continue;
          const k = (i - ci) ** 2 + (j - cj) ** 2;
          if (k < d) { d = k; mejor = j * W + i; }
        }
        if (mejor >= 0) return mejor;
      }
      return -1;
    };
    const a = celda(this.pos.x, this.pos.z), b = celda(x, z);
    this.alLlegar = null;
    if (a < 0 || b < 0) return false;
    const costo = new Float32Array(W * H).fill(Infinity), viene = new Int32Array(W * H).fill(-1), cola = [];
    const bi = b % W, bj = (b / W) | 0;
    const falta = (n) => { const i = Math.abs((n % W) - bi), j = Math.abs(((n / W) | 0) - bj); return Math.max(i, j) + 0.414 * Math.min(i, j); };
    const meter = (n, f) => {
      cola.push([f, n]);
      for (let k = cola.length - 1; k;) { const p = (k - 1) >> 1; if (cola[p][0] <= cola[k][0]) break; [cola[p], cola[k]] = [cola[k], cola[p]]; k = p; }
    };
    const sacar = () => {
      const top = cola[0], fin = cola.pop();
      if (cola.length) {
        cola[0] = fin;
        for (let k = 0; ;) { let s = 2 * k + 1; if (s >= cola.length) break; if (s + 1 < cola.length && cola[s + 1][0] < cola[s][0]) s++; if (cola[k][0] <= cola[s][0]) break; [cola[s], cola[k]] = [cola[k], cola[s]]; k = s; }
      }
      return top[1];
    };
    costo[a] = 0;
    meter(a, falta(a));
    while (cola.length) {
      const n = sacar();
      if (n === b) break;
      const i = n % W, j = (n / W) | 0;
      for (let dj = -1; dj <= 1; dj++) for (let di = -1; di <= 1; di++) {
        const u = i + di, v = j + dj;
        if ((!di && !dj) || u < 0 || v < 0 || u >= W || v >= H || !m[v * W + u]) continue;
        if (di && dj && (!m[j * W + u] || !m[v * W + i])) continue;
        const g = costo[n] + (di && dj ? 1.414 : 1), k = v * W + u;
        if (g < costo[k]) { costo[k] = g; viene[k] = n; meter(k, g + falta(k)); }
      }
    }
    if (costo[b] === Infinity) return false;
    const puntos = [];
    for (let n = b; n >= 0; n = viene[n]) puntos.unshift({ x: x0 + (n % W) * C, z: z0 + ((n / W) | 0) * C });
    puntos[0] = { x: this.pos.x, z: this.pos.z };
    const recto = (p, q) => {
      const d = Math.hypot(q.x - p.x, q.z - p.z), n = Math.ceil(d / 0.25);
      for (let k = 1; k <= n; k++) if (this.libre(p.x + ((q.x - p.x) * k) / n, p.z + ((q.z - p.z) * k) / n, null, ANCHO + 0.04) == null) return false;
      return true;
    };
    const out = [];
    for (let k = 0; k < puntos.length - 1;) {
      let s = Math.min(puntos.length - 1, k + 40);
      while (s > k + 1 && !recto(puntos[k], puntos[s])) s--;
      out.push(puntos[s]);
      k = s;
    }
    if (!out.length) out.push({ x: this.pos.x, z: this.pos.z });
    this.camino = out;
    this.largo = costo[b] * C;
    return true;
  }

  mover(dt) {
    const t = this.teclas, ritmo = this.escena.paso || 5.4;
    let x = (t.has("e") ? 1 : 0) - (t.has("o") ? 1 : 0), z = (t.has("s") ? 1 : 0) - (t.has("n") ? 1 : 0), corre = t.has("corre");
    if (x || z) {
      this.camino = this.alLlegar = null;
      const n = Math.hypot(x, z), s = Math.sin(this.ojo.yaw), c = Math.cos(this.ojo.yaw);
      [x, z] = [(x * c + z * s) / n, (z * c - x * s) / n];
    } else if (this.camino) {
      const q = this.camino[0], dx = q.x - this.pos.x, dz = q.z - this.pos.z, d = Math.hypot(dx, dz), p = this.alLlegar;
      if (p && !p.exacto && this.pos.distanceTo(p.pos) < Math.min(p.radio * 0.8, p.radio - 0.25)) {
        this.camino = this.alLlegar = null;
        this.usar(p);
      } else if (d < 0.22) {
        this.camino.shift();
        if (!this.camino.length) {
          this.camino = this.alLlegar = null;
          if (p && this.pos.distanceTo(p.pos) <= p.radio + 1.4) this.usar(p, true);
        }
      } else {
        x = dx / d;
        z = dz / d;
        corre = this.largo > 9;
      }
    }
    const v = ritmo * (corre ? 1.65 : 1), k = Math.min(1, dt * 12);
    this.vel.x += (x * v - this.vel.x) * k;
    this.vel.y += (z * v - this.vel.y) * k;
    const nx = this.pos.x + this.vel.x * dt, nz = this.pos.z + this.vel.y * dt, y0 = this.pos.y;
    const atrapado = this.libre(this.pos.x, this.pos.z) == null;
    const prueba = (a, b) => (atrapado ? this.escena.suelo(a, b) : this.libre(a, b, y0));
    let y = prueba(nx, nz);
    if (y != null) { this.pos.x = nx; this.pos.z = nz; }
    else if ((y = prueba(nx, this.pos.z)) != null) this.pos.x = nx;        // se desliza por la pared
    else if ((y = prueba(this.pos.x, nz)) != null) this.pos.z = nz;
    else y = y0;
    this.pos.y += (y - this.pos.y) * Math.min(1, dt * 14);

    if (this.salto || this.alturaSalto) {
      this.alturaSalto += this.salto * dt;
      this.salto -= 15 * dt;
      if (this.alturaSalto <= 0) this.alturaSalto = this.salto = 0;
    }
    const rapidez = this.vel.length();
    if (rapidez > 0.4) this.giro = Math.atan2(this.vel.x, this.vel.y);
    const g = this.yo.raiz;
    g.position.set(this.pos.x, this.pos.y + this.alturaSalto, this.pos.z);
    g.rotation.y += giroCorto(this.giro - g.rotation.y) * Math.min(1, dt * 12);
    if (this.yo.animar(dt, this.alturaSalto ? 0.2 : rapidez / ritmo)) this.alPaso?.();

    // Al caminar, la camara se acomoda detras poco a poco, salvo que la acaben de mover.
    const sigue = this.escena.camara.sigue || 0;
    if (sigue && rapidez > 1 && reloj.value - this.ojo.tocado > 1.6) {
      const d = giroCorto(this.giro + Math.PI - this.ojo.yaw);
      if (Math.abs(d) < 2.4) this.ojo.yaw += d * Math.min(1, dt * sigue);
    }
  }

  enfocar(k) {
    const o = this.ojo, c = this.cam;
    o.x += (this.pos.x - o.x) * k;
    o.y += (this.pos.y + 1.2 - o.y) * k;
    o.z += (this.pos.z - o.z) * k;
    const plano = Math.cos(o.pitch) * o.dist, x = o.x + Math.sin(o.yaw) * plano, z = o.z + Math.cos(o.yaw) * plano;
    const piso = this.escena.suelo(x, z) ?? this.escena.nivelMar ?? 0;
    c.position.set(x, Math.max(o.y + Math.sin(o.pitch) * o.dist, piso + 0.7), z);
    c.lookAt(o.x, o.y + 0.25, o.z);
  }

  // Lo mas cercano que se pueda usar, prefiriendo lo que tiene en frente.
  buscarCercano() {
    let mejor = null, nota = Infinity;
    for (const p of this.escena.puntos) {
      if (p.oculto || !p.al) continue;
      const dx = p.pos.x - this.pos.x, dz = p.pos.z - this.pos.z, d = Math.hypot(dx, dz);
      if (d > p.radio) continue;
      const n = d / p.radio + Math.abs(giroCorto(Math.atan2(dx, dz) - this.giro)) * 0.28;
      if (n < nota) { nota = n; mejor = p; }
    }
    if (mejor !== this.cercano) {
      this.cercano = mejor;
      this.escena.alCercano?.(mejor);
      this.alCercano?.(mejor);
    }
  }

  pintarRotulos() {
    const w = this.lienzo.clientWidth, a = this.lienzo.clientHeight, v = new T.Vector3();
    // Los recuadros del HUD tambien ocupan sitio (se miden dos veces por segundo).
    if (!(performance.now() - this.medido < 500)) { this.medido = performance.now(); this.recuadros = this.tapan?.() || []; }
    const puestos = [...this.recuadros];
    // Primero el que se va a usar, luego los que senalan que sigue, luego los cercanos:
    // si dos se pisan, el de menos importancia se oculta.
    const orden = [...this.rotulos].map(([p, el]) => {
      const d = Math.hypot(p.pos.x - this.pos.x, p.pos.z - this.pos.z), foco = p === this.cercano || p === this.sobre;
      return { p, el, d, foco, turno: foco ? -2000 : p.rotulo.clase === "sigue" ? -1000 : d };
    }).sort((x, y) => x.turno - y.turno);
    for (const { p, el, d, foco } of orden) {
      const lejos = p.rotulo.lejos ?? 12;
      let ve = !p.oculto && (foco || d < lejos);
      if (ve) {
        v.set(p.pos.x, p.pos.y + (p.rotulo.alto ?? (p.alto || 1.6) + 0.35), p.pos.z).project(this.cam);
        ve = v.z < 1 && Math.abs(v.x) < 1.1 && Math.abs(v.y) < 1.15;
      }
      let x = ((v.x + 1) / 2) * w;
      const y = ((1 - v.y) / 2) * a;
      if (ve) {
        el.tam ||= [el.offsetWidth, el.offsetHeight];
        const m = el.tam[0] / 2 + 6;          // pegado al borde, pero entero
        if (x > -m && x < w + m) x = Math.min(w - m, Math.max(m, x));
        const c = [x - el.tam[0] / 2, y - el.tam[1], x + el.tam[0] / 2, y];
        ve = foco || !puestos.some((o) => c[0] < o[2] && c[2] > o[0] && c[1] < o[3] && c[3] > o[1]);
        if (ve) puestos.push(c);
      }
      if (!ve) {
        if (el.dataset.ve) { delete el.dataset.ve; el.style.visibility = "hidden"; }
        continue;
      }
      if (!el.dataset.ve) { el.dataset.ve = 1; el.style.visibility = "visible"; }
      el.classList.toggle("foco", foco);
      el.style.opacity = foco ? 1 : Math.min(1, Math.max(0, (lejos - d) / (lejos * 0.25)));
      el.style.zIndex = foco ? 999 : Math.round((1 - v.z) * 9000) % 900;
      el.style.transform = `translate(-50%, -100%) translate(${x.toFixed(1)}px, ${y.toFixed(1)}px)`;
    }
  }

  // ---------- el ciclo ----------

  dibujar() {
    if (!this.escena) return;
    if (this.pases) this.pases.render();
    else this.r.render(this.escena.scene, this.cam);
  }

  cuadro(ahora) {
    this.pedido = 0;
    if (this.pausado || !this.escena) return;
    this.pedido = requestAnimationFrame(this.cuadro);
    const real = (ahora - (this.antes || ahora)) / 1000, dt = Math.min(0.05, real);
    this.antes = ahora;
    reloj.value += dt;
    this.mover(dt);
    this.enfocar(Math.min(1, dt * 9));
    this.escena.cielo.mover(dt, this.pos);
    this.escena.tick?.(dt, this.pos);
    if (this.marca.visible) {
      const t = (this.marca.userData.t += dt * 2.2);
      this.marca.scale.setScalar(1 + t * 0.7);
      this.marca.material.opacity = 1 - t;
      if (t >= 1) this.marca.visible = false;
    }
    this.buscarCercano();
    this.dibujar();
    this.pintarRotulos();
    this.vigilar(real);
  }

  // Si el equipo no da, baja la calidad solo. Se mide despues de calentar.
  vigilar(real) {
    const m = this.muestreo;
    if (!this.auto || document.hidden || real > 0.5 || ++m.n < 50) return;
    m.t += real;
    if (m.n < 170) return;
    const cps = 120 / m.t;
    this.muestreo = { n: 0, t: 0 };
    if (cps < 33 && this.calidad !== "baja") this.ponerCalidad(this.calidad === "alta" ? "media" : "baja");
  }

  seguir() {
    this.pausado = false;
    this.antes = 0;
    if (!this.pedido) this.pedido = requestAnimationFrame(this.cuadro);
  }

  // Con una ventana encima no se dibuja: queda la ultima imagen y descansa la GPU.
  pausar() {
    this.pausado = true;
    this.teclas.clear();
    this.camino = null;
    this.dibujar();
  }
}
