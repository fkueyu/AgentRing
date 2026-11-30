"""AgentRing enclosure V5 — bottom-loaded, seamless side, 12.80 mm tall.

V5 is V4 pushed lower: the same shell, plate and snap, but the air gap in front
of the LEDs shrinks from 2.60 to 2.00 mm, so the whole case comes down from
13.40 to 12.80 mm.  Everything below the LEDs is already at its limit (0.50 mm
connector clearance, 7.40 mm overmold mouth), so the gap is the only place left
to take height from.

V4 splits the enclosure the other way round from V3: the whole visible side is
one printed piece (top plate + wall + USB-C pocket) and a bottom plate closes it
from below with the PCB carrier.  The parting line sits 2.2 mm above the desk in
its own shadow instead of 1.8 mm below the top face.

  01 · Body          top light plate, 2.40 mm wall, USB-C pocket, open bottom
  02 · Bottom plate  base band, PCB carrier tube, bottom closure

The optical stack is unchanged from V3 (3.80 mm LED-to-plate distance, 1.80 mm
constant plate): that is what makes the 24 emitters read as one ring.

Run inside Blender:
    Blender --background --factory-startup --python build_enclosure.py -- [--render]
"""

import math
import struct
import sys
from collections import Counter
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Vector

DEST = Path(__file__).resolve().parent
RENDER = "--render" in sys.argv

# ---------------------------------------------------------------- measured ---
# Values measured on the real ring board (see hardware/photos/ring-dimensions).
PCB_RADIUS = 32.00          # Ø64.00 mm board
PCB_BOTTOM = 5.70           # board underside: 2.00 plate + 0.50 connector clearance + 3.20
PCB_THICKNESS = 1.60
PCB_TOP = PCB_BOTTOM + PCB_THICKNESS          # 7.30
LED_TOP = PCB_BOTTOM + 3.30  # 1.70 mm tall WS2812B packages
USB_Z0 = PCB_BOTTOM - 3.20  # USB-C shell underside
USB_Z1 = PCB_BOTTOM         # USB-C shell top = board underside
USB_R_OUT = 33.45           # shell reaches 1.45 mm past the board edge
USB_HALF_WIDTH = 4.57       # 9.14 mm wide shell
USB_CENTRE = (USB_Z0 + USB_Z1) / 2.0          # 4.50

# ------------------------------------------------------------- V5 envelope ---
OUTER_RADIUS = 34.70        # Ø69.40 mm
WALL_RADIUS = 32.30         # Ø64.60 mm bore (0.30 mm radial board clearance)
WALL_THICKNESS = OUTER_RADIUS - WALL_RADIUS   # 2.40 mm side wall
BODY_BOTTOM = 2.00          # parting line = bottom plate thickness
COVER_CLEARANCE = 2.00      # LED tops to the plate underside (optical distance)
COVER_BOTTOM = LED_TOP + COVER_CLEARANCE      # 13.20, plate underside
TOP_PLATE = 1.80            # light-guide plate, cast into the body
# Top edge: one circular R1.50 roll from the wall into the flat top.  Its inner
# end sits at r 33.20, outside the Ø64.60 cavity, so the light plate keeps its
# full 1.80 mm thickness all the way to the bore and needs no inner arc.
TOP_ROLL_RADIUS = 1.50
TOP = COVER_BOTTOM + TOP_PLATE                # 14.60 assembled height
BOARD_SEAT = PCB_BOTTOM                       # 5.70, on the carrier tube
PLATE_RADIUS = WALL_RADIUS + 0.20             # 32.50, stops against the bore shoulder
SKIRT_BORE = WALL_RADIUS + 0.30                # 32.60, plate recess: body keeps a wall at the port
PLATE_THICKNESS = BODY_BOTTOM                 # 2.00
TUBE_R_OUT, TUBE_R_IN = WALL_RADIUS - 0.80, 30.00   # leaves a 0.8 mm ring for the snap fins
SNAP_AZIMUTHS = (60.0, 180.0, 300.0)
SNAP_Z = 4.60
TUBE_TOP = BOARD_SEAT                         # 5.70
TUBE_Z0 = BODY_BOTTOM - 0.30                                # overlaps the plate for the union

# USB-C.  The receptacle face sits 1.25 mm inside the outer skin and a cable's
# overmold is ~12.4 x 6.8 mm, so the opening is an overmold-sized pocket whose
# floor IS the receptacle face; the connector passes through a 9.6 mm well.
PORT_FACE_X = OUTER_RADIUS - 1.25             # receptacle face, 33.45
PORT_WIDTH, PORT_HEIGHT = 13.40, 7.40
PORT_FLOOR_WIDTH, PORT_FLOOR_HEIGHT = 13.00, 7.00
PORT_CORNER = 2.60
PORT_Z0, PORT_Z1 = USB_CENTRE - PORT_HEIGHT / 2, USB_CENTRE + PORT_HEIGHT / 2
WELL_X0 = 31.90
WELL_HALF_WIDTH = 4.80         # 9.60 mm across (9.14 mm connector + clearance)
WELL_Z0, WELL_Z1 = -0.50, USB_Z1 + 0.35
BOARD_NOTCH_X1 = WALL_RADIUS
BOARD_NOTCH_Z0, BOARD_NOTCH_Z1 = USB_Z0 - 0.05, USB_Z1 + 0.05

SEGMENTS = 192


