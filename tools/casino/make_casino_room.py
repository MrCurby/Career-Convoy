#!/usr/bin/env python3
"""Makes the casino room: its shell (floor, walls, ceiling) with everything inside it (the door,
tables, slot machines, cashier and decor, from casino_interior.py), the pictures and the
materials. casinoRoom.lua places it on the map and lets players on foot in and out.

The room is ROOM_WIDTH x ROOM_DEPTH m inside and ROOM_HEIGHT m high. In the model +X is right,
+Y the back wall and +Z up, seen from the front wall; the middle of the floor is at 0, 0, 0.
The door is on the left wall, near the front. The walls are WALL m thick; their outer sides and
the top of the ceiling are plain and dark (hidden inside the building).

Writes to client/levels/west_coast_usa/art/shapes/careerConvoy/casino_room/:
  casino_room_<id>.dae           the model (Collada; base00 > start01 > casinoRoom2)
  casino_room_<id>_<part>.png    the pictures: carpet, wall, ceiling, and furniture (one picture
                                 with every color and picture of the inside)
  main.materials.json            the materials; the game loads it with the map
  casino_room.json               the model's path and the room's layout (see make_layout), read
                                 by casinoRoom.lua

<id> comes from the content, like the casino sign's (see tools/signs/make_casino_sign.py): a
changed room gets new file names, so the game's cache can't show an old one. Files of an older
room are removed.

Needs python3 with Pillow. Run: python3 tools/casino/make_casino_room.py
"""
import glob
import hashlib
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))
import game_models  # noqa: E402  (tools/game_models.py)
import casino_interior  # noqa: E402
from game_models import Canvas  # noqa: E402

GAME_FOLDER = "/levels/west_coast_usa/art/shapes/careerConvoy/casino_room"
OUTPUT_FOLDER = os.path.join(ROOT, "client", GAME_FOLDER.lstrip("/"))

ROOM_WIDTH, ROOM_DEPTH, ROOM_HEIGHT = 16.0, 12.0, 3.5  # m inside
WALL = 0.2  # m: walls, floor and ceiling
EXIT_RING = 0.9  # m from the door to the middle of the exit ring
ARRIVE = 2.5  # m from the door where you arrive (outside the ring)

CARPET_TILE = 2.0  # m one carpet picture covers (both ways)
WALL_TILE = 2.0  # m of wall one wall picture covers (across; it covers the full height)
CEILING_TILE = 2.0  # m: one coffer of the ceiling

CARPET = "careerConvoy_casinoRoom_carpet"
WALLPAPER = "careerConvoy_casinoRoom_wall"
CEILING = "careerConvoy_casinoRoom_ceiling"
SHELL = "careerConvoy_casinoRoom_shell"
ATLAS_WIDTH = 2048  # pixels: the picture with every color and picture of the inside

# colors
CARPET_RED = (112, 18, 30)
GOLD = (196, 148, 58)
TEAL = (22, 92, 96)
WOOD_DARK = (46, 25, 15)
WOOD = (96, 50, 27)
WOOD_LIGHT = (128, 72, 38)
RAIL = (150, 100, 46)
WALLPAPER_RED = (92, 22, 36)
DAMASK = (124, 48, 52)
CREAM = (226, 210, 178)
CREAM_DARK = (188, 166, 128)
CREAM_LIGHT = (238, 226, 198)
SHELL_COLOR = (0.06, 0.05, 0.05)


# == The pictures ===========================================================


