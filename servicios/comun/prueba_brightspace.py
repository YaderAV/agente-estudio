"""
Pruebas del lector de Brightspace, sin red ni base:

    docker compose run --rm --entrypoint python cli prueba_brightspace.py
"""

from datetime import datetime

from brightspace import TZ, entregas, eventos, titulo_y_aviso

MATERIAS = [
    {"codigo": "ABC1234", "nrc": "5501", "nombre": "Calculo"},
    {"codigo": "ABC1235", "nrc": "5502", "nombre": "Calculo Avanzado"},
    {"codigo": "XYZ2000", "nrc": "5503", "nombre": "Historia del Arte"},
    {"codigo": "HIS3001", "nrc": "2027", "nombre": "Seminario de Lectura I"},
    {"codigo": "HIS3002", "nrc": "5505", "nombre": "Seminario de Lectura II"},
]


def ev(uid, titulo, inicio, lugar="", desc="", extra=""):
    return (f"BEGIN:VEVENT\r\nUID:{uid}\r\nDTSTAMP:20270101T000000Z\r\n{inicio}\r\nSUMMARY:{titulo}\r\n"
            f"LOCATION:{lugar}\r\nDESCRIPTION:{desc}\r\n{extra}END:VEVENT\r\n")


def ics(*evs):
    return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n" + "".join(evs) + "END:VCALENDAR\r\n"


def dt(*a):
    return datetime(*a, tzinfo=TZ)


