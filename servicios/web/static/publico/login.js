// Pantalla de entrada. Va en un archivo aparte porque la politica de
// seguridad del panel (CSP) no deja correr scripts escritos en el HTML.
const form = document.getElementById("entrar");
const clave = document.getElementById("clave");
const error = document.getElementById("error");
const boton = document.getElementById("boton");

form.addEventListener("submit", async (e) => {
  e.preventDefault();
  if (!clave.value) return;
  boton.disabled = true;
  error.textContent = "";
  try {
    const r = await fetch("/auth/login", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Panel": "1" },
      credentials: "same-origin",
      body: JSON.stringify({ clave: clave.value }),
    });
    if (r.ok) {
      location.replace((location.search === "?a=aula" ? "/aula" : "/") + location.hash);
      return;
    }
    const d = await r.json().catch(() => ({}));
    error.textContent = typeof d.detail === "string" ? d.detail : "No pude entrar (" + r.status + ").";
    clave.select();
  } catch {
    error.textContent = "Sin conexión con el panel. ¿Está encendido el PC?";
  }
  boton.disabled = false;
});
