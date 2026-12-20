"""The inside of the casino room: the door, the tables, the slot machines, the cashier, lamps and
the wall decor. make_casino_room.py builds the room with them: the door goes into the room's
model, the rest into a second one with a simple collision of its own (see make_faces).

Everything is in m in the room's model (see make_casino_room.py): +X right, +Y the back wall, +Z
up, 0, 0, 0 the middle of the floor. All of it uses one picture, an Atlas: plain colors (COLORS)
and drawn pictures (felts, cards, signs, paintings), shown with three materials: FURNITURE,
METAL (gold, chrome) and GLOW (lamps, screens, signs).

Roulette back left, blackjack back right, four slot machines at the back wall, poker in front,
the cashier on the right wall opposite the door (on the left wall, near the front), the jukebox on
the door's wall, to the right of the door seen from inside.

Needs Pillow; imported by make_casino_room.py.
"""
import math
import random

import game_models
from game_models import Canvas, box, ellipsoid, lathe, moved, panel, prism, rod, tube
from PIL import Image

FURNITURE = "careerConvoy_casinoRoom_furniture"
METAL = "careerConvoy_casinoRoom_metal"
GLOW = "careerConvoy_casinoRoom_glow"

DOOR_Y = -4.4  # m: the door's middle on the left wall (towards the front)
DOOR_WIDTH, DOOR_HEIGHT = 2.2, 2.7  # m, with its frame
DOOR_DEPTH = 0.08  # m the door stands out of the wall
CASHIER_Y = -4.4  # m: the cashier's middle on the right wall (opposite the door)
TABLE_TOP = 0.9  # m: the tables' wooden top; the felt lies on it

ROULETTE = (-4.6, 2.6)
BLACKJACK = (4.6, 2.9)
POKER = (1.2, -2.6)
SLOT_MACHINES_X = (-1.35, -0.45, 0.45, 1.35)  # in a row at the back wall
SLOT_STOOL = 0.85  # m in front of a slot machine's middle: its stool
SLOT_SCREEN_LIGHT = (-0.55, 1.5)  # m in front of a slot machine's middle and up: the soft glow of its screens
SCREEN_WHITE = [0.8, 0.88, 1]  # its color, a cool white (red, green, blue, 0 to 1)
# the wooden columns with a lamp on them: (wall, m along it, see on_wall)
PILASTERS = [(wall, along) for wall, places in (("back", (-6, -2.2, 2.2, 6)), ("front", (-6, -2.2, 2.2, 6)), ("left", (4, 0.6, -2.2)), ("right", (4, 0.6, -2.2))) for along in places]
WALL_LAMP = [0, -0.3, 2.14]  # m: the light in a column's lamp, built on the wall (see on_wall)
CASHIER_LAMP = [0, -1.18, 2.42]  # m: the light strip over the cashier's counter
EXIT_LIGHT = [0, -0.3, DOOR_HEIGHT + 0.25]  # m: the soft green glow of the exit sign over the door (built on the wall)
EXIT_GREEN = [0.25, 1, 0.45]  # its color (red, green, blue, 0 to 1)
CASHIER_RUG = ((0, -2.15), (2.6, 1.5))  # m: the rug you stand on to change chips: middle, size (built on the wall)
# the jukebox: its wall and m along it (see on_wall), right of the door between the column with the
# lamp and the painting; built on the wall: where you stand to open it, where its music
JUKEBOX_PLACE = ("left", -1.3)
# comes from and its light that runs through the colors (casinoRoom.lua)
JUKEBOX_SPOT = [0, -1.15]
JUKEBOX_SOUND = [0, -0.4, 1.0]
JUKEBOX_LIGHT = [0, -0.75, 1.35]
NEON = ["neon red", "neon orange", "neon yellow", "neon green", "neon cyan", "neon blue", "neon violet"]  # the jukebox's tubes, in order

# name: (color, material)
COLORS = {
    "wood": ((74, 36, 20), FURNITURE),
    "dark wood": ((42, 20, 10), FURNITURE),
    "light wood": ((154, 100, 52), FURNITURE),
    "door wood": ((84, 32, 22), FURNITURE),
    "cream": ((226, 210, 178), FURNITURE),
    "seat leather": ((107, 16, 32), FURNITURE),
    "black": ((12, 12, 12), FURNITURE),
    "white": ((250, 250, 250), FURNITURE),
    "felt": ((15, 90, 50), FURNITURE),
    "plant": ((31, 90, 42), FURNITURE),
    "plant light": ((62, 130, 52), FURNITURE),
    "trunk": ((92, 66, 40), FURNITURE),
    "soil": ((38, 26, 18), FURNITURE),
    "pot": ((18, 26, 30), FURNITURE),
    "shade": ((42, 20, 8), FURNITURE),
    "rope": ((138, 15, 30), FURNITURE),
    "glass": ((170, 212, 255), FURNITURE),
    "cabinet red": ((90, 10, 20), FURNITURE),
    "cabinet blue": ((12, 42, 90), FURNITURE),
    "chip red": ((179, 22, 42), FURNITURE),
    "chip blue": ((29, 58, 107), FURNITURE),
    "chip green": ((15, 122, 62), FURNITURE),
    "chip black": ((17, 17, 17), FURNITURE),
    "chip white": ((242, 230, 200), FURNITURE),
    "chip purple": ((107, 42, 138), FURNITURE),
    "gold": ((201, 161, 74), METAL),
    "chrome": ((221, 221, 221), METAL),
    "steel": ((58, 61, 66), METAL),
    "lamp": ((255, 217, 160), GLOW),
    "lamp shade": ((40, 170, 90), GLOW),
    "bulb": ((255, 240, 192), GLOW),
    "arch": ((255, 32, 64), GLOW),
    "strip": ((255, 0, 255), GLOW),
    "neon red": ((255, 40, 90), GLOW),
    "neon orange": ((255, 140, 30), GLOW),
    "neon yellow": ((255, 225, 60), GLOW),
    "neon green": ((60, 240, 120), GLOW),
    "neon cyan": ((40, 220, 255), GLOW),
    "neon blue": ((70, 110, 255), GLOW),
    "neon violet": ((190, 70, 255), GLOW),
    "button red": ((255, 48, 48), GLOW),
    "button yellow": ((255, 192, 32), GLOW),
    "button blue": ((48, 160, 255), GLOW),
    "button white": ((255, 255, 255), GLOW),
    "button green": ((48, 208, 80), GLOW),
}

RED_NUMBERS = {1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36}
WHEEL_ORDER = [0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26]
CARDS = ["A♠", "K♥", "10♦", "7♣", "2♠", "K♠", "7♦", "A♥", "10♣", "9♦", "5♠", "Q♥"]

# picture colors
CREAM = (242, 230, 200)
GOLD = (201, 161, 74)
RED = (192, 22, 42)
FELT = COLORS["felt"][0]
BLACK = (17, 17, 17)


# == Outlines =================================================================


def rounded_rectangle(width, height, radius, segments=8):
    """Counter-clockwise outline of a rectangle with round corners, around 0, 0."""
    half_width, half_height = width / 2, height / 2
    points = []
    for corner_x, corner_y, start in ((half_width - radius, -half_height + radius, -90), (half_width - radius, half_height - radius, 0), (-half_width + radius, half_height - radius, 90), (-half_width + radius, -half_height + radius, 180)):
        for step in range(segments + 1):
            angle = math.radians(start + 90 * step / segments)
            points.append((corner_x + math.cos(angle) * radius, corner_y + math.sin(angle) * radius))
    return points


def stadium_point(width, height, share):
    """The point `share` (0..1) of the way around a stadium (a rectangle with round ends), from
    the middle of its back edge (+y) towards -x."""
    radius, half_straight = height / 2, width / 2 - height / 2
    pieces = [half_straight, math.pi * radius, 2 * half_straight, math.pi * radius, half_straight]
    distance = share * sum(pieces)
    for piece, length in enumerate(pieces):
        if distance <= length or piece == len(pieces) - 1:
            break
        distance -= length
    if piece == 0:
        return (-distance, radius)
    if piece == 1:
        angle = math.pi / 2 + distance / radius
        return (-half_straight + math.cos(angle) * radius, math.sin(angle) * radius)
    if piece == 2:
        return (-half_straight + distance, -radius)
    if piece == 3:
        angle = -math.pi / 2 + distance / radius
        return (half_straight + math.cos(angle) * radius, math.sin(angle) * radius)
    return (half_straight - distance, radius)


def stadium(width, height, count=64):
    return [stadium_point(width, height, step / count) for step in range(count)]


DEALER_CENTER = 1.75  # m behind the blackjack table's middle: the circle of the dealer's edge


def kidney_corner(outer_radius, dealer_radius):
    corner_y = (dealer_radius**2 - outer_radius**2 - DEALER_CENTER**2) / (2 * DEALER_CENTER)
    return math.sqrt(outer_radius**2 - corner_y**2), corner_y


