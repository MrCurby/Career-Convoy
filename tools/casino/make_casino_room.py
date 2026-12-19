#!/usr/bin/env python3
"""Makes the casino room: its shell (floor, walls, ceiling) with everything inside it (the door,
tables, slot machines, cashier and decor, from casino_interior.py), the pictures and the
materials. casinoRoom.lua places it on the map and lets players on foot in and out.

The room is ROOM_WIDTH x ROOM_DEPTH m inside and ROOM_HEIGHT m high. In the model +X is right,
+Y the back wall and +Z up, seen from the front wall; the middle of the floor is at 0, 0, 0.
The door is on the left wall, near the front. The walls are WALL m thick; their outer sides and
the top of the ceiling are plain and dark (hidden inside the building).

Writes to client/levels/west_coast_usa/art/shapes/careerConvoy/casino_room/:
  casino_room_<id>.dae           the room: floor, walls, ceiling, door (Collada; base00 >
                                 start01 > casinoRoom2); it collides as it looks
  casino_room_<id>_furniture.dae everything else (base00 > start01 > casinoFurniture2), with
                                 plain blocks for the tables and the cashier (base00 >
                                 Colmesh-1) it collides with instead
  casino_room_<id>_<part>.png    the pictures: carpet, wall, ceiling, and furniture (one picture
                                 with every color and picture of the inside)
  main.materials.json            the materials; the game loads it with the map
  casino_room.json               the models' paths and the room's layout (see make_layout), read
                                 by casinoRoom.lua

<id> comes from the content, like the casino sign's (see tools/signs/make_casino_sign.py): a
changed room gets new file names, so the game's cache can't show an old one. Files of an older
room are removed.

Needs python3 with Pillow. Run: python3 tools/casino/make_casino_room.py
"""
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
CARPET_RED = (98, 12, 24)
CARPET_DEEP = (80, 9, 19)
GOLD = (196, 148, 58)
GOLD_DARK = (150, 104, 40)
TEAL = (22, 92, 96)
NAVY = (18, 30, 66)
WOOD_DARK = (46, 25, 15)
WOOD = (96, 50, 27)
WOOD_LIGHT = (128, 72, 38)
WOOD_GRAIN = ((84, 43, 23), (108, 58, 31))  # darker and lighter lines in the wood
RAIL = (150, 100, 46)
WALLPAPER_RED = (78, 13, 25)
DAMASK = (108, 27, 39)
DAMASK_LIGHT = (130, 42, 50)
DAMASK_GOLD = (146, 98, 56)
CREAM = (226, 210, 178)
CREAM_DARK = (188, 166, 128)
CREAM_LIGHT = (238, 226, 198)
SHELL_COLOR = (0.06, 0.05, 0.05)


# == The pictures ===========================================================


def draw_carpet():
    """Deep red with a double gold diamond lattice; navy medallions with teal petals where the
    lines cross, gold and teal flowers in the diamonds, a fine pile (seamless, CARPET_TILE m)."""
    canvas = Canvas(1024, 1024, CARPET_TILE, CARPET_TILE, CARPET_RED, tiled=True)
    step = CARPET_TILE / 4  # m between two lattice lines
    half = step / 2
    # a darker diamond inside each diamond of the lattice
    for column in range(8):
        for row in range(8):
            if (column + row) % 2:
                center_x, center_y = column * half, row * half
                inset = half - 0.06
                canvas.polygon([(center_x, center_y + inset), (center_x + inset, center_y), (center_x, center_y - inset), (center_x - inset, center_y)], CARPET_DEEP)
    for line_index in range(-4, 9):
        offset = line_index * step
        for start, end in (((offset, 0), (offset + CARPET_TILE, CARPET_TILE)), ((offset, CARPET_TILE), (offset + CARPET_TILE, 0))):
            canvas.line(start, end, GOLD, 0.03)
            canvas.line(start, end, CARPET_RED, 0.012)
    for column in range(8):
        for row in range(8):
            center = (column * half, row * half)
            if (column + row) % 2 == 0:
                # where two lines cross: a navy medallion with eight teal petals and a gold heart
                canvas.ellipse(center, 0.09, 0.09, NAVY, outline=GOLD, outline_m=0.01)
                for petal in range(8):
                    angle = petal * 45
                    petal_center = (center[0] + math.cos(math.radians(angle)) * 0.045, center[1] + math.sin(math.radians(angle)) * 0.045)
                    canvas.leaf(petal_center, 0.065, 0.026, angle - 90, TEAL)
                canvas.ellipse(center, 0.024, 0.024, GOLD)
                canvas.ellipse(center, 0.01, 0.01, CARPET_RED)
            else:
                # the middle of a diamond: a gold flower with teal leaves between its petals
                for petal in range(4):
                    angle = petal * 90
                    canvas.leaf((center[0] + math.cos(math.radians(angle)) * 0.05, center[1] + math.sin(math.radians(angle)) * 0.05), 0.09, 0.038, angle - 90, GOLD)
                    canvas.leaf((center[0] + math.cos(math.radians(angle + 45)) * 0.045, center[1] + math.sin(math.radians(angle + 45)) * 0.045), 0.055, 0.02, angle - 45, TEAL)
                canvas.ellipse(center, 0.018, 0.018, CREAM)
                canvas.ellipse(center, 0.008, 0.008, CARPET_RED)
                for corner in range(4):
                    angle = math.radians(corner * 90)
                    canvas.ellipse((center[0] + math.cos(angle) * 0.16, center[1] + math.sin(angle) * 0.16), 0.01, 0.01, GOLD)
    return canvas.png(blur_m=0.0015, grain=14)


