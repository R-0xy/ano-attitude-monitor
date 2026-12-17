"""Blender 5.3.1: run in background with --python <this file>.
Append -- --render to also regenerate the two studio views.
All geometry (including Blender's studio) uses +Y up, -Z forward, +X right.
One indexed, triangulated mesh stream feeds USD Preview Surface and OpenGL.
"""
import sys
from math import cos, sin, tau, pi
from pathlib import Path
from tempfile import TemporaryDirectory

import bpy
from mathutils import Vector, Matrix
from pxr import Gf, Usd, UsdGeom, UsdShade, UsdUtils, Sdf

ASSETS = Path(__file__).resolve().parent
QA = ASSETS.parent / "docs"
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
materials = {}
nodes = {}
batches = {}


def paint(name, hex_rgb, metal=0, rough=.4, glow=0, opacity=1, spec=.5):
    def linear(c):
        v = c / 255
        return v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4
    rgb = tuple(linear((hex_rgb >> i) & 255) for i in (16, 8, 0))
    emission = tuple(v * glow for v in rgb)
    mat = bpy.data.materials.new(name)
    inputs = mat.node_tree.nodes['Principled BSDF'].inputs
    inputs['Base Color'].default_value = (*rgb, 1)
    inputs['Metallic'].default_value = metal
    inputs['Roughness'].default_value = rough
    inputs['Specular IOR Level'].default_value = spec
    inputs['Emission Color'].default_value = (*emission, 1)
    inputs['Emission Strength'].default_value = 1
    inputs['Alpha'].default_value = opacity
    materials[name] = (rgb, metal, rough, spec, emission, opacity)


paint('Carbon', 0x263449, .58, .32)
paint('Edge', 0x526580, .72, .29)
paint('Rubber', 0x101722, .12, .54)
paint('Titanium', 0xC4D6E7, .82, .23)
paint('Copper', 0xFF863F, .68, .22, .14)
paint('Crimson', 0x9B102F, .58, .32)
paint('Signal', 0xF5223E, .42, .27)
paint('Ice', 0x0CC9DD, .32, .27)
paint('Amber', 0xFF9835, .35, .27)
paint('Nose', 0xF7FCFF, .15, .31, .52)
paint('CyanLED', 0x18F9FF, .1, .2, 3)
paint('RedLED', 0xFF1737, .1, .2, 4)
paint('Airfoil', 0x849CB6, .58, .31)
paint('Sweep', 0xA5DDF8, .08, .56, 0, .041)
paint('Rim', 0xC6F3FF, .32, .29, .22, .56)


def node(name, parent=None, pivot=(0, 0, 0)):
    obj = bpy.data.objects.new(name, None)
    scene.collection.objects.link(obj)
    obj.parent = parent
    obj.location = pivot
    nodes[name] = obj
    return obj


body = node('Body_Core')
frame = node('Frame_Arms', body)
part = body
rotation = Matrix.Identity(3)


def surface(material, verts, faces, smooth=False):
    key = (part.name, material)
    points, polys, shading = batches.setdefault(key, ([], [], []))
    offset = len(points)
    points.extend(rotation @ Vector(p) for p in verts)
    for face in faces:
        polys.append(tuple(offset + i for i in face))
        shading.append(smooth)


def loft(material, rings, smooth=False, caps=True):
    """Stack XZ sections from bottom to top, with sharp cap boundaries."""
    n = len(rings[0])
    points = sum(rings, [])
    faces = []
    for k in range(0, len(points) - n, n):
        for i in range(n):
            a, b = k + i, k + (i + 1) % n
            faces.append((a, a+n, b+n, b))
    surface(material, points, faces, smooth)
    if caps:
        surface(material, rings[0], [range(n)])
        surface(material, rings[-1], [reversed(range(n))])


def circle(x, y, z, r, n):
    return [(x+r*cos(i*tau/n), y, z+r*sin(i*tau/n)) for i in range(n)]


def drum(mat, x, z, y0, y1, r, n=16, bevel=0):
    profile = [(y0, r), (y1, r)]
    if bevel:
        profile = [(y0, r-bevel), (y0+bevel, r), (y1-bevel, r), (y1, r-bevel)]
    loft(mat, [circle(x, y, z, radius, n) for y, radius in profile], n > 8)