def kidney(outer_radius, dealer_radius, segments=48):
    """The blackjack table: a half circle for the players (+y), cut in by the dealer's edge."""
    corner_x, corner_y = kidney_corner(outer_radius, dealer_radius)
    outer_start = math.atan2(corner_y, corner_x)
    points = []
    for step in range(segments + 1):
        angle = outer_start + (math.pi - 2 * outer_start) * step / segments
        points.append((math.cos(angle) * outer_radius, math.sin(angle) * outer_radius))
    dealer_from = math.atan2(corner_y + DEALER_CENTER, -corner_x)
    dealer_to = math.atan2(corner_y + DEALER_CENTER, corner_x)
    for step in range(1, segments // 2):
        angle = dealer_from + (dealer_to - dealer_from) * step / (segments // 2)
        points.append((math.cos(angle) * dealer_radius, -DEALER_CENTER + math.sin(angle) * dealer_radius))
    return points


def circle(radius, height, count=24, center=(0, 0)):
    return [[center[0] + math.cos(2 * math.pi * step / count) * radius, center[1] + math.sin(2 * math.pi * step / count) * radius, height] for step in range(count)]


def cylinder(radius, height, top_radius=None):
    """The profile of a lathe() cylinder."""
    return [(0, 0), (radius, 0), (radius if top_radius is None else top_radius, height), (0, height)]


def bounds(outline):
    across = [point[0] for point in outline]
    deep = [point[1] for point in outline]
    return min(across), min(deep), max(across) - min(across), max(deep) - min(deep)


# == Pictures =================================================================


def canvas_for(width_m, height_m, pixels_per_m, background, origin=(0.0, 0.0)):
    return Canvas(round(width_m * pixels_per_m), round(height_m * pixels_per_m), width_m, height_m, background, origin=origin)


def suit_color(card):
    return RED if card[-1] in "♥♦" else BLACK


def draw_card(card):
    """A playing card (0.063 x 0.088 m), its top at the top; card None: its back."""
    canvas = canvas_for(0.063, 0.088, 1500, (253, 252, 247))
    if card is None:
        canvas.rectangle(0.004, 0.004, 0.059, 0.084, (154, 20, 36))
        for line in range(-12, 13):
            offset = line * 0.007
            canvas.line((0.004 + offset, 0.004), (0.004 + offset + 0.08, 0.084), (232, 192, 112), 0.0007)
            canvas.line((0.004 + offset + 0.08, 0.004), (0.004 + offset, 0.084), (232, 192, 112), 0.0007)
        canvas.frame(0, 0, 0.063, 0.088, (253, 252, 247), (253, 252, 247), 0.004)
        return canvas.picture()
    rank, suit = card[:-1], card[-1]
    color = suit_color(card)
    canvas.text((0.011, 0.077), rank, 0.011, color, "serif")
    canvas.text((0.011, 0.065), suit, 0.009, color, "symbol")
    canvas.text((0.0315, 0.042), suit, 0.03, color, "symbol")
    canvas.text((0.052, 0.011), rank, 0.011, color, "serif", 180)
    return canvas.picture()


def paste_card(canvas, center, width_m, card, turn_degrees):
    """A card picture `width_m` wide on `canvas`, turned counter-clockwise."""
    picture = draw_card(card)
    width_pixels = round(width_m * canvas.scale_x)
    picture = picture.resize((width_pixels, round(width_pixels * 0.088 / 0.063)))
    mask = picture.convert("L").point(lambda value: 255)
    picture, mask = picture.rotate(turn_degrees, expand=True, resample=3), mask.rotate(turn_degrees, expand=True, resample=3)
    middle_x, middle_y = canvas.pixel(center)
    canvas.image.paste(picture, (round(middle_x - picture.width / 2), round(middle_y - picture.height / 2)), mask)


def felt_canvas(outline, pixels_per_m=300):
    left, bottom, width, height = bounds(outline)
    return canvas_for(width, height, pixels_per_m, FELT, origin=(left, bottom))


def draw_roulette_felt():
    canvas = felt_canvas(rounded_rectangle(3.02, 1.17, 0.2))
    line = 0.006
    column_width, row_height, grid_left, grid_top = 0.1, 0.15, 0.08, 0.45
    canvas.polygon([(grid_left, grid_top), (grid_left - 0.09, grid_top - row_height * 1.5), (grid_left, grid_top - row_height * 3)], FELT, CREAM, line)
    canvas.text((grid_left - 0.035, grid_top - row_height * 1.5), "0", 0.04, CREAM, "sans")
    for column in range(12):
        for row in range(3):
            number = column * 3 + (3 - row)
            left, top = grid_left + column * column_width, grid_top - row * row_height
            center = (left + column_width / 2, top - row_height / 2)
            canvas.outline(left, top - row_height, left + column_width, top, CREAM, line)
            canvas.ellipse(center, 0.036, 0.05, RED if number in RED_NUMBERS else BLACK)
            canvas.text(center, str(number), 0.032, CREAM, "sans")
    for row in range(3):
        top = grid_top - row * row_height
        canvas.outline(grid_left + 1.2, top - row_height, grid_left + 1.3, top, CREAM, line)
        canvas.text((grid_left + 1.25, top - row_height / 2), "2 to 1", 0.03, CREAM, "sans", max_width_m=0.085)
    for index, label in enumerate(["1st 12", "2nd 12", "3rd 12"]):
        left = grid_left + index * 0.4
        canvas.outline(left, -0.1, left + 0.4, 0, CREAM, line)
        canvas.text((left + 0.2, -0.05), label, 0.035, CREAM, "sans")
    for index, label in enumerate(["1-18", "Even", "red", "black", "Odd", "19-36"]):
        left = grid_left + index * 0.2
        canvas.outline(left, -0.2, left + 0.2, -0.1, CREAM, line)
        if label in ("red", "black"):
            canvas.polygon([(left + 0.1, -0.115), (left + 0.165, -0.15), (left + 0.1, -0.185), (left + 0.035, -0.15)], RED if label == "red" else BLACK)
        else:
            canvas.text((left + 0.1, -0.15), label, 0.035, CREAM, "sans")
    canvas.arc((WHEEL_X, 0), 0.6, 0, 360, CREAM, 0.004)
    canvas.text((0.68, -0.33), "Roulette", 0.05, CREAM, "serif-italic")
    return canvas.picture()


def draw_blackjack_felt():
    canvas = felt_canvas(kidney(1.25, 2.06))
    for spot in range(7):
        angle = math.radians(25 + spot * 130 / 6)
        center = (math.cos(angle) * 1.03, math.sin(angle) * 1.03)
        canvas.ellipse(center, 0.08, 0.08, None, CREAM, 0.008)
    canvas.arc((0, 0), 0.7, 40, 140, CREAM, 0.004)
    return canvas.picture()


def draw_poker_felt():
    canvas = felt_canvas(stadium(2.56, 1.16))
    canvas.lines(stadium(2.0, 0.66) + stadium(2.0, 0.66)[:1], CREAM, 0.006)
    canvas.lines(stadium(1.92, 0.58) + stadium(1.92, 0.58)[:1], CREAM, 0.003)
    canvas.text((0, -0.42), "♠  ♥  ♣  ♦", 0.05, CREAM, "symbol")
    for slot in range(5):
        left = -0.19 + slot * 0.095 - 0.035
        canvas.outline(left, 0.004, left + 0.07, 0.1, (160, 190, 165), 0.003)
    return canvas.picture()


def draw_wheel():
    """The turning part of the roulette wheel, seen from above: the pockets and their numbers."""
    radius = 0.31
    canvas = canvas_for(2 * radius, 2 * radius, 1000, BLACK, origin=(-radius, -radius))
    segment = 2 * math.pi / len(WHEEL_ORDER)
    for index, number in enumerate(WHEEL_ORDER):
        color = (15, 122, 62) if number == 0 else (RED if number in RED_NUMBERS else BLACK)
        wedge = [(0, 0)] + [(math.cos(index * segment + segment * step / 6) * radius * 1.05, math.sin(index * segment + segment * step / 6) * radius * 1.05) for step in range(7)]
        canvas.polygon(wedge, color)
        middle = (index + 0.5) * segment
        canvas.text((math.cos(middle) * 0.285, math.sin(middle) * 0.285), str(number), 0.02, CREAM, "sans", math.degrees(middle - math.pi / 2))
    canvas.arc((0, 0), 0.262, 0, 360, GOLD, 0.003)
    return canvas.picture()


def gold_border(width, height, background):
    canvas = canvas_for(width, height, 280, background)
    canvas.outline(0.05, 0.05, width - 0.05, height - 0.05, GOLD, 0.012)
    return canvas


def draw_suits_painting():
    canvas = gold_border(0.9, 1.15, (11, 61, 36))
    for index, suit in enumerate("♠♥♦♣"):
        center = (0.9 * (0.71 if index % 2 else 0.29), 1.15 * (0.7 if index < 2 else 0.3))
        canvas.text(center, suit, 0.26, RED if suit in "♥♦" else CREAM, "symbol")
    return canvas.picture()


def draw_lucky_painting():
    canvas = gold_border(0.9, 1.15, (26, 13, 8))
    canvas.text((0.45, 0.82), "Lucky", 0.1, GOLD, "serif-italic")
    canvas.text((0.45, 0.52), "777", 0.24, RED, "serif")
    for star in range(5):
        canvas.text((0.9 * (0.2 + star * 0.15), 0.23), "★", 0.06, GOLD, "symbol")
    return canvas.picture()


def draw_royal_painting():
    canvas = gold_border(1.3, 0.9, (90, 10, 20))
    for index, rank in enumerate(["10", "J", "Q", "K", "A"]):
        turn = (index - 2) * 0.28
        # the cards fan out from a point near the bottom
        center = (0.65 + math.sin(turn) * 0.24, 0.15 + math.cos(turn) * 0.24)
        paste_card(canvas, center, 0.24, rank + "♠", -math.degrees(turn))
    return canvas.picture()


def draw_wood_grain():
    """Dark wood with its grain running across (left to right): for the tables' edges."""
    width, height = 512, 256
    choice = random.Random(11)
    waves = [(choice.uniform(0.004, 0.012), choice.uniform(0, 6.3), choice.uniform(3, 9)) for _ in range(3)]
    rings = [choice.uniform(0.9, 1.6) for _ in range(height)]
    image = Image.new("RGB", (width, height))
    pixels = image.load()
    for pixel_y in range(height):
        for pixel_x in range(width):
            # the grain bends a little along the board
            bent = pixel_y + sum(amplitude * math.sin(pixel_x * speed + phase) for speed, phase, amplitude in waves)
            line = 0.5 + 0.5 * math.sin(bent * 0.32 * rings[int(bent) % height])
            fine = choice.uniform(-0.06, 0.06)
            shade = 0.72 + 0.28 * line ** 3 + fine
            pixels[pixel_x, pixel_y] = (int(68 * shade), int(34 * shade), int(17 * shade))
    return image


def draw_dice_painting():
    canvas = gold_border(1.3, 0.9, (11, 42, 74))
    for center, size, turn, pips in (((0.49, 0.43), 0.32, 0.25, [(-1, 1), (0, 0), (1, -1)]), ((0.83, 0.47), 0.32, -0.3, [(-1, -1), (1, -1), (-1, 1), (1, 1)])):
        cosine, sine = math.cos(turn), math.sin(turn)

        def turned(offset_x, offset_y):
            return (center[0] + offset_x * cosine - offset_y * sine, center[1] + offset_x * sine + offset_y * cosine)

        half = size / 2
        canvas.polygon([turned(-half, -half), turned(half, -half), turned(half, half), turned(-half, half)], (253, 252, 247))
        for pip_x, pip_y in pips:
            canvas.ellipse(turned(pip_x * size * 0.28, pip_y * size * 0.28), size * 0.09, size * 0.09, RED)
    return canvas.picture()


def draw_chips_painting():
    canvas = gold_border(1.3, 0.9, (16, 26, 58))
    for share_x, share_y, count, color in ((0.3, 0.25, 9, RED), (0.5, 0.22, 13, (29, 79, 160)), (0.7, 0.25, 7, (15, 122, 62)), (0.42, 0.55, 5, BLACK), (0.6, 0.52, 6, CREAM)):
        for chip in range(count):
            center = (1.3 * share_x, 0.9 * share_y + chip * 0.026)
            canvas.ellipse(center, 0.14, 0.052, color, CREAM if color != CREAM else RED, 0.006)
    return canvas.picture()


def draw_blackjack_painting():
    canvas = gold_border(0.9, 1.15, FELT)
    paste_card(canvas, (0.33, 0.42), 0.32, "A♠", 10)
    paste_card(canvas, (0.57, 0.42), 0.32, "K♥", -10)
    canvas.text((0.45, 0.94), "21", 0.16, GOLD, "serif")
    return canvas.picture()


def draw_roulette_painting():
    canvas = gold_border(2.6, 1.0, (11, 61, 36))
    center, radius = (1.3, 0.5), 0.4
    canvas.ellipse(center, radius * 1.12, radius * 1.12, (74, 36, 20))
    segment = 360 / len(WHEEL_ORDER)
    for index, number in enumerate(WHEEL_ORDER):
        color = (15, 122, 62) if number == 0 else (RED if number in RED_NUMBERS else BLACK)
        wedge = [center] + [(center[0] + math.cos(math.radians(index * segment + segment * step / 4)) * radius, center[1] + math.sin(math.radians(index * segment + segment * step / 4)) * radius) for step in range(5)]
        canvas.polygon(wedge, color)
    canvas.ellipse(center, radius * 0.6, radius * 0.6, (122, 74, 36))
    canvas.ellipse(center, radius * 0.12, radius * 0.12, GOLD)
    canvas.ellipse((center[0] + radius * 0.8, center[1] + radius * 0.3), 0.018, 0.018, (255, 255, 255))
    canvas.text((0.5, 0.5), "Place bets", 0.1, GOLD, "serif-italic")
    canvas.text((2.1, 0.5), "Good luck", 0.1, GOLD, "serif-italic")
    return canvas.picture()


def draw_symbol(canvas, symbol, center):
    """One slot machine symbol, about 0.1 m, at `center`."""
    center_x, center_y = center
    if symbol in ("red seven", "blue seven"):
        canvas.text((center_x, center_y), "7", 0.085, RED if symbol == "red seven" else (29, 79, 160), "serif")
    elif symbol in ("bar", "double bar"):
        rows = [0] if symbol == "bar" else [0.021, -0.021]
        for row in rows:
            canvas.rectangle(center_x - 0.045, center_y + row - 0.017, center_x + 0.045, center_y + row + 0.017, BLACK)
            canvas.text((center_x, center_y + row), "BAR", 0.018, (253, 252, 247), "sans")
    elif symbol == "cherries":
        canvas.lines([(center_x - 0.022, center_y - 0.008), (center_x + 0.01, center_y + 0.04)], (46, 125, 50), 0.005)
        canvas.lines([(center_x + 0.02, center_y - 0.012), (center_x + 0.01, center_y + 0.04)], (46, 125, 50), 0.005)
        canvas.ellipse((center_x - 0.022, center_y - 0.02), 0.018, 0.018, RED)
        canvas.ellipse((center_x + 0.02, center_y - 0.024), 0.018, 0.018, RED)
    elif symbol == "star":
        canvas.text((center_x, center_y), "★", 0.075, (224, 164, 0), "symbol")
    elif symbol == "diamond":
        canvas.polygon([(center_x, center_y + 0.045), (center_x + 0.032, center_y), (center_x, center_y - 0.045), (center_x - 0.032, center_y)], (29, 120, 200))
    else:  # lemon
        canvas.ellipse((center_x, center_y), 0.04, 0.029, (242, 210, 46), (200, 164, 0), 0.003)


SYMBOLS = ["red seven", "bar", "cherries", "star", "diamond", "lemon", "blue seven", "double bar"]


def draw_reel(symbols):
    """One reel behind the glass: three symbols above each other, 0.14 x 0.34 m."""
    canvas = canvas_for(0.14, 0.34, 500, (253, 252, 247))
    for row, symbol in enumerate(symbols):
        middle = 0.34 - (row + 0.5) * 0.34 / 3
        canvas.rectangle(0, middle + 0.34 / 6 - 0.002, 0.14, middle + 0.34 / 6, (216, 210, 192))
        draw_symbol(canvas, symbol, (0.07, middle))
    return canvas.picture()


def draw_sign(width, height, words, color, background, style="serif"):
    canvas = canvas_for(width, height, 400, background)
    canvas.text((width / 2, height / 2), words, height * 0.55, color, style, max_width_m=width * 0.9)
    return canvas.picture()


def draw_jackpot():
    canvas = canvas_for(0.56, 0.24, 700, (20, 4, 10))
    canvas.text((0.28, 0.15), "JACKPOT", 0.075, (255, 207, 106), "serif", max_width_m=0.5)
    canvas.text((0.28, 0.055), "★  ★  ★", 0.04, (255, 90, 90), "symbol")
    return canvas.picture()


def draw_belly():
    canvas = canvas_for(0.5, 0.18, 600, (42, 8, 20))
    canvas.text((0.25, 0.09), "Triple 7", 0.07, (255, 207, 106), "serif-italic")
    canvas.text((0.05, 0.09), "★", 0.04, (255, 207, 106), "symbol")
    canvas.text((0.45, 0.09), "★", 0.04, (255, 207, 106), "symbol")
    return canvas.picture()


def draw_exchange_screen():
    """The screen at a cashier's window: dollars and chips with arrows between them."""
    canvas = canvas_for(0.25, 0.165, 1000, (6, 18, 30))
    canvas.text((0.06, 0.0825), "$", 0.07, (255, 207, 106), "serif")
    arrow = (127, 212, 255)
    canvas.lines([(0.1, 0.1), (0.15, 0.1), (0.138, 0.111)], arrow, 0.006)
    canvas.lines([(0.15, 0.067), (0.1, 0.067), (0.112, 0.056)], arrow, 0.006)
    canvas.ellipse((0.197, 0.0825), 0.032, 0.032, RED, CREAM, 0.005)
    return canvas.picture()


def draw_jukebox_window():
    """The jukebox's window: a record on its turntable in the dark, a few song cards beside it."""
    canvas = canvas_for(0.6, 0.36, 800, (14, 10, 34))
    canvas.ellipse((0.3, 0.17), 0.125, 0.125, (16, 16, 18))
    for groove in (0.11, 0.095, 0.08, 0.065):
        canvas.arc((0.3, 0.17), groove, 0, 360, (44, 44, 52), 0.002)
    canvas.ellipse((0.3, 0.17), 0.04, 0.04, RED, GOLD, 0.004)
    canvas.ellipse((0.3, 0.17), 0.006, 0.006, CREAM)
    canvas.line((0.47, 0.31), (0.36, 0.2), (200, 200, 210), 0.008)
    for side in (-1, 1):
        for row in range(4):
            left = 0.3 + side * 0.245 - 0.035
            bottom = 0.05 + row * 0.07
            canvas.rectangle(left, bottom, left + 0.07, bottom + 0.05, CREAM)
            canvas.line((left + 0.01, bottom + 0.025), (left + 0.06, bottom + 0.025), RED, 0.004)
    return canvas.picture()


def draw_rug():
    canvas = canvas_for(2.6, 1.5, 150, (14, 26, 58))
    canvas.outline(0.07, 0.07, 2.53, 1.43, GOLD, 0.05)
    canvas.outline(0.16, 0.16, 2.44, 1.34, GOLD, 0.015)
    canvas.ellipse((1.3, 0.75), 0.31, 0.31, RED, CREAM, 0.06)
    canvas.ellipse((1.3, 0.75), 0.13, 0.13, GOLD)
    return canvas.picture()


def draw_marble():
    canvas = canvas_for(1.0, 0.5, 400, (239, 233, 220))
    for vein in range(14):
        shade = 110 + (vein * 37) % 40
        point_x, point_y, points = (vein * 0.19) % 1.0, 0.0, []
        while point_y <= 0.52:
            points.append((point_x, point_y))
            point_x += math.sin(point_y * 25 + vein) * 0.028
            point_y += 0.035
        canvas.lines(points, (shade, shade - 8, shade - 18), 0.002 + (vein % 3) * 0.0015)
    return canvas.picture(blur_m=0.001)


def add_pictures(atlas):
    """Puts every color and picture of the room's inside into `atlas`."""
    for name, (color, _) in COLORS.items():
        atlas.add_color(name, color)
    atlas.add("wood grain", draw_wood_grain())
    atlas.add("felt roulette", draw_roulette_felt())
    atlas.add("felt blackjack", draw_blackjack_felt())
    atlas.add("felt poker", draw_poker_felt())
    atlas.add("wheel", draw_wheel())
    atlas.add("card back", draw_card(None))
    for card in CARDS:
        atlas.add("card " + card, draw_card(card))
    choice = random.Random(7)
    for machine in range(len(SLOT_MACHINES_X)):
        for reel in range(3):
            atlas.add("reel %d %d" % (machine, reel), draw_reel([choice.choice(SYMBOLS) for _ in range(3)]))
    atlas.add("jackpot", draw_jackpot())
    atlas.add("belly", draw_belly())
    atlas.add("display", draw_sign(0.44, 0.1, "PLAY", (120, 220, 255), (0, 0, 0), "mono"))
    atlas.add("cashier sign", draw_sign(1.6, 0.3, "CASHIER", (255, 207, 106), (20, 4, 10)))
    for window in range(1, 4):
        atlas.add("window %d" % window, draw_sign(0.14, 0.1, str(window), (255, 207, 106), (20, 4, 10)))
    atlas.add("table sign", draw_sign(0.16, 0.09, "21", (255, 207, 106), (20, 4, 10)))
    atlas.add("exit sign", draw_sign(0.46, 0.16, "EXIT", (255, 255, 255), (20, 150, 70), "sans"))
    atlas.add("exchange", draw_exchange_screen())
    atlas.add("rug", draw_rug())
    atlas.add("jukebox window", draw_jukebox_window())
    atlas.add("jukebox sign", draw_sign(0.42, 0.09, "JUKEBOX", (255, 207, 106), (20, 4, 10)))
    atlas.add("marble", draw_marble())
    atlas.add("painting suits", draw_suits_painting())
    atlas.add("painting lucky", draw_lucky_painting())
    atlas.add("painting royal", draw_royal_painting())
    atlas.add("painting dice", draw_dice_painting())
    atlas.add("painting chips", draw_chips_painting())
    atlas.add("painting blackjack", draw_blackjack_painting())
    atlas.add("painting roulette", draw_roulette_painting())


# == Furniture ================================================================


class Builder:
    """Shapes painted from the atlas."""

    def __init__(self, atlas):
        self.atlas = atlas

    def paint(self, name):
        return (COLORS[name][1], self.atlas.color(name))

    def grain(self, name):
        """A paint with the grain of picture `name` along the shape (tubes, sides of prisms)."""
        return (FURNITURE, self.atlas.color(name), lambda along, around: self.atlas.point(name, along, around))

    def picture_of(self, name, outline):
        """(material, texture_point_of) that lays picture `name` over `outline`'s bounds."""
        left, bottom, width, height = bounds(outline)
        return (FURNITURE, lambda point_x, point_y: self.atlas.point(name, (point_x - left) / width, (point_y - bottom) / height))

    def chip_stack(self, faces, position, height, count, color):
        lathe(faces, self.paint(color), cylinder(0.02, count * 0.0037), (position[0], position[1], height), segments=12)

    def card(self, faces, position, height, turn, card):
        """A card lying flat, its top `turn` radians from +y."""
        own = []
        box(own, self.paint("white"), (0.063, 0.088, 0.0015), (0, 0, 0.00075))
        panel(own, FURNITURE, self.atlas.corners("card " + card if card else "card back"), (0, 0, 0.0016), (1, 0, 0), (0, 1, 0), 0.063, 0.088)
        faces += moved(own, turn, (position[0], position[1], height))

    def stool(self, faces, position, facing):
        """A bar stool at `position`, its seat towards `facing` (the backrest on the other side)."""
        own = []
        chrome, seat = self.paint("chrome"), self.paint("seat leather")
        lathe(own, chrome, [(0, 0), (0.24, 0), (0.25, 0.01), (0.22, 0.025), (0.05, 0.035), (0, 0.035)], segments=20)
        rod(own, chrome, (0, 0, 0.03), (0, 0, 0.65), 0.028)
        tube(own, chrome, circle(0.17, 0.3, 20), 0.012, closed=True, sides=6)
        lathe(own, seat, [(0, 0.64), (0.19, 0.64), (0.21, 0.66), (0.21, 0.7), (0.18, 0.725), (0, 0.73)], segments=20)
        lathe(own, seat, [(0.185, 0.76), (0.2, 0.76), (0.2, 0.96), (0.185, 0.96)], segments=10, start=0.15 * math.pi, sweep=0.7 * math.pi)
        for side in (-1, 1):
            post_x, post_y = -math.sin(side * 0.9) * 0.19, math.cos(side * 0.9) * 0.19
            rod(own, chrome, (post_x, post_y, 0.7), (post_x, post_y, 0.8), 0.01, sides=6)
        away = game_models.normalized([position[0] - facing[0], position[1] - facing[1], 0])
        faces += moved(own, math.atan2(-away[0], away[1]), (position[0], position[1], 0))

    def ring(self, faces, color, outline, height, radius):
        """A thin closed tube along `outline` at `height`: trims, piping, inlays."""
        tube(faces, self.paint(color), [list(point) + [height] for point in outline], radius, closed=True, sides=6)

    def table_top(self, faces, base, top, felt, felt_picture):
        """The dark under part, the wooden top (dark wood with its grain) and the felt on it
        (outlines), with gold trims along the under part, the top's lower edge and around the felt."""
        prism(faces, self.paint("dark wood"), base, 0.7, 0.83)
        prism(faces, self.grain("wood grain"), top, 0.81, TABLE_TOP, top_picture=self.picture_of("wood grain", top))
        prism(faces, self.paint("felt"), felt, TABLE_TOP, TABLE_TOP + 0.032, top_picture=self.picture_of(felt_picture, felt))
        self.table_trims(faces, base, top, felt, TABLE_TOP + 0.032)

    def table_trims(self, faces, base, top, felt, felt_top):
        self.ring(faces, "gold", base, 0.705, 0.006)
        self.ring(faces, "gold", top, 0.83, 0.006)
        self.ring(faces, "gold", felt, felt_top, 0.004)

    def cup_holder(self, faces, position, height):
        """A chrome ring in the table's wooden edge."""
        lathe(faces, self.paint("chrome"), [(0, 0), (0.038, 0), (0.038, 0.006), (0.03, 0.006), (0.03, 0.002), (0, 0.002)], (position[0], position[1], height), segments=16)


WHEEL_X = -1.12  # m from the roulette table's middle


def roulette(builder):
    """(the table, its stools)"""
    faces, stools = [], []
    paint = builder.paint
    for leg_x in (-1.3, 1.3):
        for leg_y in (-0.48, 0.48):
            profile = [(0, 0), (0.055, 0), (0.055, 0.035), (0.032, 0.06), (0.026, 0.25), (0.045, 0.33), (0.045, 0.37), (0.026, 0.45), (0.03, 0.62), (0.05, 0.66), (0.05, 0.72), (0, 0.72)]
            lathe(faces, paint("wood"), profile, (leg_x, leg_y, 0), segments=12)
            lathe(faces, paint("gold"), cylinder(0.058, 0.02), (leg_x, leg_y, 0), segments=12)
            lathe(faces, paint("gold"), cylinder(0.047, 0.012), (leg_x, leg_y, 0.344), segments=12)
    # a foot rail between the legs
    for leg_y in (-0.48, 0.48):
        rod(faces, paint("chrome"), (-1.3, leg_y, 0.2), (1.3, leg_y, 0.2), 0.014, sides=8)
    builder.table_top(faces, rounded_rectangle(3.0, 1.15, 0.22), rounded_rectangle(3.25, 1.4, 0.3), rounded_rectangle(3.02, 1.17, 0.2), "felt roulette")
    rail = rounded_rectangle(3.13, 1.28, 0.26)
    tube(faces, builder.grain("wood grain"), [list(point) + [0.97] for point in rail], 0.055, closed=True)
    builder.ring(faces, "gold", rail, 0.913, 0.012)
    felt_top = TABLE_TOP + 0.032
    # the croupier's rake and the marker on the last winning number
    rod(faces, paint("light wood"), (-0.1, 0.42, felt_top + 0.008), (0.75, 0.42, felt_top + 0.008), 0.007, sides=6)
    box(faces, paint("black"), (0.025, 0.13, 0.012), (0.76, 0.42, felt_top + 0.006))
    lathe(faces, paint("chrome"), [(0, 0), (0.018, 0), (0.018, 0.012), (0.006, 0.02), (0.006, 0.05), (0.012, 0.058), (0, 0.062)], (0.83, -0.08, felt_top), segments=12)
    for position, count, color in (((0.33, 0.3), 4, "chip red"), ((0.63, 0.15), 6, "chip blue"), ((0.48, -0.05), 3, "chip green"), ((1.03, -0.15), 5, "chip black")):
        builder.chip_stack(faces, position, felt_top, count, color)
    for seat in roulette_seats():
        builder.stool(stools, seat, (0, 0))
    faces += moved(roulette_wheel(builder), 0, (WHEEL_X, 0, felt_top))
    return faces, stools


def roulette_seats():
    """The roulette table's seven stools (m from its middle): three along each long side, one at
    the end away from the wheel."""
    return [(stool_x, -1.05) for stool_x in (-0.1, 0.55, 1.2)] + [(stool_x, 1.05) for stool_x in (-0.1, 0.55, 1.2)] + [(1.95, 0)]


def roulette_seats_in_room():
    """The roulette stools in the room [x, y] (the table stands as built, see make_faces)."""
    return [[ROULETTE[0] + seat_x, ROULETTE[1] + seat_y] for seat_x, seat_y in roulette_seats()]


def roulette_wheel(builder):
    faces = []
    paint = builder.paint
    lathe(faces, paint("dark wood"), cylinder(0.55, 0.03, 0.54), segments=36)
    lathe(faces, paint("wood"), [(0.46, 0.15), (0.48, 0.17), (0.52, 0.17), (0.55, 0.15), (0.55, 0.03), (0.5, 0.03)], segments=48)
    lathe(faces, paint("light wood"), [(0.31, 0.075), (0.38, 0.1), (0.44, 0.135), (0.46, 0.15), (0.46, 0.03), (0.31, 0.03)], segments=48)
    for index in range(8):
        diamond = []
        box(diamond, paint("gold"), (0.036, 0.014, 0.01), (0.4, 0, 0.114))
        faces += moved(diamond, index * math.pi / 4)
    # the pockets: a ring with the wheel's picture
    segments = 74
    for step in range(segments):
        angles = (2 * math.pi * step / segments, 2 * math.pi * (step + 1) / segments)
        corners = [[math.cos(angle) * radius, math.sin(angle) * radius, 0.075] for radius, angle in ((0.2, angles[0]), (0.31, angles[0]), (0.31, angles[1]), (0.2, angles[1]))]
        texture_points = [builder.atlas.point("wheel", (corner[0] + 0.31) / 0.62, (corner[1] + 0.31) / 0.62) for corner in corners]
        game_models.add_face(faces, FURNITURE, corners, [[0, 0, 1]] * 4, texture_points)
    for index in range(len(WHEEL_ORDER)):
        fret = []
        box(fret, paint("gold"), (0.055, 0.003, 0.014), (0.235, 0, 0.082))
        faces += moved(fret, index * 2 * math.pi / len(WHEEL_ORDER))
    lathe(faces, paint("light wood"), [(0.2, 0.074), (0.17, 0.085), (0.1, 0.115), (0.06, 0.128), (0, 0.13), (0, 0.074)], segments=36)
    lathe(faces, paint("gold"), cylinder(0.06, 0.03, 0.045), (0, 0, 0.13), segments=16)
    rod(faces, paint("gold"), (0, 0, 0.15), (0, 0, 0.25), 0.014)
    for index in range(4):
        angle = index * math.pi / 2
        end = (math.cos(angle) * 0.11, math.sin(angle) * 0.11, 0.23)
        rod(faces, paint("gold"), (0, 0, 0.23), end, 0.007, sides=6)
        ellipsoid(faces, paint("gold"), end, (0.013, 0.013, 0.013), segments=8)
    ellipsoid(faces, paint("gold"), (0, 0, 0.26), (0.016, 0.016, 0.016), segments=8)
    ellipsoid(faces, paint("white"), (math.cos(0.7) * 0.255, math.sin(0.7) * 0.255, 0.09), (0.01, 0.01, 0.01), segments=8)
    return faces


def blackjack(builder):
    """(the table, its stools), built with the players at +y; turned so they face the room."""
    faces, stools = [], []
    paint, atlas = builder.paint, builder.atlas
    for pedestal_x in (-0.55, 0.55):
        lathe(faces, paint("wood"), [(0, 0), (0.3, 0), (0.3, 0.03), (0.12, 0.06), (0.09, 0.1), (0.08, 0.7), (0.14, 0.76), (0, 0.76)], (pedestal_x, 0.7, 0), segments=20)
        for band_z in (0.1, 0.62):
            lathe(faces, paint("gold"), cylinder(0.092, 0.02), (pedestal_x, 0.7, band_z), segments=16)
    # a chrome foot ring along the players' side
    foot = [[math.cos(angle) * 1.1, math.sin(angle) * 1.1, 0.22] for angle in (math.radians(28 + step * 124 / 24) for step in range(25))]
    tube(faces, paint("chrome"), foot, 0.015, sides=8)
    for post in (foot[0], foot[12], foot[-1]):
        rod(faces, paint("chrome"), (post[0], post[1], 0), (post[0], post[1], 0.22), 0.012, sides=6)
    builder.table_top(faces, kidney(1.25, 2.0), kidney(1.36, 1.97), kidney(1.25, 2.06), "felt blackjack")
    corner_x, corner_y = kidney_corner(1.31, 1.98)
    start = math.atan2(corner_y, corner_x)
    rail = [[math.cos(angle) * 1.31, math.sin(angle) * 1.31, 0.97] for angle in (start + (math.pi - 2 * start) * step / 64 for step in range(65))]
    tube(faces, builder.grain("wood grain"), rail, 0.055)
    tube(faces, paint("gold"), [[point_x, point_y, 0.913] for point_x, point_y, _ in rail], 0.012, sides=6)
    for end in (rail[0], rail[-1]):
        ellipsoid(faces, builder.grain("wood grain"), end, (0.055, 0.055, 0.055), segments=10)
    felt_top = TABLE_TOP + 0.032
    # the table's sign on the dealer's side
    box(faces, paint("gold"), (0.05, 0.03, 0.02), (0.36, 0.36, felt_top + 0.01))
    box(faces, paint("black"), (0.18, 0.012, 0.11), (0.36, 0.36, felt_top + 0.075))
    panel(faces, GLOW, atlas.corners("table sign"), (0.36, 0.367, felt_top + 0.075), (-1, 0, 0), (0, 0, 1), 0.16, 0.09)
    # the dealer's chip tray
    box(faces, paint("black"), (0.66, 0.17, 0.03), (0, 0.43, TABLE_TOP + 0.045))
    for index, color in enumerate(["chip white", "chip red", "chip blue", "chip green", "chip black", "chip purple", "gold", "chip red"]):
        slot_x = -0.28 + index * 0.08
        box(faces, paint("chrome"), (0.004, 0.16, 0.03), (slot_x - 0.04, 0.43, TABLE_TOP + 0.07))
        rod(faces, paint(color), (slot_x, 0.355, TABLE_TOP + 0.075), (slot_x, 0.505, TABLE_TOP + 0.075), 0.02)
    shoe = []
    box(shoe, paint("black"), (0.13, 0.22, 0.1), (0, 0, 0))
    faces += moved(shoe, 0.5, (0.66, 0.4, TABLE_TOP + 0.08), tilt=0.12)
    holder = []
    box(holder, paint("glass"), (0.1, 0.12, 0.12), (0, 0, 0))
    faces += moved(holder, -0.5, (-0.66, 0.4, TABLE_TOP + 0.09))
    hands = [("K♠", "7♦"), ("A♥", "10♣"), ("9♦", "5♠")]
    for hand, spot in zip(hands, (1, 3, 5)):
        angle = math.radians(25 + spot * 130 / 6)
        turn = angle - math.pi / 2  # the cards' tops towards the dealer
        builder.card(faces, (math.cos(angle) * 0.86 - 0.02, math.sin(angle) * 0.86), felt_top + 0.001, turn + math.pi + 0.1, hand[0])
        builder.card(faces, (math.cos(angle) * 0.86 + 0.02, math.sin(angle) * 0.86 + 0.01), felt_top + 0.003, turn + math.pi - 0.1, hand[1])
        builder.chip_stack(faces, (math.cos(angle) * 1.03, math.sin(angle) * 1.03), felt_top, 4, "chip blue" if spot == 3 else "chip red")
    builder.card(faces, (-0.04, 0.6), felt_top + 0.001, math.pi + 0.05, "Q♥")
    builder.card(faces, (0.03, 0.6), felt_top + 0.003, math.pi - 0.05, None)
    for seat_x, seat_y in blackjack_seats():
        builder.stool(stools, (seat_x, seat_y), (0, 0))
    return faces, stools


def blackjack_seats():
    """The blackjack table's five stools (m from its middle, the players at +y)."""
    return [(math.cos(math.radians(30 + seat * 30)) * 1.75, math.sin(math.radians(30 + seat * 30)) * 1.75) for seat in range(5)]


def blackjack_seats_in_room():
    """The blackjack stools in the room [x, y] (the table is turned half around, see make_faces)."""
    return [[BLACKJACK[0] - seat_x, BLACKJACK[1] - seat_y] for seat_x, seat_y in blackjack_seats()]


SLOT_MACHINE_FRONT = 0.76  # m from the back wall to the front of the slot machines (their block)


def slot_machine_stools_in_room(depth):
    """The stool in front of each slot machine [x, y] (the machines stand at the back wall)."""
    return [[machine_x, depth / 2 - SLOT_MACHINE_FRONT / 2 - SLOT_STOOL] for machine_x in SLOT_MACHINES_X]


def poker_seats():
    """The poker table's nine stools (m from its middle), around it from the dealer (+y)."""
    return [stadium_point(4.0, 2.6, seat / 10) for seat in range(1, 10)]


def poker_seats_in_room():
    """The poker stools in the room [x, y] (the table stands as built, see make_faces)."""
    return [[POKER[0] + seat_x, POKER[1] + seat_y] for seat_x, seat_y in poker_seats()]


def poker(builder):
    """(the table, its nine stools); the dealer at +y."""
    faces, stools = [], []
    paint = builder.paint
    for pedestal_x in (-0.75, 0.75):
        lathe(faces, paint("wood"), [(0, 0), (0.34, 0), (0.34, 0.03), (0.14, 0.07), (0.1, 0.12), (0.09, 0.68), (0.16, 0.76), (0, 0.76)], (pedestal_x, 0, 0), segments=20)
    prism(faces, paint("dark wood"), stadium(2.85, 1.45), 0.7, 0.83)
    prism(faces, paint("wood"), stadium(3.05, 1.65), 0.81, TABLE_TOP)
    prism(faces, paint("light wood"), stadium(2.74, 1.34), TABLE_TOP, TABLE_TOP + 0.031)
    felt = stadium(2.56, 1.16)
    prism(faces, paint("felt"), felt, TABLE_TOP, TABLE_TOP + 0.033, top_picture=builder.picture_of("felt poker", felt))
    felt_top = TABLE_TOP + 0.033
    builder.table_trims(faces, stadium(2.85, 1.45), stadium(3.05, 1.65), felt, felt_top)
    builder.ring(faces, "gold", stadium(2.74, 1.34), TABLE_TOP + 0.031, 0.004)
    rail = stadium(2.9, 1.5)
    tube(faces, builder.grain("wood grain"), [list(point) + [0.97] for point in rail], 0.055, closed=True)
    builder.ring(faces, "gold", rail, 0.913, 0.012)
    for pedestal_x in (-0.75, 0.75):
        for band_z in (0.1, 0.6):
            lathe(faces, paint("gold"), cylinder(0.1, 0.02), (pedestal_x, 0, band_z), segments=16)
    # the dealer's card shuffler
    box(faces, paint("black"), (0.16, 0.2, 0.09), (0.42, 0.5, felt_top + 0.045))
    box(faces, paint("button blue"), (0.1, 0.004, 0.012), (0.42, 0.398, felt_top + 0.06))
    for slot, card in enumerate(CARDS[:5]):
        builder.card(faces, (-0.19 + slot * 0.095, 0.052), felt_top + 0.001, 0, card)
    for position, count, color in (((-0.05, 0.25), 7, "chip red"), ((0.0, 0.27), 5, "chip black"), ((0.05, 0.24), 9, "chip blue")):
        builder.chip_stack(faces, position, felt_top, count, color)
    box(faces, paint("black"), (0.5, 0.1, 0.03), (0, 0.47, TABLE_TOP + 0.045))
    for slot, color in enumerate(["chip red", "chip blue", "chip green", "chip black", "chip white"]):
        rod(faces, paint(color), (-0.18 + slot * 0.09, 0.425, TABLE_TOP + 0.07), (-0.18 + slot * 0.09, 0.515, TABLE_TOP + 0.07), 0.02)
    seat_colors = [None, "chip red", "chip blue", "chip green", "chip black", "chip purple", "chip red", "chip blue", "chip black", "chip green"]
    for seat, seat_point in enumerate(poker_seats(), 1):
        chip_point = stadium_point(2.1, 0.7, seat / 10)
        hand_point = stadium_point(2.36, 0.96, seat / 10)
        builder.stool(stools, seat_point, (0, 0))
        builder.cup_holder(faces, stadium_point(2.65, 1.25, seat / 10 + 0.035), TABLE_TOP + 0.031)
        builder.chip_stack(faces, chip_point, felt_top, 3 + (seat * 5) % 7, seat_colors[seat])
        if seat % 3:
            # two cards face down, their tops towards the middle
            turn = math.atan2(hand_point[0], -hand_point[1])
            builder.card(faces, (hand_point[0] - 0.018, hand_point[1]), felt_top + 0.001, turn + 0.12, None)
            builder.card(faces, (hand_point[0] + 0.018, hand_point[1]), felt_top + 0.003, turn - 0.12, None)
    lathe(faces, paint("white"), cylinder(0.03, 0.008), (stadium_point(2.1, 0.7, 0.5)[0] + 0.08, stadium_point(2.1, 0.7, 0.5)[1], felt_top), segments=16)
    return faces, stools


def slot_machine(builder, machine):
    """One machine, its front towards -y (the room), its back on the wall."""
    faces = []
    paint, atlas = builder.paint, builder.atlas
    cabinet = paint("cabinet red" if machine % 2 == 0 else "cabinet blue")
    box(faces, cabinet, (0.62, 0.55, 0.74), (0, 0, 0.37))
    box(faces, paint("gold"), (0.64, 0.57, 0.04), (0, 0, 0.76))
    box(faces, paint("black"), (0.64, 0.57, 0.06), (0, 0, 0.03))
    box(faces, cabinet, (0.62, 0.45, 1.0), (0, 0.05, 1.28))
    panel(faces, GLOW, atlas.corners("belly"), (0, -0.277, 0.6), (1, 0, 0), (0, 0, 1), 0.5, 0.18)
    box(faces, paint("chrome"), (0.4, 0.09, 0.09), (0, -0.3, 0.4))
    box(faces, paint("black"), (0.34, 0.07, 0.05), (0, -0.312, 0.425))
    # the buttons on a sloped deck
    deck = []
    box(deck, paint("black"), (0.62, 0.22, 0.05), (0, 0, 0))
    for index, color in enumerate(["button red", "button yellow", "button blue", "button white"]):
        lathe(deck, paint(color), cylinder(0.022, 0.018), (-0.22 + index * 0.075, -0.02, 0.021), segments=12)
    lathe(deck, paint("button green"), cylinder(0.045, 0.022), (0.2, -0.02, 0.021), segments=16)
    faces += moved(deck, 0, (0, -0.27, 0.83), tilt=0.3)
    # the reels behind a gold frame
    box(faces, paint("black"), (0.52, 0.02, 0.44), (0, -0.185, 1.38))
    for frame_z in (1.38 - 0.21, 1.38 + 0.21):
        box(faces, paint("gold"), (0.54, 0.025, 0.04), (0, -0.19, frame_z))
    for side in (-1, 1):
        box(faces, paint("gold"), (0.04, 0.025, 0.46), (side * 0.25, -0.19, 1.38))
    for reel in range(3):
        panel(faces, FURNITURE, atlas.corners("reel %d %d" % (machine, reel)), (-0.155 + reel * 0.155, -0.197, 1.38), (1, 0, 0), (0, 0, 1), 0.14, 0.34)
    for divider_x in (-0.0775, 0.0775):
        box(faces, paint("black"), (0.012, 0.01, 0.36), (divider_x, -0.199, 1.38))
    box(faces, paint("button red"), (0.48, 0.004, 0.006), (0, -0.205, 1.38))
    panel(faces, GLOW, atlas.corners("display"), (0, -0.177, 1.04), (1, 0, 0), (0, 0, 1), 0.44, 0.1)
    # the topper with the jackpot sign and a lit arch
    box(faces, cabinet, (0.62, 0.4, 0.28), (0, 0.07, 1.92))
    panel(faces, GLOW, atlas.corners("jackpot"), (0, -0.132, 1.92), (1, 0, 0), (0, 0, 1), 0.56, 0.24)
    arch = []
    prism(arch, paint("arch"), [(math.cos(math.pi * step / 24) * 0.31, math.sin(math.pi * step / 24) * 0.31) for step in range(25)], -0.2, 0.2)
    faces += moved(arch, 0, (0, 0.07, 2.06), tilt=math.pi / 2)
    box(faces, paint("gold"), (0.64, 0.42, 0.03), (0, 0.07, 2.065))
    for bulb in range(11):
        angle = math.pi * bulb / 10
        ellipsoid(faces, paint("bulb"), (math.cos(angle) * 0.27, -0.135, 2.06 + math.sin(angle) * 0.27), (0.016, 0.016, 0.016), segments=8)
    for side in (-1, 1):
        box(faces, paint("strip"), (0.02, 0.02, 1.0), (side * 0.315, -0.175, 1.28))
    # trims: a chrome kick plate, frames around the belly and the jackpot sign
    box(faces, paint("chrome"), (0.6, 0.004, 0.04), (0, -0.287, 0.035))
    frame(faces, paint("chrome"), (0, -0.282, 0.6), 0.56, 0.24, 0.025, 0.01)
    frame(faces, paint("gold"), (0, -0.137, 1.92), 0.6, 0.27, 0.02, 0.01)
    # two speakers under the belly
    for side in (-1, 1):
        speaker_x = side * 0.17
        box(faces, paint("black"), (0.14, 0.006, 0.14), (speaker_x, -0.278, 0.2))
        tube(faces, paint("chrome"), [[speaker_x + math.cos(angle) * 0.065, -0.282, 0.2 + math.sin(angle) * 0.065] for angle in (2 * math.pi * step / 20 for step in range(20))], 0.006, closed=True, sides=6)
        for line_z in (0.17, 0.2, 0.23):
            rod(faces, paint("steel"), (speaker_x - 0.05, -0.283, line_z), (speaker_x + 0.05, -0.283, line_z), 0.004, sides=4)
    # a bill slot and a card reader over the buttons
    box(faces, paint("black"), (0.12, 0.03, 0.07), (0.17, -0.19, 0.93))
    box(faces, paint("button green"), (0.08, 0.004, 0.008), (0.17, -0.206, 0.94))
    box(faces, paint("chrome"), (0.09, 0.03, 0.06), (-0.17, -0.19, 0.93))
    box(faces, paint("button blue"), (0.06, 0.004, 0.006), (-0.17, -0.206, 0.935))
    # the candle that lights up on a win
    rod(faces, paint("chrome"), (0.24, 0.2, 2.08), (0.24, 0.2, 2.36), 0.012, sides=8)
    lathe(faces, paint("arch"), cylinder(0.035, 0.07), (0.24, 0.2, 2.36), segments=12)
    lathe(faces, paint("bulb"), cylinder(0.035, 0.07), (0.24, 0.2, 2.43), segments=12)
    lathe(faces, paint("chrome"), [(0, 0), (0.038, 0), (0.038, 0.01), (0.02, 0.025), (0, 0.03)], (0.24, 0.2, 2.5), segments=12)
    # the lever
    rod(faces, paint("chrome"), (0.31, 0, 1.15), (0.36, 0, 1.15), 0.035)
    rod(faces, paint("chrome"), (0.385, 0, 1.15), (0.385, 0, 1.5), 0.012, sides=8)
    ellipsoid(faces, paint("chip red"), (0.385, 0, 1.52), (0.04, 0.04, 0.04), segments=12)
    builder.stool(faces, (0, -SLOT_STOOL), (0, 0))
    return faces


def cashier(builder):
    """The counter with three windows, built on the wall (+y), its front towards -y."""
    faces = []
    paint, atlas = builder.paint, builder.atlas
    windows = (-0.9, 0, 0.9)
    box(faces, paint("wood"), (2.8, 0.5, 1.0), (0, -1.05, 0.5))
    for panel_x in windows:
        frame(faces, paint("dark wood"), (panel_x, -1.31, 0.52), 0.78, 0.72, 0.04, 0.02)
        box(faces, paint("dark wood"), (0.62, 0.012, 0.56), (panel_x, -1.306, 0.52))
        frame(faces, paint("gold"), (panel_x, -1.314, 0.52), 0.6, 0.54, 0.008, 0.008)
        ellipsoid(faces, paint("gold"), (panel_x, -1.314, 0.52), (0.045, 0.012, 0.045), segments=12)
    for pilaster_x in (-1.35, -0.45, 0.45, 1.35):
        box(faces, paint("dark wood"), (0.06, 0.03, 0.86), (pilaster_x, -1.315, 0.52))
        for cap_z in (0.1, 0.94):
            box(faces, paint("gold"), (0.08, 0.036, 0.025), (pilaster_x, -1.317, cap_z))
    box(faces, paint("gold"), (2.8, 0.04, 0.06), (0, -1.31, 0.05))
    box(faces, paint("gold"), (2.84, 0.03, 0.025), (0, -1.32, 0.985))
    box(faces, paint("cream"), (2.9, 0.6, 0.05), (0, -1.05, 1.025))
    panel(faces, FURNITURE, atlas.corners("marble"), (0, -1.05, 1.051), (1, 0, 0), (0, 1, 0), 2.9, 0.6)
    rod(faces, paint("gold"), (-1.35, -1.45, 0.18), (1.35, -1.45, 0.18), 0.02)
    for bracket_x in (-1.3, 0, 1.3):
        box(faces, paint("gold"), (0.03, 0.18, 0.14), (bracket_x, -1.38, 0.18))
    for side in (-1, 1):
        box(faces, paint("wood"), (0.12, 1.3, 3.0), (side * 1.46, -0.65, 1.5))
        for cap_z in (1.02, 2.98):
            box(faces, paint("gold"), (0.14, 1.32, 0.06), (side * 1.46, -0.65, cap_z))
    box(faces, paint("wood"), (3.04, 0.14, 0.5), (0, -1.24, 2.75))
    for line_z in (2.5, 3.0):
        box(faces, paint("gold"), (3.06, 0.16, 0.04), (0, -1.24, line_z))
    panel(faces, GLOW, atlas.corners("cashier sign"), (0, -1.312, 2.75), (1, 0, 0), (0, 0, 1), 1.6, 0.3)
    box(faces, paint("lamp"), (2.8, 0.04, 0.02), (CASHIER_LAMP[0], CASHIER_LAMP[1], 2.46))
    # gold bars over the counter, open at the windows
    bar_x = -1.36
    while bar_x <= 1.361:
        bottom = 1.72 if any(abs(bar_x - window_x) < 0.24 for window_x in windows) else 1.06
        rod(faces, paint("gold"), (bar_x, -0.86, bottom), (bar_x, -0.86, 2.45), 0.008, sides=6)
        bar_x += 0.08
    for rail_z in (1.07, 1.72, 2.45):
        rod(faces, paint("gold"), (-1.4, -0.86, rail_z), (1.4, -0.86, rail_z), 0.014, sides=8)
    for number, window_x in enumerate(windows, 1):
        box(faces, paint("black"), (0.16, 0.012, 0.12), (window_x, -0.875, 2.2))
        panel(faces, GLOW, atlas.corners("window %d" % number), (window_x, -0.882, 2.2), (1, 0, 0), (0, 0, 1), 0.14, 0.1)
        tube(faces, paint("gold"), [[window_x + math.cos(math.pi * step / 16) * 0.23, -0.86, 1.72 + math.sin(math.pi * step / 16) * 0.23] for step in range(17)], 0.014, sides=8)
        box(faces, paint("black"), (0.05, 0.05, 0.18), (window_x, -0.68, 1.14))
        box(faces, paint("black"), (0.28, 0.03, 0.19), (window_x, -0.68, 1.32))
        panel(faces, GLOW, atlas.corners("exchange"), (window_x, -0.696, 1.32), (1, 0, 0), (0, 0, 1), 0.25, 0.165)
        box(faces, paint("black"), (0.22, 0.13, 0.02), (window_x, -1.15, 1.06))
        for index, color in enumerate(["chip red", "chip blue", "chip green"]):
            builder.chip_stack(faces, (window_x - 0.06 + index * 0.06, -1.15), 1.07, 3 + index * 2, color)
    lathe(faces, paint("gold"), [(0, 0), (0.04, 0), (0.04, 0.006), (0.035, 0.02), (0.02, 0.035), (0, 0.04)], (1.28, -1.12, 1.05), segments=16)
    # green desk lamps between the windows, behind the bars
    for lamp_x in (-0.45, 0.45):
        lathe(faces, paint("gold"), [(0, 0), (0.06, 0), (0.06, 0.012), (0.02, 0.025), (0, 0.03)], (lamp_x, -0.76, 1.05), segments=12)
        rod(faces, paint("gold"), (lamp_x, -0.76, 1.07), (lamp_x, -0.76, 1.3), 0.008, sides=6)
        ellipsoid(faces, paint("lamp shade"), (lamp_x, -0.78, 1.32), (0.13, 0.06, 0.035), segments=12)
    # wooden panels on the wall behind
    box(faces, paint("dark wood"), (2.8, 0.02, 1.5), (0, -0.012, 1.7))
    for panel_x in windows:
        frame(faces, paint("gold"), (panel_x, -0.026, 1.7), 0.8, 1.3, 0.015, 0.008)
    # behind the counter: a back counter with chip racks, shelves and a safe
    box(faces, paint("dark wood"), (1.75, 0.4, 0.9), (-0.45, -0.2, 0.45))
    box(faces, paint("cream"), (1.8, 0.42, 0.03), (-0.45, -0.2, 0.915))
    for rack_x in (-1.05, -0.45, 0.15):
        chip_rack(builder, faces, (rack_x, -0.2, 0.95))
    for shelf_z in (1.8, 2.2):
        box(faces, paint("wood"), (2.7, 0.3, 0.03), (0, -0.15, shelf_z))
        for rack_x in (-0.95, -0.35, 0.25, 0.85):
            chip_rack(builder, faces, (rack_x, -0.15, shelf_z + 0.035))
    box(faces, paint("steel"), (0.6, 0.45, 0.9), (0.95, -0.25, 0.45))
    tube(faces, paint("chrome"), [[0.95 + math.cos(angle) * 0.07, -0.48, 0.55 + math.sin(angle) * 0.07] for angle in (2 * math.pi * step / 20 for step in range(20))], 0.01, closed=True, sides=6)
    for spoke in range(3):
        angle = spoke * math.pi / 3
        rod(faces, paint("chrome"), (0.95 - math.cos(angle) * 0.07, -0.48, 0.55 - math.sin(angle) * 0.07), (0.95 + math.cos(angle) * 0.07, -0.48, 0.55 + math.sin(angle) * 0.07), 0.006, sides=6)
    # in front: a rug and a rope line to queue at
    (rug_x, rug_y), (rug_width, rug_depth) = CASHIER_RUG
    panel(faces, FURNITURE, atlas.corners("rug"), (rug_x, rug_y, 0.006), (1, 0, 0), (0, 1, 0), rug_width, rug_depth)
    for post_x, post_y in ((-0.5, -1.75), (-0.5, -2.95), (0.5, -1.75), (0.5, -2.95)):
        lathe(faces, paint("chrome"), [(0, 0), (0.15, 0), (0.15, 0.02), (0.04, 0.05), (0.022, 0.07), (0.022, 0.92), (0.035, 0.95), (0, 0.97)], (post_x, post_y, 0), segments=16)
        ellipsoid(faces, paint("chrome"), (post_x, post_y, 0.99), (0.035, 0.035, 0.035), segments=10)
    for rope_x in (-0.5, 0.5):
        rope = []
        for step in range(13):
            share = step / 12
            # a hanging curve from post to post
            rope.append([rope_x, -1.75 - 1.2 * share, 0.93 - 4 * share * (1 - share) * 0.155])
        tube(faces, paint("rope"), rope, 0.018, sides=8)
    return faces


def chip_rack(builder, faces, center):
    box(faces, builder.paint("black"), (0.5, 0.22, 0.04), center)
    for row, color in enumerate(["chip red", "chip blue", "chip green", "chip black", "chip white", "chip purple"]):
        rod(faces, builder.paint(color), (center[0] - 0.2 + row * 0.08, center[1] - 0.1, center[2] + 0.035), (center[0] - 0.2 + row * 0.08, center[1] + 0.1, center[2] + 0.035), 0.02, sides=10)


def frame(faces, paint, center, width, height, thickness, depth):
    """A flat frame on a wall (facing -y): `width` x `height`, its bars `thickness` wide."""
    center_x, center_y, center_z = center
    for offset_z in (height / 2 - thickness / 2, -height / 2 + thickness / 2):
        box(faces, paint, (width, depth, thickness), (center_x, center_y, center_z + offset_z))
    for offset_x in (width / 2 - thickness / 2, -width / 2 + thickness / 2):
        box(faces, paint, (thickness, depth, height - 2 * thickness), (center_x + offset_x, center_y, center_z))


# == The door and the walls ===================================================


def jukebox(builder):
    """The jukebox, built on the wall (+y), its front towards -y: a wooden cabinet with a round top,
    tubes in the colors of the rainbow along its arch and its sides, a window with a record, a row
    of buttons and a gold grille over the speaker."""
    faces = []
    paint, atlas = builder.paint, builder.atlas
    width, depth, body_top, radius = 0.9, 0.5, 1.05, 0.45
    middle_y = -depth / 2 - 0.02
    front = middle_y - depth / 2
    box(faces, paint("dark wood"), (width + 0.04, depth + 0.04, 0.1), (0, middle_y, 0.05))
    box(faces, paint("wood"), (width, depth, body_top - 0.1), (0, middle_y, (body_top + 0.1) / 2))
    arch = []
    prism(arch, paint("wood"), [(math.cos(math.pi * step / 32) * radius, math.sin(math.pi * step / 32) * radius) for step in range(33)], -depth / 2, depth / 2)
    faces += moved(arch, 0, (0, middle_y, body_top), tilt=math.pi / 2)
    # the tubes: a rainbow over the arch, on two rings, running on down both sides
    for ring_radius, order in ((radius - 0.03, NEON), (radius - 0.1, NEON[::-1])):
        for index, color in enumerate(order):
            angles = [math.pi * (index + share) / len(order) for share in (0, 0.25, 0.5, 0.75, 1)]
            points = [[math.cos(angle) * ring_radius, front - 0.015, body_top + math.sin(angle) * ring_radius] for angle in angles]
            tube(faces, paint(color), points, 0.014, sides=8)
    for side, order in ((-1, NEON[::-1]), (1, NEON)):
        side_x = side * (radius - 0.03)
        step = (body_top - 0.14) / len(order)
        for index, color in enumerate(order):
            top = body_top - index * step
            rod(faces, paint(color), (side_x, front - 0.015, top), (side_x, front - 0.015, top - step), 0.014, sides=8)
    # the window with the record, its sign above
    panel(faces, GLOW, atlas.corners("jukebox window"), (0, front - 0.003, 1.02), (1, 0, 0), (0, 0, 1), 0.56, 0.34)
    frame(faces, paint("chrome"), (0, front - 0.006, 1.02), 0.6, 0.38, 0.025, 0.012)
    panel(faces, GLOW, atlas.corners("jukebox sign"), (0, front - 0.003, 1.29), (1, 0, 0), (0, 0, 1), 0.3, 0.064)
    # the buttons to pick a song
    box(faces, paint("chrome"), (0.56, 0.012, 0.07), (0, front - 0.006, 0.76))
    for index in range(10):
        color = ("button white", "button red")[index % 2]
        box(faces, paint(color), (0.035, 0.012, 0.03), (-0.235 + index * 0.0522, front - 0.014, 0.76))
    # the grille over the speaker
    box(faces, paint("black"), (0.56, 0.006, 0.42), (0, front - 0.003, 0.42))
    frame(faces, paint("gold"), (0, front - 0.007, 0.42), 0.6, 0.46, 0.03, 0.012)
    for index in range(11):
        bar_x = -0.25 + index * 0.05
        rod(faces, paint("gold"), (bar_x, front - 0.01, 0.22), (bar_x, front - 0.01, 0.62), 0.006, sides=6)
    box(faces, paint("chrome"), (width, 0.006, 0.04), (0, front - 0.003, 0.12))
    return faces


def jukebox_in_room(point, room_size):
    """A point of the jukebox (built on its wall, see JUKEBOX_SPOT) in the room."""
    return wall_point(point, *JUKEBOX_PLACE, room_size)


def door(builder):
    """The double door the players come in by, on a wall (+y), its front towards -y."""
    faces = []
    paint = builder.paint
    opening = DOOR_WIDTH - 0.3
    leaf_width, leaf_height = (opening - 0.02) / 2, DOOR_HEIGHT - 0.15
    box(faces, paint("dark wood"), (opening, 0.02, leaf_height), (0, -0.01, leaf_height / 2))
    # the casing: cream jambs with a gold bead, plinths and a header with a crown
    for side in (-1, 1):
        box(faces, paint("cream"), (0.15, 0.1, DOOR_HEIGHT), (side * (DOOR_WIDTH / 2 - 0.075), -0.05, DOOR_HEIGHT / 2))
        box(faces, paint("gold"), (0.02, 0.105, leaf_height), (side * (opening / 2 + 0.01), -0.05, leaf_height / 2))
        box(faces, paint("dark wood"), (0.17, 0.12, 0.25), (side * (DOOR_WIDTH / 2 - 0.075), -0.06, 0.125))
    box(faces, paint("cream"), (DOOR_WIDTH + 0.1, 0.12, 0.2), (0, -0.06, DOOR_HEIGHT - 0.1))
    box(faces, paint("gold"), (DOOR_WIDTH + 0.14, 0.13, 0.02), (0, -0.065, DOOR_HEIGHT - 0.2))
    box(faces, paint("cream"), (DOOR_WIDTH + 0.24, 0.16, 0.06), (0, -0.08, DOOR_HEIGHT + 0.03))
    box(faces, paint("gold"), (DOOR_WIDTH + 0.26, 0.17, 0.015), (0, -0.085, DOOR_HEIGHT))
    box(faces, paint("gold"), (0.16, 0.14, 0.24), (0, -0.07, DOOR_HEIGHT - 0.1))
    for side in (-1, 1):
        leaf_x = side * (leaf_width / 2 + 0.01)
        box(faces, paint("door wood"), (leaf_width, 0.05, leaf_height), (leaf_x, -0.045, leaf_height / 2))
        front = -0.07
        # raised panels with a gold bead around them
        for bottom, top in ((0.3, 1.0), (1.2, leaf_height - 0.2)):
            panel_width, panel_height = leaf_width - 0.24, top - bottom
            middle = (leaf_x, front - 0.008, (bottom + top) / 2)
            frame(faces, paint("gold"), middle, panel_width, panel_height, 0.025, 0.016)
            box(faces, paint("wood"), (panel_width - 0.09, 0.014, panel_height - 0.09), (leaf_x, front - 0.007, middle[2]))
            box(faces, paint("door wood"), (panel_width - 0.2, 0.02, panel_height - 0.2), (leaf_x, front - 0.012, middle[2]))
        box(faces, paint("gold"), (leaf_width - 0.06, 0.006, 0.2), (leaf_x, front - 0.003, 0.12))
        # a long gold handle near the middle, a push plate above it
        handle_x = side * 0.11
        rod(faces, paint("gold"), (handle_x, front - 0.06, 0.85), (handle_x, front - 0.06, 1.45), 0.016)
        for stand_z in (0.9, 1.4):
            rod(faces, paint("gold"), (handle_x, front, stand_z), (handle_x, front - 0.06, stand_z), 0.01, sides=8)
        box(faces, paint("gold"), (0.1, 0.006, 0.3), (handle_x, front - 0.003, 1.62))
        for hinge_z in (0.3, 1.3, leaf_height - 0.3):
            box(faces, paint("gold"), (0.03, 0.03, 0.12), (side * (opening / 2 - 0.01), -0.07, hinge_z))
    box(faces, paint("gold"), (0.025, 0.075, leaf_height), (0, -0.05, leaf_height / 2))
    # the exit sign above
    box(faces, paint("black"), (0.5, 0.06, 0.2), (0, -0.03, DOOR_HEIGHT + 0.25))
    panel(faces, GLOW, builder.atlas.corners("exit sign"), (0, -0.061, DOOR_HEIGHT + 0.25), (1, 0, 0), (0, 0, 1), 0.46, 0.16)
    return faces


def pilaster(builder):
    """A wooden column on a wall with a lamp on it."""
    faces = []
    paint = builder.paint
    box(faces, paint("wood"), (0.34, 0.08, 3.3), (0, -0.04, 1.75))
    box(faces, paint("dark wood"), (0.42, 0.12, 0.3), (0, -0.06, 0.15))
    box(faces, paint("gold"), (0.44, 0.14, 0.08), (0, -0.07, 3.32))
    box(faces, paint("gold"), (0.4, 0.12, 0.04), (0, -0.06, 3.25))
    for flute_x in (-0.08, 0, 0.08):
        box(faces, paint("dark wood"), (0.025, 0.02, 2.6), (flute_x, -0.085, 1.75))
    box(faces, paint("gold"), (0.1, 0.02, 0.18), (0, -0.09, 2.05))
    rod(faces, paint("gold"), (0, -0.09, 2.07), (0, -0.27, 2.07), 0.012, sides=8)
    lathe(faces, paint("lamp"), [(0.03, 0), (0.09, 0.12), (0.085, 0.125), (0.025, 0.005)], (WALL_LAMP[0], -0.27, 2.07), segments=16)
    return faces


def painting(builder, name, width, height):
    """A painting in a gold frame, on a wall (+y)."""
    faces = []
    frame(faces, builder.paint("gold"), (0, -0.03, 0), width + 0.14, height + 0.14, 0.08, 0.05)
    box(faces, builder.paint("dark wood"), (width + 0.02, 0.01, height + 0.02), (0, -0.01, 0))
    panel(faces, FURNITURE, builder.atlas.corners("painting " + name), (0, -0.02, 0), (1, 0, 0), (0, 0, 1), width, height)
    return faces


def plant(builder, position):
    """A palm in a dark urn with gold bands: three stems, arching fronds of thin leaflets."""
    faces = []
    paint = builder.paint
    urn = [(0, 0), (0.16, 0), (0.16, 0.04), (0.11, 0.08), (0.19, 0.16), (0.26, 0.3), (0.27, 0.4), (0.23, 0.47), (0.26, 0.5), (0.28, 0.53), (0.26, 0.55), (0, 0.55)]
    lathe(faces, paint("pot"), urn, segments=24)
    lathe(faces, paint("gold"), cylinder(0.165, 0.025), segments=24)
    for band_z, radius in ((0.3, 0.262), (0.4, 0.272), (0.53, 0.282)):
        tube(faces, paint("gold"), circle(radius, band_z, 20), 0.01, closed=True, sides=5)
    lathe(faces, paint("soil"), [(0, 0.55), (0.25, 0.55), (0.2, 0.57), (0, 0.58)], segments=20)
    choice = random.Random(round(position[0] * 10 + position[1] * 100))
    for stem in range(3):
        angle = stem * 2 * math.pi / 3 + choice.uniform(-0.3, 0.3)
        height = 1.0 + stem * 0.15
        lean = (math.cos(angle) * 0.08, math.sin(angle) * 0.08)
        points = [[lean[0] * share * share, lean[1] * share * share, 0.56 + (height - 0.56) * share] for share in (step / 6 for step in range(7))]
        tube(faces, paint("trunk"), points, 0.022, sides=8)
        for frond in range(6):
            frond_angle = angle + frond * 2 * math.pi / 6 + choice.uniform(-0.25, 0.25)
            palm_frond(builder, faces, points[-1], frond_angle, choice.uniform(0.42, 0.55), choice.uniform(0.5, 0.9))
        # young fronds in the middle, still standing up
        for frond in range(2):
            palm_frond(builder, faces, points[-1], angle + frond * math.pi, 0.3, 2.2)
    return moved(faces, 0, (position[0], position[1], 0))


def palm_frond(builder, faces, start, angle, length, rise):
    """One frond from `start`, out towards `angle`, first up (`rise`) and then drooping: a thin rib
    with leaflets on both sides, each drawn from both sides."""
    outward = (math.cos(angle), math.sin(angle), 0)
    across = (-outward[1], outward[0], 0)

    def rib_point(share):
        return [start[0] + outward[0] * length * share, start[1] + outward[1] * length * share, start[2] + length * (rise * share - 1.1 * share * share)]

    tube(faces, builder.paint("trunk"), [rib_point(step / 4) for step in range(5)], 0.006, sides=3)
    for leaflet in range(11):
        share = 0.1 + 0.88 * leaflet / 10
        base = rib_point(share)
        ahead = rib_point(min(share + 0.06, 1.0))
        forward = game_models.normalized(game_models.subtract(ahead, base))
        size = 0.24 * (1 - 0.6 * share)
        paint = builder.paint("plant light" if leaflet % 2 else "plant")
        for side in (-1, 1):
            tip = [base[index] + across[index] * side * size + forward[index] * size * 0.45 for index in range(3)]
            tip[2] -= size * 0.35
            middle = [(base[index] + tip[index]) / 2 for index in range(3)]
            front = [middle[index] + forward[index] * 0.02 for index in range(3)]
            back = [middle[index] - forward[index] * 0.02 for index in range(3)]
            corners = [base, back, tip, front]
            normal = game_models.normalized(game_models.cross(game_models.subtract(tip, base), forward))
            for facing in (normal, [-value for value in normal]):
                game_models.add_face(faces, paint[0], corners, [facing] * 4, [paint[1]] * 4)


def ceiling_lamp(builder, position):
    faces = []
    lathe(faces, builder.paint("shade"), [(0.04, 0), (0.3, -0.22), (0.46, -0.3), (0.44, -0.31), (0.29, -0.235), (0.03, -0.01)], (0, 0, 2.95), segments=32)
    lathe(faces, builder.paint("lamp"), cylinder(0.42, 0.005), (0, 0, 2.66), segments=32)
    rod(faces, builder.paint("gold"), (0, 0, 2.95), (0, 0, 3.5), 0.008, sides=8)
    return moved(faces, 0, (position[0], position[1], 0))


def bar_lamp(builder, position, width):
    faces = []
    box(faces, builder.paint("shade"), (width, 0.42, 0.12), (0, 0, 2.7))
    box(faces, builder.paint("lamp"), (width - 0.04, 0.38, 0.01), (0, 0, 2.635))
    for side in (-1, 1):
        rod(faces, builder.paint("gold"), (side * width * 0.4, 0, 2.76), (side * width * 0.4, 0, 3.5), 0.006, sides=8)
    return moved(faces, 0, (position[0], position[1], 0))


def wall_point(point, wall, along, room_size):
    """Where `point` of something built on a wall (see on_wall) is in the room."""
    return on_wall([(FURNITURE, [[0, 0, 1]], [point], [])], wall, along, room_size)[0][2][0]


def on_wall(faces, wall, along, room_size):
    """`faces` built on a wall (+y the wall, -y the room, +x the viewer's right) moved onto the
    room's `wall` ("back", "front", "left", "right"), `along` m along it (x of the back and the
    front wall, y of the side walls)."""
    width, depth = room_size[0], room_size[1]
    turn, offset = {
        "back": (0, (along, depth / 2, 0)),
        "front": (math.pi, (along, -depth / 2, 0)),
        "left": (math.pi / 2, (-width / 2, along, 0)),
        "right": (-math.pi / 2, (width / 2, along, 0)),
    }[wall]
    return moved(faces, turn, offset)


COLLISION_TOP = 1.03  # m: the tables' blocks you bump into reach up to their rounded edge


def make_faces(atlas, room_size):
    """Everything inside the room of `room_size` (width, depth, height), its pictures in `atlas`
    (packed, with add_pictures): (door, furniture, collision). The door belongs to the room's
    walls; the furniture collides only with `collision`, plain blocks with straight sides for
    the tables, the slot machines and the cashier (an edge that sticks out would catch you).
    Stools and decor have none: you walk through them (on a stool it looks like you sit)."""
    builder = Builder(atlas)
    width, depth = room_size[0], room_size[1]
    block = ("collision", (0, 0))  # the collision is never drawn
    collision = []
    door_faces = on_wall(door(builder), "left", DOOR_Y, room_size)
    furniture = []
    for table, turn, position, outline in (
        (roulette, 0, ROULETTE, rounded_rectangle(3.25, 1.4, 0.3)),
        (blackjack, math.pi, BLACKJACK, kidney(1.38, 1.97)),  # turned half around: blackjack_seats_in_room
        (poker, 0, POKER, stadium(3.05, 1.65)),
    ):
        faces, stools = table(builder)
        furniture += moved(faces + stools, turn, (position[0], position[1], 0))
        table_block = []
        prism(table_block, block, outline, 0, COLLISION_TOP)
        collision += moved(table_block, turn, (position[0], position[1], 0))
    furniture += on_wall(cashier(builder), "right", CASHIER_Y, room_size)
    booth = []
    box(booth, block, (3.04, 1.5, 3.0), (0, -0.75, 1.5))  # with the foot rail
    collision += on_wall(booth, "right", CASHIER_Y, room_size)
    furniture += on_wall(jukebox(builder), *JUKEBOX_PLACE, room_size)
    jukebox_block = []
    box(jukebox_block, block, (0.94, 0.56, 1.5), (0, -0.29, 0.75))
    collision += on_wall(jukebox_block, *JUKEBOX_PLACE, room_size)
    for machine, machine_x in enumerate(SLOT_MACHINES_X):
        furniture += moved(slot_machine(builder, machine), 0, (machine_x, depth / 2 - SLOT_MACHINE_FRONT / 2, 0))
    # one block for the row, from the buttons to the wall, the levers included
    row_left, row_right = SLOT_MACHINES_X[0] - 0.34, SLOT_MACHINES_X[-1] + 0.42
    box(collision, block, (row_right - row_left, SLOT_MACHINE_FRONT, 2.4), ((row_left + row_right) / 2, depth / 2 - SLOT_MACHINE_FRONT / 2, 1.2))
    for wall, along in PILASTERS:
        furniture += on_wall(pilaster(builder), wall, along, room_size)
    for wall, along, height, name, size in (
        ("back", -4.1, 2.15, "suits", (0.9, 1.15)),
        ("back", 4.1, 2.15, "lucky", (0.9, 1.15)),
        ("left", -1.0, 2.15, "royal", (1.3, 0.9)),
        ("left", 2.3, 2.15, "dice", (1.3, 0.9)),
        ("right", 2.3, 2.15, "chips", (1.3, 0.9)),
        ("right", -0.8, 2.15, "blackjack", (0.9, 1.15)),
        ("front", 0, 2.1, "roulette", (2.6, 1.0)),
        ("front", -4.1, 2.15, "lucky", (0.9, 1.15)),
        ("front", 4.1, 2.15, "suits", (0.9, 1.15)),
    ):
        furniture += on_wall(moved(painting(builder, name, *size), 0, (0, 0, height)), wall, along, room_size)
    for position in ((-width / 2 + 0.45, depth / 2 - 0.45), (width / 2 - 0.45, depth / 2 - 0.45), (-2.8, depth / 2 - 0.45), (2.8, depth / 2 - 0.45), (-width / 2 + 0.45, DOOR_Y - 1.3), (-width / 2 + 0.45, DOOR_Y + 1.45)):
        furniture += plant(builder, position)
    furniture += ceiling_lamp(builder, ROULETTE)
    furniture += ceiling_lamp(builder, (BLACKJACK[0], BLACKJACK[1] - 0.55))
    furniture += bar_lamp(builder, POKER, 2.0)
    return door_faces, furniture, collision


# where the room's lights hang: over the tables, the slot machines, the cashier and the door
def lights(room_size):
    """Where the lights are, one in each lamp: [x, y, z, radius m, brightness], warm white, or with
    a color [..., [red, green, blue]]. Bright ones under the table lamps, a softer one at the
    cashier's lamp, small ones in the wall lamps, a faint green one at the exit sign, a soft one at
    the screens of each slot machine."""
    width, depth = room_size[0], room_size[1]
    result = [
        [ROULETTE[0], ROULETTE[1], 2.6, 6, 1.6],
        [BLACKJACK[0], BLACKJACK[1] - 0.55, 2.6, 6, 1.6],
        [POKER[0], POKER[1], 2.58, 6, 1.6],
        wall_point(CASHIER_LAMP, "right", CASHIER_Y, room_size) + [4, 1.0],
        wall_point(EXIT_LIGHT, "left", DOOR_Y, room_size) + [1.6, 0.35, EXIT_GREEN],
    ]
    for wall, along in PILASTERS:
        result.append(wall_point(WALL_LAMP, wall, along, room_size) + [3.5, 0.7])
    for machine_x in SLOT_MACHINES_X:
        result.append([machine_x, depth / 2 - SLOT_MACHINE_FRONT / 2 + SLOT_SCREEN_LIGHT[0], SLOT_SCREEN_LIGHT[1], 1.8, 0.4, SCREEN_WHITE])
    return result
