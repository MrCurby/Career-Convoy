"""Builds low poly people out of flat faces: the shapes, the body, the head and the hair.

A Figure collects faces, each with one color. Everything is made of rings of points joined up
(loft), most of it tubes along arms, legs and necks. A person stands at the origin on z = 0, looks
towards -y, and is modelled BASE_HEIGHT m tall; `side` is 1 for the left and -1 for the right half
of the body. What one looks like is a dictionary, its look (figure_cast.py).

Runs inside Blender (bpy's bmesh and mathutils). Not run on its own: make_figures.py imports it.
"""
import math
import random

import bmesh
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

BASE_HEIGHT = 1.79  # m
PATCH_DEPTH = 0.012  # m the rim of a patch reaches into the clothes under it
HEAD_SCALE = 1.07
CHIN = 1.49  # m: the height the head turns and nods around
SHOULDER = 1.395  # m
HIP, ANKLE = 0.90, 0.085  # m
LEG = 0.835  # m from the hip to the ankle, stretched
REACH = 0.34  # m a foot goes ahead and back when walking (look["reach"])
HEEL_FIRST, TOES_LAST = -18, 40  # degrees the toes point down as the foot comes down and lifts off

# The head from the chin to the top: a height and the (x, y) of six columns, from the nose over the
# temple and the ear to the back. The other half is mirrored: ten columns, 0 the nose, 5 the back.
HEAD_LEVELS = [
    (1.506, (0, -0.070), (0.020, -0.066), (0.036, -0.040), (0.044, 0.004), (0.034, 0.044), (0, 0.054)),
    (1.522, (0, -0.093), (0.024, -0.089), (0.047, -0.053), (0.060, 0.006), (0.046, 0.056), (0, 0.070)),
    (1.560, (0, -0.092), (0.027, -0.088), (0.059, -0.058), (0.070, 0.008), (0.056, 0.070), (0, 0.088)),
    (1.598, (0, -0.094), (0.031, -0.089), (0.069, -0.061), (0.075, 0.010), (0.063, 0.080), (0, 0.100)),
    (1.640, (0, -0.086), (0.032, -0.081), (0.069, -0.058), (0.078, 0.010), (0.069, 0.087), (0, 0.108)),
    (1.664, (0, -0.098), (0.035, -0.092), (0.071, -0.061), (0.078, 0.010), (0.070, 0.088), (0, 0.109)),
    (1.712, (0, -0.088), (0.032, -0.082), (0.063, -0.053), (0.072, 0.012), (0.063, 0.080), (0, 0.099)),
    (1.752, (0, -0.046), (0.020, -0.043), (0.040, -0.026), (0.046, 0.014), (0.039, 0.054), (0, 0.066)),
]
HEAD_COLUMNS = 10
HEAD_BOTTOM, HEAD_TOP = HEAD_LEVELS[0][0], HEAD_LEVELS[-1][0]
TOP = [HEAD_TOP] * HEAD_COLUMNS  # a layer of hair or a hat that starts at the top of the head


# == Colors ===================================================================


def channels(color):
    """Red, green and blue (0..1) of "#rrggbb"."""
    return [int(color[start : start + 2], 16) / 255 for start in (1, 3, 5)]


def shade(color, factor):
    """The color, darker (factor below 1) or lighter."""
    return "#%02x%02x%02x" % tuple(max(0, min(255, round(channel * 255 * factor))) for channel in channels(color))


def striped(even, odd):
    """A paint: the columns take turns."""
    return lambda _, column: odd if column % 2 else even


def checked(even, odd):
    """A paint: a checkerboard."""
    return lambda band, column: odd if (band + column) % 2 else even


def as_paint(paint):
    """A paint is one color, or a function(band, column) that gives one for each face of a shape."""
    return paint if callable(paint) else lambda *_: paint


# == Shapes ===================================================================