def panel(mat, x, z, y, w, d, h, cut=0, bevel=0):
    def section(level, inset):
        a, b = w/2-inset, d/2-inset
        c = min(cut, a*.95, b*.95)
        pts = [(-a+c,-b), (a-c,-b), (a,-b+c), (a,b-c), (a-c,b), (-a+c,b),
               (-a,b-c), (-a,-b+c)] if c else [(-a,-b), (a,-b), (a,b), (-a,b)]
        return [(x+i, level, z+j) for i,j in pts]
    lo, hi = y-h/2, y+h/2
    rings = [section(lo, bevel), section(hi, bevel)]
    if bevel:
        rings[1:1] = [section(lo+bevel, 0), section(hi-bevel, 0)]
    loft(mat, rings)


def ring(mat, x, z, r0, r1, y0, y1, n=20):
    loft(mat, [circle(x, y, z, r, n) for r, y in
               [(r1,y0), (r1,y1), (r0,y1), (r0,y0), (r1,y0)]], caps=False)


def cut_plate(outline, holes, lo, hi, mat='Carbon'):
    """Constrain all rims, then keep only cap triangles outside the bores."""
    from mathutils.geometry import delaunay_2d_cdt
    points, edges = [], []
    for path in [outline] + holes:
        start = len(points)
        points.extend(Vector(p) for p in path)
        edges.extend((start+i, start+(i+1)%len(path)) for i in range(len(path)))
        area = sum(a*d-b*c for (a,b),(c,d) in zip(path, path[1:]+path[:1]))
        if (area > 0) != (start == 0):
            path = path[::-1]
        loft(mat, [[(x,y,z) for x,z in path] for y in (lo,hi)], caps=False)

    def inside(x, z, path):
        return sum((b > z) != (d > z) and x < a+(c-a)*(z-b)/(d-b)
                   for (a,b),(c,d) in zip(path, path[1:]+path[:1])) % 2

    pts, _, faces, *_ = delaunay_2d_cdt(points, edges, [], 0, 1e-6)
    keep = []
    for tri in faces:
        center = sum((pts[j] for j in tri), Vector((0,0)))/3
        if inside(*center, outline) and not any(inside(*center, h) for h in holes):
            keep.append(tri)
    surface(mat, [(x,lo,z) for x,z in pts], keep)
    surface(mat, [(x,hi,z) for x,z in pts], [t[::-1] for t in keep])


def bore(x, z, r, n):
    return [(a,c) for a,_,c in circle(x, 0, z, r, n)]


# Slotted deck plates, fluted standoffs, socket heads and strapped LiPo pack.
deck = [(-.36,-.76),(.36,-.76),(.615,-.47),(.615,.47),
        (.36,.76),(-.36,.76),(-.615,.47),(-.615,-.47)]
vents = [[(s*x,z+t) for x,z in [(.463,-.08),(.55,-.105),(.55,.065),(.463,.09)]]
         for s in (-1,1) for t in (-.235,0,.235)]
for y in (-.132,.132):
    cut_plate(deck, vents, y-.042, y+.042)
panel('Rubber', 0, .018, -.327, .78, 1.08, .30, .09, .06)
panel('Amber', 0, .584, -.32, .245, .112, .13, .028, .015)
for side in (-1, 1):
    panel('Rubber', side*.052, .643, -.32, .065, .012, .066, .01)
    panel('Edge', 0, side*.31, -.33, .81, .116, .336, .024, .02)
    for end in (-1, 1):
        x, z = side*.48, end*.438
        loft('Crimson', [[(x+r*cos(k*pi/8),y,z+r*sin(k*pi/8)) for k in range(16)
                          for r in [.06 if k%2 else .049]] for y in (-.095,.095)])
        drum('Titanium', x, z, .174, .201, .052, 10)
        drum('Rubber', x, z, .201, .204, .024, 6)
    # Continuous sprung carbon skids with upturned tips.
    for end in (-1,1):
        path = [(.47,-.156,.28),(.53,-.22,.31),(.596,-.395,.39),(.649,-.55,.48),
                (.68,-.598,.57),(.69,-.608,.683),(.692,-.57,.78)]
        sections = []
        for k,(x,y,z) in enumerate(path):
            dy,dz = (path[min(k+1,6)][j]-path[max(0,k-1)][j] for j in (1,2))
            f = .028/(dy*dy+dz*dz)**.5
            section = [(side*x+a,y+b*dz*f,end*(z-b*dy*f)) for a,b in
                       [(-.066,-1),(.066,-1),(.066,1),(-.066,1)]]
            sections.append(section[:: -end])
        loft('Carbon', sections, True)
        panel('Rubber', side*.685, end*.62, -.623, .15, .148, .035, .025)