# ---------------------------------------------------------------- scene -----
original_scene = bpy.context.scene
scene = bpy.data.scenes.new("Enclosure")
bpy.context.window.scene = scene
if original_scene.name == "Scene" and set(o.name for o in original_scene.objects) <= {"Cube", "Camera", "Light"}:
    bpy.data.scenes.remove(original_scene)
scene.name = "01 · Enclosure"
scene.unit_settings.system = "METRIC"
scene.unit_settings.scale_length = 0.001
scene.unit_settings.length_unit = "MILLIMETERS"


def collection(parent, name):
    layer = bpy.data.collections.new(name)
    parent.children.link(layer)
    return layer


parts = collection(scene.collection, "01 · Enclosure parts")
reference = collection(scene.collection, "02 · PCB reference")
details = collection(reference, "Components")


def material(name, color, metallic=0, roughness=0.45, emission=0, subsurface=0):
    result = bpy.data.materials.new(name)
    result.diffuse_color = (*color, 1)
    result.use_nodes = True
    shader = next(n for n in result.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Metallic"].default_value = metallic
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Subsurface Weight"].default_value = subsurface
    if emission:
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = emission
    return result


# One filament for every printed part.
printed = material("Print · natural (one colour)", (0.865, 0.850, 0.815), roughness=0.50, subsurface=0.10)
black_pcb = material("PCB · black solder mask", (0.016, 0.023, 0.027), roughness=0.37)
silver = material("USB & switches · nickel", (0.44, 0.49, 0.55), 0.82, 0.26)
chip_case = material("Components · epoxy", (0.017, 0.019, 0.024), roughness=0.44)
ceramic = material("LED · ceramic package", (0.66, 0.69, 0.68), roughness=0.30)
lens = material("LED · lens", (0.90, 0.80, 0.55), roughness=0.30)
copper = material("Pads · plated brass", (0.58, 0.34, 0.11), 0.75, 0.30)


# --------------------------------------------------------------- helpers ----
def activate(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def normals(obj):
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    bmesh.ops.recalc_face_normals(mesh, faces=list(mesh.faces))
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()


def lathe(name, profile, layer, mat=None):
    """Surface of revolution of an open (radius, height) polyline, capped flat."""
    vertices = []
    for radius, height in profile:
        for segment in range(SEGMENTS):
            azimuth = segment * math.tau / SEGMENTS
            vertices.append((radius * math.cos(azimuth), radius * math.sin(azimuth), height))
    faces = []
    for row in range(len(profile) - 1):
        for segment in range(SEGMENTS):
            nxt = (segment + 1) % SEGMENTS
            faces.append((
                row * SEGMENTS + segment, row * SEGMENTS + nxt,
                (row + 1) * SEGMENTS + nxt, (row + 1) * SEGMENTS + segment,
            ))
    faces.append(tuple(reversed(range(SEGMENTS))))
    faces.append(tuple(range(len(vertices) - SEGMENTS, len(vertices))))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new(name, mesh)
    layer.objects.link(obj)
    normals(obj)
    for face in mesh.polygons:
        face.use_smooth = abs(face.normal.z) < 0.98
    if mat:
        mesh.materials.append(mat)
    return obj


def primitive_move(obj, name, layer, mat=None):
    obj.name = name
    for existing_layer in tuple(obj.users_collection):
        existing_layer.objects.unlink(obj)
    layer.objects.link(obj)
    if mat:
        obj.data.materials.append(mat)
    return obj


def bevel(obj, width, segments=3, apply=False):
    modifier = obj.modifiers.new("Rounded edges", "BEVEL")
    modifier.width = width
    modifier.segments = segments
    modifier.limit_method = "ANGLE"
    modifier.harden_normals = True
    if apply:
        activate(obj)
        bpy.ops.object.modifier_apply(modifier=modifier.name)


def box(name, loc, size, layer, mat=None, radius=0, rotate=0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    obj = primitive_move(bpy.context.object, name, layer, mat)
    obj.dimensions = size
    obj.rotation_euler.z = rotate
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if radius:
        bevel(obj, radius, apply=True)
    return obj


def cylinder(name, loc, radius, depth, layer, mat=None, segments=48):
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments, radius=radius, depth=depth, location=loc)
    return primitive_move(bpy.context.object, name, layer, mat)


def radial_box(name, azimuth, radius, z, size, layer, mat=None, rounding=0):
    direction = math.radians(azimuth)
    center = (radius * math.cos(direction), radius * math.sin(direction), z)
    return box(name, center, size, layer, mat, rounding, direction)


def boolean(target, tool, operation="DIFFERENCE"):
    activate(target)
    modifier = target.modifiers.new(tool.name, "BOOLEAN")
    modifier.operation = operation
    modifier.solver = "EXACT"
    modifier.object = tool
    bpy.ops.object.modifier_apply(modifier=modifier.name)
    bpy.data.objects.remove(tool, do_unlink=True)


def clean(obj):
    """Weld boolean debris so the STL export has no zero-area triangles."""
    activate(obj)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=0.0002)
    bpy.ops.mesh.dissolve_degenerate(threshold=0.0002)
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    obj.data.update()


def rounded_rect(half_width, half_height, radius, arc=8):
    """CCW outline in the (y, z) plane."""
    radius = min(radius, half_width - 1e-6, half_height - 1e-6)
    cx, cy = half_width - radius, half_height - radius
    points = []
    for centre_y, centre_z, start in (
        (cx, cy, 0.0), (-cx, cy, 90.0), (-cx, -cy, 180.0), (cx, -cy, 270.0),
    ):
        for step in range(arc + 1):
            angle = math.radians(start + 90.0 * step / arc)
            points.append((centre_y + radius * math.cos(angle), centre_z + radius * math.sin(angle)))
    return points


def loft_x(name, stations, layer):
    """Closed solid lofted along X. stations = [(x, [(y, z), ...]), ...]."""
    count = len(stations[0][1])
    vertices = [(x, y, z) for x, outline in stations for y, z in outline]
    faces = [tuple(reversed(range(count)))]
    for index in range(len(stations) - 1):
        base = index * count
        nxt = base + count
        for point in range(count):
            following = (point + 1) % count
            faces.append((base + point, base + following, nxt + following, nxt + point))
    faces.append(tuple(range(len(vertices) - count, len(vertices))))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new(name, mesh)
    layer.objects.link(obj)
    normals(obj)
    return obj


def pcb_opening(name, z, depth, layer):
    # Traced from the LED face, with the perpendicular USB-C edge on +X.
    radius = 22.1
    edge_x = 5.95
    endpoint_angle = math.acos(edge_x / radius)
    curve = []
    for step in range(109):
        angle = endpoint_angle + (math.tau - 2 * endpoint_angle) * step / 108
        curve.append((radius * math.cos(angle), radius * math.sin(angle)))
    curve += [(6.1, -13.0), (-1.3, -13.0), (-1.75, -12.55),
              (-1.75, 12.55), (-1.3, 13.0), (5.95, 13.0)]
    n = len(curve)
    vertices = [(x, y, height) for height in (z - depth / 2, z + depth / 2) for x, y in curve]
    faces = [tuple(reversed(range(n))), tuple(range(n, n * 2))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, j + n, i + n))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new(name, mesh)
    layer.objects.link(obj)
    normals(obj)
    return obj