class Figure:
    def __init__(self, look):
        self.look = look
        self.points, self.faces, self.colors = [], [], []
        self.clothes = None  # the trunk's surface: patches are laid on it
        self.head_turn = Matrix()  # where the head is and looks
        self.hands = {}  # "left" / "right" -> Hand
        self.drop = 0  # m the body is lower than standing (in the middle of a step)
        self.leg_faces = 0  # the first faces are the legs: so many

    def bend(self, height):
        """y of the back's middle at this height: an old back leans forward."""
        return -self.look.get("lean", 0) * max(0, height - 0.95) ** 1.25

    def add(self, points, faces, colors, turn=None):
        """Adds a piece, its faces turned outwards. colors: one, or a list with one per face."""
        mesh = bmesh.new()
        corners = [mesh.verts.new(turn @ Vector(point) if turn else Vector(point)) for point in points]
        made = []
        for face, color in zip(faces, colors if isinstance(colors, list) else [colors] * len(faces)):
            made.append((mesh.faces.new([corners[index] for index in face]), color))
        bmesh.ops.recalc_face_normals(mesh, faces=mesh.faces)
        mesh.verts.index_update()
        start = len(self.points)
        self.points += [corner.co.copy() for corner in corners]
        for face, color in made:
            self.faces.append([start + corner.index for corner in face.verts])
            self.colors.append(color)
        surface = BVHTree.FromBMesh(mesh)
        mesh.free()
        return surface

    def loft(self, rings, paint, turn=None, caps=True, end_color=None):
        """Joins rings with the same number of points; caps: closes both ends (the last one in
        end_color, if given)."""
        paint, size = as_paint(paint), len(rings[0])
        points = [point for ring in rings for point in ring]
        faces, colors = [], []
        for band in range(len(rings) - 1):
            for column in range(size):
                here, beside = band * size + column, band * size + (column + 1) % size
                faces.append((here, beside, beside + size, here + size))
                colors.append(paint(band, column))
        if caps:
            faces += [tuple(range(size)), tuple(range(len(points) - size, len(points)))]
            colors += [paint(0, 0), end_color or paint(len(rings) - 2, 0)]
        return self.add(points, faces, colors, turn)

    def tube(self, stations, paint, sides=6, turn=None, end_color=None):
        """A tube through the stations (place, half width, half depth)."""
        places = [Vector(place) for place, _, _ in stations]
        rings = []
        for index, (_, half_width, half_depth) in enumerate(stations):
            way = (places[min(index + 1, len(places) - 1)] - places[max(index - 1, 0)]).normalized()
            across = Vector((1, 0, 0)) - way * way.x
            if across.length < 0.2:  # the tube runs along x
                across = Vector((0, 1, 0)) - way * way.y
            across.normalize()
            ahead = way.cross(across)
            angles = [2 * math.pi * (side + 0.5) / sides for side in range(sides)]
            rings.append(
                [
                    places[index] + across * math.cos(angle) * half_width + ahead * math.sin(angle) * half_depth
                    for angle in angles
                ]
            )
        self.loft(rings, paint, turn, end_color=end_color)

    def block(self, center, size, color, turn=None):
        """A box; turn: a rotation around its center."""
        half_x, half_y, half_z = [length / 2 for length in size]
        outline = ((-half_x, -half_y), (half_x, -half_y), (half_x, half_y), (-half_x, half_y))
        rings = [[(*corner, height) for corner in outline] for height in (-half_z, half_z)]
        self.loft(rings, color, Matrix.Translation(center) @ (turn or Matrix()))

    def patch(self, rows, paint, lift=0.006):
        """A flat piece on the front of the clothes (a pocket, a print, a tie): rows of (x, z), all
        of the same length; lift: m above the clothes."""
        paint, grid = as_paint(paint), []
        for row in rows:
            for place_x, place_z in row:
                hit = self.clothes.ray_cast(Vector((place_x, -1, place_z)), Vector((0, 1, 0)))[0]
                hit = hit or self.clothes.find_nearest(Vector((place_x, -0.3, place_z)))[0]
                grid.append(hit - Vector((0, lift, 0)))
        width, total = len(rows[0]), len(grid)
        faces, colors = [], []
        for row in range(len(rows) - 1):
            for column in range(width - 1):
                here = row * width + column
                faces.append((here, here + 1, here + 1 + width, here + width))
                colors.append(paint(row, column))
        last = (len(rows) - 1) * width
        rim = list(range(width)) + [row * width + width - 1 for row in range(1, len(rows))]
        rim += [last + column for column in range(width - 2, -1, -1)]
        rim += [row * width for row in range(len(rows) - 2, 0, -1)]
        for index, here in enumerate(rim):
            following = rim[(index + 1) % len(rim)]
            faces.append((here, following, following + total, here + total))
            colors.append(shade(paint(0, 0), 0.8))
        self.add(grid + [point + Vector((0, lift + PATCH_DEPTH, 0)) for point in grid], faces, colors)

    def strap(self, line, width, color, lift=0.008):
        """A band on the front of the clothes along the (x, z) of `line`."""
        self.patch([[(place_x - width / 2, place_z), (place_x + width / 2, place_z)] for place_x, place_z in line], color, lift)