SKIRTING_TOP, PANELS_TOP, RAIL_TOP, CROWN_BOTTOM = 0.15, 1.0, 1.08, 3.2  # m above the floor


def draw_damask(canvas, center):
    """One damask flower, about 0.3 x 0.55 m: a vase of leaves with a crown and curls, in a darker
    and a lighter red with a few gold points."""
    center_x, center_y = center
    canvas.leaf((center_x, center_y), 0.34, 0.14, 0, DAMASK)
    for side in (-1, 1):
        canvas.leaf((center_x + side * 0.075, center_y + 0.03), 0.21, 0.07, -side * 40, DAMASK)
        canvas.leaf((center_x + side * 0.065, center_y - 0.12), 0.14, 0.05, -side * 125, DAMASK)
        canvas.leaf((center_x + side * 0.04, center_y + 0.2), 0.08, 0.035, -side * 35, DAMASK)
        canvas.arc((center_x + side * 0.115, center_y - 0.04), 0.035, 90 - side * 90 - 60, 90 - side * 90 + 200, DAMASK, 0.012)
        canvas.ellipse((center_x + side * 0.15, center_y - 0.06), 0.012, 0.012, DAMASK)
    canvas.leaf((center_x, center_y + 0.22), 0.1, 0.045, 0, DAMASK)
    canvas.leaf((center_x, center_y + 0.01), 0.22, 0.06, 0, DAMASK_LIGHT)
    canvas.leaf((center_x, center_y + 0.01), 0.12, 0.022, 0, DAMASK)
    for offset_y, radius in ((0, 0.011), (0.13, 0.007), (-0.13, 0.007), (0.27, 0.006)):
        canvas.ellipse((center_x, center_y + offset_y), radius, radius, DAMASK_GOLD)


def draw_wood(canvas, left, bottom, right, top, color, seed):
    """Wood with a grain of thin wavy lines (`seed` makes each piece a little different)."""
    canvas.rectangle(left, bottom, right, top, color)
    lines = int((top - bottom) / 0.012)
    for line in range(lines):
        height = bottom + (line + 0.5) * (top - bottom) / lines
        wave = 0.004 + 0.003 * math.sin(line * 1.7 + seed)
        points = [(left + share * (right - left), height + wave * math.sin(share * 9 + line * 0.9 + seed)) for share in (step / 24 for step in range(25))]
        canvas.lines(points, WOOD_GRAIN[(line + seed) % 2], 0.0025)