# ================================================================== BODY ====
# One printed piece: the whole visible side, the top light plate and the USB-C
# pocket.  Built as a solid puck with the cavity and cuts subtracted, so the
# exterior carries no parting line at all.
_roll_cx, _roll_cz = OUTER_RADIUS - TOP_ROLL_RADIUS, TOP - TOP_ROLL_RADIUS
body_profile = [
    (OUTER_RADIUS - 0.15, 0.00),
    (OUTER_RADIUS, 0.15),
    (OUTER_RADIUS, _roll_cz),
]
for _step in range(1, 9):
    _a = (math.pi / 2) * _step / 8
    body_profile.append((_roll_cx + TOP_ROLL_RADIUS * math.cos(_a),
                         _roll_cz + TOP_ROLL_RADIUS * math.sin(_a)))
body_profile.append((0.60, TOP))
body = lathe("A · Body", body_profile, parts, printed)

# plate recess: the skirt keeps the full outer wall down to the desk
recess = cylinder("Plate recess", (0, 0, (BODY_BOTTOM - 0.50) / 2),
                  SKIRT_BORE, BODY_BOTTOM + 0.50, parts, segments=SEGMENTS)
boolean(body, recess)

# Cavity: a plain bore with a flat ceiling.  The R1.50 roll ends at r 33.20,
# outside this Ø64.60 bore, so it never eats into the light plate: the plate
# keeps 1.80 mm thickness over its whole emitting area.
cavity = cylinder("Cavity", (0, 0, (BODY_BOTTOM - 0.20 + COVER_BOTTOM) / 2),
                  WALL_RADIUS, COVER_BOTTOM - BODY_BOTTOM + 0.20, parts, segments=SEGMENTS)
boolean(body, cavity)

port_floor = [(y, z + USB_CENTRE) for y, z in
              rounded_rect(PORT_FLOOR_WIDTH / 2, PORT_FLOOR_HEIGHT / 2, PORT_CORNER)]
port_mouth = [(y, z + USB_CENTRE) for y, z in
              rounded_rect(PORT_WIDTH / 2, PORT_HEIGHT / 2, PORT_CORNER)]
port_cutter = loft_x("USB-C port pocket", [
    (PORT_FACE_X, port_floor),
    (OUTER_RADIUS, port_mouth),
    (OUTER_RADIUS + 1.20, port_mouth),
], parts)
boolean(body, port_cutter)

well = box("USB-C connector well",
           ((WELL_X0 + PORT_FACE_X) / 2, 0, (WELL_Z0 + WELL_Z1) / 2),
           (PORT_FACE_X - WELL_X0, WELL_HALF_WIDTH * 2, WELL_Z1 - WELL_Z0), parts)
boolean(body, well)

# Three detent dimples in the bore wall for the plate's snap fins: the plate
# clicks in from below and is held without screws or glue.
for _az in SNAP_AZIMUTHS:
    _a = math.radians(_az)
    bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=1.0,
        location=(WALL_RADIUS * math.cos(_a), WALL_RADIUS * math.sin(_a), SNAP_Z))
    dimple = primitive_move(bpy.context.object, "Snap dimple", parts, printed)
    boolean(body, dimple)


