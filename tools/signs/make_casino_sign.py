#!/usr/bin/env python3
"""Makes the casino sign: its picture, its 3D model and its material.

The sign is a flat box (WIDTH x DEPTH x HEIGHT m) with the picture on its front (+Y) and a
dark frame on the other sides. buildingSigns.lua places it on the building.

Writes to client/levels/west_coast_usa/art/shapes/careerConvoy/casino_sign/:
  casino_sign_<id>.png     the picture: a sun and "CASINO" with marquee bulbs (glows at night)
  casino_sign_<id>.dae     the model (Collada; base00 > start01 > casinoSign2, no collision)
  main.materials.json      the two materials; the game loads it with the map
  casino_sign.json         the model's path and where its lights are, read by buildingSigns.lua
                           and signLights.lua (see make_layout)

<id> comes from the content: a changed sign gets new file names. The game keeps converted
models and pictures in its cache under their old names and would otherwise go on showing an
old sign after an update. Files of an older sign are removed.

Needs python3 with Pillow and the DejaVu Sans Bold font. Run: python3 tools/signs/make_casino_sign.py
"""
import glob
import hashlib
import io
import json
import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
GAME_DIR = "/levels/west_coast_usa/art/shapes/careerConvoy/casino_sign"
OUT = os.path.join(ROOT, "client", GAME_DIR.lstrip("/"))
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"

WIDTH, HEIGHT, DEPTH = 9.0, 2.25, 0.12  # m; the picture has the same 4:1 shape
TEX_W, TEX_H = 2048, 512
SS = 2  # drawn this many times larger, then scaled down (smooth edges)

FACE = "careerConvoy_casinoSign_face"
FRAME = "careerConvoy_casinoSign_frame"

NIGHT = (20, 14, 42)
ORANGE = (255, 128, 24)
GOLD = (255, 210, 63)
WARM = (255, 244, 200)

# the picture's layout in pixels
SUN_X, SUN_DISC, SUN_LONG, SUN_SHORT = 260, 98, 182, 150  # middle, disc radius, ray lengths
BULB_EDGE, BULB_R, BULB_STEP = 60, 9, 45  # bulb rows/columns from the edge, radius, about apart
TEXT_LEFT, TEXT_RIGHT = 520, TEX_W - 90  # "CASINO" is centered between these


# == The picture ============================================================


def glow(layer, radius):
    """The layer with a soft halo of its own colors around it."""
    halo = layer.filter(ImageFilter.GaussianBlur(radius))
    out = Image.alpha_composite(halo, halo)
    return Image.alpha_composite(out, layer)


def draw_sun(w, h):
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    cx, cy = SUN_X * SS, h // 2
    disc = SUN_DISC * SS
    rays = 16
    for i in range(rays):
        a = 2 * math.pi * i / rays
        long_ray = i % 2 == 0
        reach = (SUN_LONG if long_ray else SUN_SHORT) * SS
        half = math.radians(7 if long_ray else 6)
        base = disc + 12 * SS
        pts = [
            (cx + math.cos(a - half) * base, cy + math.sin(a - half) * base),
            (cx + math.cos(a) * reach, cy + math.sin(a) * reach),
            (cx + math.cos(a + half) * base, cy + math.sin(a + half) * base),
        ]
        d.polygon(pts, fill=ORANGE + (255,) if long_ray else GOLD + (255,))
    # the disc: rings from orange outside to almost white inside
    steps = 40
    for s in range(steps):
        t = s / (steps - 1)
        r = disc * (1 - 0.85 * t)
        c = tuple(int(ORANGE[k] + (WARM[k] - ORANGE[k]) * t) for k in range(3))
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=c + (255,))
    return glow(layer, 18 * SS)


def draw_text(w, h):
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    font = ImageFont.truetype(FONT, 300 * SS)
    text = "CASINO"
    left, right = TEXT_LEFT * SS, TEXT_RIGHT * SS
    box = d.textbbox((0, 0), text, font=font)
    tw, th = box[2] - box[0], box[3] - box[1]
    x = left + (right - left - tw) / 2 - box[0]
    y = (h - th) / 2 - box[1]
    d.text((x, y), text, font=font, fill=GOLD + (255,), stroke_width=6 * SS, stroke_fill=ORANGE + (255,))
    ink = d.textbbox((x, y), text, font=font)
    return glow(layer, 14 * SS), [v / SS for v in ink]


def bulbs():
    """The marquee bulbs (pixels), once around the sign clockwise from the top left corner."""
    left, right, top, bottom = BULB_EDGE, TEX_W - BULB_EDGE, BULB_EDGE - 14, TEX_H - BULB_EDGE + 14
    across = round((right - left) / BULB_STEP)
    down = round((bottom - top) / BULB_STEP)
    out = []
    for i in range(across):
        out.append((left + (right - left) * i / across, top))
    for i in range(down):
        out.append((right, top + (bottom - top) * i / down))
    for i in range(across):
        out.append((right - (right - left) * i / across, bottom))
    for i in range(down):
        out.append((left, bottom - (bottom - top) * i / down))
    return out


