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
GAME_FOLDER = "/levels/west_coast_usa/art/shapes/careerConvoy/casino_sign"
OUTPUT_FOLDER = os.path.join(ROOT, "client", GAME_FOLDER.lstrip("/"))
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"

WIDTH, HEIGHT, DEPTH = 9.0, 2.25, 0.12  # m; the picture has the same 4:1 shape
TEXTURE_WIDTH, TEXTURE_HEIGHT = 2048, 512
SUPERSAMPLING = 2  # drawn this many times larger, then scaled down (smooth edges)

FACE = "careerConvoy_casinoSign_face"
FRAME = "careerConvoy_casinoSign_frame"

NIGHT = (20, 14, 42)
ORANGE = (255, 128, 24)
GOLD = (255, 210, 63)
WARM = (255, 244, 200)

# the picture's layout in pixels
SUN_X, SUN_DISC, SUN_LONG, SUN_SHORT = 260, 98, 182, 150  # middle, disc radius, ray lengths
BULB_EDGE, BULB_RADIUS, BULB_STEP = 60, 9, 45  # bulb rows/columns from the edge, radius, about apart
TEXT_LEFT, TEXT_RIGHT = 520, TEXTURE_WIDTH - 90  # "CASINO" is centered between these


# == The picture ============================================================


def glow(layer, radius):
    """The layer with a soft halo of its own colors around it."""
    halo = layer.filter(ImageFilter.GaussianBlur(radius))
    combined = Image.alpha_composite(halo, halo)
    return Image.alpha_composite(combined, layer)


def draw_sun(width, height):
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    center_x, center_y = SUN_X * SUPERSAMPLING, height // 2
    disc = SUN_DISC * SUPERSAMPLING
    rays = 16
    for ray in range(rays):
        angle = 2 * math.pi * ray / rays
        long_ray = ray % 2 == 0
        reach = (SUN_LONG if long_ray else SUN_SHORT) * SUPERSAMPLING
        half = math.radians(7 if long_ray else 6)
        base = disc + 12 * SUPERSAMPLING
        points = [
            (center_x + math.cos(angle - half) * base, center_y + math.sin(angle - half) * base),
            (center_x + math.cos(angle) * reach, center_y + math.sin(angle) * reach),
            (center_x + math.cos(angle + half) * base, center_y + math.sin(angle + half) * base),
        ]
        draw.polygon(points, fill=ORANGE + (255,) if long_ray else GOLD + (255,))
    # the disc: rings from orange outside to almost white inside
    steps = 40
    for step in range(steps):
        share = step / (steps - 1)
        radius = disc * (1 - 0.85 * share)
        color = tuple(int(ORANGE[channel] + (WARM[channel] - ORANGE[channel]) * share) for channel in range(3))
        draw.ellipse((center_x - radius, center_y - radius, center_x + radius, center_y + radius), fill=color + (255,))
    return glow(layer, 18 * SUPERSAMPLING)


def draw_text(width, height):
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    font = ImageFont.truetype(FONT, 300 * SUPERSAMPLING)
    text = "CASINO"
    left, right = TEXT_LEFT * SUPERSAMPLING, TEXT_RIGHT * SUPERSAMPLING
    box = draw.textbbox((0, 0), text, font=font)
    text_width, text_height = box[2] - box[0], box[3] - box[1]
    text_x = left + (right - left - text_width) / 2 - box[0]
    text_y = (height - text_height) / 2 - box[1]
    draw.text((text_x, text_y), text, font=font, fill=GOLD + (255,), stroke_width=6 * SUPERSAMPLING, stroke_fill=ORANGE + (255,))
    return glow(layer, 14 * SUPERSAMPLING)