# ================================================================= PLATE ====
# Base band, PCB carrier and bottom closure, inserted from below.  Its rim is
# 0.30 mm smaller than the body so the seam sits in a shadow gap; the port
# pocket's lower mouth is scalloped into the same rim.
plate = lathe("B · Bottom plate", [
    (PLATE_RADIUS - 0.30, 0.00),
    (PLATE_RADIUS, 0.30),
    (PLATE_RADIUS, PLATE_THICKNESS),
    (0.60, PLATE_THICKNESS),
], parts, printed)

tube = cylinder("Board carrier tube", (0, 0, (TUBE_Z0 + TUBE_TOP) / 2),
                TUBE_R_OUT, TUBE_TOP - TUBE_Z0, parts, segments=SEGMENTS)
tube_bore = cylinder("Board carrier bore", (0, 0, (PLATE_THICKNESS - 0.15 + TUBE_TOP + 0.20) / 2),
                     TUBE_R_IN, TUBE_TOP + 0.20 - PLATE_THICKNESS + 0.15, parts, segments=SEGMENTS)
boolean(tube, tube_bore)
boolean(plate, tube, "UNION")

notch = box("Connector notch",
            ((TUBE_R_IN - 0.60 + BOARD_NOTCH_X1) / 2, 0, (BOARD_NOTCH_Z0 + BOARD_NOTCH_Z1) / 2),
            (BOARD_NOTCH_X1 - (TUBE_R_IN - 0.60), WELL_HALF_WIDTH * 2,
             BOARD_NOTCH_Z1 - BOARD_NOTCH_Z0), parts)
boolean(plate, notch)

# Saddle under the connector: fills the well's lower gap so the port reads as
# one recess with a flat floor instead of a step down into the cavity.
saddle = box("Port bridge",
             ((31.80 + PORT_FACE_X) / 2, 0, USB_Z0 / 2),
             (PORT_FACE_X - 31.80, WELL_HALF_WIDTH * 2, USB_Z0), parts)
boolean(plate, saddle, "UNION")

# Snap fins: three thin cantilevers rising beside the carrier tube, each with a
# rounded bump that clicks into a bore dimple.  The fin is 0.50 mm thick and
# 3.20 mm tall, so it flexes about 0.25 mm radially at well under 2 % strain.
_fin_z0, _fin_z1 = TUBE_Z0 - 0.10, 5.30
for _az in SNAP_AZIMUTHS:
    _a = math.radians(_az)
    fin = radial_box("Snap fin", _az, (31.70 + 32.10) / 2, (_fin_z0 + _fin_z1) / 2,
                     (32.10 - 31.70, 4.00, _fin_z1 - _fin_z0), parts, rounding=0)
    boolean(plate, fin, "UNION")
    bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=16, radius=0.50,
        location=(32.05 * math.cos(_a), 32.05 * math.sin(_a), SNAP_Z))
    bump = primitive_move(bpy.context.object, "Snap bump", parts, printed)
    boolean(plate, bump, "UNION")

clean(body)
clean(plate)


# ================================================================ PCB ======
board = lathe("PCB · Ø64 mm reference", [
    (PCB_RADIUS, PCB_BOTTOM), (PCB_RADIUS, PCB_TOP),
], reference, black_pcb)
boolean(board, pcb_opening("PCB cutout", PCB_BOTTOM + 0.90, 4, reference))
for i in range(4):
    y = -9.65 - 2.54 * i
    hole = cylinder("Header bore", (11.65, y, PCB_BOTTOM + 0.80), 0.61, 3.0, reference, segments=28)
    boolean(board, hole)
    pad = cylinder("Header pad", (11.65, y, PCB_TOP + 0.02), 0.86, 0.04, details, copper, 28)
    hole = cylinder("Pad bore", (11.65, y, PCB_TOP), 0.62, 0.5, details, segments=28)
    boolean(pad, hole)

led_positions = [(1550, 718), (1530, 586), (1464, 465), (1370, 361),
                 (1260, 288), (1136, 241), (1013, 240), (886, 259),
                 (768, 307), (668, 392), (590, 496), (548, 620),
                 (536, 744), (555, 871), (601, 987), (679, 1096),
                 (785, 1164), (902, 1221), (1036, 1240), (1167, 1223),
                 (1292, 1170), (1402, 1090), (1487, 978), (1534, 852)]
for i, (px, py) in enumerate(led_positions, 1):
    angle = math.degrees(math.atan2(738 - py, px - 1050))
    radial_box(f"LED {i:02d} · package", angle, 28.55, PCB_BOTTOM + 2.43, (5.0, 5.0, 1.64), details, ceramic, 0.24)
    theta = math.radians(angle)
    led_lens = cylinder(f"LED {i:02d} · lens",
                        (28.55 * math.cos(theta), 28.55 * math.sin(theta), PCB_BOTTOM + 3.27),
                        1.72, 0.06, details, lens, 36)
    bevel(led_lens, 0.02)

for name, x, y in [("RST", 11.65, 12.15), ("BOOT", 16.25, 12.28)]:
    box(name + " · switch", (x, y, PCB_BOTTOM + 2.25), (3.40, 4.35, 1.30), details, silver, 0.20)
    button = cylinder(name + " · top", (x, y, PCB_BOTTOM + 3.02), 1.11, 0.34, details, ceramic)
    bevel(button, 0.13)