def draw_frame(w, h):
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    m = 18 * SS
    d.rounded_rectangle((m, m, w - m, h - m), radius=36 * SS, outline=ORANGE + (255,), width=10 * SS)
    # marquee bulbs all around
    r = BULB_R * SS
    for x, y in bulbs():
        x, y = x * SS, y * SS
        d.ellipse((x - r, y - r, x + r, y + r), fill=WARM + (255,))
    return glow(layer, 8 * SS)


def make_picture():
    w, h = TEX_W * SS, TEX_H * SS
    img = Image.new("RGBA", (w, h), NIGHT + (255,))
    # a slightly lighter middle
    shade = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(shade).ellipse((-w * 0.1, -h * 0.6, w * 1.1, h * 1.6), fill=(60, 30, 90, 90))
    img = Image.alpha_composite(img, shade.filter(ImageFilter.GaussianBlur(120 * SS)))
    text, ink = draw_text(w, h)
    for layer in (draw_frame(w, h), draw_sun(w, h), text):
        img = Image.alpha_composite(img, layer)
    img = img.resize((TEX_W, TEX_H), Image.LANCZOS).convert("RGB")
    out = io.BytesIO()
    img.save(out, format="PNG", optimize=True)
    return out.getvalue(), ink


# == The lights' layout =====================================================


def to_sign(x, y):
    """Pixels of the picture -> m on the sign's front: right and up from its middle, as seen
    from the front."""
    return [round((x / TEX_W - 0.5) * WIDTH, 4), round((0.5 - y / TEX_H) * HEIGHT, 4)]


def make_layout(ink):
    """Where signLights.lua draws (m on the sign's front, see to_sign):
    size [width, height, depth]; bulbs: the bulbs in order around the sign, bulbRadius;
    sun: [middle, disc radius, ray length]; text: [lower left, upper right] of "CASINO"."""
    scale = WIDTH / TEX_W
    return {
        "size": [WIDTH, HEIGHT, DEPTH],
        "bulbs": [to_sign(x, y) for x, y in bulbs()],
        "bulbRadius": round(BULB_R * scale, 4),
        "sun": [to_sign(SUN_X, TEX_H / 2), round(SUN_DISC * scale, 4), round(SUN_LONG * scale, 4)],
        "text": [to_sign(ink[0], ink[3]), to_sign(ink[2], ink[1])],
    }


# == The model ==============================================================


def box_faces():
    """The six sides as (material, normal, 4 corners counter-clockwise seen from outside, uvs)."""
    x, y, z = WIDTH / 2, DEPTH / 2, HEIGHT / 2
    faces = []
    for axis in range(3):
        for sign in (1, -1):
            n = [0, 0, 0]
            n[axis] = sign
            # the two other axes span the side
            u_axis, v_axis = [a for a in range(3) if a != axis]
            half = (x, y, z)
            corners = []
            for cu, cv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = [0.0, 0.0, 0.0]
                p[axis] = sign * half[axis]
                p[u_axis] = cu * half[u_axis]
                p[v_axis] = cv * half[v_axis]
                corners.append(p)
            if dot(cross(sub(corners[1], corners[0]), sub(corners[2], corners[0])), n) < 0:
                corners.reverse()
            if axis == 1 and sign == 1:
                # the front: seen from +Y the viewer's right is -X; the picture's left is at +X
                uvs = [(0.5 - p[0] / WIDTH, 0.5 + p[2] / HEIGHT) for p in corners]
                faces.append((FACE, n, corners, uvs))
            else:
                faces.append((FRAME, n, corners, [(0, 0)] * 4))
    return faces


def sub(a, b):
    return [a[i] - b[i] for i in range(3)]


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def dot(a, b):
    return sum(a[i] * b[i] for i in range(3))


def fmt(values):
    return " ".join("%g" % v for v in values)


