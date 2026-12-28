"""Herramientas del taller: lo que usa modelos.py para construir en Blender.

Medidas en metros. El frente de cada modelo mira a -Y y se apoya en Z = 0:
al exportar a glTF eso queda mirando al pasillo del palacio (+Z de three.js).

Nombres que el aula entiende (ver juego/objetos3d.js):
  gira_*     la pieza da vueltas sobre el eje que mira al frente
  trompo_*   da vueltas sobre el eje vertical
  late_*     crece y se encoge (fuego, luces)
  etiqueta   punto donde el aula escribe un texto (ancho y alto en sus datos)
Materiales "tinte*": el aula le puede cambiar el color ("un vidrio negro").
"""

import math

import bmesh
import bpy
from mathutils import Matrix, Vector

# color, rugosidad, metal, brillo propio, opacidad
COLORES = {
    "rojo": ("#e4572e",), "granate": ("#b83a22",), "sol": ("#ffc93c",), "ambar": ("#f09a2a",), "azul": ("#2f86c9",), "marino": ("#235a96",),
    "cielo": ("#8fd0f0",), "verde": ("#57b35f",), "pino": ("#2f7d63",), "rosa": ("#f28fa8",), "fucsia": ("#d64f7f",), "morado": ("#7a5bd0",),
    "blanco": ("#f6f2e7",), "nieve": ("#fffdf6",), "tinta": ("#17302b",), "carbon": ("#2b3532", 0.6), "gris": ("#7d8c87",), "humo": ("#b9c5c1",),
    "concreto": ("#b4b1a6", 0.95), "hueco": ("#5f5d56", 0.95), "madera": ("#a86f42",), "madera2": ("#8a5733",), "clara": ("#d8a670",), "piel": ("#e2a67c",),
    "billete": ("#7cc08a",), "billete2": ("#4d9562",), "crema": ("#ffe9c9",), "choco": ("#6b3f28",),
    "oro": ("#ffcf4a", 0.28, 0.55, 0.12), "acero": ("#c8d3d6", 0.3, 0.6), "cobre": ("#d98a4e", 0.35, 0.55),
    "vidrio": ("#cdeef5", 0.08, 0, 0.05, 0.45), "espejo": ("#d9f1f6", 0.05, 0.6, 0.2), "pantalla": ("#7fe0c6", 0.4, 0, 0.7),
    "luz": ("#ffe27a", 0.4, 0, 1.6), "brasa": ("#ff7a2e", 0.5, 0, 1.3), "llama": ("#ffd23c", 0.5, 0, 1.6), "alarma": ("#ff3b2f", 0.5, 0, 1.1),
    "neon": ("#5ff0a8", 0.4, 0, 1.4), "led": ("#6cc8ff", 0.4, 0, 1.5),
    "tinte": ("#e4572e",), "tinte_gato": ("#f0a04b",), "tinte_cristal": ("#a9dcec", 0.15, 0, 0.12),
}


