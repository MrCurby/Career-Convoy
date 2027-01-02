"""Who the low poly people are: their looks and what each of them wears and carries.

CAST lists the looks. A look holds the measures figure_builder.py reads (all in m for somebody
BASE_HEIGHT tall, or factors where 1 is the usual size) and `wear`, the function that adds hair, hats,
pockets and bags; for `carries` and `keeps` see build there. slow: somebody who walks badly and needs the
bus lowered. waves: the arm somebody waves with. Not run on its own: make_figures.py imports it.
"""
import math
import random

import bmesh
from mathutils import Matrix, Vector

from figure_builder import (
    TOP,
    add_collar,
    add_head_layer,
    add_peak,
    add_strand,
    around_head,
    checked,
    head_point,
    shade,
    striped,
    trunk_ring,
)


# == Shared pieces ============================================================


def worn_open(coat, under, from_band=0):
    """A paint for the trunk: a jacket worn open, the flat front shows what is under it."""
    return lambda band, column: under if column == 0 and band >= from_band else coat


def plaid(light, middle, dark):
    """A paint: a lumberjack shirt."""

    def paint(band, column):
        if band % 2:
            return dark if column % 2 else middle
        return middle if column % 2 else light

    return paint


def add_rectangle(figure, left, right, top, bottom, color, lift, side=1):
    """A rectangle on the clothes (a pocket, a button); side: -1 mirrors it to the right half."""
    rows = [[(side * left, height), (side * right, height)] for height in (top, bottom)]
    figure.patch(rows, color, lift)


def add_belt(figure, rings, color):
    figure.loft([trunk_ring(*ring) for ring in rings], color)


def add_cane(figure, hand):
    palm, color = hand.palm, "#4b3524"
    foot = Vector((palm.x + math.copysign(0.035, palm.x), palm.y - 0.05, 0))
    stick = [
        (foot, 0.012, 0.012),
        (foot + Vector((0, 0, 0.03)), 0.012, 0.012),
        (foot.lerp(palm, 0.5), 0.010, 0.010),
        (palm, 0.011, 0.011),
    ]
    figure.tube(stick, lambda band, _: "#26231f" if band == 0 else color, 5)
    grip = ((0.062, -0.006, 0.010, 0.012), (0.03, 0.012, 0.012, 0.014), (-0.045, 0.010, 0.012, 0.014), (-0.078, -0.010, 0.008, 0.010))
    figure.tube([(palm + Vector((0, place_y, place_z)), across, deep) for place_y, place_z, across, deep in grip], shade(color, 1.2), 5)


def add_shopping_bag(figure, hand, color, bottom):
    place_x, place_y, top = hand.palm.x + math.copysign(0.015, hand.palm.x), hand.palm.y - 0.01, bottom + 0.30
    rings = [
        trunk_ring(bottom, 0.060, 0.110, 0.110, place_y, place_x),
        trunk_ring(bottom + 0.09, 0.088, 0.150, 0.150, place_y, place_x),
        trunk_ring(bottom + 0.22, 0.074, 0.135, 0.135, place_y, place_x),
        trunk_ring(top, 0.030, 0.090, 0.090, place_y, place_x),
    ]
    figure.loft(rings, checked(color, shade(color, 0.88)))
    for side in (1, -1):
        handle = [
            (Vector((place_x, place_y + side * 0.055, top - 0.01)), 0.012, 0.006),
            (hand.palm + Vector((0, side * 0.012, -0.03)), 0.008, 0.005),
            (hand.palm + Vector((0, side * 0.006, -0.005)), 0.008, 0.005),
        ]
        figure.tube(handle, shade(color, 0.8), 4)


# == What each of them wears ==================================================


def add_wrench(figure, hand):
    palm, slope = hand.palm, Matrix.Rotation(0.4, 4, "X")
    figure.tube([(palm + Vector((0, 0.10, 0.04)), 0.010, 0.016), (palm + Vector((0, -0.11, -0.05)), 0.009, 0.014)], "#8b8f92", 4)
    figure.block(palm + Vector((0, -0.13, -0.058)), (0.018, 0.060, 0.046), "#9a9ea1", slope)
    figure.block(palm + Vector((0, 0.115, 0.046)), (0.018, 0.044, 0.040), "#9a9ea1", slope)


def wear_mechanic(figure):
    """A cap the wrong way round, the overall's sleeves tied around the waist, a wrench."""
    hair, overall, cap = figure.look["hair"], figure.look["trousers"], "#7d3a2c"
    add_head_layer(figure, TOP, around_head(1.70, 1.70, 1.69, 1.628, 1.555, 1.535), 0.007, hair)

    def cloth(step, column):
        if column in (0, 9) and step == 2:
            return shade(cap, 0.72)
        return shade(cap, 1.1) if column % 2 else cap

    add_head_layer(figure, TOP, around_head(1.694, 1.694, 1.692, 1.688, 1.684, 1.682), 0.014, cloth)
    add_peak(figure, 0.112, 1.686, 0.080, 0.062, shade(cap, 0.85), 0.026)

    rolled = [
        trunk_ring(0.895, 0.185, 0.135, 0.140),
        trunk_ring(0.955, 0.196, 0.152, 0.158),
        trunk_ring(1.035, 0.180, 0.140, 0.142),
    ]
    figure.loft(rolled, checked(shade(overall, 1.1), shade(overall, 0.9)))
    left = [((0.15, -0.110, 1.01), 0.030, 0.022), ((0.05, -0.160, 0.990), 0.030, 0.024), ((-0.012, -0.172, 0.965), 0.024, 0.024)]
    right = [((-0.15, -0.110, 1.01), 0.030, 0.022), ((-0.05, -0.160, 0.985), 0.030, 0.024), ((0.012, -0.172, 0.96), 0.024, 0.024)]
    figure.tube(left, shade(overall, 1.14), 5)
    figure.tube(right, shade(overall, 1.05), 5)
    figure.block((0, -0.176, 0.965), (0.050, 0.040, 0.044), overall)
    left = [((0.012, -0.172, 0.955), 0.024, 0.018), ((0.040, -0.170, 0.85), 0.030, 0.016), ((0.052, -0.150, 0.74), 0.028, 0.014)]
    right = [((-0.012, -0.172, 0.955), 0.024, 0.018), ((-0.030, -0.172, 0.87), 0.030, 0.016), ((-0.046, -0.155, 0.79), 0.027, 0.014)]
    figure.tube(left, shade(overall, 1.14), 4)
    figure.tube(right, overall, 4)

    oil = [[(-0.07, 1.20), (-0.02, 1.215)], [(-0.085, 1.155), (-0.03, 1.15)], [(-0.06, 1.11), (-0.035, 1.12)]]
    figure.patch(oil, "#6d675c", 0.002)