def draw_carpet():
    """Deep red with a gold diamond lattice, teal medallions where the lines cross and small gold
    flowers in the diamonds (seamless, CARPET_TILE m)."""
    canvas = Canvas(1024, 1024, CARPET_TILE, CARPET_TILE, CARPET_RED, tiled=True)
    step = CARPET_TILE / 4  # m between two lattice lines
    for line_index in range(-4, 9):
        offset = line_index * step
        canvas.line((offset, 0), (offset + CARPET_TILE, CARPET_TILE), GOLD, 0.012)
        canvas.line((offset, CARPET_TILE), (offset + CARPET_TILE, 0), GOLD, 0.012)
    half = step / 2
    for column in range(8):
        for row in range(8):
            center = (column * half, row * half)
            if (column + row) % 2 == 0:
                # where two lines cross: a teal medallion with a gold ring and a four-leaf flower
                canvas.ellipse(center, 0.07, 0.07, TEAL, outline=GOLD, outline_m=0.012)
                for angle in range(4):
                    leaf_x = center[0] + math.cos(angle * math.pi / 2) * 0.03
                    leaf_y = center[1] + math.sin(angle * math.pi / 2) * 0.03
                    canvas.ellipse((leaf_x, leaf_y), 0.018, 0.018, GOLD)
            else:
                # the middle of a diamond: four small gold dots
                for angle in range(4):
                    dot_x = center[0] + math.cos(angle * math.pi / 2 + math.pi / 4) * 0.035
                    dot_y = center[1] + math.sin(angle * math.pi / 2 + math.pi / 4) * 0.035
                    canvas.ellipse((dot_x, dot_y), 0.012, 0.012, GOLD)
    return canvas.png(blur_m=0.002)


SKIRTING_TOP, PANELS_TOP, RAIL_TOP, CROWN_BOTTOM = 0.15, 1.0, 1.08, 3.2  # m above the floor


def draw_wall():
    """One WALL_TILE m wide strip of wall, floor to ceiling: a dark skirting, wooden panels, a
    chair rail, red damask wallpaper and a cream crown under the ceiling."""
    canvas = Canvas(1024, 2048, WALL_TILE, ROOM_HEIGHT, WALLPAPER_RED, tiled=False)
    # the damask: a soft diamond with leaves, staggered rows
    across, up = WALL_TILE / 4, 0.6
    for row in range(int((CROWN_BOTTOM - RAIL_TOP) / up) + 2):
        for column in range(-1, 5):
            center_x = column * across + (across / 2 if row % 2 else 0)
            center_y = RAIL_TOP + 0.3 + row * up
            canvas.polygon([(center_x, center_y + 0.2), (center_x + 0.08, center_y), (center_x, center_y - 0.2), (center_x - 0.08, center_y)], DAMASK)
            canvas.ellipse((center_x - 0.11, center_y + 0.04), 0.05, 0.09, DAMASK)
            canvas.ellipse((center_x + 0.11, center_y + 0.04), 0.05, 0.09, DAMASK)
            canvas.ellipse((center_x, center_y), 0.03, 0.03, WALLPAPER_RED)
    # the crown under the ceiling
    canvas.rectangle(0, CROWN_BOTTOM, WALL_TILE, ROOM_HEIGHT, CREAM)
    canvas.rectangle(0, CROWN_BOTTOM, WALL_TILE, CROWN_BOTTOM + 0.04, CREAM_DARK)
    canvas.rectangle(0, CROWN_BOTTOM + 0.12, WALL_TILE, CROWN_BOTTOM + 0.15, GOLD)
    canvas.rectangle(0, ROOM_HEIGHT - 0.05, WALL_TILE, ROOM_HEIGHT, CREAM_DARK)
    # wooden panels, two per strip
    canvas.rectangle(0, 0, WALL_TILE, PANELS_TOP, WOOD)
    panel_width = WALL_TILE / 2
    for panel in range(2):
        left = panel * panel_width + 0.1
        right = (panel + 1) * panel_width - 0.1
        canvas.frame(left, SKIRTING_TOP + 0.1, right, PANELS_TOP - 0.1, WOOD_DARK, WOOD_LIGHT, 0.025)
        canvas.frame(left + 0.06, SKIRTING_TOP + 0.16, right - 0.06, PANELS_TOP - 0.16, WOOD_LIGHT, WOOD_DARK, 0.015)
    # the chair rail and the skirting
    canvas.rectangle(0, PANELS_TOP, WALL_TILE, RAIL_TOP, RAIL)
    canvas.rectangle(0, RAIL_TOP - 0.02, WALL_TILE, RAIL_TOP, GOLD)
    canvas.rectangle(0, 0, WALL_TILE, SKIRTING_TOP, WOOD_DARK)
    canvas.rectangle(0, SKIRTING_TOP - 0.02, WALL_TILE, SKIRTING_TOP, RAIL)
    return canvas.png(blur_m=0.002)


