"""Builds low poly people out of flat faces: the shapes, the body, the head and the hair.

A Figure collects faces, each with one color. Everything is made of rings of points joined up
(loft), most of it tubes along arms, legs and necks. A person stands at the origin on z = 0, looks
towards -y, and is modelled BASE_HEIGHT m tall; `side` is 1 for the left and -1 for the right half
of the body. What one looks like is a dictionary, its look (figure_cast.py).

A person moves in the game, so a figure is made of parts that turn in joints: "trunk", "head", "face",
and for both sides "arm", "thigh", "shin" and "foot" ("left_arm", ...). figure.part is the part faces are
added to, figure.joints[part] where it turns (a part's own origin). Somebody on a seat is one piece,
"trunk", apart from the head and the face.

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
THIGH = SHIN = 0.410  # m from the hip to the knee and from there to the ankle
REACH = 0.30  # m a foot goes ahead and back when walking (look["reach"])
HEEL, TOES = 0.072, 0.178  # m behind and ahead of the ankle the sole ends

# On a seat: where the ankles are from the hips (ahead, up) with the floor as far down as in a bus or in
# a car, and where the wrists are from the elbows, the hands on the lap. The back leans with the seat,
# RECLINE degrees; the legs don't.
SEATS = {
    "bus": {"ankle": (0.42, -0.45), "wrist": (-0.050, -0.170, -0.150)},
    "car": {"ankle": (0.53, -0.27), "wrist": (-0.050, -0.200, -0.100)},
}
RECLINE = 15
SEAT_HEM = 0.87  # m: clothes end here on a seat
SEAT_BOTTOM = 0.80  # m: what touches the seat
LAP_ELBOW = (0.050, -0.010, -0.250)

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


def turn_outwards(mesh):
    """Turns the faces of an open piece (an eye, a mouth, a pocket) away from the middle of the body: the
    game doesn't draw the back of a face."""
    outwards = 0
    for face in mesh.faces:
        middle = face.calc_center_median()
        outwards += face.calc_area() * face.normal.dot(Vector((middle.x, middle.y, 0)))
    if outwards < 0:
        bmesh.ops.reverse_faces(mesh, faces=mesh.faces)