def add_shoulder_bag(figure):
    front = [(-0.10, 0.02, 1.440), (-0.185, -0.075, 1.36), (-0.222, -0.080, 1.14), (-0.236, -0.050, 0.95)]
    back = [(-0.10, 0.03, 1.440), (-0.185, 0.100, 1.34), (-0.222, 0.085, 1.14), (-0.236, 0.055, 0.95)]
    figure.tube([(place, 0.016, 0.006) for place in front], "#b9a67e", 4)
    figure.tube([(place, 0.016, 0.006) for place in back], "#a8956d", 4)
    bag = [
        trunk_ring(0.665, 0.030, 0.130, 0.130, 0, -0.262),
        trunk_ring(0.72, 0.044, 0.150, 0.150, 0, -0.262),
        trunk_ring(0.955, 0.034, 0.145, 0.145, 0, -0.248),
    ]
    figure.loft(bag, striped("#b6a47d", "#c2b08a"), end_color="#5f543d")


def wear_nurse(figure):
    """Hair in a knot, scrubs under an open cardigan, a name tag, a cloth bag over the shoulder."""
    hair, knit = figure.look["hair"], figure.look["sleeve_color"]
    hairline = [1.722, 1.706, 1.672, 1.640, 1.56, 1.535, 1.56, 1.640, 1.690, 1.716]
    add_head_layer(figure, TOP, hairline, 0.012, striped(hair, shade(hair, 1.45)), jitter=0.003)
    add_strand(figure, (-0.018, -0.072, 1.742), (0.066, -0.070, 1.676), 0.020, shade(hair, 1.45), (0.004, -0.014, 0.008))
    add_strand(figure, (-0.022, -0.072, 1.742), (-0.068, -0.064, 1.690), 0.016, shade(hair, 1.25), (-0.004, -0.010, 0.006))
    knot = [
        ((0, 0.105, 1.690), 0.030, 0.024),
        ((0.006, 0.140, 1.705), 0.042, 0.038),
        ((0.010, 0.165, 1.690), 0.030, 0.030),
        ((0.012, 0.172, 1.660), 0.008, 0.008),
    ]
    figure.tube(knot, striped(hair, shade(hair, 1.15)), 5, figure.head_turn)
    add_strand(figure, (0.050, -0.070, 1.712), (0.072, -0.066, 1.570), 0.010, hair, (0.012, -0.010, 0))
    add_strand(figure, (0.064, 0.000, 1.64), (0.070, -0.010, 1.555), 0.007, shade(hair, 1.15))

    for side in (1, -1):
        hem = [(side * 0.052, 1.43), (side * 0.070, 1.30), (side * 0.078, 1.10), (side * 0.082, 0.90)]
        figure.strap(hem, 0.034, shade(knit, 1.1), 0.012)
    neckline = [
        [(-0.030, 1.435), (0, 1.428), (0.030, 1.435)],
        [(-0.016, 1.395), (0, 1.385), (0.016, 1.395)],
        [(-0.002, 1.345), (0, 1.343), (0.002, 1.345)],
    ]
    figure.patch(neckline, figure.look["skin"], 0.003)
    add_rectangle(figure, -0.060, -0.026, 1.175, 1.118, "#d8d4c6", 0.020)
    add_rectangle(figure, -0.054, -0.040, 1.168, 1.146, "#9c6b55", 0.023)
    for side in (1, -1):
        pocket = [[(side * 0.084, 0.985), (side * 0.134, 0.985)], [(side * 0.084, 0.900), (side * 0.138, 0.900)]]
        figure.patch(pocket, shade(knit, 0.86), 0.014)


