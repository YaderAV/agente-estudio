// =============================================================
// Efectos del panel (el aula no los usa). Cortos, una sola vez y para decir
// algo: donde estas, cuanto llevas, que cambio. Nada se repite solo y todo
// se apaga si el sistema pide menos movimiento. Reglas y fuentes:
// docs/interfaz.md. Lo que no necesita calculos esta en publico/efectos.css.
// =============================================================

import { quieto } from "./vistas.js";

const CURVA = "cubic-bezier(.2, .8, .2, 1)";

// La marca del menu viaja de la seccion vieja a la nueva. Se llama antes de
// cambiar la clase "activo", y lo que devuelve, despues.
export function marcaDelMenu() {
  const activo = () => document.querySelector("#lateral .activo");
  const de = !quieto() && activo()?.getBoundingClientRect();
  return () => {
    const a = activo(), r = a?.getBoundingClientRect();
    if (!de || !r || !r.width || !de.width || Math.abs(de.top - r.top) < 2) return;
    document.querySelector("#lateral .viajera")?.remove();
    const v = document.createElement("span");
    v.className = "viajera";
    v.setAttribute("aria-hidden", "true");
    Object.assign(v.style, { top: `${r.top}px`, left: `${r.left}px`, width: `${r.width}px`, height: `${r.height}px` });
    document.getElementById("lateral").append(v);
    a.classList.add("llegando");
    v.animate([{ transform: `translateY(${de.top - r.top}px)`, height: `${de.height}px` }, { transform: "none", height: `${r.height}px` }], { duration: 280, easing: CURVA })
      .finished.catch(() => {}).finally(() => { v.remove(); a.classList.remove("llegando"); });
  };
}

function contar(e) {
  const m = e.textContent.match(/^(\d{1,4})(%?)$/);
  if (!m || Number(m[1]) < 3) return;
  const hasta = Number(m[1]), t0 = performance.now(), final = e.textContent;
  const tic = (t) => {
    const x = Math.min(1, (t - t0) / 400);
    e.textContent = x < 1 ? Math.round(hasta * (1 - (1 - x) ** 3)) + m[2] : final;
    if (x < 1 && e.isConnected) requestAnimationFrame(tic); else e.textContent = final;
  };
  e.textContent = "0" + m[2];                      // ya, para que no se alcance a ver el final
  requestAnimationFrame(tic);
}

// Al llegar a una pantalla (no al repintarla): las cifras suben y las barras se llenan.
export function alLlegar(lienzo) {
  if (quieto()) return;
  const seVe = (e) => { const r = e.getBoundingClientRect(); return r.width && r.top < innerHeight; };
  [...lienzo.querySelectorAll(".ficha .numero, .datos-materia dd:not(.nota)")].filter(seVe).forEach(contar);
  [...lienzo.querySelectorAll(".barra > i, .barra-nota > i")].filter(seVe).slice(0, 24).forEach((e, k) =>
    e.animate([{ transform: "scaleX(0)", transformOrigin: "left" }, { transform: "none", transformOrigin: "left" }],
      { duration: 400, delay: Math.min(k, 8) * 35, easing: CURVA, fill: "backwards" }));
}

// Con raton, una luz tenue sigue el puntero en la tarjeta de estudiar.
if (matchMedia("(hover: hover) and (pointer: fine)").matches) {
  let pedido = 0;
  document.addEventListener("pointermove", (ev) => {
    const g = ev.target.closest?.(".guiada");
    if (!g || pedido || quieto()) return;
    pedido = requestAnimationFrame(() => {
      pedido = 0;
      const r = g.getBoundingClientRect();
      g.style.setProperty("--x", `${ev.clientX - r.left}px`);
      g.style.setProperty("--y", `${ev.clientY - r.top}px`);
    });
  }, { passive: true });
}