def trunk_ring(height, half_width, front, back, place_y=0, place_x=0, corner=0.52, soft=0.5):
    """Eight corners around a trunk: flat in front and behind, slanted at the sides. corner: how
    wide the flat part is, soft: how far forward the sides reach (both 0..1)."""
    outline = (
        (-half_width * corner, -front),
        (half_width * corner, -front),
        (half_width, -front * soft),
        (half_width, back * soft),
        (half_width * corner, back),
        (-half_width * corner, back),
        (-half_width, back * soft),
        (-half_width, -front * soft),
    )
    return [Vector((place_x + across, place_y + deep, height)) for across, deep in outline]


# == Body =====================================================================


class Hand:
    """Where an arm ends, for what it holds: places, and the way the forearm points."""

    def __init__(self, elbow, wrist):
        self.elbow, self.wrist = elbow, wrist
        self.way = (wrist - elbow).normalized()
        self.palm = wrist + self.way * 0.055


class Foot:
    """Where a foot is: the middle of its ankle, and its turn in degrees (out to the side, and how
    far the toes point down)."""

    def __init__(self, ankle, turned_out, toes_down=0):
        self.ankle, self.turned_out, self.toes_down = ankle, turned_out, toes_down


def standing_foot(look, side):
    ahead, out, turned_out = look[("left" if side == 1 else "right") + "_foot"]
    return Foot(Vector((side * (0.100 * look.get("hips", 1) + out), 0.022 - ahead, ANKLE)), turned_out)


def walking_foot(look, side, step):
    """The foot at this part of a step (0..1, both feet have moved once): on the ground it goes back
    evenly, as far as the body goes ahead; then it swings forward again."""
    share, reach = (step + (0 if side == 1 else 0.5)) % 1 * 2, look.get("reach", REACH)
    if share < 1:
        ahead, lift = reach * (1 - 2 * share), 0
        toes_down = HEEL_FIRST * max(0, 1 - share / 0.2) + TOES_LAST * max(0, (share - 0.6) / 0.4)
    else:
        swing = share - 1
        ahead = reach * (2 * swing * swing * (3 - 2 * swing) - 1)
        lift = 0.2 * reach * math.sin(math.pi * swing)
        toes_down = TOES_LAST + (HEEL_FIRST - TOES_LAST) * swing
    # the lowest point of the turned sole, its heel or its toes, is on the ground
    angle, size = math.radians(toes_down), look.get("feet", 1)
    lowest = min(behind * size * math.sin(angle) - ANKLE * math.cos(angle) for behind in (0.072, -0.178))
    return Foot(Vector((side * 0.100 * look.get("hips", 1), 0.022 - ahead, lift - lowest)), 5, toes_down)


def add_shoe(figure, foot, side):
    look, ankle = figure.look, foot.ankle
    color, size, sole = look["shoes"], look.get("feet", 1), 0.024 * look.get("sole_high", 1)
    place = Matrix.Translation(ankle) @ Matrix.Rotation(math.radians(side * foot.turned_out), 4, "Z")
    place = place @ Matrix.Rotation(math.radians(foot.toes_down), 4, "X") @ Matrix.Translation((0, 0, -ANKLE))
    # from the heel to the toes: y, half width, height
    stations = [
        (0.066, 0.027, 0.070),
        (0.040, 0.037, 0.096),
        (-0.012, 0.040, 0.098),
        (-0.065, 0.045, 0.062),
        (-0.130, 0.047, 0.050),
        (-0.172, 0.030, 0.038),
    ]
    sole_rings, upper_rings = [], []
    for place_y, half_width, height in stations:
        rim, edge = place_y * size + (0.006 if place_y > 0 else -0.006), half_width * 1.10 * size
        sole_rings.append([(-edge, rim, 0), (-edge, rim, sole), (edge, rim, sole), (edge, rim, 0)])
        wide, slant = half_width * size, sole + (height - sole) * 0.55
        half = [(wide, sole * 0.7), (wide * 0.96, slant), (wide * 0.5, height)]
        outline = [(-across, height_there) for across, height_there in half] + half[::-1]
        upper_rings.append([(across, place_y * size, height_there) for across, height_there in outline])

    def leather(band, column):
        if band == 4:
            return look.get("toe", color)
        return look.get("laces", shade(color, 1.2)) if (band, column) == (2, 2) else color

    figure.loft(sole_rings, look.get("soles", "#3a3633"), place)
    figure.loft(upper_rings, leather, place)


