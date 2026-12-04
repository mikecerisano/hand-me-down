# Builds a camera body in Blender from the description the app exports (`-export <folder>`) and renders it
# with a path tracer, looking straight at the back of the camera exactly as the phone's screen shows it.
#
#   /Applications/Blender.app/Contents/MacOS/Blender -b -P scripts/render_body.py -- <body.json> <out.png> [width px] [samples] [pressed]
#
# Body units: one unit is a hundredth of the screen's height; x right, y down, origin at the top-left corner.
# In the scene the body is centred, y is up and z points at the viewer.
import bpy, bmesh, json, math, os, random, sys

args = sys.argv[sys.argv.index("--") + 1:]
SOURCE, OUT = args[0], args[1]
WIDTH_PX = int(args[2]) if len(args) > 2 else 2034
SAMPLES = int(args[3]) if len(args) > 3 else 160
VARIANT = args[4] if len(args) > 4 else "base"      # base | pressed | bare (sliding parts taken away)
PRESSED = VARIANT == "pressed"

body = json.load(open(SOURCE))
W = body["width"]
PRINT = os.path.splitext(SOURCE)[0] + "-print.png"
HEIGHT = float(os.environ.get("HEIGHT", 0.6))   # parts stand this fraction of their drawn height
RECESS = 0.55       # how far a part's seat is cut into the shell
PRESS = 0.7         # how far a pressed part sinks

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def place(x, y):
    return (x - W / 2, 50 - y)


def linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


# ---------------------------------------------------------------------------------------------- outlines

def circle(r, n=160):
    return [(math.cos(i / n * 2 * math.pi) * r, math.sin(i / n * 2 * math.pi) * r) for i in range(n)]


def rounded(w, h, corner, n=14):
    c = max(0.0, min(corner, w / 2, h / 2))
    if c < 0.01:
        return [(-w / 2, -h / 2), (w / 2, -h / 2), (w / 2, h / 2), (-w / 2, h / 2)]
    points = []
    for cx, cy, start in ((w / 2 - c, h / 2 - c, 0), (-w / 2 + c, h / 2 - c, 90), (-w / 2 + c, -h / 2 + c, 180), (w / 2 - c, -h / 2 + c, 270)):
        for i in range(n + 1):
            a = math.radians(start + 90 * i / n)
            points.append((cx + math.cos(a) * c, cy + math.sin(a) * c))
    return points


def knurled(r, teeth):
    points = []
    for i in range(teeth * 4):
        a = i / (teeth * 4) * 2 * math.pi
        # Rounded teeth: a shallow wave round the rim.
        points.append((math.cos(a) * r * (0.978 + 0.022 * math.cos(i * math.pi / 2)), math.sin(a) * r * (0.978 + 0.022 * math.cos(i * math.pi / 2))))
    return points


def outline_of(shape, grow=0.0):
    kind = shape["type"]
    if kind == "disc":
        return [circle(shape["radius"] + grow)]
    if kind == "knurled":
        return [circle(shape["radius"] + grow)] if grow else [knurled(shape["radius"], shape["teeth"])]
    if kind == "rect":
        return [rounded(shape["w"] + grow * 2, shape["h"] + grow * 2, shape["corner"] + grow)]
    if kind == "path":
        return [[(p[0], p[1]) for p in outline] for outline in shape["outlines"] if len(outline) >= 3]
    return []


# ------------------------------------------------------------------------------------------------ meshes

def prism(name, outlines, z0, z1, chamfer=0.0, at=(0, 0)):
    """A solid with the given outline(s), from z0 up to z1, its top edge rounded over by `chamfer`."""
    bm = bmesh.new()
    top_edges = []
    for outline in outlines:
        # Counter-clockwise, so faces point outward.
        area = sum(outline[i][0] * outline[(i + 1) % len(outline)][1] - outline[(i + 1) % len(outline)][0] * outline[i][1] for i in range(len(outline)))
        ring = outline if area > 0 else outline[::-1]
        low = [bm.verts.new((x, y, z0)) for x, y in ring]
        high = [bm.verts.new((x, y, z1)) for x, y in ring]
        n = len(ring)
        for i in range(n):
            bm.faces.new((low[i], low[(i + 1) % n], high[(i + 1) % n], high[i]))
        bm.faces.new(high)
        bm.faces.new(low[::-1])
        bm.edges.ensure_lookup_table()
        for i in range(n):
            edge = bm.edges.get((high[i], high[(i + 1) % n]))
            if edge:
                top_edges.append(edge)
    if chamfer > 0.01 and top_edges:
        bmesh.ops.bevel(bm, geom=top_edges, offset=chamfer, segments=8, profile=0.5, affect="EDGES", clamp_overlap=True)
    bm.normal_update()
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.set_sharp_from_angle(angle=math.radians(38))
    obj = bpy.data.objects.new(name, mesh)
    obj.location = (at[0], at[1], 0)
    scene.collection.objects.link(obj)
    return obj