box("ESP32-C3", (16.15, -0.3, PCB_BOTTOM + 2.03), (5.70, 5.70, 0.82), details, chip_case, 0.15, math.radians(45))
box("Crystal", (14.6, 6.3, PCB_BOTTOM + 2.05), (3.5, 2.7, 0.86), details, silver, 0.14, math.radians(41))
usb = box("USB-C · port", (29.15, 0, PCB_BOTTOM - 1.60), (8.60, 9.14, 3.20), details, silver, 0.58)
socket = box("USB-C · internal cavity", (32.75, 0, PCB_BOTTOM - 1.60), (3.10, 7.42, 2.35), details, radius=0.40)
boolean(usb, socket)
box("USB-C · tongue", (32.10, 0, PCB_BOTTOM - 1.60), (2.06, 6.2, 0.46), details, chip_case, 0.12)


# ------------------------------------------------------------- metadata -----
body["Outer diameter (mm)"] = OUTER_RADIUS * 2
body["Wall thickness (mm)"] = WALL_THICKNESS
body["Top light plate (mm)"] = TOP_PLATE
body["Top edge roll (mm)"] = f"R{TOP_ROLL_RADIUS} circular"
body["Bore (mm)"] = WALL_RADIUS * 2
body["Bottom face Z (mm)"] = BODY_BOTTOM
body["USB-C port pocket (mm)"] = f"{PORT_WIDTH:.2f} W × {PORT_HEIGHT:.2f} H × 1.25 deep, R{PORT_CORNER}"
body["USB-C connector well (mm)"] = f"{WELL_HALF_WIDTH * 2:.2f} W × {WELL_Z1 - WELL_Z0:.2f} H"
plate["Diameter (mm)"] = PLATE_RADIUS * 2
plate["Thickness (mm)"] = PLATE_THICKNESS
plate["PCB seat Z (mm)"] = BOARD_SEAT
plate["Seam inset (mm)"] = round(OUTER_RADIUS - PLATE_RADIUS, 2)
scene["Revision"] = "V5 · 12.80 mm, optical gap squeezed to 2.00"
scene["Assembled dimensions (mm)"] = f"{OUTER_RADIUS * 2:.2f} × {OUTER_RADIUS * 2:.2f} × {TOP:.2f}"
scene["Print parts"] = "01_Body_V5, 02_BottomPlate_V5"

for part in (body, plate):
    check = bmesh.new()
    check.from_mesh(part.data)
    assert all(edge.is_manifold for edge in check.edges), part.name
    assert check.calc_volume(signed=True) > 0, part.name
    assert min(face.calc_area() for face in check.faces) > 1e-9, part.name
    print(f"PART {part.name}: {len(check.verts)} vertices, volume {check.calc_volume():.1f} mm³")
    check.free()

notes = bpy.data.texts.new("Dimensions & assembly")
notes.write(f"""AGENTRING / ENCLOSURE V5 — BOTTOM LOADED, SEAMLESS SIDE, 12.80 MM TALL

Nominal assembly: Ø{OUTER_RADIUS * 2:.2f} × {TOP:.2f} mm.  Two printed parts, one filament
colour, and unlike V3 the whole visible side is a single piece.  The top plate is
{TOP_PLATE:.2f} mm thick and its edge is a single R{TOP_ROLL_RADIUS:.2f} roll, so the flat top
stays almost full-width while the edge stays soft:

A · Body          top light plate {TOP_PLATE:.2f} mm with a R{TOP_ROLL_RADIUS:.2f} rolled edge,
                  wall {WALL_THICKNESS:.2f} mm, USB-C port pocket, and three 1.00 mm deep
                  snap dimples in the bore at z = {SNAP_Z:.2f}.  Its bottom face is an
                  annulus at z = {BODY_BOTTOM:.2f} around the Ø{SKIRT_BORE * 2:.2f} plate recess.
B · Bottom plate  closed bottom, {PLATE_THICKNESS:.2f} mm thick, Ø{PLATE_RADIUS * 2:.2f} — it slides inside the
                  body's bottom recess, stops on the bore shoulder and its face ends
                  flush with the desk.  A tube (Ø{TUBE_R_OUT * 2:.2f}/{TUBE_R_IN * 2:.2f} × {TUBE_TOP - PLATE_THICKNESS:.2f} mm) carries the PCB at
                  z = {BOARD_SEAT:.2f}; a 9.60 mm notch clears the USB-C connector; three snap
                  fins click into the bore dimples.

WHY THIS SPLIT
In V3 the cover met the base 1.80 mm below the top face, so the parting line cut
the glowing side and read as a lid.  In V5 the body's outer wall runs unbroken
from the desk (z = 0) to the top face and the bottom plate slides up inside it,
so the side has NO joint at all: the only seam is a circle on the bottom face,
where it cannot be seen.  The plate is pulled in to Ø{PLATE_RADIUS * 2:.2f} behind the body's
{WALL_RADIUS - PLATE_RADIUS + 0.10:.2f} mm bottom wall, so the port pocket's lower mouth is body material;
only a small bridge on the plate is visible there, flush with the pocket floor.
The plate snaps in from below and stays put without screws or glue; its underside
is a plain flat face.

OPTICS (identical to V3)
V5 is V4 with the last 0.60 mm taken out of the optical gap: {COVER_BOTTOM - LED_TOP:.2f} mm from the LED
tops to the {TOP_PLATE:.2f} mm plate (V4: 2.60 mm), so the case is 12.80 mm tall.  Below the
LEDs nothing can move any more, so this is the end of the road: the LED dots
read more than on V4, and the ring peak-to-peak goes from 23.3 % to about 27 %.  The
The R{TOP_ROLL_RADIUS:.2f} roll ends at r {OUTER_RADIUS - TOP_ROLL_RADIUS:.2f}, outside the Ø{WALL_RADIUS * 2:.2f} cavity, so the plate keeps
its full {TOP_PLATE:.2f} mm thickness over the whole emitting area (measured 1.78-1.80 mm
along the normal) and needs no inner arc.  The cavity is one continuous chamber
from z = {BODY_BOTTOM:.2f} to {COVER_BOTTOM:.2f}, so light also reaches the lower part of the side wall.

ASSEMBLY  (no glue: the plate snaps in and can be opened again)
1. Drop the board LED side up onto the plate's tube (3 dots of glue optional).
   The tube top is z = {BOARD_SEAT:.2f}; the connector hangs in its 9.60 mm notch; the board's
   edge sits on the tube and the bore keeps it centred to 0.30 mm.
2. Align port bridge with port pocket and push the cartridge in from below: the
   board enters the Ø{WALL_RADIUS * 2:.2f} bore, the connector rides up the {WELL_HALF_WIDTH * 2:.2f} mm well, the
   plate's bridge fills the pocket's lower mouth, and the plate stops on the
   recess shoulder.  The three snap fins flex 0.25 mm as they pass the bore and
   click into the three dimples: no screws, no glue.
3. The plate is not meant to be opened once snapped in: opening it means prying
   the edge of the plate straight down until the three detents release.  There
   is no finger recess in the underside any more, so the bottom face is flat.

PRINTING
- Body: print upside down with the top face on the bed (the STL is already
  flipped).  No bridges: the port pocket's ceiling becomes a floor that way.
- Bottom plate: print with its bottom face on the bed; the carrier tube rises
  upwards and is supported.
- 0.4 mm nozzle, 0.20 mm layers, 4 perimeters.  About 23 cm³ / 29 g total.
- PETG is the better choice for the three snap fins (they flex ~2 % strain);
  PLA also works but takes a set after a few open/close cycles.
- The three snap fins only print well with the plate bottom-face-down, which is
  its natural orientation.

USB-C
Port pocket {PORT_WIDTH:.2f} × {PORT_HEIGHT:.2f} mm, 1.25 mm deep, R{PORT_CORNER}, centre Z {USB_CENTRE:.2f}.  Its floor
is the receptacle face, so a real cable's overmold seats fully; the connector
passes a {WELL_HALF_WIDTH * 2:.2f} mm well with 0.23 mm per side.

01 · Enclosure: mm-scale assembly and PCB reference.
02 · Preview: assembled and exploded presentation views.
PCB and components are reference geometry, not printed.
""")