def add_leg(figure, hip, knee, ankle, widths, paint):
    """A leg or a trouser leg; widths: how wide it is from the hip to the ankle (1: as usual)."""
    hips = figure.look.get("hips", 1)
    figure.tube(
        [
            (hip + Vector((0, 0, 0.02)), 0.082 * hips * widths[0], 0.100 * hips * widths[0]),
            (hip.lerp(knee, 0.45), 0.076 * hips * widths[1], 0.088 * hips * widths[1]),
            (knee + Vector((0, 0, 0.035)), 0.061 * widths[2], 0.068 * widths[2]),
            (knee + Vector((0, 0.004, -0.045)), 0.057 * widths[3], 0.062 * widths[3]),
            (knee.lerp(ankle, 0.5) + Vector((0, 0.012, 0)), 0.056 * widths[4], 0.064 * widths[4]),
            (ankle, 0.045 * widths[5], 0.050 * widths[5]),
        ],
        paint,
    )


def add_legs(figure, step=None):
    """Both legs with their shoes, standing or at this part of a step (see walking_foot)."""
    look = figure.look
    color, loose, hips = look["trousers"], look.get("legs", 1), look.get("hips", 1)
    feet = {side: standing_foot(look, side) if step is None else walking_foot(look, side, step) for side in (1, -1)}
    if step is not None:
        # with the feet far apart the body comes down a little
        lowered = [HIP - foot.ankle.z - math.sqrt(LEG**2 - foot.ankle.y**2) for foot in feet.values()]
        figure.drop = max(0, *lowered)
    for side, foot in feet.items():
        ankle, hip = foot.ankle, Vector((side * 0.088 * hips, 0.004, HIP - figure.drop))
        if step is None:
            forward = look.get("knee_out", 0.006), -0.018 - abs(0.022 - ankle.y) * 0.25
            knee = hip.lerp(ankle, 0.5) + Vector((side * forward[0], forward[1], 0.01))
        else:
            way = ankle - hip
            bent = math.sqrt(max(0.018**2, (LEG**2 - way.length_squared) / 4))
            if "skirt" in look:
                bent = min(bent, 0.03)  # the knee stays under it
            knee = hip.lerp(ankle, 0.5) + Vector((0, way.z, -way.y)).normalized() * bent
        up = (knee - ankle).normalized()
        if "shorts" in look:
            add_leg(figure, hip, knee, ankle, [0.85, 0.80, 0.80, 0.84, 0.88, 0.72], look["skin"])
            end = hip.lerp(knee, look["shorts"])
            leg = [
                (hip + Vector((0, 0, 0.02)), 0.084 * hips, 0.102 * hips),
                (hip.lerp(end, 0.5), 0.086 * hips * loose, 0.096 * hips * loose),
                (end, 0.088 * loose, 0.096 * loose),
            ]
            figure.tube(leg, color, end_color=shade(color, 0.6))
            figure.tube([(ankle + up * 0.085, 0.040, 0.046), (ankle, 0.038, 0.044)], "#c9c3b4")
        elif "skirt" in look:
            add_leg(figure, hip, knee, ankle, [0.8, 0.78, 0.78, 0.80, 0.86, 0.68], look["tights"])
        else:
            widths = [1, 1 + (loose - 1) * 0.6, loose, loose, loose * 0.98, loose * 1.06]
            add_leg(figure, hip, knee, ankle, widths, lambda band, _: shade(color, 0.88) if band == 2 else color)
            cuff = [(ankle + up * 0.016, 0.051 * loose, 0.056 * loose), (ankle - up * 0.010, 0.053 * loose, 0.059 * loose)]
            figure.tube(cuff, look.get("cuff_color", shade(color, 1.18)))
        add_shoe(figure, foot, side)
    figure.leg_faces = len(figure.faces)


def add_hips(figure):
    """What covers the hips: the top of the trousers or a skirt."""
    look, color, hips = figure.look, figure.look["trousers"], figure.look.get("hips", 1)
    if "skirt" in look:
        rings = [
            trunk_ring(look["skirt"], 0.215 * hips, 0.185, 0.175),
            trunk_ring(look["skirt"] + 0.18, 0.200 * hips, 0.150, 0.155),
            trunk_ring(0.90, 0.172 * hips, 0.115, 0.125),
            trunk_ring(1.04, 0.15 * hips, 0.10, 0.105),
        ]
        figure.loft(rings, striped(color, shade(color, 0.9)), end_color=color)
    else:
        rings = [
            trunk_ring(0.825, 0.110 * hips, 0.070, 0.085),
            trunk_ring(0.87, 0.160 * hips, 0.105 * hips, 0.120 * hips),
            trunk_ring(0.94, 0.166 * hips, 0.108 * hips, 0.118 * hips),
            trunk_ring(1.05, 0.150 * hips, 0.100 * hips + look.get("belly", 0) * 0.6, 0.098 * hips),
        ]
        figure.loft(rings, color)


