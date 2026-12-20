#!/usr/bin/env python3
"""Makes the casino's posters on the billboard south of it: its picture, its 3D model and its
material.

The billboard (two faces in a V, on the map's billboard_structure2 south of the casino) gets a
poster in front of each face, over the ad: "CASINO" and a big arrow that turns towards the way
in, to the left on the west face ("Shocking Performance"), to the right on the east face ("Feline
Racerz"). The arrow blinks: the poster shows it dark, and a second model, only the arrows,
lies on it and glows; signLights.lua shows and hides that one in turns. Both models are in m
from the billboard's own place (BILLBOARD); buildingSigns.lua puts them there, unturned.

Writes to client/levels/west_coast_usa/art/shapes/careerConvoy/casino_billboard/:
  casino_billboard_<id>.png          the picture: both posters, the left-turn one on top
  casino_billboard_<id>.dae          the posters (Collada; base00 > start01 > casinoBillboard2,
                                     no collision)
  casino_billboard_<id>_arrows.dae   the glowing arrows (casinoBillboardArrows2)
  main.materials.json                the two materials; the game loads it with the map
  casino_billboard.json              the posters' model path, read by buildingSigns.lua
  casino_billboard_arrows.json       the arrows' model path and blink: true, read by
                                     buildingSigns.lua and signLights.lua

<id> comes from the content, like the casino sign's (see make_casino_sign.py).

Needs python3 with Pillow. Run: python3 tools/signs/make_casino_billboard.py
"""
import io
import json
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)
import game_models  # noqa: E402  (tools/game_models.py)
from make_casino_sign import GOLD, NIGHT, ORANGE, WARM, glow  # noqa: E402  (the casino sign's look)

GAME_FOLDER = "/levels/west_coast_usa/art/shapes/careerConvoy/casino_billboard"
OUTPUT_FOLDER = os.path.join(ROOT, "client", GAME_FOLDER.lstrip("/"))

# where the map's billboard stands (its billboard_structure2) and its two ad faces, from the
# map's billboards.dae: the poster's bottom left and bottom right corner (seen from the front),
# and the height of the bottom and the top edge; all in the map's m
BILLBOARD = (-516.104, 173.573, 99.438)
FACES = {
    "left": ((-519.432, 186.04), (-515.823, 174.285)),  # the west face, the arrow turns left
    "right": ((-513.869, 174.387), (-510.336, 186.165)),  # the east face, the arrow turns right
}
BOTTOM, TOP = 107.036, 113.184
AHEAD = 0.03  # m in front of the ad
ARROW_AHEAD = 0.05  # m in front of the ad: the glowing arrow, on the poster

POSTER_WIDTH, POSTER_HEIGHT = 2048, 1024  # pixels of one poster; both are 2:1 like the faces
SUPERSAMPLING = 2  # drawn this many times larger, then scaled down (smooth edges)

FACE = "careerConvoy_casinoBillboard_face"
ARROW = "careerConvoy_casinoBillboard_arrow"
ARROW_LIT = (1, 0.93, 0.7)  # the glowing arrow, like the casino sign's bulbs
ARROW_DARK = (70, 52, 92)  # the arrow printed on the poster, seen while the glowing one is off

# the left-turn poster's layout in pixels (the right-turn one is its mirror image, the text not)
ARROW_STEM_X, ARROW_BOTTOM, ARROW_BEND_Y = 700, 880, 600  # the stem going up, where it bends
ARROW_WIDTH, ARROW_RADIUS = 160, 200  # the arrow's thickness, the radius of its bend (middle line)
ARROW_HEAD_BASE_X, ARROW_TIP_X, ARROW_HEAD_HALF = 360, 120, 200  # the head: base, tip, half its height
TEXT_LEFT, TEXT_RIGHT = 960, 1930  # "CASINO" is centered between these
BORDER, BULB_RADIUS, BULB_STEP = 44, 11, 64  # the frame's distance from the edge, its bulbs


# == The picture ============================================================


def scaled(value):
    return value * SUPERSAMPLING