def wear_grandpa(figure):
    """A flat cap, a moustache, a cardigan with leather buttons, a cane."""
    gray, knit, tweed = figure.look["hair"], figure.look["sleeve_color"], "#5b5648"
    add_head_layer(figure, TOP, around_head(1.714, 1.712, 1.692, 1.630, 1.555, 1.535), 0.010, striped(gray, shade(gray, 0.9)))
    cap = around_head(1.694, 1.694, 1.694, 1.690, 1.680, 1.676)
    add_head_layer(figure, TOP, cap, 0.020, checked(tweed, shade(tweed, 0.88)), puff=0.25)
    peak = [
        (-0.075, -0.050, 1.700),
        (0.075, -0.050, 1.700),
        (0.052, -0.130, 1.690),
        (-0.052, -0.130, 1.690),
        (0, -0.075, 1.765),
        (-0.070, -0.03, 1.755),
        (0.070, -0.03, 1.755),
        (-0.035, -0.145, 1.686),
        (0.035, -0.145, 1.686),
    ]
    faces = [(0, 1, 2, 8, 7, 3), (7, 8, 4), (3, 7, 4, 5), (2, 8, 4, 6), (0, 3, 5), (1, 2, 6), (5, 4, 6)]
    figure.add(peak, faces, shade(tweed, 1.1), figure.head_turn)
    moustache = [
        (-0.046, -0.088, 1.566),
        (0, -0.116, 1.593),
        (0.046, -0.088, 1.566),
        (0.030, -0.096, 1.562),
        (0, -0.110, 1.573),
        (-0.030, -0.096, 1.562),
        (0, -0.088, 1.596),
    ]
    faces = [(0, 1, 4, 5), (1, 2, 3, 4), (0, 6, 1), (1, 6, 2)]
    figure.add(moustache, faces, [gray, shade(gray, 1.1), gray, gray], figure.head_turn)

    add_collar(figure, "#b9ac94", 1.448, 0.95)
    for side in (1, -1):
        hem = [(0.050, 1.415), (0.044, 1.33), (0.016, 1.235), (0.012, 1.10), (0.012, 0.93)]
        figure.strap([(side * place_x, height) for place_x, height in hem], 0.026, shade(knit, 0.8), 0.012)
    for height in (1.19, 1.10, 1.01):
        add_rectangle(figure, 0.004, 0.020, height + 0.008, height - 0.008, "#2f261d", 0.020)
    for side in (1, -1):
        pocket = [[(side * 0.070, 1.03), (side * 0.135, 1.03)], [(side * 0.070, 0.94), (side * 0.138, 0.94)]]
        figure.patch(pocket, shade(knit, 0.86), 0.008)


def add_bread_bag(figure, hand):
    add_shopping_bag(figure, hand, "#c8c3b2", 0.18)
    place_x, place_y = hand.palm.x + 0.015, hand.palm.y - 0.01
    bread = [
        ((place_x + 0.01, place_y - 0.07, 0.42), 0.020, 0.020),
        ((place_x + 0.03, place_y - 0.13, 0.56), 0.022, 0.022),
        ((place_x + 0.035, place_y - 0.15, 0.60), 0.006, 0.006),
    ]
    figure.tube(bread, "#b98a4b", 5)


def add_green_bag(figure, hand):
    add_shopping_bag(figure, hand, "#5d7a5a", 0.22)


def wear_grandma(figure):
    """A headscarf, a buttoned coat, two full shopping bags."""
    gray, coat, scarf = figure.look["hair"], figure.look["sleeve_color"], "#8a4438"
    add_head_layer(figure, TOP, around_head(1.708, 1.706, 1.684, 1.66, 1.62, 1.60), 0.008, gray)

    def cloth(step, column):
        if step == 4:
            return shade(scarf, 1.35)
        return shade(scarf, 0.86) if column % 2 else scarf

    add_head_layer(figure, TOP, around_head(1.700, 1.696, 1.560, 1.500, 1.470, 1.440), 0.019, cloth, 5, puff=0.15)
    figure.block((0, -0.034, 1.486), (0.040, 0.034, 0.028), scarf, figure.head_turn)
    left = [((0.008, -0.042, 1.484), 0.012, 0.008), ((0.030, -0.052, 1.440), 0.020, 0.008), ((0.036, -0.062, 1.405), 0.006, 0.004)]
    right = [((-0.008, -0.042, 1.484), 0.012, 0.008), ((-0.026, -0.052, 1.445), 0.018, 0.008), ((-0.034, -0.060, 1.415), 0.006, 0.004)]
    figure.tube(left, scarf, 4, figure.head_turn)
    figure.tube(right, shade(scarf, 0.85), 4, figure.head_turn)

    edge = [(0.014, 1.40), (0.016, 1.2), (0.018, 1.0), (0.020, 0.8), (0.022, 0.64)]
    figure.strap(edge, 0.012, shade(coat, 0.75), 0.005)
    for height in (1.32, 1.18, 1.04, 0.90):
        add_rectangle(figure, 0.030, 0.054, height + 0.012, height - 0.012, "#3b302b", 0.010)
    for side in (1, -1):
        flap = [[(side * 0.080, 0.985), (side * 0.150, 0.985)], [(side * 0.080, 0.955), (side * 0.152, 0.955)]]
        figure.patch(flap, shade(coat, 0.84), 0.010)


def add_skateboard(figure, hand):
    place = Matrix.Translation((hand.palm.x + 0.012, hand.palm.y + 0.02, hand.palm.z + 0.06))
    place = place @ Matrix.Rotation(math.radians(10), 4, "X")
    rings = []
    for height, half_width, lift in (
        (-0.40, 0.050, 0.050),
        (-0.34, 0.092, 0.018),
        (-0.27, 0.104, 0),
        (0.27, 0.104, 0),
        (0.34, 0.092, 0.018),
        (0.40, 0.050, 0.050),
    ):
        outline = ((0, -half_width), (0, half_width), (0.014, half_width), (0.014, -half_width))
        rings.append([(place_x + lift, place_y, height) for place_x, place_y in outline])

    def deck(band, column):
        if column == 3:
            return "#26282a"
        if column == 1:
            return "#a9703f"
        return "#b9543e" if band % 2 else "#2c6a72"

    figure.loft(rings, deck, place)
    for height in (-0.20, 0.20):
        outline = ((0.014, -0.05), (0.014, 0.05), (0.044, 0.05), (0.044, -0.05))
        axle = [[(place_x, place_y, height + half) for place_x, place_y in outline] for half in (-0.014, 0.014)]
        figure.loft(axle, "#8b8f92", place)
        for middle in (-0.078, 0.078):
            wheel = [(place @ Vector((0.046, middle + half, height)), 0.026, 0.026) for half in (-0.016, 0.016)]
            figure.tube(wheel, "#d9cfa9")