def add_trunk(figure):
    """What is worn on top; look["trunk"]: (height, half width, front, back) from the hem up."""
    rings = [
        trunk_ring(height, half_width, front, back, figure.bend(height) + 0.004)
        for height, half_width, front, back in figure.look["trunk"]
    ]
    figure.clothes = figure.loft(rings, figure.look["top_paint"])


def add_hand(figure, hand, side):
    skin, wrist, way = figure.look["skin"], hand.wrist, hand.way
    curl = Vector((-side * 0.012, -0.016, 0))
    fingers = [
        (wrist - way * 0.01, 0.021, 0.027),
        (wrist + way * 0.030, 0.021, 0.038),
        (wrist + way * 0.078, 0.020, 0.043),
        (wrist + way * 0.112 + curl, 0.017, 0.037),
        (wrist + way * 0.140 + curl * 2.4, 0.010, 0.026),
    ]
    figure.tube(fingers, lambda band, _: shade(skin, 0.92) if band == 3 else skin)
    thumb = wrist + way * 0.030 + Vector((-side * 0.004, -0.030, 0))
    joints = [
        (thumb, 0.013, 0.014),
        (thumb + way * 0.032 + Vector((-side * 0.010, -0.016, 0)), 0.012, 0.012),
        (thumb + way * 0.060 + Vector((-side * 0.014, -0.014, 0)), 0.006, 0.006),
    ]
    figure.tube(joints, skin, 4)


def add_arms(figure):
    """look["left_elbow"] and ["left_wrist"]: the way from the shoulder to the elbow and on to the
    wrist, its x away from the body (the same for the right)."""
    look = figure.look
    reach, thick, color, skin = look["arm_at"], look.get("arms", 1), look["sleeve_color"], look["skin"]
    paint, loose = look.get("sleeve_paint", color), thick * look.get("sleeve", 1)
    for side, name in ((1, "left"), (-1, "right")):
        shoulder = Vector((side * reach, figure.bend(SHOULDER) + 0.008, SHOULDER - 0.012))
        mirror = Matrix.Diagonal((side, 1, 1))
        elbow = shoulder + mirror @ Vector(look[name + "_elbow"])
        wrist = elbow + mirror @ Vector(look.get(name + "_wrist", (-0.002, -0.055, -0.225)))
        hand = Hand(elbow, wrist)
        way = hand.way
        collarbone = Vector((side * reach * 0.60, shoulder.y, SHOULDER + 0.020))
        bare = [
            (shoulder.lerp(elbow, 0.35), 0.040 * thick, 0.046 * thick),
            (elbow + Vector((0, 0.004, 0.02)), 0.035 * thick, 0.039 * thick),
            (elbow - Vector((0, 0, 0.025)) + way * 0.02, 0.036 * thick, 0.039 * thick),
            (elbow.lerp(wrist, 0.4), 0.037 * thick, 0.039 * thick),
            (wrist, 0.024 * thick, 0.029 * thick),
        ]
        sleeve = [
            (collarbone, 0.030, 0.052 * thick),
            (shoulder + Vector((-side * 0.012, 0, 0.010)), 0.044 * thick, 0.062 * thick),
            (shoulder.lerp(elbow, 0.22), 0.050 * loose, 0.060 * loose),
        ]
        if "short_sleeves" in look:
            figure.tube(bare, skin)
            sleeve.append((shoulder.lerp(elbow, look["short_sleeves"]), 0.052 * loose, 0.060 * loose))
            figure.tube(sleeve, paint, end_color=shade(skin, 0.6))
        elif "rolled_color" in look:
            figure.tube(bare, skin)
            sleeve.append((elbow + Vector((0, 0.006, 0.03)), 0.043 * loose, 0.047 * loose))
            sleeve.append((elbow + way * 0.035, 0.043 * loose, 0.047 * loose))
            figure.tube(sleeve, paint)
            rolled = [
                (elbow + way * 0.015, 0.049 * loose, 0.053 * loose),
                (elbow + way * 0.060, 0.047 * loose, 0.050 * loose),
            ]
            figure.tube(rolled, look["rolled_color"])
        else:
            sleeve += [
                (elbow + Vector((0, 0.006, 0.035)), 0.042 * loose, 0.047 * loose),
                (elbow - Vector((0, 0, 0.018)) + way * 0.02, 0.043 * loose, 0.047 * loose),
                (elbow.lerp(wrist, 0.55), 0.040 * loose, 0.043 * loose),
                (wrist - way * 0.012, 0.032 * loose, 0.036 * loose),
            ]
            figure.tube(sleeve, paint)
            cuff = [
                (wrist - way * 0.030, 0.035 * loose, 0.039 * loose),
                (wrist + way * 0.006, 0.034 * loose, 0.038 * loose),
            ]
            figure.tube(cuff, look.get("wrist_color", shade(color, 0.8)))
        add_hand(figure, hand, side)
        figure.hands[name] = hand