def draw_wall():
    """One WALL_TILE m wide strip of wall, floor to ceiling: a skirting, raised wooden panels with
    a grain, a chair rail with gold beads, red damask wallpaper between two borders and a cream
    crown with dentils under the ceiling."""
    canvas = Canvas(1024, 2048, WALL_TILE, ROOM_HEIGHT, WALLPAPER_RED, tiled=False)
    # the damask, staggered rows
    across, upward = WALL_TILE / 4, 0.6
    for row in range(int((CROWN_BOTTOM - RAIL_TOP) / upward) + 2):
        for column in range(-1, 5):
            center_x = column * across + (across / 2 if row % 2 else 0)
            draw_damask(canvas, (center_x, RAIL_TOP + 0.36 + row * upward))
    # borders above the chair rail and under the crown
    canvas.rectangle(0, RAIL_TOP, WALL_TILE, RAIL_TOP + 0.07, CARPET_DEEP)
    canvas.rectangle(0, RAIL_TOP + 0.06, WALL_TILE, RAIL_TOP + 0.067, GOLD_DARK)
    canvas.rectangle(0, CROWN_BOTTOM - 0.11, WALL_TILE, CROWN_BOTTOM, CARPET_DEEP)
    canvas.rectangle(0, CROWN_BOTTOM - 0.11, WALL_TILE, CROWN_BOTTOM - 0.103, GOLD_DARK)
    for oval in range(20):
        canvas.ellipse(((oval + 0.5) * WALL_TILE / 20, CROWN_BOTTOM - 0.055), 0.03, 0.02, GOLD_DARK)
        canvas.ellipse(((oval + 0.5) * WALL_TILE / 20, CROWN_BOTTOM - 0.055), 0.015, 0.009, CARPET_DEEP)
    # the crown: dentils, a gold bead, a cove
    canvas.rectangle(0, CROWN_BOTTOM, WALL_TILE, ROOM_HEIGHT, CREAM)
    canvas.rectangle(0, CROWN_BOTTOM, WALL_TILE, CROWN_BOTTOM + 0.015, CREAM_DARK)
    for dentil in range(40):
        left = dentil * WALL_TILE / 40 + 0.012
        canvas.rectangle(left, CROWN_BOTTOM + 0.02, left + 0.026, CROWN_BOTTOM + 0.07, CREAM_LIGHT)
        canvas.rectangle(left + 0.022, CROWN_BOTTOM + 0.02, left + 0.026, CROWN_BOTTOM + 0.07, CREAM_DARK)
    canvas.rectangle(0, CROWN_BOTTOM + 0.085, WALL_TILE, CROWN_BOTTOM + 0.1, GOLD)
    for bead in range(80):
        canvas.ellipse(((bead + 0.5) * WALL_TILE / 80, CROWN_BOTTOM + 0.0925), 0.006, 0.006, GOLD_DARK)
    for band, color in enumerate((CREAM_DARK, CREAM, CREAM_LIGHT, CREAM_LIGHT, CREAM)):
        bottom = CROWN_BOTTOM + 0.11 + band * 0.035
        canvas.rectangle(0, bottom, WALL_TILE, bottom + 0.035, color)
    canvas.rectangle(0, ROOM_HEIGHT - 0.03, WALL_TILE, ROOM_HEIGHT, CREAM_DARK)
    # wooden panels, two per strip: a frame and a raised field with a gold line
    draw_wood(canvas, 0, SKIRTING_TOP, WALL_TILE, PANELS_TOP, WOOD, 0)
    panel_width = WALL_TILE / 2
    for panel in range(2):
        left = panel * panel_width + 0.1
        right = (panel + 1) * panel_width - 0.1
        canvas.frame(left, SKIRTING_TOP + 0.1, right, PANELS_TOP - 0.1, WOOD_DARK, WOOD_LIGHT, 0.025)
        draw_wood(canvas, left + 0.025, SKIRTING_TOP + 0.125, right - 0.025, PANELS_TOP - 0.125, WOOD_LIGHT, panel + 3)
        canvas.frame(left + 0.06, SKIRTING_TOP + 0.16, right - 0.06, PANELS_TOP - 0.16, WOOD_LIGHT, WOOD_DARK, 0.015)
        canvas.outline(left + 0.1, SKIRTING_TOP + 0.2, right - 0.1, PANELS_TOP - 0.2, GOLD_DARK, 0.005)
    # the chair rail with gold beads, the skirting
    canvas.rectangle(0, PANELS_TOP, WALL_TILE, RAIL_TOP, RAIL)
    canvas.rectangle(0, PANELS_TOP, WALL_TILE, PANELS_TOP + 0.012, WOOD_DARK)
    canvas.rectangle(0, RAIL_TOP - 0.018, WALL_TILE, RAIL_TOP, GOLD)
    for bead in range(50):
        canvas.ellipse(((bead + 0.5) * WALL_TILE / 50, PANELS_TOP + 0.035), 0.009, 0.009, GOLD)
    canvas.rectangle(0, 0, WALL_TILE, SKIRTING_TOP, WOOD_DARK)
    canvas.rectangle(0, SKIRTING_TOP - 0.03, WALL_TILE, SKIRTING_TOP, RAIL)
    canvas.rectangle(0, SKIRTING_TOP - 0.008, WALL_TILE, SKIRTING_TOP, GOLD)
    return canvas.png(blur_m=0.0015)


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


def make_models(atlas):
    """(the room with its door, the furniture with its simple collision): two Collada files."""
    door, furniture, collision = casino_interior.make_faces(atlas, (ROOM_WIDTH, ROOM_DEPTH, ROOM_HEIGHT))
    colors = [
        (CARPET, (0.44, 0.07, 0.12)),
        (WALLPAPER, (0.36, 0.09, 0.14)),
        (CEILING, (0.89, 0.82, 0.7)),
        (SHELL, SHELL_COLOR),
        (casino_interior.FURNITURE, (0.29, 0.14, 0.08)),
        (casino_interior.METAL, (0.79, 0.63, 0.29)),
        (casino_interior.GLOW, (1.0, 0.85, 0.63)),
    ]
    return game_models.model("casinoRoom", "casinoRoom2", make_faces() + door, colors), game_models.model("casinoFurniture", "casinoFurniture2", furniture, colors, collision)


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