def wear_skater(figure):
    """Long hair under a bucket hat, a T-shirt far too big, the board under the arm."""
    look, hair, hat = figure.look, figure.look["hair"], "#3f4a3c"
    hairline = around_head(1.700, 1.696, 1.676, 1.585, 1.52, 1.50)
    add_head_layer(figure, TOP, hairline, 0.016, striped(hair, shade(hair, 1.14)), 4, jitter=0.005)
    for root, tip, height in ((0.046, 0.060, 1.650), (0.018, 0.030, 1.664), (-0.014, -0.010, 1.654), (-0.044, -0.058, 1.642)):
        start, end = (root, -0.078 + abs(root) * 0.3, 1.696), (tip, -0.104 + abs(tip) * 0.3, height)
        add_strand(figure, start, end, 0.017, shade(hair, 1 + root * 3), (0, -0.004, 0))
    for column, drop in ((3, 0.075), (4, 0.09), (5, 0.10), (6, 0.085), (7, 0.07)):
        root = head_point(look, 1.56, column)
        start = root + Vector((root.x * 0.12, root.y * 0.12, 0))
        end = root + Vector((root.x * 0.45, root.y * 0.35 + 0.01, -drop))
        add_strand(figure, start, end, 0.020, shade(hair, 0.92 + 0.05 * (column % 3)))
    crown = around_head(1.700, 1.700, 1.700, 1.698, 1.694, 1.692)
    add_head_layer(figure, TOP, crown, 0.024, striped(hat, shade(hat, 0.88)), 2)
    rings = []
    for across, deep, height in ((0.100, 0.124, 1.712), (0.142, 0.168, 1.672), (0.138, 0.163, 1.666), (0.090, 0.115, 1.700)):
        angles = [2 * math.pi * (corner + 0.5) / 10 for corner in range(10)]
        rings.append([(math.cos(angle) * across, 0.010 + math.sin(angle) * deep, height) for angle in angles])
    figure.loft(rings, lambda band, column: shade(hat, 1.12) if band == 0 and column % 2 else hat, figure.head_turn, caps=False)

    patch = [
        [(-0.085, 1.285), (0, 1.300), (0.085, 1.285)],
        [(-0.060, 1.230), (0, 1.215), (0.060, 1.230)],
        [(-0.085, 1.16), (0, 1.145), (0.085, 1.16)],
    ]
    figure.patch(patch, checked("#b65a3a", "#d3a452"), 0.003)


def add_glasses(figure, color):
    for side in (1, -1):
        corners = [
            (side * 0.010, -0.1085, 1.652),
            (side * 0.058, -0.090, 1.654),
            (side * 0.056, -0.092, 1.622),
            (side * 0.014, -0.108, 1.620),
        ]
        for start, end in zip(corners, corners[1:] + corners[:1]):
            figure.tube([(start, 0.0032, 0.0032), (end, 0.0032, 0.0032)], color, 4, figure.head_turn)
        temple = [((side * 0.058, -0.090, 1.648), 0.003, 0.003), ((side * 0.084, 0.010, 1.652), 0.003, 0.003)]
        figure.tube(temple, color, 4, figure.head_turn)
    bridge = [((-0.011, -0.108, 1.642), 0.0032, 0.0032), ((0.011, -0.108, 1.642), 0.0032, 0.0032)]
    figure.tube(bridge, color, 4, figure.head_turn)


def add_jacket_over_arm(figure, hand):
    color = "#4a4a4e"
    middle = hand.elbow.lerp(hand.wrist, 0.55)
    rings = [
        [(-0.055, -0.10, -0.30), (0.040, -0.105, -0.34), (0.052, 0.07, -0.33), (-0.048, 0.075, -0.28)],
        [(-0.060, -0.085, -0.10), (0.056, -0.09, -0.11), (0.060, 0.070, -0.10), (-0.056, 0.070, -0.10)],
        [(-0.050, -0.080, 0.030), (0.050, -0.085, 0.034), (0.050, 0.070, 0.040), (-0.050, 0.070, 0.036)],
        [(-0.022, -0.070, 0.056), (0.022, -0.075, 0.058), (0.022, 0.060, 0.060), (-0.022, 0.060, 0.060)],
    ]
    figure.loft(rings, checked(color, shade(color, 0.85)), Matrix.Translation(middle))


def add_briefcase(figure, hand):
    place_x, place_y, height = hand.palm - Vector((0, 0, 0.03))
    rings = [
        trunk_ring(height - 0.33, 0.045, 0.185, 0.185, place_y, place_x, 0.8, 0.9),
        trunk_ring(height - 0.10, 0.050, 0.190, 0.190, place_y, place_x, 0.8, 0.9),
        trunk_ring(height - 0.07, 0.030, 0.180, 0.180, place_y, place_x, 0.8, 0.9),
    ]
    figure.loft(rings, striped("#64493a", "#5a4231"))
    handle = ((0.05, -0.08), (0.04, 0), (-0.04, 0), (-0.05, -0.08))
    figure.tube([((place_x, place_y + along, height + up), 0.010, 0.008) for along, up in handle], "#3c2c21", 4)