class Figure:
    def __init__(self, look, pose="stand"):
        self.look, self.pose = look, pose
        self.points, self.faces, self.colors = [], [], []
        self.part, self.parts = "trunk", []  # the part faces are added to; the part of each face
        self.joints = {"trunk": Matrix.Translation((0, 0, HIP))}
        self.clothes = None  # the trunk's surface: patches are laid on it
        self.head_turn = Matrix()  # where the head is and looks
        self.hands = {}  # "left" / "right" -> Hand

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
        if any(edge.is_boundary for edge in mesh.edges):
            turn_outwards(mesh)
        mesh.verts.index_update()
        start = len(self.points)
        self.points += [corner.co.copy() for corner in corners]
        part = "head" if turn is self.head_turn and self.part != "face" else self.part
        for face, color in made:
            self.parts.append(part)
            self.faces.append([start + corner.index for corner in face.verts])
            self.colors.append(color)
        surface = BVHTree.FromBMesh(mesh)
        mesh.free()
        return surface

    def points_of(self, part):
        """The corners of the faces of a part."""
        return [self.points[index] for face, its_part in zip(self.faces, self.parts) if its_part == part for index in face]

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
        of the same length; lift: m above the clothes. On a seat the clothes end at SEAT_HEM."""
        paint, grid = as_paint(paint), []
        if self.pose in SEATS:
            rows = [row for row in rows if all(height > SEAT_HEM for _, height in row)]
            if len(rows) < 2:
                return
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

    @property
    def joint(self):
        turn = Matrix.Rotation(math.radians(self.toes_down), 4, "X") @ Matrix.Rotation(math.radians(self.turned_out), 4, "Z")
        return Matrix.Translation(self.ankle) @ turn

    def __init__(self, ankle, turned_out, toes_down=0):
        self.ankle, self.turned_out, self.toes_down = ankle, turned_out, toes_down


def foot_of(figure, side):
    """Where the left (side 1) or the right (-1) foot is."""
    look, wide = figure.look, figure.look.get("hips", 1)
    if figure.pose in SEATS:
        ahead, up = SEATS[figure.pose]["ankle"]
        ankle = Matrix.Rotation(math.radians(RECLINE), 4, "X") @ Vector((side * 0.110 * wide, -ahead, up))
        return Foot(ankle + Vector((0, 0, HIP)), side * 8, RECLINE)
    ahead, out, turned_out = look[("left" if side == 1 else "right") + "_foot"]
    return Foot(Vector((side * (0.100 * wide + out), 0.022 - ahead, ANKLE)), side * turned_out)


def knee_between(hip, ankle):
    """Where the knee is: ahead of the line from the hip to the ankle, as far as the leg is bent."""
    way = ankle - hip
    bent = math.sqrt(max(0, THIGH**2 - way.length_squared / 4))
    return hip.lerp(ankle, 0.5) + Vector((0, way.z, -way.y)).normalized() * bent


def joint_along(start, end):
    """A joint at `start`: the part hangs down from it towards `end`; what is its front when it hangs
    straight down turns up as it is raised."""
    up = (start - end).normalized()
    left = (Vector((1, 0, 0)) - up * up.x).normalized()
    return Matrix.Translation(start) @ Matrix((left, up.cross(left), up)).transposed().to_4x4()


def add_shoe(figure, joint):
    look = figure.look
    color, size, sole = look["shoes"], look.get("feet", 1), 0.024 * look.get("sole_high", 1)
    place = joint @ Matrix.Translation((0, 0, -ANKLE))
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


def add_thigh(figure, joint, widths, paint):
    """A thigh down to a round knee; widths: how wide it is from the hip to the knee (1: as usual)."""
    hips = figure.look.get("hips", 1)
    stations = [
        ((0, 0, 0.02), 0.082 * hips * widths[0], 0.100 * hips * widths[0]),
        ((0, 0, -0.45 * THIGH), 0.076 * hips * widths[1], 0.088 * hips * widths[1]),
        ((0, 0, 0.035 - THIGH), 0.061 * widths[2], 0.068 * widths[2]),
        ((0, 0, -THIGH), 0.059 * widths[2], 0.066 * widths[2]),
        ((0, 0, -THIGH - 0.034), 0.046 * widths[2], 0.052 * widths[2]),
        ((0, 0, -THIGH - 0.055), 0.020 * widths[2], 0.022 * widths[2]),
    ]
    figure.tube(stations, paint, turn=joint)


def add_shin(figure, joint, widths, paint):
    """A lower leg from the round knee to the ankle."""
    stations = [
        ((0, 0, 0.052), 0.020 * widths[0], 0.022 * widths[0]),
        ((0, 0, 0.032), 0.046 * widths[0], 0.052 * widths[0]),
        ((0, 0.002, 0), 0.058 * widths[0], 0.064 * widths[0]),
        ((0, 0.004, -0.045), 0.057 * widths[0], 0.062 * widths[0]),
        ((0, 0.012, -0.5 * SHIN), 0.056 * widths[1], 0.064 * widths[1]),
        ((0, 0, -SHIN), 0.045 * widths[2], 0.050 * widths[2]),
    ]
    figure.tube(stations, paint, turn=joint)


def add_leg(figure, side):
    look, name = figure.look, "left" if side == 1 else "right"
    color, loose, hips = look["trousers"], look.get("legs", 1), look.get("hips", 1)
    foot, hip = foot_of(figure, side), Vector((side * 0.088 * hips, 0.004, HIP))
    knee = knee_between(hip, foot.ankle)
    thigh, shin = joint_along(hip, knee), joint_along(knee, foot.ankle)

    def part(kind, joint):
        if figure.pose == "stand":
            figure.part = name + "_" + kind
            figure.joints[figure.part] = joint

    part("thigh", thigh)
    if "shorts" in look:
        add_thigh(figure, thigh, [0.85, 0.80, 0.80], look["skin"])
        end = -look["shorts"] * THIGH
        leg = [
            ((0, 0, 0.02), 0.084 * hips, 0.102 * hips),
            ((0, 0, end / 2), 0.086 * hips * loose, 0.096 * hips * loose),
            ((0, 0, end), 0.088 * loose, 0.096 * loose),
        ]
        figure.tube(leg, color, turn=thigh, end_color=shade(color, 0.6))
    elif "skirt" in look:
        add_thigh(figure, thigh, [0.8, 0.78, 0.78], look["tights"])
    else:
        widths = [1, 1 + (loose - 1) * 0.6, loose]
        add_thigh(figure, thigh, widths, lambda band, _: shade(color, 0.88) if band == 2 else color)

    part("shin", shin)
    if "shorts" in look:
        add_shin(figure, shin, [0.84, 0.88, 0.72], look["skin"])
        figure.tube([((0, 0, 0.085 - SHIN), 0.040, 0.046), ((0, 0, -SHIN), 0.038, 0.044)], "#c9c3b4", turn=shin)
    elif "skirt" in look:
        add_shin(figure, shin, [0.80, 0.86, 0.68], look["tights"])
    else:
        add_shin(figure, shin, [loose, loose * 0.98, loose * 1.06], color)
        cuff = [((0, 0, 0.016 - SHIN), 0.051 * loose, 0.056 * loose), ((0, 0, -0.010 - SHIN), 0.053 * loose, 0.059 * loose)]
        figure.tube(cuff, look.get("cuff_color", shade(color, 1.18)), turn=shin)

    part("foot", foot.joint)
    add_shoe(figure, foot.joint)
    figure.part = "trunk"


def add_lap(figure):
    """A coat or a skirt over the thighs of somebody who sits."""
    look, hips = figure.look, figure.look.get("hips", 1)
    knee = knee_between(Vector((0, 0.004, HIP)), Vector((0, *foot_of(figure, 1).ankle.yz)))
    joint = joint_along(Vector((0, 0.004, HIP)), knee)
    rings = []
    for along, wide, deep in ((0.03, 0.190, 0.112), (-0.20, 0.205, 0.108), (-0.40, 0.200, 0.092), (-0.455, 0.185, 0.060)):
        rings.append(trunk_ring(along, wide * hips, deep, deep * 0.9))
    coat = look["sleeve_color"]
    figure.loft(rings, lambda band, _: look["trousers"] if band == 2 else coat, joint)


def add_hips(figure):
    """What covers the hips: the top of the trousers or a skirt."""
    look, color, hips = figure.look, figure.look["trousers"], figure.look.get("hips", 1)
    if "skirt" in look and figure.pose in SEATS:
        add_lap(figure)
    elif "skirt" in look:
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
    measures = figure.look["trunk"]
    if figure.pose in SEATS:
        lower = [measure for measure in measures if measure[0] <= SEAT_HEM]
        measures = [(SEAT_HEM, *measure[1:]) for measure in lower[-1:]] + measures[len(lower) :]
    rings = [
        trunk_ring(height, half_width, front, back, figure.bend(height) + 0.004)
        for height, half_width, front, back in measures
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
    wrist, its x away from the body (the same for the right). On a seat the hands lie on the lap, but
    for the one that holds look["keeps"]."""
    look = figure.look
    reach, thick, color, skin = look["arm_at"], look.get("arms", 1), look["sleeve_color"], look["skin"]
    paint, loose = look.get("sleeve_paint", color), thick * look.get("sleeve", 1)
    for side, name in ((1, "left"), (-1, "right")):
        shoulder = Vector((side * reach, figure.bend(SHOULDER) + 0.008, SHOULDER - 0.012))
        mirror = Matrix.Diagonal((side, 1, 1))
        to_elbow, to_wrist = look[name + "_elbow"], look.get(name + "_wrist", (-0.002, -0.055, -0.225))
        if figure.pose in SEATS and look.get("keeps") != name:
            to_elbow, to_wrist = LAP_ELBOW, SEATS[figure.pose]["wrist"]
        elbow = shoulder + mirror @ Vector(to_elbow)
        wrist = elbow + mirror @ Vector(to_wrist)
        if figure.pose == "stand":
            figure.part = name + "_arm"
            figure.joints[figure.part] = Matrix.Translation(shoulder)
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
        carry = look.get("carries", {}).get(name)
        if carry and (figure.pose == "stand" or look.get("keeps") == name):
            carry(figure, hand)
        figure.part = "trunk"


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