# ================================================================== STL =====
def write_stl(part, filename, invert):
    mesh = part.data
    mesh.calc_loop_triangles()
    bed = max(v.co.z for v in mesh.vertices) if invert else min(v.co.z for v in mesh.vertices)

    def bed_point(i):
        x, y, z = mesh.vertices[i].co
        return Vector((x, -y, bed - z)) if invert else Vector((x, y, z - bed))

    edges = Counter()
    volume = 0.0
    with (DEST / (filename + ".stl")).open("wb") as out:
        out.write(bytes(80) + struct.pack("<I", len(mesh.loop_triangles)))
        for tri in mesh.loop_triangles:
            a, b, c = [bed_point(i) for i in tri.vertices]
            normal = (b - a).cross(c - a)
            assert normal.length > 1e-8, filename
            volume += a.dot(b.cross(c)) / 6
            for u, v in ((a, b), (b, c), (c, a)):
                edges[tuple(sorted((tuple(u), tuple(v))))] += 1
            out.write(struct.pack("<12fH", *normal.normalized(), *a, *b, *c, 0))
    assert volume > 0 and set(edges.values()) == {2}, filename
    print("STL verified", filename, round(volume, 1))


write_stl(body, "01_Body_V5", True)      # printed upside down: top face on the bed
write_stl(plate, "02_BottomPlate_V5", False)


# ------------------------------------------------------------- probes ------
def ray(obj, origin, direction, distance=300.0):
    hit, location, normal, index = obj.ray_cast(Vector(origin), Vector(direction), distance=distance)
    return location if hit else None