def wear_clerk(figure):
    """Bald on top, glasses, a loosened tie, the jacket over the arm, a briefcase."""
    hair, shirt, tie = figure.look["hair"], figure.look["sleeve_color"], "#6a3440"
    wreath = [1.690, 1.690, 1.690, 1.672, 1.690, 1.700, 1.690, 1.672, 1.690, 1.690]
    hairline = around_head(1.690, 1.690, 1.690, 1.618, 1.552, 1.530)
    add_head_layer(figure, wreath, hairline, 0.006, striped(hair, shade(hair, 1.12)), 2, closed=False)
    add_glasses(figure, "#3b2c22")

    add_collar(figure, shade(shirt, 1.06), 1.446, 1)
    figure.patch([[(-0.022, 1.398), (0.020, 1.392)], [(-0.013, 1.362), (0.013, 1.360)]], shade(tie, 1.15), 0.016)
    blade = [
        [(-0.012, 1.362), (0.012, 1.362)],
        [(-0.018, 1.25), (0.022, 1.25)],
        [(-0.012, 1.12), (0.036, 1.12)],
        [(0.008, 1.065), (0.020, 1.065)],
    ]
    figure.patch(blade, lambda row, _: tie if row % 2 else shade(tie, 0.88), 0.012)
    figure.patch([[(0.064, 1.275), (0.118, 1.27)], [(0.064, 1.215), (0.118, 1.21)]], shade(shirt, 0.92), 0.006)
    add_rectangle(figure, 0.078, 0.086, 1.292, 1.25, "#2f4a73", 0.010)
    add_belt(figure, [(1.005, 0.172, 0.136, 0.112), (1.035, 0.172, 0.138, 0.112)], "#2e241d")
    figure.block((0, -0.139, 1.020), (0.034, 0.012, 0.030), "#a58a4c")


def add_big_hair(figure, color):
    """A ball of hair behind the face, uneven like a cut stone."""
    ball, uneven = bmesh.new(), random.Random(4)
    bmesh.ops.create_icosphere(ball, subdivisions=2, radius=1)
    ball.verts.index_update()
    points = []
    for corner in ball.verts:
        size = uneven.uniform(0.90, 1.10)
        place_x, place_y, place_z = corner.co.x * 0.150 * size, 0.048 + corner.co.y * 0.138 * size, 1.700 + corner.co.z * 0.142 * size
        points.append((place_x, -0.030 if place_y < -0.045 and place_z < 1.72 else place_y, place_z))
    faces = [tuple(corner.index for corner in face.verts) for face in ball.faces]
    colors = [shade(color, uneven.choice((0.85, 1, 1, 1.22))) for _ in faces]
    ball.free()
    figure.add(points, faces, colors, figure.head_turn)


def add_headphones(figure, band, pad):
    angles = [math.pi * step / 8 for step in range(9)]
    arch = [((math.cos(angle) * 0.156, 0.010, 1.668 + math.sin(angle) * 0.176), 0.012, 0.008) for angle in angles]
    figure.tube(arch, band, 4, figure.head_turn)
    for side in (1, -1):
        cup = [
            ((side * 0.086, 0.008, 1.632), 0.030, 0.038),
            ((side * 0.118, 0.008, 1.634), 0.036, 0.044),
            ((side * 0.150, 0.008, 1.640), 0.026, 0.032),
        ]
        figure.tube(cup, lambda part, _: pad if part == 0 else band, 6, figure.head_turn)


def add_phone(figure, hand):
    """Upright in the hand, its screen towards the face."""
    slope = Matrix.Rotation(0.75, 4, "X")
    middle = hand.palm + Vector((0, -0.030, 0.062))
    figure.block(middle, (0.074, 0.012, 0.150), "#23262b", slope)
    figure.block(middle + slope @ Vector((0, 0.007, 0)), (0.064, 0.002, 0.132), "#a9c4d6", slope)


def wear_student(figure):
    """Big hair, headphones, an open denim jacket, a phone in the hand."""
    hair, denim = figure.look["hair"], figure.look["sleeve_color"]
    add_big_hair(figure, hair)
    add_head_layer(figure, TOP, around_head(1.722, 1.716, 1.690, 1.640, 1.58, 1.56), 0.009, hair, jitter=0.003)
    add_headphones(figure, "#c9c0ae", "#3a3d42")

    add_collar(figure, shade(denim, 1.16), 1.450, 1.06, 0.030)
    for side in (1, -1):
        hem = [(side * 0.080, 1.39), (side * 0.086, 1.25), (side * 0.084, 1.10), (side * 0.084, 1.02)]
        figure.strap(hem, 0.020, shade(denim, 1.2), 0.010)
        flap = [[(side * 0.100, 1.285), (side * 0.140, 1.28)], [(side * 0.100, 1.262), (side * 0.142, 1.258)]]
        figure.patch(flap, shade(denim, 0.8), 0.008)
    figure.patch(
        [[(-0.030, 1.285), (0, 1.315), (0.030, 1.285)], [(-0.018, 1.225), (0, 1.215), (0.018, 1.225)]], "#b9a14e", 0.004
    )
    add_rectangle(figure, 0.106, 0.126, 1.335, 1.315, "#b0452f", 0.010)
    add_belt(figure, [(1.005, 0.152, 0.116, 0.114), (1.030, 0.152, 0.116, 0.114)], "#26201c")


def add_coffee(figure, hand):
    middle = hand.palm + Vector((-0.008, -0.048, 0.030))
    cup = [(middle + Vector((0, 0, up)), wide, wide) for up, wide in ((-0.060, 0.030), (0.050, 0.038), (0.056, 0.041), (0.066, 0.036))]
    figure.tube(cup, lambda band, _: "#4a3a2e" if band >= 1 else "#d8d0bd", 8)