# What a face changes: lid: how far the eyes are more closed, brow_slant and brow_lift (m): the brows,
# mouth_low: m the corners of the mouth hang lower, mouth_open: m, own_mouth: how much of the look's own
# mouth_low is left, teeth: the color inside the mouth.
CALM = {
    "closed": False, "lid": 0, "brow_slant": 0, "brow_lift": 0,
    "mouth_low": 0, "mouth_open": 0, "mouth_wide": 1, "own_mouth": 1, "teeth": None,
}  # fmt: skip
FACES = {
    "calm": CALM,
    "blink": {**CALM, "closed": True},
    "happy": {
        **CALM, "lid": -0.1, "brow_slant": -0.5, "brow_lift": 0.005,
        "mouth_low": -0.011, "mouth_open": 0.011, "mouth_wide": 1.35, "own_mouth": 0, "teeth": "#e6dfd0",
    },
    "angry": {
        **CALM, "lid": 0.3, "brow_slant": 2.2, "brow_lift": -0.003,
        "mouth_low": 0.010, "mouth_open": 0.006, "mouth_wide": 1.1, "own_mouth": 0,
    },
}  # fmt: skip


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


def add_eye(figure, side, face):
    """The eye and its brow. look["lid"]: how far it is closed (0..1), ["brow_slant"]: above 0 angry,
    below 0 worried, ["brow_heavy"]: how thick the brow is. face: see FACES."""
    look, mirror = figure.look, Matrix.Diagonal((side, 1, 1))
    lid, middle = max(0, min(1.2, look.get("lid", 0.5) + face["lid"])) * 0.006, 1.640
    inner, outer = [mirror @ head_point(look, middle, column) for column in (1, 2)]
    white = []
    corners = ((0, -0.0005), (0.28, 0.0100 - lid), (0.72, 0.0090 - lid), (0.94, 0.0010), (0.64, -0.0060), (0.20, -0.0064))
    for along, up in corners:
        point = inner.lerp(outer, along * 0.78)
        white.append((point.x, point.y - 0.0045 - abs(up) * 0.25, middle + up))
    figure.add(white, [tuple(range(6))], shade(look["skin"], 0.80) if face["closed"] else "#cfc6b8", figure.head_turn)
    # the pupil; of a closed eye the line between the lids
    ends = (0.04, 0.90) if face["closed"] else (0.34, 0.62)
    left, right = [inner.lerp(outer, along * 0.78) + Vector((0, -0.0062, 0)) for along in ends]
    upper, lower = middle + 0.0060 - lid * 0.67, middle - 0.0050
    if face["closed"]:
        upper = middle - 0.0026
    pupil = [(left.x, left.y, upper), (right.x, right.y, upper), (right.x, right.y, lower), (left.x, left.y, lower)]
    figure.add(pupil, [(0, 1, 2, 3)], "#2a211d", figure.head_turn)

    slant, heavy = look.get("brow_slant", 0) + face["brow_slant"], look.get("brow_heavy", 1)
    lift = Vector((0, 0, face["brow_lift"]))
    temple, corner = [mirror @ head_point(look, 1.668, column) + lift for column in (1, 2)]
    brow = [
        (Vector((0.011 * side, -0.0965, 1.6705 - slant * 0.005)) + lift, 0.0050 * heavy),
        (temple + Vector((0, 0, 0.003)), 0.0058 * heavy),
        (corner.lerp(temple, 0.18) + Vector((0, 0, slant * 0.004)), 0.0030 * heavy),
    ]
    rings = []
    for place, thick in brow:
        outline = ((-0.006, -thick), (-0.007, thick * 0.6), (0.006, thick), (0.006, -thick))
        rings.append([place + Vector((0, place_y, place_z)) for place_y, place_z in outline])
    figure.loft(rings, look["hair"], figure.head_turn)