def add_collar(figure, color, height, size, gap=0.016):
    """A folded shirt or jacket collar; gap: m from the middle to where it opens."""
    place_y, near, far = figure.bend(height), 0.066 * size, 0.088 * size
    for side in (1, -1):
        points = [
            (side * near, place_y + 0.030, height + 0.018),
            (side * near, place_y - 0.030, height + 0.014),
            (side * gap, place_y - 0.070 * size, height - 0.012),
            (side * (gap + 0.034), place_y - 0.092 * size, height - 0.060),
            (side * far, place_y - 0.052, height - 0.030),
            (side * far, place_y + 0.034, height - 0.016),
        ]
        figure.add(points, [(0, 1, 4, 5), (1, 2, 3, 4)], [color, shade(color, 1.08)])
    upper = [(near, place_y + 0.030), (0.036 * size, place_y + 0.070), (-0.036 * size, place_y + 0.070), (-near, place_y + 0.030)]
    lower = [(far, place_y + 0.034), (0.050 * size, place_y + 0.092), (-0.050 * size, place_y + 0.092), (-far, place_y + 0.034)]
    upper_heights, lower_heights = (0.018, 0.020, 0.020, 0.018), (-0.016, -0.018, -0.018, -0.016)
    points = [(*place, height + extra) for place, extra in zip(upper, upper_heights)]
    points += [(*place, height + extra) for place, extra in zip(lower, lower_heights)]
    figure.add(points, [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6)], color)


# == Head =====================================================================


def head_point(look, height, column):
    """The place on the head (before it turns) at this height in one of the ten columns."""
    half = HEAD_COLUMNS - column if column > 5 else column
    height = max(HEAD_BOTTOM, min(HEAD_TOP, height))
    above = next(index for index in range(1, len(HEAD_LEVELS)) if height <= HEAD_LEVELS[index][0])
    low, high = HEAD_LEVELS[above - 1], HEAD_LEVELS[above]
    share = (height - low[0]) / (high[0] - low[0])
    place_x, place_y = [low[half + 1][axis] + (high[half + 1][axis] - low[half + 1][axis]) * share for axis in (0, 1)]
    place_x *= 1 + (look.get("jaw", 1) - 1) * max(0, min(1, (1.62 - height) / 0.09))
    place_x *= look.get("face", 1)
    if half < 3:
        place_y *= 1 + (look.get("chin", 1) - 1) * max(0, min(1, (1.57 - height) / 0.04))
    return Vector((-place_x if column > 5 else place_x, place_y, height))


def around_head(*heights):
    """Six heights, from the nose to the back, for all ten columns (both sides the same)."""
    return list(heights) + list(heights[4:0:-1])


def add_head_layer(figure, high, low, thick, paint, steps=3, closed=True, puff=0, jitter=0):
    """A layer over the head (hair, a hat, a beard): each column from `high` down to `low`.
    closed: it covers the top of the head; puff: thicker in the middle; jitter: m it is uneven by."""
    look, paint = figure.look, as_paint(paint)
    uneven = random.Random(look["name"] + str(thick))
    outer, inner = [], []
    for step in range(steps + 1):
        for column in range(HEAD_COLUMNS):
            height = high[column] + (low[column] - high[column]) * step / steps
            point = head_point(look, height, column)
            outwards = Vector((point.x, point.y - 0.012, 0)).normalized()
            over, under = max(0, min(1, (height - 1.69) / 0.062)), min(0, height - HEAD_BOTTOM)
            depth = thick * (1 + puff * (1 - abs(2 * step / steps - 1))) + uneven.uniform(-jitter, jitter)
            lifted = Vector((0, 0, depth * over * 1.15 + under))
            outer.append(point + outwards * depth * (1 - 0.45 * over) + lifted)
            inner.append(point - outwards * 0.004 + Vector((0, 0, under)))
    last, start = steps * HEAD_COLUMNS, len(outer)
    points = outer + inner[last:] + inner[:HEAD_COLUMNS]
    pairs = [(column, (column + 1) % HEAD_COLUMNS) for column in range(HEAD_COLUMNS)]
    covered = [pair for pair in pairs if any(high[column] - low[column] >= 0.001 for column in pair)]
    faces, colors = [], []
    for step in range(steps):
        row = step * HEAD_COLUMNS
        for here, beside in covered:
            faces.append((row + here, row + beside, row + HEAD_COLUMNS + beside, row + HEAD_COLUMNS + here))
            colors.append(paint(step, here))
    for here, beside in covered:
        faces.append((last + here, last + beside, start + beside, start + here))
        colors.append(shade(paint(steps - 1, here), 0.8))
        if not closed:
            upper = start + HEAD_COLUMNS
            faces.append((here, beside, upper + beside, upper + here))
            colors.append(paint(0, here))
    if closed:
        points.append(sum(outer[:HEAD_COLUMNS], Vector((0, 0, 0))) / HEAD_COLUMNS + Vector((0, 0, thick * 0.55)))
        for here, beside in pairs:
            faces.append((here, beside, len(points) - 1))
            colors.append(paint(0, here))
    figure.add(points, faces, colors, figure.head_turn)