def wear_trucker(figure):
    """A full beard, a trucker cap, a lumberjack shirt, a cup of coffee."""
    hair, shirt, cap = figure.look["hair"], figure.look["sleeve_color"], "#3d5a4a"
    add_head_layer(figure, TOP, around_head(1.70, 1.70, 1.69, 1.610, 1.535, 1.515), 0.012, hair, jitter=0.002)
    upper = around_head(1.5965, 1.594, 1.606, 1.640, 1.56, 1.56)
    lower = around_head(1.486, 1.486, 1.496, 1.530, 1.56, 1.56)
    beard = checked(hair, shade(hair, 1.14))
    add_head_layer(figure, upper, lower, 0.020, beard, closed=False, puff=0.30, jitter=0.003)
    add_strand(figure, (0.018, -0.100, 1.500), (0.010, -0.112, 1.430), 0.030, hair)
    add_strand(figure, (-0.020, -0.098, 1.500), (-0.016, -0.108, 1.442), 0.028, shade(hair, 1.12))
    add_strand(figure, (0, -0.096, 1.505), (0, -0.100, 1.418), 0.030, shade(hair, 0.9))

    def panels(_, column):
        if column in (0, 9):
            return "#d0c8b4"
        return cap if column in (1, 8) else "#b9b19d"

    crown = around_head(1.696, 1.696, 1.694, 1.690, 1.686, 1.684)
    add_head_layer(figure, TOP, crown, 0.020, panels, 2, puff=0.15)
    add_peak(figure, -0.092, 1.699, 0.092, 0.066, cap, 0.026)
    badge = [(-0.022, -0.117, 1.742), (0.022, -0.117, 1.742), (0.026, -0.124, 1.716), (-0.026, -0.124, 1.716)]
    figure.add(badge, [(0, 1, 2, 3)], "#b05a33", figure.head_turn)

    add_collar(figure, shade(shirt, 0.9), 1.452, 1.12)
    figure.strap([(0, height) for height in (1.40, 1.25, 1.10, 0.95, 0.90)], 0.024, shade(shirt, 0.72), 0.006)
    for side in (1, -1):
        pocket = [[(side * 0.066, 1.300), (side * 0.136, 1.295)], [(side * 0.066, 1.215), (side * 0.138, 1.210)]]
        figure.patch(pocket, shade(shirt, 0.82), 0.008)


# == The cast =================================================================
# stand: degrees somebody is turned in the preview pictures; a foot: m ahead, m out to the side and
# degrees turned out; trunk: see add_trunk.