# Transverse superellipse sections form the fairing from nose to tail.
stations = [(-.73,.172,.155,.239),(-.65,.312,.153,.315),(-.48,.374,.152,.413),
            (-.29,.419,.153,.464),(-.08,.44,.153,.478),(.21,.428,.154,.464),
            (.415,.388,.156,.413),(.585,.306,.158,.34),(.68,.212,.16,.281)]
def power(v):
    return (1 if v>0 else -1)*abs(v)**.68
sections = [[(w*power(cos(k*pi/10)),(b+t+(t-b)*power(sin(k*pi/10)))/2,z)
             for k in range(20)] for z,w,b,t in stations]
loft('Signal', [row[::-1] for row in sections], True)
panel('Crimson', 0, 0, .199, .89, 1.126, .07, .172, .015)
for side in (-1,1):
    for k in range(5):
        panel('Rubber', side*(.436-.003*abs(k-2)), -.19+k*.084, .3, .025, .045, .104, .007)
    for z,mat,w in [(-.667,'CyanLED',.166),(.631,'RedLED',.156)]:
        panel('Rubber', side*.236, z, .235, w+.045, .102, .105, .027)
        panel(mat, side*.236, z*1.037, .237, w, .087, .067, .024)
# White delta emblem follows the crown, luminous arrow shaft along -Z.
for side in (-1,1):
    rows = [(-.565,.381,0,.008),(-.48,.426,.022,.086),(-.29,.477,.11,.214),
            (-.127,.482,.201,.302)]
    for (z,y,a,b),(zz,yy,c,d) in zip(rows, rows[1:]):
        surface('Nose', [(side*a,y,z),(side*b,y-.018*b,z),(side*c,yy,zz),(side*d,yy-.018*d,zz)],
                [(0,2,3,1)[::side]])
for (z,y),(zz,yy) in zip([(-.49,.426),(-.29,.475),(-.08,.49)],
                         [(-.29,.475),(-.08,.49),(.107,.48)]):
    surface('CyanLED',[(-.04,y,z),(.04,y,z),(.04,yy,zz),(-.04,yy,zz)],[(0,3,2,1)])
drum('Rubber',0,.31,.406,.461,.165)
loft('Titanium',[circle(0,y,.31,r,16) for y,r in [(.46,.145),(.5,.121),(.52,.063)]],True)
panel('Titanium',0,.68,.23,.232,.033,.084,.015,.009)
panel('Rubber',0,.699,.23,.20,.012,.058)
panel('Edge',0,.707,.23,.143,.008,.015)