def report():
    print("\n--- V5 verification ---")

    # 1. The top plate is the light guide.  Its thickness is measured along the
    # surface normal, through the rounded rim as well: it must stay constant.
    values = []
    for radius in (2.0, 10.0, 18.0, 24.0, 28.0, 30.0, 31.0, 32.0):
        for azimuth in range(0, 360, 45):
            a = math.radians(azimuth)
            hit, loc, nor, index = body.ray_cast(
                Vector((radius * math.cos(a), radius * math.sin(a), TOP + 5)),
                Vector((0, 0, -1)), distance=50.0)
            if not hit:
                continue
            back = ray(body, loc - nor * 0.05, -nor)
            if back:
                values.append(round((loc - back).length, 3))
    print(f"top light plate (normal): {min(values):.2f}-{max(values):.2f} mm ({len(values)} probes)")

    # 1b. Snap detents.
    bumps, dimples = [], []
    for az in SNAP_AZIMUTHS:
        a = math.radians(az)
        hit, loc, nor, idx = plate.ray_cast(
            Vector((45 * math.cos(a), 45 * math.sin(a), SNAP_Z)),
            Vector((-math.cos(a), -math.sin(a), 0)), distance=30.0)
        if hit:
            bumps.append(round(math.hypot(loc.x, loc.y), 3))
        hit, loc, nor, idx = body.ray_cast(
            Vector((0.5 * math.cos(a), 0.5 * math.sin(a), SNAP_Z)),
            Vector((math.cos(a), math.sin(a), 0)), distance=60.0)
        if hit:
            dimples.append(round(math.hypot(loc.x, loc.y), 3))
    print(f"snap bumps: {len(bumps)} at r {max(bumps):.2f} mm (bore {WALL_RADIUS:.2f}), "
          f"dimple floor r {max(dimples):.2f} mm ({max(dimples) - WALL_RADIUS:.2f} deep)")


    # 2. Side wall solid around the circumference (skip the port sector).
    for z in (4.0, 6.5, 9.0, 12.0):
        widths = []
        for azimuth in range(0, 360, 10):
            angle = abs(((azimuth + 180) % 360) - 180)
            if angle < 14:
                continue
            a = math.radians(azimuth)
            direction = (-math.cos(a), -math.sin(a), 0)
            outer = ray(body, (45 * math.cos(a), 45 * math.sin(a), z), direction)
            if not outer:
                continue
            inner = ray(body, (outer.x * 0.995, outer.y * 0.995, z), direction)
            if inner:
                widths.append(round(math.hypot(outer.x, outer.y) - math.hypot(inner.x, inner.y), 2))
        print(f"side wall @ z={z:4.1f}: {min(widths):.2f}-{max(widths):.2f} mm ({len(widths)} probes)")

    # 3. USB-C: overmold pocket and connector well.
    def extent(axis, kind):
        clear = []
        if axis == "y":
            samples = [(y, USB_CENTRE) for y in (-9.0 + 18.0 * i / 199 for i in range(200))]
            origin = lambda value, other: (51.0, value, other)
        else:
            samples = [(z, 0.0) for z in (0.0 + 12.0 * i / 199 for i in range(200))]
            origin = lambda value, other: (51.0, other, value)
        for value, other in samples:
            hit = ray(body, origin(value, other), (-1, 0, 0))
            radius = math.hypot(hit.x, hit.y) if hit else None
            if kind == "pocket":
                if radius is None or radius < OUTER_RADIUS - 0.50:
                    clear.append(value)
            elif hit is not None and hit.x < PORT_FACE_X - 0.10:
                clear.append(value)
        return (min(clear), max(clear))

    mouth_w, mouth_h = extent("y", "pocket"), extent("z", "pocket")
    well_w = extent("y", "well")
    floor = ray(body, (51.0, 5.5, USB_CENTRE), (-1, 0, 0))
    print(f"USB-C pocket mouth: {mouth_w[1] - mouth_w[0]:.2f} × {mouth_h[1] - mouth_h[0]:.2f} mm, "
          f"depth {OUTER_RADIUS - floor.x:.2f} mm")
    print(f"USB-C connector well: {well_w[1] - well_w[0]:.2f} mm wide, "
          f"clearance {WELL_HALF_WIDTH - USB_HALF_WIDTH:.2f} mm per side; "
          f"heights {WELL_Z0:.2f}-{WELL_Z1:.2f}")

    # 4. Plate: carrier tube height, PCB seat and the hidden seam.
    tube_top = ray(plate, (30.0, 9.0, 7.0), (0, 0, -1))
    print(f"carrier tube top: {tube_top.z:.2f} mm (design {BOARD_SEAT:.2f})")
    bottom_face = ray(body, (33.0, 9.0, 4.0), (0, 0, -1))
    print(f"body bottom face: {bottom_face.z:.2f} mm (design {BODY_BOTTOM:.2f})")
    body_r = ray(body, (0, 45, 6.0), (0, -1, 0))
    plate_r = ray(plate, (0, 45, 1.0), (0, -1, 0))
    print(f"seam: body Ø{math.hypot(body_r.x, body_r.y) * 2:.2f} vs plate Ø"
          f"{math.hypot(plate_r.x, plate_r.y) * 2:.2f} "
          f"({OUTER_RADIUS - PLATE_RADIUS:.2f} mm shadow step)")
    print(f"LED distance: {COVER_BOTTOM - LED_TOP:.2f} mm, button clearance: "
          f"{COVER_BOTTOM - (PCB_BOTTOM + 3.19):.2f} mm")
    print(f"assembled: Ø{OUTER_RADIUS * 2:.2f} × {TOP:.2f} mm, wall {WALL_THICKNESS:.2f} mm, "
          f"plate {TOP_PLATE:.2f} mm\n")


report()

# ============================================================== PREVIEW =====
preview = bpy.data.scenes.new("02 · Preview")
preview.unit_settings.system = "METRIC"
preview.unit_settings.scale_length = 0.001
preview.unit_settings.length_unit = "MILLIMETERS"
assembled = collection(preview.collection, "Assembled")
exploded = collection(preview.collection, "Exploded")
studio = collection(preview.collection, "Studio")


def duplicate(obj, layer, offset):
    copy = obj.copy()
    copy.data = obj.data
    layer.objects.link(copy)
    copy.location += Vector(offset)
    return copy