def lineal(hexa):
    """De #rrggbb (sRGB) al color lineal que usan Blender y glTF."""
    c = [int(hexa[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]


def material(nombre):
    if nombre in bpy.data.materials:
        return bpy.data.materials[nombre]
    color, rug, metal, brillo, op = (COLORES[nombre] + (0.7, 0, 0, 1)[len(COLORES[nombre]) - 1:])[:5]
    m = bpy.data.materials.new(nombre)
    if m.node_tree is None:                    # en 6.0 use_nodes desaparece y siempre hay nodos
        m.use_nodes = True
    p = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED").inputs
    rgb = lineal(color)
    p["Base Color"].default_value = (*rgb, 1)
    p["Roughness"].default_value = rug
    p["Metallic"].default_value = metal
    p["Alpha"].default_value = op
    p["Emission Color"].default_value = (*rgb, 1)
    p["Emission Strength"].default_value = brillo
    m.use_backface_culling = op == 1
    m.diffuse_color = (*rgb, op)
    return m


# ---------- poner piezas ----------

padre = [None]


def poner(datos, color, pos=(0, 0, 0), rot=(0, 0, 0), esc=1, nombre="pieza"):
    o = bpy.data.objects.new(nombre, datos)
    if color:
        datos.materials.append(material(color))
    o.location = pos
    o.rotation_euler = [math.radians(a) for a in rot]
    o.scale = (esc,) * 3 if isinstance(esc, (int, float)) else esc
    o.parent = padre[0]
    bpy.context.scene.collection.objects.link(o)
    return o


class grupo:
    """with grupo("gira_aspas", pos): lo que se ponga adentro se mueve junto."""

    def __init__(self, nombre="grupo", pos=(0, 0, 0), rot=(0, 0, 0), esc=1):
        self.o = poner(None, None, pos, rot, esc, nombre)

    def __enter__(self):
        self.antes, padre[0] = padre[0], self.o
        return self.o

    def __exit__(self, *_):
        padre[0] = self.antes


def etiqueta(ancho, alto, pos, rot=(0, 0, 0), tinta="#17302b"):
    o = poner(None, None, pos, rot, 1, "etiqueta")
    o["ancho"], o["alto"], o["tinta"] = ancho, alto, tinta
    return o


def de_bmesh(bm):
    me = bpy.data.meshes.new("malla")
    bm.normal_update()
    bm.to_mesh(me)
    bm.free()
    return me


def alisar(me, grados=38):
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.set_sharp_from_angle(angle=math.radians(grados))
    return me


def biselar(o, r, pasos=3):
    """Cantos redondeados, con las caras planas bien planas (normales por area)."""
    if r > 0:
        b = o.modifiers.new("bisel", "BEVEL")
        b.width, b.segments, b.limit_method, b.angle_limit = r, pasos, "ANGLE", math.radians(40)
        o.modifiers.new("normales", "WEIGHTED_NORMAL").keep_sharp = True
        o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
    return o


def hornear(o):
    """Deja la malla tal como queda con sus modificadores."""
    bpy.context.view_layer.update()
    me = bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    if o.type == "MESH":
        vieja, o.data = o.data, me
        o.modifiers.clear()
        bpy.data.meshes.remove(vieja)
        return o
    n = poner(me, None, o.location, [math.degrees(a) for a in o.rotation_euler], o.scale, "pieza")   # curvas y textos
    nombre, curva = o.name, o.data
    bpy.data.objects.remove(o)
    bpy.data.curves.remove(curva)
    n.name = nombre
    return n


def cortar(o, *cuchillas):
    """Resta piezas (booleana) y las borra."""
    for c in cuchillas:
        m = o.modifiers.new("corte", "BOOLEAN")
        m.operation, m.object, m.solver = "DIFFERENCE", c, "EXACT"
        m.material_mode = "TRANSFER"
    hornear(o)
    for c in cuchillas:
        bpy.data.objects.remove(c)
    return o


# ---------- formas ----------

def caja(w, p, h, color, pos=(0, 0, 0), rot=(0, 0, 0), r=0.04, nombre="caja", base=(0, 0, 0), pasos=3):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1, matrix=Matrix.Translation(base) @ Matrix.Diagonal((w, p, h, 1)))
    return biselar(poner(de_bmesh(bm), color, pos, rot, 1, nombre), min(r, w / 2.05, p / 2.05, h / 2.05), pasos)


def cil(r1, r2, h, color, pos=(0, 0, 0), rot=(0, 0, 0), r=0.02, lados=32, nombre="cil", base=(0, 0, 0)):
    """r1 abajo, r2 arriba, centrado en su altura."""
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=lados, radius1=r1, radius2=r2, depth=h, matrix=Matrix.Translation(base))
    o = poner(de_bmesh(bm), color, pos, rot, 1, nombre)
    if r:
        return biselar(o, min(r, h / 2.05, max(r1, r2) / 2.05), 2)
    alisar(o.data)
    return o


def disco(r, grueso, color, pos=(0, 0, 0), bisel=0.02, lados=40, nombre="disco"):
    """Cilindro acostado: la tapa mira al frente."""
    return cil(r, r, grueso, color, pos, (90, 0, 0), bisel, lados, nombre)


def bola(r, color, pos=(0, 0, 0), esc=1, rot=(0, 0, 0), lados=24, nombre="bola"):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=lados, v_segments=lados * 2 // 3, radius=r)
    return poner(alisar(de_bmesh(bm), 180), color, pos, rot, esc, nombre)