def add_mouth(figure, face):
    """look["mouth_low"]: m its corners hang down, ["mouth_crook"]: m one side is higher,
    ["mouth_ahead"]: m it is in front of the skin (on a beard). face: see FACES."""
    look, height = figure.look, 1.566
    low, crook = look.get("mouth_low", 0) * face["own_mouth"] + face["mouth_low"], look.get("mouth_crook", 0)
    half_width, ahead = 0.024 * look.get("mouth_wide", 1) * face["mouth_wide"], look.get("mouth_ahead", 0)
    upper = [
        (-half_width, -0.0900 - ahead, height - low + crook),
        (-0.011, -0.0965 - ahead, height + 0.001),
        (0.011, -0.0965 - ahead, height + 0.001),
        (half_width, -0.0900 - ahead, height - low - crook),
    ]
    opened = (0.0022, 0.0022 + face["mouth_open"], 0.0022 + face["mouth_open"], 0.0022)
    points = [(place_x, place_y, place_z + 0.0022) for place_x, place_y, place_z in upper]
    points += [(place_x, place_y, place_z - down) for (place_x, place_y, place_z), down in zip(upper, opened)]
    inside = face["teeth"] or shade(look["skin"], 0.55)
    figure.add(points, [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6)], inside, figure.head_turn)
    under = height - 0.004 - face["mouth_open"]
    lip = [
        (-0.013, -0.0955 - ahead, under),
        (0.013, -0.0955 - ahead, under),
        (0.009, -0.098 - ahead, under - 0.006),
        (-0.009, -0.098 - ahead, under - 0.006),
        (0, -0.0925 - ahead, under - 0.013),
    ]
    figure.add(lip, [(0, 1, 2, 3), (3, 2, 4)], look.get("lip", shade(look["skin"], 0.84)), figure.head_turn)