def arrow_outline(turn, steps=12):
    """The arrow's outline in pixels of the poster: up the stem, a quarter circle, then to the
    head; turning "left", or its mirror image for "right"."""
    half = ARROW_WIDTH / 2
    bend_x, top_y = ARROW_STEM_X - ARROW_RADIUS, ARROW_BEND_Y - ARROW_RADIUS
    outline = [(ARROW_STEM_X + half, ARROW_BOTTOM)]
    for step in range(steps + 1):
        angle = -math.pi / 2 * step / steps
        outline.append((bend_x + (ARROW_RADIUS + half) * math.cos(angle), ARROW_BEND_Y + (ARROW_RADIUS + half) * math.sin(angle)))
    outline += [
        (ARROW_HEAD_BASE_X, top_y - half),
        (ARROW_HEAD_BASE_X, top_y - ARROW_HEAD_HALF),
        (ARROW_TIP_X, top_y),
        (ARROW_HEAD_BASE_X, top_y + ARROW_HEAD_HALF),
        (ARROW_HEAD_BASE_X, top_y + half),
    ]
    for step in range(steps + 1):
        angle = -math.pi / 2 * (steps - step) / steps
        outline.append((bend_x + (ARROW_RADIUS - half) * math.cos(angle), ARROW_BEND_Y + (ARROW_RADIUS - half) * math.sin(angle)))
    outline.append((ARROW_STEM_X - half, ARROW_BOTTOM))
    if turn == "right":
        outline = [(POSTER_WIDTH - pixel_x, pixel_y) for pixel_x, pixel_y in outline]
    return outline


def draw_arrow(width, height, turn):
    """The arrow printed on the poster: dark, the glowing one lies on it."""
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    ImageDraw.Draw(layer).polygon([(scaled(pixel_x), scaled(pixel_y)) for pixel_x, pixel_y in arrow_outline(turn)], fill=ARROW_DARK + (255,))
    return layer


def draw_text(width, height, left, right):
    """"CASINO" as big as fits between `left` and `right` (pixels of the poster)."""
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    text, room = "CASINO", scaled(right - left)
    size = scaled(330)
    while True:
        font = game_models.font("sans", size)
        box = draw.textbbox((0, 0), text, font=font)
        if box[2] - box[0] <= room or size < scaled(40):
            break
        size -= scaled(10)
    text_width, text_height = box[2] - box[0], box[3] - box[1]
    text_x = scaled(left) + (room - text_width) / 2 - box[0]
    text_y = (height - text_height) / 2 - box[1]
    draw.text((text_x, text_y), text, font=font, fill=GOLD + (255,), stroke_width=scaled(7), stroke_fill=ORANGE + (255,))
    return glow(layer, scaled(14))


def draw_frame(width, height):
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    edge = scaled(BORDER)
    draw.rounded_rectangle((scaled(18), scaled(18), width - scaled(18), height - scaled(18)), radius=scaled(40), outline=ORANGE + (255,), width=scaled(12))
    radius = scaled(BULB_RADIUS)
    left, right, top, bottom = edge, width - edge, edge, height - edge
    across = round((right - left) / scaled(BULB_STEP))
    down = round((bottom - top) / scaled(BULB_STEP))
    places = [(left + (right - left) * step / across, row) for step in range(across + 1) for row in (top, bottom)]
    places += [(column, top + (bottom - top) * step / down) for step in range(1, down) for column in (left, right)]
    for bulb_x, bulb_y in places:
        draw.ellipse((bulb_x - radius, bulb_y - radius, bulb_x + radius, bulb_y + radius), fill=WARM + (255,))
    return glow(layer, scaled(8))


def draw_poster(turn):
    """One poster, the arrow turning `turn` ("left" or "right")."""
    width, height = scaled(POSTER_WIDTH), scaled(POSTER_HEIGHT)
    poster = Image.new("RGBA", (width, height), NIGHT + (255,))
    shade = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    ImageDraw.Draw(shade).ellipse((-width * 0.1, -height * 0.4, width * 1.1, height * 1.4), fill=(60, 30, 90, 90))
    poster = Image.alpha_composite(poster, shade.filter(ImageFilter.GaussianBlur(scaled(120))))
    text_left, text_right = TEXT_LEFT, TEXT_RIGHT
    if turn == "right":
        text_left, text_right = POSTER_WIDTH - TEXT_RIGHT, POSTER_WIDTH - TEXT_LEFT
    for layer in (draw_frame(width, height), draw_arrow(width, height, turn), draw_text(width, height, text_left, text_right)):
        poster = Image.alpha_composite(poster, layer)
    return poster.resize((POSTER_WIDTH, POSTER_HEIGHT), Image.LANCZOS).convert("RGB")


def make_picture():
    """Both posters, the left-turn one on top."""
    picture = Image.new("RGB", (POSTER_WIDTH, 2 * POSTER_HEIGHT))
    picture.paste(draw_poster("left"), (0, 0))
    picture.paste(draw_poster("right"), (0, POSTER_HEIGHT))
    buffer = io.BytesIO()
    picture.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue()


