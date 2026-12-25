// =============================================================
// Dictar en un campo de texto: el navegador graba, el transcriptor del
// PC (Whisper) lo pasa a texto y se agrega al campo para revisarlo.
//
// El audio no se guarda en ninguna parte: esta en memoria mientras se
// convierte (servicios/api/rutas_transcripcion.py). Si la conversion
// falla, el navegador lo conserva para reintentar sin volver a hablar.
// =============================================================

import { h, vaciar, boton, api, enviar, subirArchivo, reloj } from "./nucleo.js";

const MAXIMO_SEG = 5 * 60;
const TIPOS = ["audio/webm;codecs=opus", "audio/mp4", "audio/ogg;codecs=opus"];     // Safari solo graba mp4
const COMANDO = "docker compose --profile transcripcion up -d --build transcriptor";

const NEGADO = {
  NotAllowedError: "El navegador no tiene permiso para usar el micrófono. Actívalo en el candado de la barra de direcciones.",
  NotFoundError: "No encontré ningún micrófono.",
  NotReadableError: "Otro programa está usando el micrófono.",
};

// area: el <textarea>. alCambiar(true|false): empieza o termina de dictar.
export function dictado(area, pregunta, alCambiar = () => {}) {
  const caja = h("div", { class: "dictado", "aria-live": "polite" });
  const nota = (texto) => h("span", { class: "pequeno tenue crece" }, texto);
  const falla = (texto) => h("span", { class: "pequeno falla", role: "alert" }, texto);

  const reposo = (mensaje) => vaciar(caja, boton("Dictar", empezar, "chico", "microfono"),
    mensaje || nota("Tu voz se convierte en texto en tu PC y no se guarda."));
  const terminar = (mensaje) => { alCambiar(false); reposo(mensaje); };

  async function empezar() {
    if (!navigator.mediaDevices?.getUserMedia || !window.MediaRecorder) {
      return reposo(falla(window.isSecureContext ? "Este navegador no puede grabar audio."
        : "Por http el navegador no presta el micrófono. En el celular usa el del teclado, o entra al panel por https (GUIA, “El panel en tu celular”)."));
    }
    vaciar(caja, nota("Preparando el micrófono…"));
    alCambiar(true);
    let flujo;
    try {
      const t = await enviar("/dictados/preparar");       // el modelo se carga mientras hablas
      if (!t.activo || !t.dicta) throw new Error(`El transcriptor está ${t.activo ? "sin actualizar" : "apagado"}. En el PC: ${COMANDO}`);
      flujo = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
      grabar(flujo);
    } catch (e) {
      flujo?.getTracks().forEach((p) => p.stop());
      terminar(falla(NEGADO[e.name] || e.message));
    }
  }

  function grabar(flujo) {
    const grabadora = new MediaRecorder(flujo, { mimeType: TIPOS.find((t) => MediaRecorder.isTypeSupported(t)), audioBitsPerSecond: 32000 });
    const trozos = [], inicio = Date.now(), contexto = new AudioContext(), medidor = contexto.createAnalyser();
    contexto.createMediaStreamSource(flujo).connect(medidor);
    const muestras = new Uint8Array(medidor.fftSize), nivel = h("i"), tiempo = h("b", { "aria-live": "off" }, "0:00"), pista = nota("Te escucho.");
    const pantalla = navigator.wakeLock?.request("screen").catch(() => null);      // que el celular no se apague mientras hablas
    const pon = (e, texto) => { if (e.textContent !== texto) e.textContent = texto; };
    let sirve = false, maximo = 0;

    const parar = (conservar) => {
      sirve = conservar;
      if (grabadora.state !== "inactive") grabadora.stop();
    };
    const tic = setInterval(() => {
      if (!caja.isConnected) return parar(false);         // salio de la pregunta: nada de grabar a escondidas
      medidor.getByteTimeDomainData(muestras);
      const fuerza = Math.max(...muestras.map((m) => Math.abs(m - 128))) / 128, seg = (Date.now() - inicio) / 1000;
      maximo = Math.max(maximo, fuerza);
      nivel.style.transform = `scaleX(${Math.min(1, fuerza * 1.6)})`;
      pon(tiempo, reloj(seg));
      pon(pista, seg > 4 && maximo < 0.02 && contexto.state === "running" ? "No te oigo: revisa el micrófono."
        : seg > MAXIMO_SEG - 30 ? `Quedan ${Math.ceil(MAXIMO_SEG - seg)} s.` : "Te escucho.");
      if (seg >= MAXIMO_SEG) parar(true);
    }, 100);

    grabadora.ondataavailable = (e) => trozos.push(e.data);
    grabadora.onstop = () => {
      clearInterval(tic);
      flujo.getTracks().forEach((p) => p.stop());
      contexto.close();
      pantalla?.then((p) => p?.release());
      if (sirve) convertir(new Blob(trozos, { type: grabadora.mimeType.split(";")[0] }));
      else terminar();
    };
    grabadora.start();
    vaciar(caja, h("span", { class: "grabando" }), tiempo, h("span", { class: "nivel" }, nivel), pista,
      boton("Cancelar", () => parar(false), "chico fantasma"), boton("Listo", () => parar(true), "chico primario"));
  }

  async function convertir(audio) {
    vaciar(caja, h("span", { class: "girando" }), nota("Pasando tu voz a texto…"));
    try {
      const { id } = await subirArchivo("/dictados", audio, { pregunta });
      let d;
      for (let i = 0; i < 12; i++) {                      // cada consulta espera hasta 20 s
        d = await api(`/dictados/${id}`);
        if (d.estado === "listo" || d.estado === "error") break;
        if (d.estado === "en_cola") vaciar(caja, h("span", { class: "girando" }), nota("El transcriptor está ocupado: sigues tú."));
      }
      if (d.estado !== "listo") throw new Error(d.error || "El transcriptor no contestó.");
      area.value = [area.value.trimEnd(), d.texto].filter(Boolean).join("\n");
      area.dispatchEvent(new Event("input"));
      if (matchMedia("(pointer: fine)").matches) area.focus();      // en el celular saltaria el teclado
      area.scrollTop = area.scrollHeight;
      terminar(nota("Revísalo antes de enviarlo: a veces cambia un término."));
    } catch (e) {
      vaciar(caja, falla(e.message),
        boton("Descartar", () => terminar(), "chico fantasma"), boton("Reintentar", () => convertir(audio), "chico"));
    }
  }

  reposo();
  return caja;
}