motors = node('Motors', frame)
radius = 1.83
for i in range(4):
    part = frame
    rotation = Matrix.Rotation(i*pi/2, 3, 'Y')
    tint, lamp = ('Ice', 'CyanLED') if i in (0,3) else ('Amber','RedLED')
    z = -radius
    # Tapered box truss. Leave open air between the upper and lower edges.
    for side in (-1,1):
        def rail(mat, inner, outer, lo, hi, start, stop):
            def section(y):
                return [(side*(.24-.062*d-w), y, -d)
                        for d,w in [(start,inner),(stop,inner),(stop,outer),(start,outer)]]
            loft(mat, [section(y)[::side] for y in (lo,hi)])
        rail('Carbon',.081,0,-.086,.086,.29,1.67)
        rail('Titanium',.012,.002,.086,.095,.71,1.53)
        rail(tint,.075,.023,.086,.101,.79,1.54)
        rail(tint,.002,-.006,-.046,.045,.79,1.54)
    panel('Carbon',0,-.56,0,.287,.43,.162)
    for k in range(3):
        a,b = .745+k*.218,.935+k*.218
        s = (-1)**k
        loft('Edge', [[(s*x,y,-d) for x,d in
                       [(-.119,a),(.104,b),(.104,b+.06),(-.119,a+.06)]][::-s]
                      for y in (-.073,.073)])
    panel('Rubber',0,-1.461,.01,.217,.196,.164,.042)
    panel(lamp,0,-1.461,.094,.146,.105,.028,.026)
    # Open spindle and four countersunk M3 mounting holes on a 16 mm square.
    mounts = [(s*.113,z+t*.113) for s in (-1,1) for t in (-1,1)]
    cut_plate(bore(0,z,.279,24), [bore(0,z,.075,12)]+[bore(x,d,.023,8) for x,d in mounts],
              -.083,.085)
    loft('Titanium',[circle(0,y,z,r,24) for r,y in
                     [(.28,.05),(.28,.075),(.269,.092),(.245,.092),(.245,.084)]],caps=False)
    ring(tint,0,z,.275,.285,-.054,-.012,24)
    for x,d in mounts:
        loft('Titanium',[circle(x,y,d,r,8) for r,y in [(.04,.086),(.023,.091),(.023,.061)]],caps=False)
    part = motors
    drum(tint,0,z,.093,.137,.241,20)
    drum('Rubber',0,z,.132,.249,.151,16)
    for k in range(8):
        a = k*pi/4
        # Exposed stator bobbins behind scalloped spokes of the outer bell.
        x,d = .173*cos(a),z+.173*sin(a)
        loft('Copper',[circle(x,y,d,r,6) for y,r in
                       [(.138,.047),(.166,.060),(.184,.05),(.203,.060),(.235,.049)]],True)
        a += pi/8
        loft('Edge',[[(r*cos(a+t),y,z+r*sin(a+t)) for r,t in
                     [(r0,-.144),(r1,-.144),(r1,.144),(r0,.144)]]
                     for y,r0,r1 in [(.135,.214,.245),(.256,.214,.245),(.288,.078,.233)]])
    ring('Edge',0,z,.206,.248,.235,.264)
    drum('Titanium',0,z,.26,.309,.10,12)
    drum('Rubber',0,z,.31,.382,.055,10)
    for y in (.312,.326,.34):
        loft('Titanium',[circle(0,h,z,.057,8) for h in (y,y+.006)], True, False)
    part = node(f'Prop_{i}', frame, rotation @ Vector((0, .354, z)))
    rotation = Matrix.Identity(3)
    drum(tint, 0, 0, -.026, .04, .135)
    drum('Titanium', 0, 0, .037, .102, .081, 6, .011)
    drum('Rubber', 0, 0, .102, .106, .033, 8)
    # Cambered, swept triple blades with decreasing pitch toward the tips.
    for side in (0, tau/3, 2*tau/3):
        rotation = Matrix.Rotation(side, 3, 'Y')
        sections = []
        for x, width, sweep, pitch in [(.085,.041,0,.44), (.24,.091,0,.36), (.53,.114,.039,.23),
                                       (.81,.084,.096,.15), (.883,.07,.119,.12), (.931,.034,.169,.1)]:
            sign = (-1)**i
            sections.append([(x, width*(h+sign*t*pitch), sign*sweep+width*t)
                             for t,h in [(-1,0),(-.45,.19),(.4,.12),(1,0),(.3,-.06),(-.52,-.09)]])
        for k, (left, right) in enumerate(zip(sections, sections[1:])):
            # Section winding follows -X. Keep normals outward, including lower surfaces.
            faces = [(j, (j+1)%6, 6+(j+1)%6, 6+j) for j in range(6)]
            surface(tint if k >= 3 else 'Airfoil', left+right, faces, True)
        surface(tint, sections[-1], [range(6)])
    rotation = Matrix.Identity(3)
    surface('Sweep', circle(0, -.047, 0, .963, 48), [reversed(range(48))])
    loft('Rim', [circle(0, -.046, 0, r, 48) for r in (.965, .951)], caps=False)

# Blender computes split normals and triangulates just once for both targets.
vertices, indices, draws = [], [], []
lookup = {}
for (name, mat), (points, faces, shading) in batches.items():
    mesh = bpy.data.meshes.new(name + '_' + mat)
    mesh.from_pydata(points, [], faces)
    mesh.polygons.foreach_set('use_smooth', shading)
    mesh.materials.append(bpy.data.materials[mat])
    mesh.update()
    mesh.calc_loop_triangles()
    obj = bpy.data.objects.new(mesh.name, mesh)
    scene.collection.objects.link(obj)
    obj.parent = nodes[name]
    first = len(indices)
    start = len(vertices)
    for tri in mesh.loop_triangles:
        for loop in tri.loops:
            co = mesh.vertices[mesh.loops[loop].vertex_index].co
            normal = mesh.corner_normals[loop].vector
            assert normal.length > .99 and tri.area > 1e-10, mesh.name
            vertex = tuple(co) + tuple(normal)
            if vertex not in lookup:
                lookup[vertex] = len(vertices)
                vertices.append(vertex)
            indices.append(lookup[vertex])
    lookup.clear()
    draws.append((name, mat, first, len(indices)-first, start, len(vertices)))