def make_model():
    faces = box_faces()
    positions, normals, uvs = [], [], []
    tris = {FACE: [], FRAME: []}
    for mat, n, corners, face_uvs in faces:
        first = len(positions)
        for p, uv in zip(corners, face_uvs):
            positions.append(p)
            normals.append(n)
            uvs.append(uv)
        for a, b, c in ((0, 1, 2), (0, 2, 3)):
            tris[mat] += [first + a, first + b, first + c]

    def triangles(mat):
        idx = " ".join("%d %d %d" % (i, i, i) for i in tris[mat])
        return (
            '<triangles material="%s" count="%d">'
            '<input semantic="VERTEX" source="#casinoSign-vertices" offset="0"/>'
            '<input semantic="NORMAL" source="#casinoSign-normals" offset="1"/>'
            '<input semantic="TEXCOORD" source="#casinoSign-uvs" offset="2" set="0"/>'
            "<p>%s</p></triangles>" % (mat, len(tris[mat]) // 3, idx)
        )

    def source(name, values, params):
        flat = [v for item in values for v in item]
        accessor = "".join('<param name="%s" type="float"/>' % p for p in params)
        return (
            '<source id="casinoSign-%s"><float_array id="casinoSign-%s-array" count="%d">%s</float_array>'
            '<technique_common><accessor source="#casinoSign-%s-array" count="%d" stride="%d">%s'
            "</accessor></technique_common></source>"
            % (name, name, len(flat), fmt(flat), name, len(values), len(params), accessor)
        )

    def effect(mat, color):
        return (
            '<effect id="%s-effect"><profile_COMMON><technique sid="common"><lambert>'
            '<diffuse><color sid="diffuse">%s 1</color></diffuse>'
            "</lambert></technique></profile_COMMON></effect>" % (mat, fmt(color))
        )

    dae = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">'
        '<asset><unit name="meter" meter="1"/><up_axis>Z_UP</up_axis></asset>'
        "<library_effects>%s%s</library_effects>"
        "<library_materials>"
        '<material id="%s" name="%s"><instance_effect url="#%s-effect"/></material>'
        '<material id="%s" name="%s"><instance_effect url="#%s-effect"/></material>'
        "</library_materials>"
        '<library_geometries><geometry id="casinoSign-mesh" name="casinoSign"><mesh>%s%s%s'
        '<vertices id="casinoSign-vertices"><input semantic="POSITION" source="#casinoSign-positions"/></vertices>'
        "%s%s</mesh></geometry></library_geometries>"
        '<library_visual_scenes><visual_scene id="Scene" name="Scene">'
        '<node id="base00" name="base00"><node id="start01" name="start01">'
        '<node id="casinoSign2" name="casinoSign2">'
        '<instance_geometry url="#casinoSign-mesh"><bind_material><technique_common>'
        '<instance_material symbol="%s" target="#%s"/><instance_material symbol="%s" target="#%s"/>'
        "</technique_common></bind_material></instance_geometry>"
        "</node></node></node></visual_scene></library_visual_scenes>"
        '<scene><instance_visual_scene url="#Scene"/></scene></COLLADA>\n'
        % (
            effect(FACE, (1, 1, 1)),
            effect(FRAME, (0.08, 0.07, 0.1)),
            FACE,
            FACE,
            FACE,
            FRAME,
            FRAME,
            FRAME,
            source("positions", positions, "XYZ"),
            source("normals", normals, "XYZ"),
            source("uvs", uvs, "ST"),
            triangles(FACE),
            triangles(FRAME),
            FACE,
            FACE,
            FRAME,
            FRAME,
        )
    )
    return dae


# == The materials ==========================================================


def make_materials(picture):
    materials = {
        FACE: {
            "name": FACE,
            "mapTo": FACE,
            "class": "Material",
            "persistentId": "6f0f2a3e-5b7d-4c1e-9a43-2c8e1d7b5f01",
            "version": 1.5,
            "Stages": [
                {
                    "baseColorMap": picture,
                    "emissiveMap": picture,
                    "emissiveFactor": [1, 1, 1],
                    "roughnessFactor": 0.6,
                    "metallicFactor": 0,
                    "useAnisotropic": True,
                },
                {},
                {},
                {},
            ],
        },
        FRAME: {
            "name": FRAME,
            "mapTo": FRAME,
            "class": "Material",
            "persistentId": "b3c9e0d4-1f2a-4e8b-8d6c-7a5e4f3b2c02",
            "version": 1.5,
            "Stages": [
                {"baseColorFactor": [0.08, 0.07, 0.1, 1], "roughnessFactor": 0.4, "metallicFactor": 0.8},
                {},
                {},
                {},
            ],
        },
    }
    return json.dumps(materials, indent=2) + "\n"


def write(name, data):
    with open(os.path.join(OUT, name), "wb" if isinstance(data, bytes) else "w") as f:
        f.write(data)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    picture, ink = make_picture()
    model = make_model()
    stem = "casino_sign_" + hashlib.sha256(picture + model.encode()).hexdigest()[:8]
    for old in glob.glob(os.path.join(OUT, "casino_sign*")):
        os.remove(old)
    write(stem + ".png", picture)
    write(stem + ".dae", model)
    write("main.materials.json", make_materials(GAME_DIR + "/" + stem + ".png"))
    sign = {"shape": GAME_DIR + "/" + stem + ".dae"}
    sign.update(make_layout(ink))
    write("casino_sign.json", json.dumps(sign) + "\n")
    print("written to " + os.path.relpath(OUT, ROOT) + " (" + stem + ")")