# --------------------------------------------------------------------------------------------- materials

materials = {}


CROWN = float(os.environ.get("CROWN", 0.0024))   # how much the whole back bellies toward the lens
RIM = float(os.environ.get("RIM", 1.5e-6))             # and how much more steeply at the rim
GRAIN = float(os.environ.get("GRAIN", 5.0))         # mould tooth, in bumps per body unit
DOME = float(os.environ.get("DOME", 0.14))         # how much a small button's top is crowned


def material(recipe, seed=0, dome=None):
    key = (recipe, seed, dome)
    if key in materials:
        return materials[key]
    words = recipe.split()
    kind, numbers = words[0], [float(w) for w in words[1:]]
    r, g, b = (linear(v) for v in numbers[:3]) if len(numbers) >= 3 else (0, 0, 0)
    extra = numbers[3:]
    m = bpy.data.materials.new(recipe)
    m.use_nodes = True
    nodes, links = m.node_tree.nodes, m.node_tree.links
    shader = nodes["Principled BSDF"]
    out = nodes["Material Output"]

    def value(name, v):
        shader.inputs[name].default_value = v

    def bump(scale, strength, detail=2.0, stretch=None, kind="noise"):
        coords = nodes.new("ShaderNodeTexCoord")
        mapping = nodes.new("ShaderNodeMapping")
        links.new(coords.outputs["Object"], mapping.inputs["Vector"])
        if stretch:
            mapping.inputs["Scale"].default_value = stretch
        if kind == "voronoi":
            texture = nodes.new("ShaderNodeTexVoronoi")
            texture.inputs["Scale"].default_value = scale
            height = texture.outputs["Distance"]
        else:
            texture = nodes.new("ShaderNodeTexNoise")
            texture.inputs["Scale"].default_value = scale
            texture.inputs["Detail"].default_value = detail
            height = texture.outputs["Fac"]
        links.new(mapping.outputs["Vector"], texture.inputs["Vector"])
        node = nodes.new("ShaderNodeBump")
        node.inputs["Strength"].default_value = strength
        node.inputs["Distance"].default_value = 0.1
        links.new(height, node.inputs["Height"])
        links.new(node.outputs["Normal"], shader.inputs["Normal"])
        return height

    value("Base Color", (r, g, b, 1))
    if kind == "void":
        value("Base Color", (0, 0, 0, 1)); value("Roughness", 1.0); value("Specular IOR Level", 0.0)
    elif kind == "paint":
        value("Metallic", 0.25); value("Roughness", 0.38); value("Coat Weight", 0.7); value("Coat Roughness", 0.1)
        bump(GRAIN * 1.4, 0.05, detail=2)      # metal flake and the faint orange peel of sprayed lacquer
    elif kind == "glossy":
        value("Roughness", 0.3); value("Coat Weight", 0.6)
        # Mould tooth you can actually see: it breaks the gloss up into a fine sparkle, as sprayed tool
        # steel leaves it, and makes the clear coat a little uneven with it.
        grain = bump(GRAIN, 0.085, detail=3)
        coat = nodes.new("ShaderNodeMapRange")
        coat.inputs["To Min"].default_value = 0.05; coat.inputs["To Max"].default_value = 0.16
        links.new(grain, coat.inputs["Value"])
        links.new(coat.outputs["Result"], shader.inputs["Coat Roughness"])       # the fine tooth a mould leaves, under the gloss
    elif kind == "matte":
        value("Roughness", min(extra[0] if extra else 0.55, 0.5))
        bump(GRAIN * 1.2, 0.15, detail=4)
    elif kind == "rubber":
        value("Base Color", (max(r * 0.6, 0.006), max(g * 0.6, 0.006), max(b * 0.6, 0.006), 1)); value("Roughness", 0.52)
        value("Sheen Weight", 0.08)
        bump(GRAIN * 1.6, 0.35, detail=2)
    elif kind == "leather":
        value("Base Color", (max(r, 0.012), max(g, 0.012), max(b, 0.012), 1)); value("Roughness", 0.5)
        bump(1.25, 0.9, kind="voronoi")
    elif kind == "brushed":
        value("Base Color", (0.72, 0.72, 0.74, 1)); value("Metallic", 1.0); value("Roughness", 0.38)
        # Straight brushing: long fine scratches running across the body. (Anisotropic shine pinches to a
        # point on a flat face seen head-on, so the scratches themselves do the work.)
        streaks = bump(9, 0.085, detail=8, stretch=(0.012, 1.1, 1))
        # The scratches also catch the light differently one from the next: a few percent lighter and darker.
        tone = nodes.new("ShaderNodeMapRange")
        tone.inputs["From Min"].default_value = 0.3; tone.inputs["From Max"].default_value = 0.7
        tone.inputs["To Min"].default_value = 0.62; tone.inputs["To Max"].default_value = 0.82
        links.new(streaks, tone.inputs["Value"])
        links.new(tone.outputs["Result"], shader.inputs["Base Color"])
        spread = nodes.new("ShaderNodeMapRange")
        spread.inputs["From Min"].default_value = 0.3; spread.inputs["From Max"].default_value = 0.7
        spread.inputs["To Min"].default_value = 0.27; spread.inputs["To Max"].default_value = 0.47
        links.new(streaks, spread.inputs["Value"])
        links.new(spread.outputs["Result"], shader.inputs["Roughness"])
    elif kind == "spun":
        tone = 0.74 + 0.1 * ((seed * 37) % 5) / 4
        value("Base Color", (tone, tone, tone + 0.02, 1)); value("Metallic", 1.0)
        value("Roughness", 0.34 + 0.04 * ((seed * 13) % 4)); value("Anisotropic", 0.6 + 0.08 * (seed % 4))
        value("Anisotropic Rotation", 0.03 * (seed % 5))
        # Lathe rings: fine circles cut by the tool, not just a pinwheel of shine.
        rings_at = nodes.new("ShaderNodeTexCoord")
        rings = nodes.new("ShaderNodeTexWave")
        rings.wave_type = "RINGS"; rings.rings_direction = "Z"
        rings.inputs["Scale"].default_value = 5.5 + seed % 3; rings.inputs["Distortion"].default_value = 0.6
        rings.inputs["Detail"].default_value = 3
        links.new(rings_at.outputs["Object"], rings.inputs["Vector"])
        cut_bump = nodes.new("ShaderNodeBump")
        cut_bump.inputs["Strength"].default_value = 0.12; cut_bump.inputs["Distance"].default_value = 0.1
        links.new(rings.outputs["Fac"], cut_bump.inputs["Height"])
        links.new(cut_bump.outputs["Normal"], shader.inputs["Normal"])
        tangent = nodes.new("ShaderNodeTangent")
        tangent.direction_type = "RADIAL"; tangent.axis = "Z"
        links.new(tangent.outputs["Tangent"], shader.inputs["Tangent"])
    elif kind == "satin":
        tone = 0.76 + 0.08 * ((seed * 37) % 5) / 4
        value("Base Color", (tone, tone, tone + 0.02, 1)); value("Metallic", 1.0); value("Roughness", 0.3 + 0.04 * (seed % 3))
        bump(8, 0.05, detail=8, stretch=(0.02, 0.5, 1))
    elif kind == "screw":
        value("Base Color", (0.3, 0.3, 0.31, 1)); value("Metallic", 1.0); value("Roughness", 0.46)
    elif kind == "glass":
        value("Roughness", 0.05); value("Coat Weight", 1.0); value("Coat Roughness", 0.03)
    elif kind == "card":
        # Printed board: a faint laminate over paper whose fibre still shows.
        value("Roughness", 0.58); value("Coat Weight", 0.18); value("Coat Roughness", 0.35)
        bump(16, 0.16, detail=9, stretch=(1, 0.45, 1))
    elif kind == "cardedge":
        value("Roughness", 0.92); bump(40, 0.2)
    elif kind == "sticker":
        value("Roughness", 0.42); value("Coat Weight", 0.3)
    elif kind == "knurl":
        value("Metallic", 1.0 if (extra and extra[0] > 0) else 0.0); value("Roughness", 0.35 if (extra and extra[0] > 0) else 0.8)
        bump(3.2, 1.0, kind="voronoi")
    else:
        value("Roughness", 0.6)

    # No moulded face is optically flat. Rather than model the belly of the shell and the crown of every
    # button, lean the surface's facing by where it is: the whole back as one shallow dome, and each small
    # control as a dome of its own. Reflections then travel and break across them as they do on the object.
    if kind not in ("void",):
        where = nodes.new("ShaderNodeTexCoord") if dome else nodes.new("ShaderNodeNewGeometry")
        lean = nodes.new("ShaderNodeVectorMath"); lean.operation = "MULTIPLY"
        lean.inputs[1].default_value = (dome, dome, 0) if dome else ((CROWN * 0.4,) * 2 + (0,) if kind == "glass" else (CROWN, CROWN, 0))
        links.new(where.outputs["Object"] if dome else where.outputs["Position"], lean.inputs[0])
        facing_node = nodes.new("ShaderNodeNewGeometry")
        add = nodes.new("ShaderNodeVectorMath"); add.operation = "ADD"
        links.new(facing_node.outputs["Normal"], add.inputs[0]); links.new(lean.outputs[0], add.inputs[1])
        if not dome and kind != "glass":
            # (Glass stays a true flat pane: leaned that far it would mirror the lamps themselves.)
            # The belly steepens toward the rim, where the back rolls over into the sides: edges mirror the
            # dark of the room and the body gets its volume.
            flat = nodes.new("ShaderNodeVectorMath"); flat.operation = "MULTIPLY"; flat.inputs[1].default_value = (1, 1, 0)
            links.new(where.outputs["Position"], flat.inputs[0])
            far = nodes.new("ShaderNodeVectorMath"); far.operation = "DOT_PRODUCT"
            links.new(flat.outputs[0], far.inputs[0]); links.new(flat.outputs[0], far.inputs[1])
            steep = nodes.new("ShaderNodeVectorMath"); steep.operation = "SCALE"
            links.new(flat.outputs[0], steep.inputs[0]); links.new(far.outputs["Value"], steep.inputs["Scale"])
            rim = nodes.new("ShaderNodeVectorMath"); rim.operation = "SCALE"; rim.inputs["Scale"].default_value = RIM
            links.new(steep.outputs[0], rim.inputs[0])
            more = nodes.new("ShaderNodeVectorMath"); more.operation = "ADD"
            links.new(add.outputs[0], more.inputs[0]); links.new(rim.outputs[0], more.inputs[1])
            add = more
        unit = nodes.new("ShaderNodeVectorMath"); unit.operation = "NORMALIZE"
        links.new(add.outputs[0], unit.inputs[0])
        if shader.inputs["Normal"].is_linked:
            links.new(unit.outputs[0], shader.inputs["Normal"].links[0].from_node.inputs["Normal"])
        else:
            links.new(unit.outputs[0], shader.inputs["Normal"])

    # The camera's lettering, printed straight down onto whatever faces the lens.
    if kind != "void" and os.path.exists(PRINT):
        image = bpy.data.images.load(PRINT, check_existing=True)
        image.alpha_mode = "STRAIGHT"
        geometry = nodes.new("ShaderNodeNewGeometry")
        mapping = nodes.new("ShaderNodeMapping")
        mapping.inputs["Location"].default_value = (0.5, 0.5, 0)
        mapping.inputs["Scale"].default_value = (1 / W, 1 / 100, 1)
        links.new(geometry.outputs["Position"], mapping.inputs["Vector"])
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = image
        texture.extension = "CLIP"
        links.new(mapping.outputs["Vector"], texture.inputs["Vector"])
        # Only on faces that look at the lens, never down the side of a button.
        split = nodes.new("ShaderNodeSeparateXYZ")
        links.new(geometry.outputs["True Normal"], split.inputs["Vector"])
        facing = nodes.new("ShaderNodeMath"); facing.operation = "GREATER_THAN"; facing.inputs[1].default_value = 0.75
        links.new(split.outputs["Z"], facing.inputs[0])
        amount = nodes.new("ShaderNodeMath"); amount.operation = "MULTIPLY"
        links.new(texture.outputs["Alpha"], amount.inputs[0]); links.new(facing.outputs[0], amount.inputs[1])
        mix = nodes.new("ShaderNodeMix"); mix.data_type = "RGBA"
        if shader.inputs["Base Color"].is_linked:
            links.new(shader.inputs["Base Color"].links[0].from_socket, mix.inputs["A"])
        else:
            mix.inputs["A"].default_value = shader.inputs["Base Color"].default_value
        # Lettering drawn faint for a lit screen needs more weight as printed ink.
        weight = nodes.new("ShaderNodeMath"); weight.operation = "MULTIPLY"; weight.use_clamp = True
        weight.inputs[1].default_value = 1.6
        links.new(amount.outputs[0], weight.inputs[0])
        links.new(weight.outputs[0], mix.inputs["Factor"])
        if kind in ("brushed", "spun", "satin", "screw") or (kind == "knurl" and extra and extra[0] > 0):
            # Drawn faint for a lit screen, the marks need their full weight as paint.
            heavy = nodes.new("ShaderNodeMath"); heavy.operation = "MULTIPLY"; heavy.use_clamp = True
            heavy.inputs[1].default_value = 3.0
            links.new(amount.outputs[0], heavy.inputs[0])
            links.new(heavy.outputs[0], mix.inputs["Factor"])
            # On bare metal, lettering is engraved and filled with dark paint, whatever colour it was drawn.
            fill = nodes.new("ShaderNodeMix"); fill.data_type = "RGBA"; fill.blend_type = "MULTIPLY"
            fill.inputs["Factor"].default_value = 1.0
            fill.inputs["B"].default_value = (0.12, 0.12, 0.14, 1)
            links.new(texture.outputs["Color"], fill.inputs["A"])
            links.new(fill.outputs["Result"], mix.inputs["B"])
        else:
            links.new(texture.outputs["Color"], mix.inputs["B"])
        links.new(mix.outputs["Result"], shader.inputs["Base Color"])
        if not shader.inputs["Roughness"].is_linked:
            ink = nodes.new("ShaderNodeMix"); ink.data_type = "FLOAT"
            ink.inputs["A"].default_value = shader.inputs["Roughness"].default_value
            ink.inputs["B"].default_value = 0.62
            links.new(amount.outputs[0], ink.inputs["Factor"])
            links.new(ink.outputs["Result"], shader.inputs["Roughness"])
        # Ink does not shine like metal.
        metal = nodes.new("ShaderNodeMath"); metal.operation = "MULTIPLY"
        inverse = nodes.new("ShaderNodeMath"); inverse.operation = "SUBTRACT"; inverse.inputs[0].default_value = 1.0
        links.new(amount.outputs[0], inverse.inputs[1])
        metal.inputs[0].default_value = shader.inputs["Metallic"].default_value
        links.new(inverse.outputs[0], metal.inputs[1])
        links.new(metal.outputs[0], shader.inputs["Metallic"])
    materials[key] = m
    return m