def add_strand(figure, root, tip, width, color, bend=(0, 0, 0)):
    """A strand of hair, thick at its root and ending in a point."""
    root, tip = Vector(root), Vector(tip)
    middle = root.lerp(tip, 0.5) + Vector(bend)
    stations = [(root, width * 0.8, width * 0.5), (middle, width, width * 0.5), (tip, width * 0.16, width * 0.12)]
    figure.tube(stations, color, 4, figure.head_turn)


def add_peak(figure, place_y, height, length, half_width, color, drop):
    """The peak of a cap at `y` (in front or behind), sloping down by `drop`."""
    ahead = -1 if place_y < 0 else 1
    half = [
        (half_width, place_y - ahead * 0.03, height),
        (half_width * 0.86, place_y + ahead * length * 0.55, height - drop * 0.6),
        (half_width * 0.45, place_y + ahead * length, height - drop),
    ]
    upper = [(-place_x, place, place_z) for place_x, place, place_z in half] + half[::-1]
    lower = [(place_x, place, place_z - 0.007) for place_x, place, place_z in upper]
    sides = [(index, (index + 1) % 6, (index + 1) % 6 + 6, index + 6) for index in range(6)]
    figure.add(upper + lower, [tuple(range(6)), tuple(range(6, 12))] + sides, color, figure.head_turn)


def turned_head(figure):
    """Where the head is and looks: look["turn"], ["nod"] and ["tip"] in degrees, ["neck"] m back."""
    look = figure.look
    place = Matrix.Translation((0, figure.bend(CHIN) + look.get("neck", 0), CHIN))
    for name, axis in (("turn", "Z"), ("nod", "X"), ("tip", "Y")):
        place = place @ Matrix.Rotation(math.radians(look.get(name, 0)), 4, axis)
    return place @ Matrix.Diagonal((HEAD_SCALE, HEAD_SCALE, HEAD_SCALE, 1)) @ Matrix.Translation((0, 0, -CHIN))


def add_nose(figure):
    look, turn = figure.look, figure.head_turn
    long, wide = look.get("nose", 1), 0.016 * look.get("nose_width", 1)
    points = [
        (-0.0075, -0.094, 1.655),
        (0.0075, -0.094, 1.655),
        (0, -0.100 - 0.024 * long, 1.606 - 0.003 * long),
        (-wide, -0.090, 1.594),
        (wide, -0.090, 1.594),
        (0, -0.098 - 0.012 * long, 1.590),
    ]
    faces = [(0, 1, 2), (0, 2, 3), (1, 4, 2), (2, 5, 3), (2, 4, 5), (3, 5, 4), (0, 3, 4, 1)]
    shades = (1.08, 1.0, 0.96, 0.82, 0.82, 0.8, 1.0)
    figure.add(points, faces, [shade(look["skin"], factor) for factor in shades], turn)


def add_ear(figure, side):
    points = [
        (side * 0.074, -0.006, 1.655),
        (side * 0.092, 0.016, 1.662),
        (side * 0.088, 0.020, 1.615),
        (side * 0.073, 0.002, 1.598),
        (side * 0.072, 0.030, 1.650),
        (side * 0.072, 0.024, 1.605),
    ]
    shades = (0.9, 1, 0.85, 0.85)
    colors = [shade(figure.look["skin"], factor) for factor in shades]
    figure.add(points, [(0, 1, 2, 3), (0, 1, 4), (1, 2, 5, 4), (2, 3, 5)], colors, figure.head_turn)