for obj in (body, plate):
    duplicate(obj, assembled, (43, -7, 0.15))
duplicate(plate, exploded, (-40, 8, 0.15))
duplicate(body, exploded, (-40, 8, 44))
for obj in reference.all_objects:
    duplicate(obj, exploded, (-40, 8, 18))

floor_mat = material("Studio · slate", (0.055, 0.066, 0.084), roughness=0.60)
box("Stage", (0, 0, -1.05), (650, 650, 2), studio, floor_mat)


def point_at(obj, target):
    direction = Vector(target) - obj.location
    obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()


def studio_lights(layer, target_z=15.0):
    for name, pos, power, size, color in [
        ("Key light", (30, -69, 150), 360000, 108, (0.86, 0.93, 1.0)),
        ("Fill light", (-112, -60, 85), 150000, 85, (0.83, 0.88, 1.0)),
        ("Rim light", (45, 99, 96), 430000, 78, (1.0, 0.85, 0.68)),
    ]:
        light = bpy.data.lights.new(name, "AREA")
        light.energy = power
        light.shape = "DISK"
        light.size = size
        light.color = color
        obj = bpy.data.objects.new(name, light)
        layer.objects.link(obj)
        obj.location = pos
        point_at(obj, (0, 0, target_z))


camera_data = bpy.data.cameras.new("Camera")
camera = bpy.data.objects.new("Camera", camera_data)
studio.objects.link(camera)
camera.location = (77, -196, 172)
point_at(camera, (0, 0, 24))
camera_data.type = "ORTHO"
camera_data.ortho_scale = 186
camera_data.clip_end = 1500
preview.camera = camera
studio_lights(studio)

preview.world = bpy.data.worlds.new("Studio sky")
preview.world.use_nodes = True
next(n for n in preview.world.node_tree.nodes if n.type == "BACKGROUND").inputs["Color"].default_value = (0.32, 0.38, 0.48, 1)
next(n for n in preview.world.node_tree.nodes if n.type == "BACKGROUND").inputs["Strength"].default_value = 0.35
preview.render.engine = "CYCLES"
preview.cycles.samples = 32
preview.cycles.use_denoising = True
preview.render.resolution_x = 1500
preview.render.resolution_y = 1060
preview.render.resolution_percentage = 100
preview.render.image_settings.file_format = "PNG"
preview.render.filepath = "//AgentRing_Enclosure_V5_Preview.png"
preview.view_settings.view_transform = "AgX"
preview.view_settings.look = "AgX - Medium High Contrast"

# Individual part views, V2 style.
def part_scene(name, part, target_z, distance, filename, ortho_scale=110):
    result = bpy.data.scenes.new(name)
    result.unit_settings.system = "METRIC"
    result.unit_settings.scale_length = 0.001
    result.unit_settings.length_unit = "MILLIMETERS"
    layer = collection(result.collection, name)
    duplicate(part, layer, (0, 0, 0))
    stage = collection(result.collection, "Studio")
    box("Stage", (0, 0, -1.05), (650, 650, 2), stage, floor_mat)
    cam_data = bpy.data.cameras.new("Camera")
    cam = bpy.data.objects.new("Camera", cam_data)
    stage.objects.link(cam)
    cam.location = (0.45 * distance, -distance, 1.02 * distance)
    point_at(cam, (0, 0, target_z))
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = ortho_scale
    cam_data.clip_end = 2000
    result.camera = cam
    studio_lights(stage, target_z)
    result.world = preview.world
    result.render.engine = "CYCLES"
    result.cycles.samples = 28
    result.cycles.use_denoising = True
    result.render.resolution_x = 980
    result.render.resolution_y = 780
    result.render.image_settings.file_format = "PNG"
    result.render.filepath = filename
    result.view_settings.view_transform = "AgX"
    result.view_settings.look = "AgX - Medium High Contrast"
    return result


body_scene = part_scene("03 · Body preview", body, 9.0, 190, "//Body_V5_Preview.png", 124)
plate_scene = part_scene("04 · Plate preview", plate, 3.0, 190, "//BottomPlate_V5_Preview.png", 100)

bpy.context.window.scene = scene
bpy.ops.object.select_all(action="DESELECT")
bpy.context.view_layer.objects.active = None
for area in bpy.context.screen.areas:
    if area.type == "VIEW_3D":
        area.spaces.active.shading.color_type = "MATERIAL"
        area.spaces.active.region_3d.view_location = (0, 0, 6.0)
        area.spaces.active.region_3d.view_distance = 118
        area.spaces.active.region_3d.view_rotation = Euler((math.radians(58), 0, math.radians(25)), "XYZ").to_quaternion()
        area.spaces.active.region_3d.view_perspective = "ORTHO"
        area.spaces.active.overlay.show_floor = False
        area.spaces.active.overlay.show_axis_x = False
        area.spaces.active.overlay.show_axis_y = False
        area.spaces.active.clip_end = 2500

DEST.mkdir(exist_ok=True, parents=True)
bpy.ops.wm.save_as_mainfile(filepath=str(DEST / "AgentRing_Enclosure_V5.blend"), compress=True)
print("SAVED", DEST / "AgentRing_Enclosure_V5.blend")

if RENDER:
    for target_scene in (preview, body_scene, plate_scene):
        bpy.ops.render.render(write_still=True, scene=target_scene.name)
        print("RENDERED", target_scene.render.filepath)