# == The model ==============================================================


def on_face(left, right, pixel_x, pixel_y, ahead):
    """The point of a face at pixel (pixel_x, pixel_y) of its poster, `ahead` m in front of the
    ad, in m from the billboard's place."""
    across, upward = pixel_x / POSTER_WIDTH, 1 - pixel_y / POSTER_HEIGHT
    along = (right[0] - left[0], right[1] - left[1], 0)
    out = game_models.normalized(game_models.cross(along, (0, 0, 1)))
    point = (left[0] + along[0] * across, left[1] + along[1] * across, BOTTOM + (TOP - BOTTOM) * upward)
    return game_models.add(game_models.subtract(point, BILLBOARD), game_models.scaled(out, ahead))


def make_model():
    faces = []
    for turn, (left, right) in FACES.items():
        # the picture's half: the left-turn poster on top (texture v 0.5 .. 1)
        low = 0.5 if turn == "left" else 0.0
        texture_corners = [(0, low), (1, low), (1, low + 0.5), (0, low + 0.5)]
        along = (right[0] - left[0], right[1] - left[1], 0)
        center = on_face(left, right, POSTER_WIDTH / 2, POSTER_HEIGHT / 2, AHEAD)
        width = (along[0] ** 2 + along[1] ** 2) ** 0.5
        game_models.panel(faces, FACE, texture_corners, center, along, (0, 0, 1), width, TOP - BOTTOM)
    return game_models.model("casinoBillboard", "casinoBillboard2", faces, [(FACE, (1, 1, 1))])


def make_arrows_model():
    """The glowing arrows, on the arrows of both posters."""
    faces = []
    for turn, (left, right) in FACES.items():
        out = game_models.normalized(game_models.cross((right[0] - left[0], right[1] - left[1], 0), (0, 0, 1)))
        # counter-clockwise seen from the front: the picture's y runs down
        outline = [(pixel_x, -pixel_y) for pixel_x, pixel_y in arrow_outline(turn)]
        if sum(first[0] * second[1] - second[0] * first[1] for first, second in zip(outline, outline[1:] + outline[:1])) < 0:
            outline.reverse()
        for triangle in game_models.triangulate(outline):
            corners = [on_face(left, right, outline[index][0], -outline[index][1], ARROW_AHEAD) for index in triangle]
            game_models.add_face(faces, ARROW, corners, [out] * 3, [(0, 0)] * 3)
    return game_models.model("casinoBillboardArrows", "casinoBillboardArrows2", faces, [(ARROW, ARROW_LIT)])


# == The material ===========================================================


def make_materials(picture):
    face_stage = {
        "baseColorMap": picture,
        "emissiveMap": picture,
        "emissiveFactor": [0.6, 0.6, 0.6],
        "roughnessFactor": 0.6,
        "metallicFactor": 0,
        "useAnisotropic": True,
    }
    arrow_stage = {"baseColorFactor": list(ARROW_LIT) + [1], "emissiveFactor": list(ARROW_LIT), "roughnessFactor": 0.5, "metallicFactor": 0}
    materials = {
        FACE: game_models.material(FACE, "4e8a1c2f-7b3d-4f9e-a5c6-1d2e3f4a5b03", face_stage),
        ARROW: game_models.material(ARROW, "9d2b6e41-3c7a-4b58-8e1f-0a6c5d4b3e04", arrow_stage),
    }
    return json.dumps(materials, indent=2) + "\n"


if __name__ == "__main__":
    picture = make_picture()
    model, arrows = make_model(), make_arrows_model()
    stem = game_models.new_files(OUTPUT_FOLDER, "casino_billboard", [picture, model.encode(), arrows.encode()])
    game_models.write(OUTPUT_FOLDER, stem + ".png", picture)
    game_models.write(OUTPUT_FOLDER, stem + ".dae", model)
    game_models.write(OUTPUT_FOLDER, stem + "_arrows.dae", arrows)
    game_models.write(OUTPUT_FOLDER, "main.materials.json", make_materials(GAME_FOLDER + "/" + stem + ".png"))
    game_models.write(OUTPUT_FOLDER, "casino_billboard.json", json.dumps({"shape": GAME_FOLDER + "/" + stem + ".dae"}) + "\n")
    game_models.write(OUTPUT_FOLDER, "casino_billboard_arrows.json", json.dumps({"shape": GAME_FOLDER + "/" + stem + "_arrows.dae", "blink": True}) + "\n")
    print("written to " + os.path.relpath(OUTPUT_FOLDER, ROOT) + " (" + stem + ")")