def add_eye(figure, side):
    """The eye and its brow. look["lid"]: how far it is closed (0..1), ["brow_slant"]: above 0 angry,
    below 0 worried, ["brow_heavy"]: how thick the brow is."""
    look, mirror = figure.look, Matrix.Diagonal((side, 1, 1))
    lid, middle = look.get("lid", 0.5) * 0.006, 1.640
    inner, outer = [mirror @ head_point(look, middle, column) for column in (1, 2)]
    white = []
    corners = ((0, -0.0005), (0.28, 0.0100 - lid), (0.72, 0.0090 - lid), (0.94, 0.0010), (0.64, -0.0060), (0.20, -0.0064))
    for along, up in corners:
        point = inner.lerp(outer, along * 0.78)
        white.append((point.x, point.y - 0.0045 - abs(up) * 0.25, middle + up))
    figure.add(white, [tuple(range(6))], "#cfc6b8", figure.head_turn)
    left, right = [inner.lerp(outer, along * 0.78) + Vector((0, -0.0062, 0)) for along in (0.34, 0.62)]
    upper, lower = middle + 0.0060 - look.get("lid", 0.5) * 0.004, middle - 0.0050
    pupil = [(left.x, left.y, upper), (right.x, right.y, upper), (right.x, right.y, lower), (left.x, left.y, lower)]
    figure.add(pupil, [(0, 1, 2, 3)], "#2a211d", figure.head_turn)

    slant, heavy = look.get("brow_slant", 0), look.get("brow_heavy", 1)
    temple, corner = [mirror @ head_point(look, 1.668, column) for column in (1, 2)]
    brow = [
        (Vector((0.011 * side, -0.0965, 1.6705 - slant * 0.005)), 0.0050 * heavy),
        (temple + Vector((0, 0, 0.003)), 0.0058 * heavy),
        (corner.lerp(temple, 0.18) + Vector((0, 0, slant * 0.004)), 0.0030 * heavy),
    ]
    rings = []
    for place, thick in brow:
        outline = ((-0.006, -thick), (-0.007, thick * 0.6), (0.006, thick), (0.006, -thick))
        rings.append([place + Vector((0, place_y, place_z)) for place_y, place_z in outline])
    figure.loft(rings, look["hair"], figure.head_turn)


def add_mouth(figure):
    """look["mouth_low"]: m its corners hang down, ["mouth_crook"]: m one side is higher."""
    look, height = figure.look, 1.566
    low, crook, half_width = look.get("mouth_low", 0), look.get("mouth_crook", 0), 0.024 * look.get("mouth_wide", 1)
    line = [
        (-half_width, -0.0900, height - low + crook),
        (-0.009, -0.0960, height + 0.001),
        (0.009, -0.0960, height + 0.001),
        (half_width, -0.0900, height - low - crook),
    ]
    points = [(*place, height_there + half) for half in (0.0022, -0.0022) for *place, height_there in line]
    figure.add(points, [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6)], shade(look["skin"], 0.55), figure.head_turn)
    lip = [
        (-0.013, -0.0955, height - 0.004),
        (0.013, -0.0955, height - 0.004),
        (0.009, -0.098, height - 0.010),
        (-0.009, -0.098, height - 0.010),
        (0, -0.0925, height - 0.017),
    ]
    figure.add(lip, [(0, 1, 2, 3), (3, 2, 4)], look.get("lip", shade(look["skin"], 0.84)), figure.head_turn)


def add_head(figure):
    look = figure.look
    skin, stubble, thick = look["skin"], look.get("stubble"), look.get("neck_width", 1)
    figure.head_turn = turned_head(figure)

    def face(band, column):
        if stubble and band < 3 and column in (0, 1, 2, 7, 8, 9):
            return stubble
        if band == 3 and column in (1, 8):
            return shade(skin, 1.05)
        # the eyes lie in the shadow of the brow
        return shade(skin, 0.86) if band == 4 and column in (0, 1, 8, 9) else skin

    rings = [[head_point(look, level[0], column) for column in range(HEAD_COLUMNS)] for level in HEAD_LEVELS]
    figure.loft(rings, face, figure.head_turn)
    neck = [
        ((0, 0.020 + figure.bend(1.40), 1.40), 0.060 * thick, 0.060),
        ((0, 0.014 + figure.bend(1.47), 1.47), 0.051 * thick, 0.054),
        (figure.head_turn @ Vector((0, 0.008, 1.545)), 0.050 * thick, 0.054),
    ]
    figure.tube(neck, shade(skin, 0.9), 8)
    add_nose(figure)
    for side in (1, -1):
        add_ear(figure, side)
        add_eye(figure, side)
    add_mouth(figure)


def build(look, step=None):
    """The whole person: the legs (see add_legs), the body, the head and what look["wear"] adds."""
    figure = Figure(look)
    add_legs(figure, step)
    add_hips(figure)
    add_trunk(figure)
    add_arms(figure)
    add_head(figure)
    look["wear"](figure)
    return figure