def add_head(figure, face_name):
    look = figure.look
    skin, stubble, thick = look["skin"], look.get("stubble"), look.get("neck_width", 1)
    figure.head_turn = turned_head(figure)
    figure.joints["head"] = figure.joints["face"] = Matrix.Translation((0, figure.bend(CHIN) + look.get("neck", 0), CHIN))

    def skin_paint(band, column):
        if stubble and band < 3 and column in (0, 1, 2, 7, 8, 9):
            return stubble
        if band == 3 and column in (1, 8):
            return shade(skin, 1.05)
        # the eyes lie in the shadow of the brow
        return shade(skin, 0.86) if band == 4 and column in (0, 1, 8, 9) else skin

    rings = [[head_point(look, level[0], column) for column in range(HEAD_COLUMNS)] for level in HEAD_LEVELS]
    figure.loft(rings, skin_paint, figure.head_turn)
    neck = [
        ((0, 0.020 + figure.bend(1.40), 1.40), 0.060 * thick, 0.060),
        ((0, 0.014 + figure.bend(1.47), 1.47), 0.051 * thick, 0.054),
        (figure.head_turn @ Vector((0, 0.008, 1.545)), 0.050 * thick, 0.054),
    ]
    figure.tube(neck, shade(skin, 0.9), 8)
    add_nose(figure)
    for side in (1, -1):
        add_ear(figure, side)
    figure.part = "face"
    for side in (1, -1):
        add_eye(figure, side, FACES[face_name])
    add_mouth(figure, FACES[face_name])
    figure.part = "trunk"


def build(look, pose="stand", face="calm"):
    """The whole person: the legs, the body, the head and what look["wear"] adds. pose: "stand" or one
    of SEATS, face: one of FACES. look["carries"]: what is in a hand (or on the "trunk"), functions; on a
    seat only the hand look["keeps"] holds on to it."""
    figure = Figure(look, pose)
    for side in (1, -1):
        add_leg(figure, side)
    add_hips(figure)
    add_trunk(figure)
    add_arms(figure)
    add_head(figure, face)
    look["wear"](figure)
    if pose == "stand" and "trunk" in look.get("carries", {}):
        look["carries"]["trunk"](figure)
    return figure