def draw_ceiling():
    """One coffer: cream beams around a lighter, sunk panel with a thin gold line (seamless)."""
    canvas = Canvas(1024, 1024, CEILING_TILE, CEILING_TILE, CREAM, tiled=True)
    beam = 0.16
    canvas.rectangle(beam, beam, CEILING_TILE - beam, CEILING_TILE - beam, CREAM_DARK)
    canvas.rectangle(beam + 0.05, beam + 0.05, CEILING_TILE - beam - 0.05, CEILING_TILE - beam - 0.05, CREAM_LIGHT)
    inset = beam + 0.16
    canvas.frame(inset, inset, CEILING_TILE - inset, CEILING_TILE - inset, GOLD, GOLD, 0.012)
    canvas.ellipse((CEILING_TILE / 2, CEILING_TILE / 2), 0.14, 0.14, CREAM, outline=GOLD, outline_m=0.012)
    return canvas.png(blur_m=0.003)


# == The model ==============================================================


def wall_texture_points(corners, normal):
    """Wall pictures: across = m to the viewer's right (seen from inside) / WALL_TILE, up = height
    / ROOM_HEIGHT."""
    # facing the wall (looking along -normal), the viewer's right is (-normal) x up
    right = game_models.cross([-axis for axis in normal], [0, 0, 1])
    return [(game_models.dot(corner, right) / WALL_TILE, corner[2] / ROOM_HEIGHT) for corner in corners]


def slab(faces, size, center, inner_normal, inner_material, texture_points):
    """A box whose side facing `inner_normal` gets `inner_material` and `texture_points(corners)`;
    every other side is SHELL."""
    for normal, corners in game_models.box_sides(size, center):
        if normal == inner_normal:
            faces.append((inner_material, normal, corners, texture_points(corners, normal)))
        else:
            faces.append((SHELL, normal, corners, [(0, 0)] * 4))


def make_faces():
    half_width, half_depth = ROOM_WIDTH / 2, ROOM_DEPTH / 2
    outer_width, outer_depth = ROOM_WIDTH + 2 * WALL, ROOM_DEPTH + 2 * WALL
    faces = []

    def tiled(tile):
        return lambda corners, normal: [(corner[0] / tile, corner[1] / tile) for corner in corners]

    slab(faces, (outer_width, outer_depth, WALL), (0, 0, -WALL / 2), [0, 0, 1], CARPET, tiled(CARPET_TILE))
    slab(faces, (outer_width, outer_depth, WALL), (0, 0, ROOM_HEIGHT + WALL / 2), [0, 0, -1], CEILING, tiled(CEILING_TILE))
    middle_height = ROOM_HEIGHT / 2
    # left and right walls between the back and the front wall, which reach over the corners
    slab(faces, (WALL, ROOM_DEPTH, ROOM_HEIGHT), (-half_width - WALL / 2, 0, middle_height), [1, 0, 0], WALLPAPER, wall_texture_points)
    slab(faces, (WALL, ROOM_DEPTH, ROOM_HEIGHT), (half_width + WALL / 2, 0, middle_height), [-1, 0, 0], WALLPAPER, wall_texture_points)
    slab(faces, (outer_width, WALL, ROOM_HEIGHT), (0, half_depth + WALL / 2, middle_height), [0, -1, 0], WALLPAPER, wall_texture_points)
    slab(faces, (outer_width, WALL, ROOM_HEIGHT), (0, -half_depth - WALL / 2, middle_height), [0, 1, 0], WALLPAPER, wall_texture_points)
    return faces


def make_model(atlas):
    faces = make_faces() + casino_interior.make_faces(atlas, (ROOM_WIDTH, ROOM_DEPTH, ROOM_HEIGHT))
    colors = [
        (CARPET, (0.44, 0.07, 0.12)),
        (WALLPAPER, (0.36, 0.09, 0.14)),
        (CEILING, (0.89, 0.82, 0.7)),
        (SHELL, SHELL_COLOR),
        (casino_interior.FURNITURE, (0.29, 0.14, 0.08)),
        (casino_interior.METAL, (0.79, 0.63, 0.29)),
        (casino_interior.GLOW, (1.0, 0.85, 0.63)),
    ]
    return game_models.model("casinoRoom", "casinoRoom2", faces, colors)