LUMBERJACK = plaid("#8a3f34", "#6f3530", "#4a2f2d")
CAST = [
    {
        "name": "mechanic",
        "height": 1.80,
        "stand": 14,
        "wear": wear_mechanic,
        "carries": {"right": add_wrench},
        # head
        "skin": "#c08d6b",
        "stubble": "#9c7660",
        "hair": "#3a2c22",
        "jaw": 1.08,
        "nose": 1.2,
        "brow_heavy": 1.2,
        "lid": 0.7,
        "mouth_crook": 0.002,
        "turn": -14,
        "tip": -3,
        # clothes
        "trousers": "#3f5266",
        "legs": 1.12,
        "shoes": "#3b2f27",
        "toe": "#4d4036",
        "trunk": [
            (0.98, 0.160, 0.108, 0.108),
            (1.10, 0.158, 0.112, 0.106),
            (1.27, 0.184, 0.128, 0.122),
            (1.37, 0.164, 0.098, 0.104),
            (1.43, 0.092, 0.070, 0.084),
            (1.455, 0.068, 0.056, 0.070),
        ],
        "top_paint": "#a39c8c",
        "sleeve_color": "#a39c8c",
        "short_sleeves": 0.58,
        "sleeve": 1.06,
        # arms and legs
        "arm_at": 0.178,
        "arms": 1.06,
        "left_foot": (0.05, 0.035, 16),
        "right_foot": (-0.02, 0.02, 20),
        "left_elbow": (0.075, 0.06, -0.245),
        "left_wrist": (-0.115, -0.120, -0.075),
        "right_elbow": (0.055, 0.03, -0.265),
    },
    {
        "name": "nurse",
        "height": 1.67,
        "stand": 8,
        "wear": wear_nurse,
        "carries": {"trunk": add_shoulder_bag},
        "waves": "left",
        # head
        "skin": "#8f5f45",
        "hair": "#2a201e",
        "jaw": 0.88,
        "chin": 0.96,
        "nose": 0.7,
        "nose_width": 1.15,
        "lid": 1,
        "brow_slant": -0.5,
        "brow_heavy": 0.8,
        "mouth_low": 0.002,
        "lip": "#7c443b",
        "nod": 7,
        "tip": 4,
        "neck_width": 0.86,
        # clothes
        "trousers": "#5f8a83",
        "cuff_color": "#54796f",
        "legs": 1.10,
        "hips": 1.04,
        "shoes": "#d6d0c4",
        "soles": "#b0a899",
        "sole_high": 1.3,
        "trunk": [
            (0.85, 0.178, 0.130, 0.134),
            (0.97, 0.172, 0.124, 0.128),
            (1.10, 0.146, 0.112, 0.106),
            (1.25, 0.158, 0.134, 0.112),
            (1.36, 0.146, 0.100, 0.096),
            (1.425, 0.084, 0.066, 0.078),
            (1.452, 0.060, 0.050, 0.064),
        ],
        "top_paint": worn_open("#6b6470", "#5f8a83"),
        "sleeve_color": "#6b6470",
        "sleeve": 1.10,
        # arms and legs
        "arm_at": 0.156,
        "arms": 0.94,
        "left_foot": (0.06, 0, 6),
        "right_foot": (-0.02, 0.01, 14),
        "right_elbow": (0.040, 0.03, -0.255),
        "right_wrist": (0.045, -0.150, 0.130),
        "left_elbow": (0.05, 0.03, -0.26),
        "left_wrist": (-0.02, -0.05, -0.22),
    },
    {
        "name": "grandpa",
        "height": 1.68,
        "stand": -12,
        "wear": wear_grandpa,
        "carries": {"right": add_cane},
        "waves": "left",
        "slow": True,
        "reach": 0.24,
        # head
        "lean": 0.30,
        "neck": -0.022,
        "skin": "#cb9f84",
        "hair": "#b5aea2",
        "jaw": 0.94,
        "chin": 1.05,
        "nose": 1.75,
        "nose_width": 1.25,
        "lid": 0.9,
        "brow_heavy": 1.5,
        "brow_slant": -0.6,
        "mouth_low": 0.004,
        "nod": -6,
        "turn": 10,
        # clothes
        "trousers": "#5d5546",
        "legs": 1.12,
        "knee_out": 0.014,
        "shoes": "#4a3324",
        "trunk": [
            (0.89, 0.176, 0.136, 0.128),
            (1.00, 0.178, 0.146, 0.122),
            (1.12, 0.170, 0.140, 0.124),
            (1.26, 0.176, 0.118, 0.146),
            (1.36, 0.156, 0.088, 0.134),
            (1.42, 0.090, 0.060, 0.098),
            (1.450, 0.066, 0.052, 0.074),
        ],
        "top_paint": worn_open("#77614a", "#b9ac94", 3),
        "sleeve_color": "#77614a",
        "sleeve": 1.10,
        # arms and legs
        "arm_at": 0.168,
        "left_foot": (-0.03, 0.01, 22),
        "right_foot": (0.05, 0.01, 16),
        "right_elbow": (0.060, 0.02, -0.245),
        "right_wrist": (0.030, -0.205, -0.060),
        "left_elbow": (0.055, 0.05, -0.25),
        "left_wrist": (-0.02, -0.09, -0.20),
    },
    {
        "name": "grandma",
        "height": 1.55,
        "stand": 6,
        "wear": wear_grandma,
        "carries": {"left": add_bread_bag, "right": add_green_bag},
        "slow": True,
        "reach": 0.17,
        # head
        "lean": 0.20,
        "neck": -0.012,
        "skin": "#d0a58a",
        "hair": "#a9a39a",
        "jaw": 1.10,
        "face": 1.05,
        "nose": 1.1,
        "nose_width": 1.35,
        "lid": 0.8,
        "brow_heavy": 0.8,
        "brow_slant": 0.5,
        "mouth_low": 0.003,
        "mouth_wide": 0.85,
        "turn": -8,
        "nod": -2,
        # clothes
        "hips": 1.16,
        "trousers": "#4b423e",
        "skirt": 0.40,
        "tights": "#7a6453",
        "shoes": "#332a27",
        "trunk": [
            (0.60, 0.224, 0.176, 0.180),
            (0.80, 0.212, 0.168, 0.170),
            (0.98, 0.200, 0.164, 0.150),
            (1.12, 0.184, 0.156, 0.136),
            (1.26, 0.182, 0.152, 0.142),
            (1.36, 0.156, 0.104, 0.126),
            (1.42, 0.092, 0.068, 0.094),
            (1.445, 0.068, 0.054, 0.072),
        ],
        "top_paint": "#59647a",
        "sleeve_color": "#59647a",
        "sleeve": 1.16,
        # arms and legs
        "arm_at": 0.166,
        "arms": 1.06,
        "left_foot": (0, 0, 14),
        "right_foot": (0.02, 0, 14),
        "left_elbow": (0.080, 0.03, -0.255),
        "left_wrist": (0.016, -0.02, -0.235),
        "right_elbow": (0.080, 0.03, -0.255),
        "right_wrist": (0.016, -0.02, -0.235),
    },
    {
        "name": "skater",
        "height": 1.74,
        "stand": -8,
        "wear": wear_skater,
        "carries": {"left": add_skateboard},
        "waves": "right",
        # head
        "skin": "#c99877",
        "hair": "#8a6a43",
        "jaw": 0.84,
        "chin": 0.98,
        "nose": 0.9,
        "lid": 1.1,
        "brow_slant": -0.3,
        "mouth_crook": -0.003,
        "nod": 5,
        "tip": -7,
        "turn": 12,
        "neck_width": 0.84,
        "neck": -0.014,
        # clothes
        "trousers": "#4c4a42",
        "shorts": 1.12,
        "legs": 1.16,
        "shoes": "#2d2e31",
        "laces": "#d5cfbf",
        "toe": "#d5cfbf",
        "soles": "#d5cfbf",
        "feet": 1.10,
        "trunk": [
            (0.80, 0.186, 0.134, 0.134),
            (0.95, 0.176, 0.122, 0.124),
            (1.12, 0.164, 0.108, 0.114),
            (1.28, 0.172, 0.110, 0.118),
            (1.37, 0.156, 0.084, 0.102),
            (1.425, 0.090, 0.064, 0.082),
            (1.450, 0.068, 0.052, 0.068),
        ],
        "top_paint": "#b8ad94",
        "sleeve_color": "#b8ad94",
        "short_sleeves": 0.92,
        "sleeve": 1.30,
        # arms and legs
        "arm_at": 0.160,
        "arms": 0.86,
        "left_foot": (0.07, 0.05, 26),
        "right_foot": (-0.03, 0.01, 10),
        "left_elbow": (0.095, 0.05, -0.235),
        "left_wrist": (-0.006, -0.10, -0.19),
        "right_elbow": (0.060, 0.05, -0.255),
        "right_wrist": (-0.055, -0.06, -0.215),
    },
    {
        "name": "clerk",
        "height": 1.72,
        "stand": 12,
        "wear": wear_clerk,
        "carries": {"left": add_jacket_over_arm, "right": add_briefcase},
        # head
        "skin": "#d3a88c",
        "hair": "#6a5340",
        "jaw": 1.16,
        "face": 1.06,
        "nose": 1.3,
        "nose_width": 1.3,
        "lid": 1,
        "brow_slant": -0.9,
        "mouth_low": 0.005,
        "nod": 6,
        "neck_width": 1.12,
        # clothes
        "trousers": "#54504a",
        "legs": 1.06,
        "hips": 1.10,
        "belly": 0.05,
        "shoes": "#2f241e",
        "trunk": [
            (1.00, 0.172, 0.148, 0.114),
            (1.09, 0.184, 0.186, 0.120),
            (1.18, 0.184, 0.178, 0.122),
            (1.28, 0.182, 0.142, 0.124),
            (1.37, 0.156, 0.098, 0.106),
            (1.43, 0.090, 0.070, 0.084),
            (1.455, 0.070, 0.058, 0.070),
        ],
        "top_paint": "#aab2b4",
        "sleeve_color": "#aab2b4",
        "rolled_color": "#bec7ca",
        # arms and legs
        "arm_at": 0.170,
        "arms": 1.06,
        "left_foot": (0, 0.02, 16),
        "right_foot": (0.05, 0.01, 20),
        "left_elbow": (0.055, 0.03, -0.255),
        "left_wrist": (-0.055, -0.205, 0.015),
        "right_elbow": (0.060, 0.03, -0.265),
        "right_wrist": (0.004, -0.03, -0.235),
    },
    {
        "name": "student",
        "height": 1.69,
        "stand": -14,
        "wear": wear_student,
        "carries": {"right": add_phone},
        "keeps": "right",
        "waves": "left",
        # head
        "skin": "#7a4f3a",
        "hair": "#33221c",
        "jaw": 0.90,
        "nose": 0.8,
        "nose_width": 1.2,
        "lid": 0.8,
        "brow_slant": 0.4,
        "mouth_crook": 0.002,
        "lip": "#8a4a44",
        "nod": 9,
        "turn": -10,
        "neck_width": 0.84,
        # clothes
        "trousers": "#38363a",
        "legs": 0.96,
        "hips": 1.02,
        "shoes": "#8c3b31",
        "toe": "#d9d2c3",
        "laces": "#d9d2c3",
        "soles": "#d9d2c3",
        "sole_high": 1.25,
        "feet": 1.04,
        "trunk": [
            (1.02, 0.158, 0.116, 0.116),
            (1.12, 0.156, 0.118, 0.114),
            (1.25, 0.168, 0.134, 0.120),
            (1.37, 0.156, 0.100, 0.102),
            (1.43, 0.088, 0.068, 0.080),
            (1.455, 0.064, 0.054, 0.066),
        ],
        "top_paint": worn_open("#5c7791", "#c2b8a4"),
        "sleeve_color": "#5c7791",
        "wrist_color": "#7d97ae",
        "sleeve": 1.16,
        # arms and legs
        "arm_at": 0.162,
        "arms": 0.98,
        "left_foot": (-0.02, 0, 24),
        "right_foot": (0.08, 0.015, 4),
        "right_elbow": (0.045, -0.01, -0.255),
        "right_wrist": (-0.085, -0.195, 0.080),
        "left_elbow": (0.085, 0.07, -0.235),
        "left_wrist": (-0.085, -0.075, -0.165),
    },
    {
        "name": "trucker",
        "height": 1.86,
        "stand": 10,
        "wear": wear_trucker,
        "carries": {"left": add_coffee},
        "keeps": "left",
        "mouth_ahead": 0.0225,
        "waves": "right",
        # head
        "skin": "#c68f72",
        "hair": "#6d4a30",
        "jaw": 1.14,
        "face": 1.05,
        "nose": 1.4,
        "nose_width": 1.3,
        "lid": 0.6,
        "brow_heavy": 1.5,
        "turn": 8,
        "neck_width": 1.18,
        # clothes
        "trousers": "#46566b",
        "legs": 1.16,
        "hips": 1.14,
        "belly": 0.06,
        "shoes": "#6b4a30",
        "toe": "#7d5838",
        "soles": "#2c2521",
        "sole_high": 1.4,
        "feet": 1.08,
        "trunk": [
            (0.88, 0.196, 0.164, 0.136),
            (0.97, 0.200, 0.188, 0.138),
            (1.06, 0.200, 0.204, 0.138),
            (1.15, 0.200, 0.196, 0.138),
            (1.24, 0.202, 0.172, 0.138),
            (1.33, 0.196, 0.134, 0.130),
            (1.39, 0.160, 0.104, 0.112),
            (1.435, 0.096, 0.076, 0.090),
            (1.462, 0.076, 0.062, 0.074),
        ],
        "top_paint": LUMBERJACK,
        "sleeve_color": "#7c3a32",
        "sleeve_paint": LUMBERJACK,
        "rolled_color": "#9a5244",
        # arms and legs
        "arm_at": 0.192,
        "arms": 1.20,
        "left_foot": (0.04, 0.05, 20),
        "right_foot": (-0.01, 0.04, 20),
        "left_elbow": (0.060, 0.02, -0.245),
        "left_wrist": (-0.060, -0.200, 0.070),
        "right_elbow": (0.085, 0.05, -0.25),
        "right_wrist": (-0.01, -0.07, -0.215),
    },
]