def cashier_rug(room_size):
    """Two opposite corners [x, y, x, y] of the rug in front of the cashier, in the room."""
    (rug_x, rug_y), (rug_width, rug_depth) = casino_interior.CASHIER_RUG
    corners = []
    for corner in ((rug_x - rug_width / 2, rug_y - rug_depth / 2, 0), (rug_x + rug_width / 2, rug_y + rug_depth / 2, 0)):
        corners += casino_interior.wall_point(corner, "right", casino_interior.CASHIER_Y, room_size)[:2]
    return [round(value, 3) for value in corners]


def make_layout():
    """What casinoRoom.lua needs, in m in the model (see the top):
    size [width, depth, height] inside; exit: the middle of the exit ring [x, y]; arrive: where
    you come in [x, y]; cashier: two opposite corners of the rug in front of the cashier [x, y, x, y]; blackjack, roulette,
    poker: the middle of each stool at that table [[x, y], ...]; slots: the middle of the stool in front of
    each slot machine [[x, y], ...]; jukebox: where you stand to open it [x, y]; jukeboxSound:
    where its music comes from [x, y, z]; jukeboxLight: its light that runs through the colors [x,
    y, z, radius m, brightness]; lights: one in each lamp [[x, y, z, radius m, brightness], ...], some with a color [...,
    [red, green, blue]] (else warm white)."""
    room_size = (ROOM_WIDTH, ROOM_DEPTH, ROOM_HEIGHT)
    door_x = -ROOM_WIDTH / 2 + casino_interior.DOOR_DEPTH
    return {
        "size": [ROOM_WIDTH, ROOM_DEPTH, ROOM_HEIGHT],
        "exit": [round(door_x + EXIT_RING, 3), casino_interior.DOOR_Y],
        "arrive": [round(door_x + ARRIVE, 3), casino_interior.DOOR_Y],
        "cashier": cashier_rug(room_size),
        "blackjack": [[round(value, 3) for value in seat] for seat in casino_interior.blackjack_seats_in_room()],
        "roulette": [[round(value, 3) for value in seat] for seat in casino_interior.roulette_seats_in_room()],
        "poker": [[round(value, 3) for value in seat] for seat in casino_interior.poker_seats_in_room()],
        "slots": [[round(value, 3) for value in spot] for spot in casino_interior.slot_machine_stools_in_room(ROOM_DEPTH)],
        "jukebox": [round(value, 3) for value in casino_interior.jukebox_in_room(casino_interior.JUKEBOX_SPOT + [0], room_size)[:2]],
        "jukeboxSound": [round(value, 3) for value in casino_interior.jukebox_in_room(casino_interior.JUKEBOX_SOUND, room_size)],
        "jukeboxLight": [round(value, 3) for value in casino_interior.jukebox_in_room(casino_interior.JUKEBOX_LIGHT, room_size)] + [4, 1.3],
        "lights": [[round(value, 3) if isinstance(value, float) else value for value in light] for light in casino_interior.lights(room_size)],
    }


if __name__ == "__main__":
    atlas = game_models.Atlas(ATLAS_WIDTH)
    casino_interior.add_pictures(atlas)
    atlas.pack()
    pictures = {CARPET: draw_carpet(), WALLPAPER: draw_wall(), CEILING: draw_ceiling(), casino_interior.FURNITURE: game_models.png(atlas.image)}
    model, furniture = make_models(atlas)
    stem = game_models.new_files(OUTPUT_FOLDER, "casino_room", [model.encode() + furniture.encode()] + list(pictures.values()))
    picture_paths = {}
    for material, picture in pictures.items():
        file_name = "%s_%s.png" % (stem, material.rsplit("_", 1)[1])
        game_models.write(OUTPUT_FOLDER, file_name, picture)
        picture_paths[material] = GAME_FOLDER + "/" + file_name
    game_models.write(OUTPUT_FOLDER, stem + ".dae", model)
    game_models.write(OUTPUT_FOLDER, stem + "_furniture.dae", furniture)
    game_models.write(OUTPUT_FOLDER, "main.materials.json", make_materials(picture_paths))
    room = {"shape": GAME_FOLDER + "/" + stem + ".dae", "furniture": GAME_FOLDER + "/" + stem + "_furniture.dae"}
    room.update(make_layout())
    game_models.write(OUTPUT_FOLDER, "casino_room.json", json.dumps(room) + "\n")
    print("written to " + os.path.relpath(OUTPUT_FOLDER, ROOT) + " (" + stem + ")")