def make_materials(pictures):
    """pictures: material -> the game path of its picture."""

    def pictured(picture, roughness):
        return {"baseColorMap": picture, "roughnessFactor": roughness, "metallicFactor": 0, "useAnisotropic": True}

    materials = {
        CARPET: game_models.material(CARPET, "3d6b1f0a-8c2e-4b57-9e41-5a0c7d2e9b11", pictured(pictures[CARPET], 0.95)),
        WALLPAPER: game_models.material(WALLPAPER, "9a4e2c71-0b3d-4f68-a5c2-1e7b8d3f4a12", pictured(pictures[WALLPAPER], 0.75)),
        CEILING: game_models.material(CEILING, "c58f3a20-6d1e-47b9-8a03-2f9e6b1c7d13", pictured(pictures[CEILING], 0.8)),
        SHELL: game_models.material(SHELL, "4b2d8e65-7f1a-4c39-9d27-6e3b0a5c1f15", {"baseColorFactor": list(SHELL_COLOR) + [1], "roughnessFactor": 0.9, "metallicFactor": 0}),
    }
    furniture = pictures[casino_interior.FURNITURE]
    for name, persistent_id, stage in (
        (casino_interior.FURNITURE, "7c1e9b52-3d4a-4f86-b2e7-8a5d0c3f6e16", pictured(furniture, 0.55)),
        (casino_interior.METAL, "a2f84d17-6b3c-4e95-8c1a-9d7e2b5f0a17", {"baseColorMap": furniture, "roughnessFactor": 0.3, "metallicFactor": 1, "useAnisotropic": True}),
        (casino_interior.GLOW, "d5b37e28-9c4f-4a1b-a6d8-0e2f7c9b3d18", {"baseColorMap": furniture, "emissiveMap": furniture, "emissiveFactor": [1, 1, 1], "roughnessFactor": 0.5, "metallicFactor": 0, "useAnisotropic": True}),
    ):
        materials[name] = game_models.material(name, persistent_id, stage)
    return json.dumps(materials, indent=2) + "\n"


def make_layout():
    """What casinoRoom.lua needs, in m in the model (see the top):
    size [width, depth, height] inside; exit: the middle of the exit ring [x, y]; arrive: where
    you come in [x, y]; lights: where the lights hang [[x, y, z], ...]."""
    door_x = -ROOM_WIDTH / 2 + casino_interior.DOOR_DEPTH
    return {
        "size": [ROOM_WIDTH, ROOM_DEPTH, ROOM_HEIGHT],
        "exit": [round(door_x + EXIT_RING, 3), casino_interior.DOOR_Y],
        "arrive": [round(door_x + ARRIVE, 3), casino_interior.DOOR_Y],
        "lights": [[round(value, 3) for value in light] for light in casino_interior.LIGHTS],
    }


def write(name, data):
    with open(os.path.join(OUTPUT_FOLDER, name), "wb" if isinstance(data, bytes) else "w") as file:
        file.write(data)


if __name__ == "__main__":
    os.makedirs(OUTPUT_FOLDER, exist_ok=True)
    atlas = game_models.Atlas(ATLAS_WIDTH)
    casino_interior.add_pictures(atlas)
    atlas.pack()
    pictures = {CARPET: draw_carpet(), WALLPAPER: draw_wall(), CEILING: draw_ceiling(), casino_interior.FURNITURE: game_models.png(atlas.image)}
    model = make_model(atlas)
    content = hashlib.sha256(model.encode())
    for picture in pictures.values():
        content.update(picture)
    stem = "casino_room_" + content.hexdigest()[:8]
    for old in glob.glob(os.path.join(OUTPUT_FOLDER, "casino_room*")):
        os.remove(old)
    picture_paths = {}
    for material, picture in pictures.items():
        file_name = "%s_%s.png" % (stem, material.rsplit("_", 1)[1])
        write(file_name, picture)
        picture_paths[material] = GAME_FOLDER + "/" + file_name
    write(stem + ".dae", model)
    write("main.materials.json", make_materials(picture_paths))
    room = {"shape": GAME_FOLDER + "/" + stem + ".dae"}
    room.update(make_layout())
    write("casino_room.json", json.dumps(room) + "\n")
    print("written to " + os.path.relpath(OUTPUT_FOLDER, ROOT) + " (" + stem + ")")