def revisar():
    casos = {
        "Taller 2 - Due": ("Taller 2", "vence"), "Quiz 1 - Availability Ends": ("Quiz 1", "cierra"),
        "Quiz 1 - Available": ("Quiz 1", "abre"), "Ensayo (Fecha de vencimiento)": ("Ensayo", "vence"),
        "Vence: Informe 3": ("Informe 3", "vence"), "Quiz 2 - Finaliza la disponibilidad": ("Quiz 2", "cierra"),
        "Quiz 2 - La disponibilidad finaliza": ("Quiz 2", "cierra"), "Quiz 2 - Disponible desde": ("Quiz 2", "abre"),
        "Proyecto - Entrega 1": ("Proyecto - Entrega 1", None), "Unidad 2: Entrega del mapa": ("Unidad 2: Entrega del mapa", None),
        "Taller 1 – Modelo E-R - Due": ("Taller 1 – Modelo E-R", "vence"), "Parcial": ("Parcial", None),
    }
    for titulo, esperado in casos.items():
        assert titulo_y_aviso(titulo) == esperado, (titulo, titulo_y_aviso(titulo))

    # Lineas partidas, comas y saltos escapados, y una alarma que no es del evento.
    e = eventos(ics(ev("1", "Taller\\, parte\r\n  dos", "DTSTART:20270310T045900Z", desc="uno\\ndos",
                       extra="BEGIN:VALARM\r\nDESCRIPTION:otra\r\nEND:VALARM\r\n")))[0]
    assert e["summary"][0] == "Taller, parte dos" and e["description"][0] == "uno\ndos", e

    enlace = "Ver: https://campus.ejemplo.edu/d2l/lms/dropbox/user/x.d2l?db=5501&ou=9"
    si, no = entregas(ics(
        ev("a", "Taller 2 - Due", "DTSTART:20270310T045900Z", "202710 ABC-1234 Calculo"),          # codigo con guion, UTC
        ev("b", "Quiz 1 - Available", "DTSTART:20270301T130000Z", "ABC1234"),
        ev("c", "Quiz 1 - Due", "DTSTART:20270305T050000Z", "ABC1234"),                             # 12 de la noche
        ev("d", "Quiz 1 - Availability Ends", "DTSTART:20270306T050000Z", "ABC1234"),
        ev("e", "Quiz 2 - Availability Ends", "DTSTART;TZID=America/New_York:20270312T100000", "CÁLCULO AVANZ. 01"),  # abreviado
        ev("f", "Parcial 1", "DTSTART;VALUE=DATE:20270320", desc="Curso: Historia del Arte (NRC 5503)"),              # todo el dia
        ev("g", "Bienvenida", "DTSTART:20270201T130000Z", "XYZ2000"),
        ev("h", "Modulo 3", "DTSTART;TZID=SA Pacific Standard Time:20270402T180000", "5502", enlace),                 # el enlace lo delata
        ev("i", "Taller 9 - Due", "DTSTART:20270310T045900Z", "Otro curso", enlace),                                 # 5501 solo esta en el enlace
        ev("j", "Control - Due", "DTSTART:20270311T045900Z", "XYZ2000"), ev("k", "Control - Due", "DTSTART:20270318T045900Z", "XYZ2000"),
        ev("l", "Taller 7 - Due", "DTSTART:20270318T045900Z", "XYZ2000", extra="STATUS:CANCELLED\r\n"),
        ev("m", "Taller 8 - Due", "DTSTART:cualquier cosa", "XYZ2000"),
        ev("n", "Ensayo - Due", "DTSTART:20270318T045900Z", "Seminario de Lectura II"),
        ev("o", "Resumen - Due", "DTSTART:20270318T045900Z", "Seminario de Lectura"),                                # cual de los dos
        ev("p", "Reporte - Due", "DTSTART:20270318T045900Z", "Otro curso", "Desde el 10/03/2027"),                   # un ano no es un NRC
        ev("q", "Taller 5 - Due", "DTSTART:20270318T045900Z", "ABC1234", "https://campus.ejemplo.edu/d2l/feed?token=abc"),
        # Tal como llega de Uninorte: nombre_periodo_NRC, y un parcial que por el enlace pareceria un quiz.
        ev("r", "2P | Componente Teorico- Requires Respondus LockDown Browser - Vencimiento", "DTSTART:20270401T160000Z",
           "HISTORIA DEL ARTE_202710_5503", "https://campus.ejemplo.edu/d2l/lms/quizzing/x.d2l?qi=1"),
    ), MATERIAS)
    por = {x["uid"]: x for x in si}
    assert set(por) == set("acefhjknqr"), sorted(por)
    assert (por["r"]["materia"], por["r"]["tipo"], por["r"]["titulo"]) == ("XYZ2000", "parcial", "2P | Componente Teorico"), por["r"]
    assert por["n"]["materia"] == "HIS3002" and por["q"]["url"] is None, (por["n"], por["q"])
    assert por["a"] == {"uid": "a", "materia": "ABC1234", "titulo": "Taller 2", "tipo": "taller", "fecha": dt(2027, 3, 9, 23, 59), "url": None}, por["a"]
    assert por["c"]["fecha"] == dt(2027, 3, 4, 23, 59) and por["c"]["tipo"] == "quiz", por["c"]
    assert por["e"]["materia"] == "ABC1235" and por["e"]["fecha"] == dt(2027, 3, 12, 10, 0), por["e"]
    assert por["f"]["materia"] == "XYZ2000" and por["f"]["fecha"] == dt(2027, 3, 20, 23, 59) and por["f"]["tipo"] == "parcial", por["f"]
    assert por["h"]["materia"] == "ABC1235" and por["h"]["fecha"] == dt(2027, 4, 2, 18, 0) and por["h"]["url"].endswith("ou=9"), por["h"]
    assert {por["j"]["titulo"], por["k"]["titulo"]} == {"Control (10 mar)", "Control (17 mar)"}, si
    motivos = {x["titulo"]: x["motivo"] for x in no}
    assert motivos == {"Quiz 1 - Available": "solo dice cuándo abre", "Quiz 1 - Availability Ends": "ya está su vencimiento",
                       "Bienvenida": "no parece una entrega", "Taller 9 - Due": "materia desconocida",
                       "Taller 7 - Due": "cancelado", "Taller 8 - Due": "sin fecha",
                       "Resumen - Due": "materia desconocida", "Reporte - Due": "materia desconocida"}, motivos
    assert entregas("esto no es un calendario", MATERIAS) == ([], [])


if __name__ == "__main__":
    revisar()
    print("Bien: el lector de Brightspace pasa todas las pruebas.")