def blando(w, p, h, color, pos=(0, 0, 0), rot=(0, 0, 0), nombre="blando", firme=0.6, nivel=2):
    """Caja acolchada: subdivision con las aristas un poco tensas."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1, matrix=Matrix.Diagonal((w, p, h, 1)))
    arrugas = bm.edges.layers.float.new("crease_edge")
    for a in bm.edges:
        a[arrugas] = firme
    o = poner(alisar(de_bmesh(bm), 180), color, pos, rot, 1, nombre)
    s = o.modifiers.new("suave", "SUBSURF")
    s.levels = s.render_levels = nivel + 1
    return o


def curva_suave(pts, pasos=4):
    """Catmull-Rom: una linea suave que pasa por todos los puntos."""
    v = [Vector(p) for p in pts]
    v = [2 * v[0] - v[1], *v, 2 * v[-1] - v[-2]]
    out = []
    for a, b, c, d in zip(v, v[1:], v[2:], v[3:]):
        for i in range(pasos):
            t = i / pasos
            out.append(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3))
    return [*out, v[-2]]


def torno(perfil, color, pos=(0, 0, 0), rot=(0, 0, 0), suave=True, lados=32, esc=1, nombre="torno", grados=38):
    """Gira un perfil [(radio, altura), ...] como en un torno de alfarero."""
    pts = [(max(0, p[0]), p[1]) for p in (curva_suave([(r, z, 0) for r, z in perfil], 4) if suave else perfil)]
    bm, filas = bmesh.new(), []
    for r, z in pts:
        filas.append([bm.verts.new((0, 0, z))] if r < 1e-4 else
                     [bm.verts.new((r * math.cos(k * math.tau / lados), r * math.sin(k * math.tau / lados), z)) for k in range(lados)])
    for a, b in zip(filas, filas[1:]):
        for k in range(lados):
            j = (k + 1) % lados
            cara = [a[0], b[j], b[k]] if len(a) == 1 else [a[k], a[j], b[0]] if len(b) == 1 else [a[k], a[j], b[j], b[k]]
            if len(set(cara)) > 2:
                bm.faces.new(cara)
    for f in (filas[0], filas[-1]):
        if len(f) > 1:
            bm.faces.new(f)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return poner(alisar(de_bmesh(bm), grados), color, pos, rot, esc, nombre)


def aro(r, grosor, color, pos=(0, 0, 0), rot=(90, 0, 0), arco=360, nombre="aro", lados=36, esc=1):
    n = max(6, round(lados * arco / 360))
    pts = [(r * math.cos(math.radians(arco) * i / n), r * math.sin(math.radians(arco) * i / n), 0) for i in range(n + (arco < 360))]
    return tubo(pts, grosor, color, pos, rot, cerrado=arco == 360, suave=False, nombre=nombre, esc=esc)


def tubo(pts, r, color, pos=(0, 0, 0), rot=(0, 0, 0), cerrado=False, suave=True, nombre="tubo", radios=None, esc=1):
    """Un tubo que sigue los puntos; radios lo afina en cada uno."""
    if suave:
        radios = radios and [x[0] for x in curva_suave([(q, 0, 0) for q in radios], 4)]
        pts = curva_suave(pts, 4)
    c = bpy.data.curves.new("curva", "CURVE")
    c.dimensions, c.bevel_depth, c.bevel_resolution, c.use_fill_caps = "3D", r, 3, True
    s = c.splines.new("POLY")
    s.points.add(len(pts) - 1)
    for i, p in enumerate(pts):
        s.points[i].co = (*p, 1)
        s.points[i].radius = radios[i] if radios else 1
    s.use_cyclic_u = cerrado
    o = hornear(poner(c, color, pos, rot, esc, nombre))
    alisar(o.data, 50)
    return o


def placa(contornos, grueso, color, pos=(0, 0, 0), rot=(0, 0, 0), r=0.015, suave=False, nombre="placa", esc=1):
    """Recorta un dibujo (x, z) y le da grueso. Un contorno dentro de otro es un hueco."""
    if isinstance(contornos[0][0], (int, float)):
        contornos = [contornos]
    c = bpy.data.curves.new("dibujo", "CURVE")
    c.dimensions, c.fill_mode, c.extrude, c.bevel_depth, c.bevel_resolution = "2D", "BOTH", max(0.001, grueso / 2 - r), r, 1
    c.offset = -r
    for pts in contornos:
        if suave:
            v = [(*p, 0) for p in pts]
            pts = [q[:2] for q in curva_suave([v[-1], *v, v[0], v[1]], 5)[5:-6]]
        s = c.splines.new("POLY")
        s.points.add(len(pts) - 1)
        for i, (x, z) in enumerate(pts):
            s.points[i].co = (x, z, 0, 1)
        s.use_cyclic_u = True
    o = hornear(poner(c, color, pos, (90 + rot[0], rot[1], rot[2]), esc, nombre))
    alisar(o.data, 30)
    return o


def texto(que, tam, color, pos=(0, 0, 0), rot=(0, 0, 0), grueso=0.05, gordo=0.012, nombre="texto"):
    c = bpy.data.curves.new("texto", "FONT")
    c.body, c.size, c.extrude, c.offset, c.resolution_u = que, tam, grueso / 2, gordo, 3
    c.align_x, c.align_y = "CENTER", "CENTER"
    o = hornear(poner(c, color, pos, (90 + rot[0], rot[1], rot[2]), 1, nombre))
    alisar(o.data, 30)
    return o


def rueda(radio, n=40, x=0.0, z=0.0, desde=0, hasta=360):
    """Puntos de un arco para placa()."""
    return [(x + radio * math.cos(math.radians(desde + (hasta - desde) * i / n)), z + radio * math.sin(math.radians(desde + (hasta - desde) * i / n)))
            for i in range(n + (hasta - desde != 360))]


def giro(g, r=1.0):
    """(x, z) a g grados desde arriba, en el sentido del reloj."""
    return r * math.sin(math.radians(g)), r * math.cos(math.radians(g))