# ------------------------------------------------------------------------------------------------- build

shell = prism("shell", [rounded(W, 100, 4.5, n=20)], -24, 0, chamfer=4.2)
shell.data.materials.append(material(body["shell"]))

cutters = []


def loft(name, rings, at=(0, 0)):
    """A solid through a stack of outlines, each (points, z), all with the same number of points."""
    bm = bmesh.new()
    loops = [[bm.verts.new((x, y, z)) for x, y in points] for points, z in rings]
    n = len(loops[0])
    for lower, upper in zip(loops, loops[1:]):
        for i in range(n):
            bm.faces.new((lower[i], lower[(i + 1) % n], upper[(i + 1) % n], upper[i]))
    bm.faces.new(loops[-1])
    bm.faces.new(loops[0][::-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    obj.location = (at[0], at[1], 0)
    scene.collection.objects.link(obj)
    return obj


EASE = 0.13     # how far the lip of every cut is broken, so it catches a line of light


def cut(outlines, at, depth, shape=None, grow=0.0):
    if shape is not None and shape["type"] in ("disc", "rect", "knurled", "hole"):
        # The lip of the cut is eased off rather than left knife-sharp.
        def ring(extra):
            if shape["type"] == "hole":
                return circle(shape["radius"] * 0.8 + extra, 40)
            return outline_of(shape, grow=grow + extra)[0]
        cutters.append(loft("cut", [(ring(0), -depth), (ring(0), -EASE), (ring(EASE * 0.45), -EASE * 0.3),
                                    (ring(EASE), 0.0), (ring(EASE), 1.0)], at=at))
    else:
        cutters.append(prism("cut", outlines, -depth, 1.0, at=at))


for index, part in enumerate(body["parts"]):
    shape, lift = part["shape"], part["lift"]
    at = place(*part["at"])
    depth = part["depth"] if part["depth"] <= 0.06 else max(0.25, part["depth"] * HEIGHT)
    chamfer = min(max(part["chamfer"] * 1.5, 0.35), depth * 0.85, 1.4)
    recipe = part["material"]
    metal_kind = recipe.split()[0]
    if metal_kind == "spun" and shape["type"] not in ("disc", "knurled"):
        recipe = "satin" + recipe[4:]          # only round things are turned on a lathe
    seed = index if metal_kind in ("spun", "satin", "screw") else 0
    dome = None
    if depth > 0.06 and shape["type"] in ("disc", "rect", "knurled") and metal_kind not in ("glass", "void", "brushed", "leather"):
        half = shape["radius"] if shape["type"] != "rect" else min(shape["w"], shape["h"]) / 2
        if half <= 16:
            dome = round(DOME / max(half, 1.0), 3)
    if part["name"] and depth > 0.06 and metal_kind in ("glossy", "matte", "rubber", "paint") and shape["type"] in ("disc", "rect"):
        # Moulded buttons are pillowed: the top rolls over into the side in one soft curve.
        least = shape["radius"] if shape["type"] == "disc" else min(shape["w"], shape["h"]) / 2
        if least < 9:
            chamfer = min(depth * 0.85, least * 0.5, 1.3)
    kind = shape["type"]
    sunk = PRESS if (PRESSED and part["name"]) else 0.0

    if VARIANT == "bare" and part["name"] in body.get("movable", []):
        continue
    if kind == "hole":
        cut(None, at, 3.0, shape=shape)
        continue
    if part.get("seam") and lift == 0:
        cut(outline_of(shape), at, 0.35)
        continue
    thin = depth <= 0.06
    if thin and lift == 0 and kind == "rect" and min(shape["w"], shape["h"]) < 0.6:
        # A drawn line on the body: make it a real groove.
        cut(outline_of(shape), at, 0.35)
        continue

    if kind == "roller":
        # A ribbed wheel on an upright axle, mostly sunk into the body.
        length, radius = shape["length"], shape["radius"]
        teeth = max(24, int(radius * 5))
        gear = [(math.cos(i / (teeth * 4) * 2 * math.pi) * radius * (0.975 + 0.025 * math.cos(i * math.pi / 2)),
                 math.sin(i / (teeth * 4) * 2 * math.pi) * radius * (0.975 + 0.025 * math.cos(i * math.pi / 2))) for i in range(teeth * 4)]
        wheel = prism(part["name"] or "roller", [gear], -length / 2, length / 2)
        wheel.rotation_euler = (math.pi / 2, 0, 0)
        wheel.location = (at[0], at[1], -radius * 0.86 + lift)
        wheel.data.materials.append(material(recipe, seed))
        exposed = 2 * math.sqrt(radius * radius - (radius * 0.86) ** 2)
        cut([rounded(exposed + 0.8, length + 0.8, 0.8)], at, radius * 2)
        continue

    outlines = outline_of(shape)
    if not outlines:
        continue
    if thin:
        # A flat inlay: a label, a strip of rubber, the floor of a slot.
        obj = prism(part["name"] or f"inlay{index}", outlines, lift - 0.02, lift + depth, at=at)
    else:
        seat = RECESS if lift == 0 else 0.05
        obj = prism(part["name"] or f"part{index}", outlines, lift - seat, lift + depth - sunk, chamfer=chamfer, at=at)
    obj.data.materials.append(material(recipe, seed, dome))
    if part["name"] and not thin:
        # No two buttons sit quite alike.
        wobble = random.Random(index * 7919 + 13)
        obj.rotation_euler = (wobble.uniform(-0.012, 0.012), wobble.uniform(-0.012, 0.012), 0)
        obj.location.z += wobble.uniform(-0.05, 0.03)
    if not part.get("shadow", True):
        obj.visible_shadow = False
    if lift > 0 and not thin and part.get("well") is not None and kind in ("disc", "rect", "knurled"):
        # A part mounted on another part comes up through a hole in it: the dark gap round it shows.
        gap = prism(f"gap{index}", outline_of(shape, grow=max(0.3, part["well"] * 0.62)), lift - 0.02, lift + 0.035, at=at)
        gap.data.materials.append(material("matte 0.012 0.012 0.014 0.95"))
        gap.visible_shadow = False
    # The seat the part sits in: a real recess cut into the shell, a little wider than the part.
    if lift == 0 and not thin and kind in ("disc", "rect", "knurled"):
        margin = max(0.3, (part.get("well") or 0) * 0.62)
        cut(None, at, RECESS + 0.25, shape=shape, grow=margin)
    elif lift == 0 and thin and part.get("well") is not None and kind in ("disc", "rect"):
        cut(None, at, 0.3, shape=shape, grow=max(0.16, part["well"] * 0.45))
    elif lift == 0 and not thin and kind == "path" and part["name"]:
        # A shaped button: its socket is the same outline, a touch larger.
        for outline in outlines:
            xs, ys = [p[0] for p in outline], [p[1] for p in outline]
            cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
            half = max(1.0, min(max(xs) - min(xs), max(ys) - min(ys)) / 2)
            k = 1 + 0.2 / half
            cut([[(cx + (x - cx) * k, cy + (y - cy) * k) for x, y in outline]], at, RECESS)

# One cut at a time: a single joined cutter whose pieces overlap can swallow the whole shell.
for number, cutter in enumerate(cutters):
    cutter.hide_render = True
    cutter.display_type = "WIRE"
    boolean = shell.modifiers.new(f"seat{number}", "BOOLEAN")
    boolean.operation = "DIFFERENCE"
    boolean.object = cutter
    boolean.solver = os.environ.get("SOLVER", "EXACT")

# After cutting, the flat back is many long triangles. Without this their shading is smoothed together
# and the flat face comes out looking like crumpled silk.
split = shell.modifiers.new("crisp", "EDGE_SPLIT")
split.split_angle = math.radians(30)

# ------------------------------------------------------------------------------------------------ studio

world = bpy.data.worlds.new("studio")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.012, 0.012, 0.014, 1)
wn, wl = world.node_tree.nodes, world.node_tree.links
seen = wn.new("ShaderNodeLightPath")
room = wn.new("ShaderNodeMapRange")
ROOM = float(os.environ.get("ROOM", 26))      # how bright the room is that metal and gloss mirror
CARD = float(os.environ.get("CARD", 1.15))     # and the softbox in it
room.inputs["To Min"].default_value = 1.0; room.inputs["To Max"].default_value = ROOM
wl.new(seen.outputs["Is Glossy Ray"], room.inputs["Value"])
wl.new(room.outputs["Result"], wn["Background"].inputs["Strength"])
scene.world = world


def lamp(name, size, location, target, power, colour=(1, 1, 1)):
    data = bpy.data.lights.new(name, "AREA")
    data.shape = "RECTANGLE"
    data.size, data.size_y = size
    data.energy = power
    obj = bpy.data.objects.new(name, data)
    obj.location = location
    direction = [t - l for t, l in zip(target, location)]
    from mathutils import Vector
    obj.rotation_euler = Vector(direction).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(obj)
    # The lamps light the body but are not mirrored in it: no surface ever shows a white glare. The only
    # shine is the softbox card below, which is set separately and deliberately low.
    obj.visible_glossy = False
    return obj


KEY = float(os.environ.get("KEY", 1.05e6))
KEYSIZE = float(os.environ.get("KEYSIZE", 60))     # a smaller softbox throws crisper shadows under every part
vary = random.Random(sum(ord(c) for c in body["id"]))     # each camera was shot on a slightly different day
# The key: a big softbox above and to the left, close enough that its light falls away across the body.
lamp("key", (KEYSIZE * 1.27, KEYSIZE), (-190, 170, 235), (5, -8, 0), KEY * 1.75, (1.0, 0.98, 0.95))
# A weaker fill from the lower right so the shadow side never goes dead.
lamp("fill", (220, 160), (170, -110, 210), (0, 0, 0), KEY * 0.16, (0.93, 0.96, 1.0))
# A long strip along the top, to put a line of light on every edge that faces up.
lamp("strip", (260, 26), (0, 150, 46), (0, 30, 0), KEY * 0.10)
# And one down the left side, low and raking, for the edges that face the lamp.
lamp("rake", (26, 200), (-190, 0, 40), (-40, 0, 0), KEY * 0.07)

# What the camera's flat faces mirror: a card hanging behind the photographer, pale toward the lamp and
# falling to dark away from it. It shows only in reflections, so it shapes the shine and adds no light.
card_mesh = bpy.data.meshes.new("card")
card_mesh.from_pydata([(-260, -190, 0), (260, -190, 0), (260, 190, 0), (-260, 190, 0)], [], [(0, 3, 2, 1)])
card = bpy.data.objects.new("card", card_mesh)
card.location = (0, 0, 420)
scene.collection.objects.link(card)
cm = bpy.data.materials.new("card")
cm.use_nodes = True
cn, cl = cm.node_tree.nodes, cm.node_tree.links
cn.remove(cn["Principled BSDF"])
emission = cn.new("ShaderNodeEmission")
coords = cn.new("ShaderNodeTexCoord")
# A rectangular softbox with straight, slightly feathered edges, in an otherwise dim room: a highlight
# with a shape, that the belly of the body bends and the edges of parts cut.
mapping = cn.new("ShaderNodeMapping")
mapping.vector_type = "TEXTURE"
mapping.inputs["Location"].default_value = (float(os.environ.get("BOXX", -150)) + vary.uniform(-25, 25),
                                            float(os.environ.get("BOXY", 105)) + vary.uniform(-20, 20), 0)
mapping.inputs["Rotation"].default_value = (0, 0, math.radians(vary.uniform(-12, 6)))
mapping.inputs["Scale"].default_value = (float(os.environ.get("BOXW", 105)), float(os.environ.get("BOXH", 72)), 1)
cl.new(coords.outputs["Object"], mapping.inputs["Vector"])
size = cn.new("ShaderNodeVectorMath"); size.operation = "ABSOLUTE"
cl.new(mapping.outputs["Vector"], size.inputs[0])
axes = cn.new("ShaderNodeSeparateXYZ")
cl.new(size.outputs[0], axes.inputs[0])
inside = cn.new("ShaderNodeMath"); inside.operation = "MULTIPLY"
for slot, axis in enumerate(("X", "Y")):
    edge = cn.new("ShaderNodeMapRange"); edge.interpolation_type = "SMOOTHSTEP"
    edge.inputs["From Min"].default_value = 0.78; edge.inputs["From Max"].default_value = 1.0
    edge.inputs["To Min"].default_value = 1.0; edge.inputs["To Max"].default_value = 0.0
    cl.new(axes.outputs[axis], edge.inputs["Value"])
    cl.new(edge.outputs["Result"], inside.inputs[slot])
ramp = cn.new("ShaderNodeMapRange")
# Outside the softbox the card is exactly as dim as the room behind it, so it never shows as a dark patch.
ramp.inputs["To Min"].default_value = 0.012 * ROOM / CARD; ramp.inputs["To Max"].default_value = 1.0
cl.new(inside.outputs[0], ramp.inputs["Value"])
path = cn.new("ShaderNodeLightPath")
strength = cn.new("ShaderNodeMath"); strength.operation = "MULTIPLY"
strength.inputs[1].default_value = CARD
cl.new(path.outputs["Is Glossy Ray"], strength.inputs[0])
glow = cn.new("ShaderNodeMath"); glow.operation = "MULTIPLY"
cl.new(ramp.outputs["Result"], glow.inputs[0]); cl.new(strength.outputs[0], glow.inputs[1])
cl.new(glow.outputs[0], emission.inputs["Strength"])
cl.new(emission.outputs[0], cn["Material Output"].inputs["Surface"])
card.data.materials.append(cm)
card.visible_camera = False
card.visible_shadow = False

camera_data = bpy.data.cameras.new("lens")
# A long lens, not a flat projection: each point of a flat face then mirrors a different part of the
# studio, so shine falls away across the body, and parts near the edges show a sliver of their sides.
DISTANCE = float(os.environ.get("DISTANCE", 620))
camera_data.type = "PERSP"
camera_data.sensor_fit = "HORIZONTAL"
camera_data.angle = 2 * math.atan(W / 2 / DISTANCE)
camera_data.clip_start, camera_data.clip_end = 1, 2000
camera = bpy.data.objects.new("lens", camera_data)
camera.location = (0, 0, DISTANCE)
scene.collection.objects.link(camera)
scene.camera = camera

scene.render.engine = "CYCLES"
preferences = bpy.context.preferences.addons["cycles"].preferences
try:
    preferences.compute_device_type = "METAL"
    preferences.get_devices()
    for device in preferences.devices:
        device.use = True
    scene.cycles.device = "GPU"
except Exception as error:      # no GPU: the processor will do, slowly
    print("GPU unavailable:", error)
scene.cycles.samples = SAMPLES
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 6
if WIDTH_PX == 0 and "pixels" in body:              # 0: the size of the phone's own screen
    scene.render.resolution_x, scene.render.resolution_y = body["pixels"]
else:
    scene.render.resolution_x = WIDTH_PX or 2034
    scene.render.resolution_y = round((WIDTH_PX or 2034) * 100 / W)
scene.render.resolution_percentage = 100
scene.render.film_transparent = False
scene.view_settings.view_transform = os.environ.get("VIEW", "Filmic")
try:
    scene.view_settings.look = os.environ.get("LOOK", "Medium High Contrast")
except Exception:
    pass
scene.view_settings.exposure = float(os.environ.get("EXPOSURE", 0))
scene.render.image_settings.file_format = "PNG"
scene.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("rendered", OUT)