def bulbs():
    """The marquee bulbs (pixels), once around the sign clockwise from the top left corner."""
    left, right, top, bottom = BULB_EDGE, TEXTURE_WIDTH - BULB_EDGE, BULB_EDGE - 14, TEXTURE_HEIGHT - BULB_EDGE + 14
    across = round((right - left) / BULB_STEP)
    down = round((bottom - top) / BULB_STEP)
    positions = []
    for number in range(across):
        positions.append((left + (right - left) * number / across, top))
    for number in range(down):
        positions.append((right, top + (bottom - top) * number / down))
    for number in range(across):
        positions.append((right - (right - left) * number / across, bottom))
    for number in range(down):
        positions.append((left, bottom - (bottom - top) * number / down))
    return positions


def draw_frame(width, height):
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    margin = 18 * SUPERSAMPLING
    draw.rounded_rectangle((margin, margin, width - margin, height - margin), radius=36 * SUPERSAMPLING, outline=ORANGE + (255,), width=10 * SUPERSAMPLING)
    # marquee bulbs all around
    radius = BULB_RADIUS * SUPERSAMPLING
    for bulb_x, bulb_y in bulbs():
        bulb_x, bulb_y = bulb_x * SUPERSAMPLING, bulb_y * SUPERSAMPLING
        draw.ellipse((bulb_x - radius, bulb_y - radius, bulb_x + radius, bulb_y + radius), fill=WARM + (255,))
    return glow(layer, 8 * SUPERSAMPLING)


def make_picture():
    width, height = TEXTURE_WIDTH * SUPERSAMPLING, TEXTURE_HEIGHT * SUPERSAMPLING
    picture = Image.new("RGBA", (width, height), NIGHT + (255,))
    # a slightly lighter middle
    shade = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    ImageDraw.Draw(shade).ellipse((-width * 0.1, -height * 0.6, width * 1.1, height * 1.6), fill=(60, 30, 90, 90))
    picture = Image.alpha_composite(picture, shade.filter(ImageFilter.GaussianBlur(120 * SUPERSAMPLING)))
    for layer in (draw_frame(width, height), draw_sun(width, height), draw_text(width, height)):
        picture = Image.alpha_composite(picture, layer)
    picture = picture.resize((TEXTURE_WIDTH, TEXTURE_HEIGHT), Image.LANCZOS).convert("RGB")
    buffer = io.BytesIO()
    picture.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue()


# == The lights' layout =====================================================


def to_sign(pixel_x, pixel_y):
    """Pixels of the picture -> m on the sign's front: right and up from its middle, as seen
    from the front."""
    return [round((pixel_x / TEXTURE_WIDTH - 0.5) * WIDTH, 4), round((0.5 - pixel_y / TEXTURE_HEIGHT) * HEIGHT, 4)]


def make_layout():
    """Where signLights.lua draws (m on the sign's front, see to_sign):
    size [width, height, depth]; bulbs: the bulbs in order around the sign, bulbRadius."""
    return {
        "size": [WIDTH, HEIGHT, DEPTH],
        "bulbs": [to_sign(pixel_x, pixel_y) for pixel_x, pixel_y in bulbs()],
        "bulbRadius": round(BULB_RADIUS * WIDTH / TEXTURE_WIDTH, 4),
    }


# == The model ==============================================================


def box_faces():
    """The six sides as (material, normal, 4 corners counter-clockwise seen from outside, texture points)."""
    half_width, half_depth, half_height = WIDTH / 2, DEPTH / 2, HEIGHT / 2
    faces = []
    for axis in range(3):
        for sign in (1, -1):
            normal = [0, 0, 0]
            normal[axis] = sign
            # the two other axes span the side
            u_axis, v_axis = [other_axis for other_axis in range(3) if other_axis != axis]
            half = (half_width, half_depth, half_height)
            corners = []
            for corner_u, corner_v in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                corner = [0.0, 0.0, 0.0]
                corner[axis] = sign * half[axis]
                corner[u_axis] = corner_u * half[u_axis]
                corner[v_axis] = corner_v * half[v_axis]
                corners.append(corner)
            if dot(cross(sub(corners[1], corners[0]), sub(corners[2], corners[0])), normal) < 0:
                corners.reverse()
            if axis == 1 and sign == 1:
                # the front: seen from +Y the viewer's right is -X; the picture's left is at +X
                texture_points = [(0.5 - corner[0] / WIDTH, 0.5 + corner[2] / HEIGHT) for corner in corners]
                faces.append((FACE, normal, corners, texture_points))
            else:
                faces.append((FRAME, normal, corners, [(0, 0)] * 4))
    return faces