count = len(indices)//3
print(f'{count} triangles, {len(vertices)} split vertices, {len(draws)} batches', flush=True)
assert 6000 <= count <= 13000 and len(vertices) < 65536


def export_usdz():
    with TemporaryDirectory(dir=ASSETS) as tmp:
        path = str(Path(tmp) / 'QuadModel.usdc')
        stage = Usd.Stage.CreateNew(path)
        UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
        UsdGeom.SetStageMetersPerUnit(stage, 1)
        root = UsdGeom.Xform.Define(stage, '/QuadModel')
        stage.SetDefaultPrim(root.GetPrim())
        shaders, paths = {}, {}
        for name, (rgb, metal, rough, spec, emission, alpha) in materials.items():
            loc = '/QuadModel/Looks/' + name
            m = UsdShade.Material.Define(stage, loc)
            shader = UsdShade.Shader.Define(stage, loc + '/Surface')
            shader.CreateIdAttr('UsdPreviewSurface')
            for key, val in [('diffuseColor',rgb), ('emissiveColor',emission), ('metallic',metal),
                             ('roughness',rough), ('opacity',alpha)]:
                kind = Sdf.ValueTypeNames.Color3f if isinstance(val, tuple) else Sdf.ValueTypeNames.Float
                shader.CreateInput(key, kind).Set(val)
            m.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), 'surface')
            shaders[name] = m
        for name, obj in nodes.items():
            base = paths[obj.parent.name] if obj.parent else '/QuadModel'
            paths[name] = base + '/' + name
            xf = UsdGeom.Xform.Define(stage, paths[name])
            xf.AddTranslateOp().Set(Gf.Vec3d(*obj.location))
        for name, mat, first, size, start, end in draws:
            mesh = UsdGeom.Mesh.Define(stage, paths[name] + '/' + mat)
            mesh.CreatePointsAttr([v[:3] for v in vertices[start:end]])
            mesh.CreateNormalsAttr([v[3:] for v in vertices[start:end]])
            mesh.SetNormalsInterpolation('vertex')
            mesh.CreateFaceVertexCountsAttr([3]*(size//3))
            mesh.CreateFaceVertexIndicesAttr([i-start for i in indices[first:first+size]])
            mesh.CreateSubdivisionSchemeAttr('none')
            mesh.CreateDoubleSidedAttr(mat in ('Sweep','Rim'))
            UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(shaders[mat])
        stage.GetRootLayer().Save()
        assert UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(path), str(ASSETS / 'QuadModel.usdz'))


def export_header():
    def floats(values):
        def literal(v):
            s = format(v, '.7g') if abs(v) >= 1e-7 else '0'
            return s + ('f' if '.' in s or 'e' in s else '.0f')
        return '{' + ','.join(map(literal, values)) + '}'

    with (ASSETS / 'quad_mesh_data.h').open('w', encoding='ascii') as f:
        def line(s):
            print(s, file=f)
        line("""/* Generated by build_quad_blender.py. +Y up, -Z nose, CCW. Linear RGB.
   Draw with GL_UNSIGNED_SHORT, offset = first * sizeof(uint16_t).
   Local transform = translate(pivot) * rotateY(angle), applied under parent.
   Frame: +pi/4 for X or 0 for +. Props: alternate +/- phase.
   Draw translucent batches last, blending on and depth writes off. */
#ifndef ANO_QUAD_MESH_DATA_H
#define ANO_QUAD_MESH_DATA_H
#include <stdint.h>
typedef struct { float position[3], normal[3]; } QuadVertex;
typedef struct { const char *name; int parent; float pivot[3]; } QuadPart;
typedef struct {
    const char *name;
    float color[3], metallic, roughness, specular, emission[3], opacity;
} QuadMaterial;
typedef struct { uint16_t part, material; uint32_t first, count; } QuadDraw;""")
        for key, n in [('PART',len(nodes)), ('MATERIAL',len(materials)), ('VERTEX',len(vertices)),
                       ('TRIANGLE',count), ('INDEX',len(indices)), ('DRAW',len(draws))]:
            line(f'#define QUAD_{key}_COUNT {n}')
        line('static const QuadPart quad_parts[QUAD_PART_COUNT] = {')
        for name, obj in nodes.items():
            parent = list(nodes).index(obj.parent.name) if obj.parent else -1
            line('{"%s",%d,%s},' % (name, parent, floats(obj.location)))
        line('};\nstatic const QuadMaterial quad_materials[QUAD_MATERIAL_COUNT] = {')
        for name, (rgb, metal, rough, spec, emission, alpha) in materials.items():
            line('{"%s",%s,%s,%s,%s},' % (name, floats(rgb), floats([metal,rough,spec])[1:-1],
                                         floats(emission), floats([alpha])[1:-1]))
        line('};\nstatic const QuadVertex quad_vertices[QUAD_VERTEX_COUNT] = {')
        for v in vertices:
            line('{' + floats(v[:3]) + ',' + floats(v[3:]) + '},')
        line('};\nstatic const uint16_t quad_indices[QUAD_INDEX_COUNT] = {')
        for i in range(0, len(indices), 24):
            line(','.join(map(str, indices[i:i+24])) + ',')
        line('};\nstatic const QuadDraw quad_draws[QUAD_DRAW_COUNT] = {')
        for name, mat, first, size, _, _ in sorted(draws, key=lambda d: materials[d[1]][-1] < 1):
            line('{%d,%d,%d,%d},' % (list(nodes).index(name), list(materials).index(mat), first, size))
        line('};\n#endif')


def studio():
    frame.rotation_euler.y = pi/4
    for i, phase in enumerate((.24, -.67, .48, -.32)):
        nodes[f'Prop_{i}'].rotation_euler.y = phase
    paint('Slate', 0x141C2F, .13, .54)
    bpy.ops.mesh.primitive_plane_add(size=200, location=(0,-.638,0), rotation=(-pi/2,0,0))
    bpy.context.object.data.materials.append(bpy.data.materials['Slate'])
    scene.world = bpy.data.worlds.new('Softbox')
    scene.world.color = (.16, .21, .32)

    def look(obj, position, target=(0,0,0)):
        obj.location = position
        back = (Vector(position)-Vector(target)).normalized()
        right = Vector((0,1,0)).cross(back).normalized()
        obj.rotation_euler = Matrix((right, back.cross(right), back)).transposed().to_euler()

    for name, pos, size, watts, color in [
        ('Key', (-3.8,5,2.7), 4.7, 430, (1,.91,.82)),
        ('Fill', (4,3,1), 3.2, 250, (.58,.76,1)),
        ('Ice rim', (-1.6,2.2,-4.4), 3.0, 330, (.32,.69,1)),
        ('Kick', (2.8,1.15,4), 2.1, 165, (1,.39,.18))]:
        data = bpy.data.lights.new(name, 'AREA')
        data.energy, data.size, data.color = watts, size, color
        obj = bpy.data.objects.new(name, data)
        scene.collection.objects.link(obj)
        look(obj, pos)
    camera = bpy.data.cameras.new('Studio')
    scene.camera = bpy.data.objects.new('Studio', camera)
    scene.collection.objects.link(scene.camera)
    camera.lens = 56
    look(scene.camera, (1.95,5.95,7.83), (0,.055,0))
    scene.view_settings.view_transform = 'Khronos PBR Neutral'
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 24
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 5
    scene.render.resolution_x, scene.render.resolution_y = 1600, 1000
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    for mode in ('frame', 'full'):
        for obj in scene.objects:
            if obj.parent == motors or (obj.parent and obj.parent.name.startswith('Prop_')):
                obj.hide_render = mode == 'frame'
        camera.lens = 69 if mode == 'frame' else 56
        scene.render.filepath = str(QA/f'quad-blender-{mode}.png')
        bpy.ops.render.render(write_still=True)


export_usdz()
assert (ASSETS/'QuadModel.usdz').stat().st_size < 500000
export_header()
if "--render" in sys.argv:
    QA.mkdir(parents=True, exist_ok=True)
    studio()
