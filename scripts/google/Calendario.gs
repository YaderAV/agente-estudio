// Pasa la agenda del agente de estudio a un calendario aparte.
// Corre en tu cuenta de Google cada 15 minutos, con el PC prendido o no.
// Solo tiene permiso sobre los calendarios que crea este mismo script,
// y lee de Drive un unico archivo: el que deja el PC.
//
// Se instala una vez ejecutando "instalar". Para quitarlo: "desinstalar".

const ARCHIVO = 'agente-calendario.json';
const NOMBRE = 'Estudio (agente)';

function instalar() {
  const p = PropertiesService.getUserProperties();
  if (!p.getProperty('calendario')) {
    const c = Calendar.Calendars.insert({ summary: NOMBRE, timeZone: 'America/Bogota',
      description: 'Lo escribe el agente de estudio. Lo que cambies aqui a mano se sobrescribe.' });
    p.setProperty('calendario', c.id);
  }
  quitarDisparadores_();
  ScriptApp.newTrigger('sincronizar').timeBased().everyMinutes(15).create();
  p.deleteProperty('leido');
  sincronizar();
}

// Deja de actualizar. El calendario se queda; borralo desde Google Calendar.
function desinstalar() {
  quitarDisparadores_();
}

function quitarDisparadores_() {
  ScriptApp.getProjectTriggers().forEach(t => ScriptApp.deleteTrigger(t));
}

function sincronizar() {
  const candado = LockService.getUserLock();
  if (!candado.tryLock(1000)) return;
  try {
    const p = PropertiesService.getUserProperties();
    const cal = p.getProperty('calendario');
    const archivo = elMasNuevo_();
    if (!cal || !archivo) { console.log('Falta ' + (cal ? ARCHIVO + ' en Drive' : 'instalar')); return; }
    const marca = archivo.getId() + '@' + archivo.getLastUpdated().getTime();
    if (p.getProperty('leido') === marca) return;

    const datos = JSON.parse(archivo.getBlob().getDataAsString('UTF-8'));
    if (datos.version !== 1 || !Array.isArray(datos.eventos)) throw new Error('El archivo no se entiende.');
    aplicar_(cal, datos.eventos);
    p.setProperty('leido', marca);       // solo si todo salio bien; si no, reintenta
  } finally {
    candado.releaseLock();
  }
}

function elMasNuevo_() {
  // Solo archivos tuyos: uno compartido con ese nombre no puede meterse.
  const it = DriveApp.searchFiles(`title = '${ARCHIVO}' and 'me' in owners and trashed = false`);
  let mejor = null;
  while (it.hasNext()) {
    const f = it.next();
    if (!mejor || f.getLastUpdated() > mejor.getLastUpdated()) mejor = f;
  }
  return mejor;
}

function aplicar_(cal, eventos) {
  const ahora = new Date();
  const hay = {};
  let pagina;
  do {
    const r = Calendar.Events.list(cal, { timeMin: ahora.toISOString(), maxResults: 2500, pageToken: pagina });
    (r.items || []).forEach(e => { hay[e.id] = e; });
    pagina = r.nextPageToken;
  } while (pagina);

  let nuevos = 0, cambiados = 0, quitados = 0;
  const vigentes = {};
  eventos.forEach(e => {
    vigentes[e.id] = true;
    if (new Date(e.fin) <= ahora) return;
    const huella = Utilities.base64Encode(Utilities.computeDigest(
      Utilities.DigestAlgorithm.MD5, JSON.stringify(e), Utilities.Charset.UTF_8));
    const viejo = hay[e.id];
    const privadas = viejo && viejo.extendedProperties && viejo.extendedProperties.private;
    if (privadas && privadas.huella === huella) return;
    const cuerpo = {
      summary: e.titulo, description: e.descripcion || '', location: e.lugar || '', colorId: e.color,
      start: { dateTime: e.inicio }, end: { dateTime: e.fin }, status: 'confirmed',
      reminders: { useDefault: false, overrides: e.avisos.map(m => ({ method: 'popup', minutes: m })) },
      extendedProperties: { private: { huella: huella } },
    };
    if (viejo) { Calendar.Events.update(cuerpo, cal, e.id); cambiados++; } else {
      try {
        Calendar.Events.insert(Object.assign({ id: e.id }, cuerpo), cal);
      } catch (err) {
        // El id ya existio y se borro: Google lo guarda, y actualizarlo lo revive.
        if (!/409|already exists|duplicate/i.test(String(err))) throw err;
        Calendar.Events.update(cuerpo, cal, e.id);
      }
      nuevos++;
    }
    Utilities.sleep(120);                // sin esto, Google frena las rafagas
  });
  Object.keys(hay).forEach(id => {
    // Lo que ya empezo se queda como historia.
    if (vigentes[id] || new Date(hay[id].start.dateTime || hay[id].start.date) <= ahora) return;
    Calendar.Events.remove(cal, id);
    quitados++;
    Utilities.sleep(120);
  });
  console.log(nuevos + ' nuevos, ' + cambiados + ' cambiados, ' + quitados + ' quitados');
}