def sub(first, second):
    return [first[axis] - second[axis] for axis in range(3)]


def cross(first, second):
    return [first[1] * second[2] - first[2] * second[1], first[2] * second[0] - first[0] * second[2], first[0] * second[1] - first[1] * second[0]]


def dot(first, second):
    return sum(first[axis] * second[axis] for axis in range(3))


def number_list(values):
    return " ".join("%g" % value for value in values)


def make_model():
    faces = box_faces()
    positions, normals, texture_points = [], [], []
    triangle_corners = {FACE: [], FRAME: []}
    for material, normal, corners, face_texture_points in faces:
        first = len(positions)
        for corner, texture_point in zip(corners, face_texture_points):
            positions.append(corner)
            normals.append(normal)
            texture_points.append(texture_point)
        for one, two, three in ((0, 1, 2), (0, 2, 3)):
            triangle_corners[material] += [first + one, first + two, first + three]

    def triangles(material):
        indices = " ".join("%d %d %d" % (index, index, index) for index in triangle_corners[material])
        return (
            '<triangles material="%s" count="%d">'
            '<input semantic="VERTEX" source="#casinoSign-vertices" offset="0"/>'
            '<input semantic="NORMAL" source="#casinoSign-normals" offset="1"/>'
            '<input semantic="TEXCOORD" source="#casinoSign-uvs" offset="2" set="0"/>'
            "<p>%s</p></triangles>" % (material, len(triangle_corners[material]) // 3, indices)
        )

    def source(name, values, parameters):
        flat = [value for item in values for value in item]
        accessor = "".join('<param name="%s" type="float"/>' % parameter for parameter in parameters)
        return (
            '<source id="casinoSign-%s"><float_array id="casinoSign-%s-array" count="%d">%s</float_array>'
            '<technique_common><accessor source="#casinoSign-%s-array" count="%d" stride="%d">%s'
            "</accessor></technique_common></source>"
            % (name, name, len(flat), number_list(flat), name, len(values), len(parameters), accessor)
        )

    def effect(material, color):
        return (
            '<effect id="%s-effect"><profile_COMMON><technique sid="common"><lambert>'
            '<diffuse><color sid="diffuse">%s 1</color></diffuse>'
            "</lambert></technique></profile_COMMON></effect>" % (material, number_list(color))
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
            source("uvs", texture_points, "ST"),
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
    with open(os.path.join(OUTPUT_FOLDER, name), "wb" if isinstance(data, bytes) else "w") as file:
        file.write(data)


if __name__ == "__main__":
    os.makedirs(OUTPUT_FOLDER, exist_ok=True)
    picture = make_picture()
    model = make_model()
    stem = "casino_sign_" + hashlib.sha256(picture + model.encode()).hexdigest()[:8]
    for old in glob.glob(os.path.join(OUTPUT_FOLDER, "casino_sign*")):
        os.remove(old)
    write(stem + ".png", picture)
    write(stem + ".dae", model)
    write("main.materials.json", make_materials(GAME_FOLDER + "/" + stem + ".png"))
    sign = {"shape": GAME_FOLDER + "/" + stem + ".dae"}
    sign.update(make_layout())
    write("casino_sign.json", json.dumps(sign) + "\n")
    print("written to " + os.path.relpath(OUTPUT_FOLDER, ROOT) + " (" + stem + ")")
