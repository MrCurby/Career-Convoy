"""Shared parts of the scripts that make game models (tools/signs/, tools/casino/,
tools/figures/).

A model is a list of faces: (material, normals, corners, texture points), each face a flat
polygon (usually 3 or 4 corners) counter-clockwise seen from the side it faces; normals is one
normal for the whole face or one per corner (smooth shading). model() writes them as a Collada
file the game reads (base00 > start01 > <node>), material() one entry of a main.materials.json;
new_files() and write() put the files in place.

The shapes (box, lathe, tube, ellipsoid, prism, panel) add faces to a list; moved() turns and
shifts them. A shape's paint is (material, texture point): one color of the atlas. Tubes and the
sides of prisms also take (material, texture point, grain): grain(along, around) gives the texture
point of a picture laid along the shape (wood grain), `along` 0..1 for every GRAIN_LENGTH m. Canvas draws a picture in m, Atlas packs many pictures and plain colors into one
(the model then needs one picture for all of them).

Not run on its own: the scripts import it (sys.path gets this folder).
"""
import glob
import hashlib
import io
import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

SUPERSAMPLING = 2  # pictures are drawn this many times larger, then scaled down (smooth edges)
GRAIN_LENGTH = 1.0  # m of a shape one grain picture covers along it (then it starts again)


# == Vectors ==================================================================


def subtract(first, second):
    return [first[axis] - second[axis] for axis in range(3)]


def add(first, second):
    return [first[axis] + second[axis] for axis in range(3)]


def scaled(vector, factor):
    return [value * factor for value in vector]


def cross(first, second):
    return [first[1] * second[2] - first[2] * second[1], first[2] * second[0] - first[0] * second[2], first[0] * second[1] - first[1] * second[0]]


def dot(first, second):
    return sum(first[axis] * second[axis] for axis in range(3))


def normalized(vector):
    length = math.sqrt(dot(vector, vector))
    return [value / length for value in vector] if length else [0.0, 0.0, 1.0]


def number_list(values):
    return " ".join("%g" % value for value in values)


# == Faces ====================================================================


def add_face(faces, material, corners, normals, texture_points):
    """Adds one face. Corners that repeat the one before are left out (a quad with a point on an
    axis becomes a triangle); the corners are turned around if they run the wrong way for the
    normals."""
    kept = []
    for corner, normal, texture_point in zip(corners, normals, texture_points):
        if not kept or corner != kept[-1][0]:
            kept.append((list(corner), list(normal), tuple(texture_point)))
    if len(kept) > 1 and kept[0][0] == kept[-1][0]:
        kept.pop()
    if len(kept) < 3:
        return
    # the face's own normal (Newell's method), against the normals it should have
    face_normal = [0.0, 0.0, 0.0]
    for index, (corner, _, _) in enumerate(kept):
        following = kept[(index + 1) % len(kept)][0]
        face_normal[0] += (corner[1] - following[1]) * (corner[2] + following[2])
        face_normal[1] += (corner[2] - following[2]) * (corner[0] + following[0])
        face_normal[2] += (corner[0] - following[0]) * (corner[1] + following[1])
    wanted = [sum(normal[axis] for _, normal, _ in kept) for axis in range(3)]
    if dot(face_normal, wanted) < 0:
        kept.reverse()
    faces.append((material, [normal for _, normal, _ in kept], [corner for corner, _, _ in kept], [point for _, _, point in kept]))


def box_sides(size, center=(0, 0, 0)):
    """The six sides of a box of `size` (x, y, z m) around `center`, in the order +X, -X, +Y, -Y,
    +Z, -Z: (normal, 4 corners counter-clockwise seen from outside)."""
    half = [length / 2 for length in size]
    sides = []
    for axis in range(3):
        for sign in (1, -1):
            normal = [0, 0, 0]
            normal[axis] = sign
            # the two other axes span the side
            u_axis, v_axis = [other_axis for other_axis in range(3) if other_axis != axis]
            corners = []
            for corner_u, corner_v in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                corner = [0.0, 0.0, 0.0]
                corner[axis] = sign * half[axis]
                corner[u_axis] = corner_u * half[u_axis]
                corner[v_axis] = corner_v * half[v_axis]
                corners.append([center[index] + corner[index] for index in range(3)])
            if dot(cross(subtract(corners[1], corners[0]), subtract(corners[2], corners[0])), normal) < 0:
                corners.reverse()
            sides.append((normal, corners))
    return sides


# == Shapes ===================================================================
# paint: (material, texture point), one color of an Atlas for the whole shape.


def box(faces, paint, size, center):
    for normal, corners in box_sides(size, center):
        add_face(faces, paint[0], corners, [normal] * 4, [paint[1]] * 4)


def lathe(faces, paint, profile, center=(0, 0, 0), segments=24, start=0.0, sweep=2 * math.pi):
    """A shape turned around the up axis through `center`: profile [(radius, height), ...] is
    its outline from the side, a closed loop (the last point joins the first; points on the axis
    close it). Smooth around, sharp at every point of the profile. start, sweep: radians of a part
    turn (0 is +X, counter-clockwise)."""
    loop = list(profile) + [profile[0]]
    area = sum(first[0] * second[1] - second[0] * first[1] for first, second in zip(loop, loop[1:]))
    if area < 0:
        loop.reverse()
    for (radius_from, height_from), (radius_to, height_to) in zip(loop, loop[1:]):
        if radius_from == 0 and radius_to == 0:
            continue
        across, upward = radius_to - radius_from, height_to - height_from
        length = math.hypot(across, upward)
        if not length:
            continue
        normal_out, normal_up = upward / length, -across / length
        for step in range(segments):
            angles = (start + sweep * step / segments, start + sweep * (step + 1) / segments)

            def corner(radius, height, angle):
                return [center[0] + math.cos(angle) * radius, center[1] + math.sin(angle) * radius, center[2] + height]

            def normal(angle):
                return [math.cos(angle) * normal_out, math.sin(angle) * normal_out, normal_up]

            corners = [corner(radius_from, height_from, angles[0]), corner(radius_from, height_from, angles[1]), corner(radius_to, height_to, angles[1]), corner(radius_to, height_to, angles[0])]
            normals = [normal(angles[0]), normal(angles[1]), normal(angles[1]), normal(angles[0])]
            add_face(faces, paint[0], corners, normals, [paint[1]] * 4)


def tube(faces, paint, points, radius, closed=False, sides=10):
    """A round tube of `radius` along `points` (x, y, z); open ends get a flat cap."""
    count = len(points)
    if closed:
        tangents = [normalized(subtract(points[(index + 1) % count], points[index - 1])) for index in range(count)]
    else:
        tangents = [normalized(subtract(points[min(index + 1, count - 1)], points[max(index - 1, 0)])) for index in range(count)]
    # a side vector that turns along with the tube (no twist)
    reference = [0, 0, 1] if abs(tangents[0][2]) < 0.9 else [1, 0, 0]
    side = normalized(cross(tangents[0], reference))
    rings = []
    for point, tangent in zip(points, tangents):
        side = normalized(subtract(side, scaled(tangent, dot(side, tangent))))
        other = cross(tangent, side)
        directions = [add(scaled(side, math.cos(2 * math.pi * step / sides)), scaled(other, math.sin(2 * math.pi * step / sides))) for step in range(sides)]
        rings.append([(add(point, scaled(direction, radius)), direction) for direction in directions])
    pairs = list(zip(rings, rings[1:], points, points[1:])) + ([(rings[-1], rings[0], points[-1], points[0])] if closed else [])
    for ring_from, ring_to, point_from, point_to in pairs:
        along = min(1.0, math.dist(point_to, point_from) / GRAIN_LENGTH)
        for step in range(sides):
            following = (step + 1) % sides
            corners = [ring_from[step][0], ring_from[following][0], ring_to[following][0], ring_to[step][0]]
            normals = [ring_from[step][1], ring_from[following][1], ring_to[following][1], ring_to[step][1]]
            if len(paint) > 2:
                around, around_next = step / sides, (step + 1) / sides
                texture_points = [paint[2](0, around), paint[2](0, around_next), paint[2](along, around_next), paint[2](along, around)]
            else:
                texture_points = [paint[1]] * 4
            add_face(faces, paint[0], corners, normals, texture_points)
    if not closed:
        for ring, tangent in ((rings[0], scaled(tangents[0], -1)), (rings[-1], tangents[-1])):
            add_face(faces, paint[0], [corner for corner, _ in ring], [tangent] * sides, [paint[1]] * sides)


def rod(faces, paint, start, end, radius, sides=12):
    """A straight round rod from `start` to `end`."""
    tube(faces, paint, [list(start), list(end)], radius, sides=sides)


def ellipsoid(faces, paint, center, radii, segments=12):
    """A ball stretched to `radii` (x, y, z m)."""
    rings = segments // 2
    for ring in range(rings):
        for step in range(segments):
            corners, normals = [], []
            for ring_offset, step_offset in ((0, 0), (0, 1), (1, 1), (1, 0)):
                polar = math.pi * (ring + ring_offset) / rings
                angle = 2 * math.pi * (step + step_offset) / segments
                unit = [math.sin(polar) * math.cos(angle), math.sin(polar) * math.sin(angle), -math.cos(polar)]
                corners.append([center[axis] + unit[axis] * radii[axis] for axis in range(3)])
                normals.append(normalized([unit[axis] / radii[axis] for axis in range(3)]))
            add_face(faces, paint[0], corners, normals, [paint[1]] * 4)


def triangulate(outline):
    """Triangles (index triples) that fill a simple polygon [(x, y), ...], counter-clockwise."""
    remaining = list(range(len(outline)))
    triangles = []

    def turn(first, second, third):
        return (second[0] - first[0]) * (third[1] - first[1]) - (second[1] - first[1]) * (third[0] - first[0])

    def inside(point, first, second, third):
        return turn(first, second, point) >= 0 and turn(second, third, point) >= 0 and turn(third, first, point) >= 0

    while len(remaining) > 3:
        for position in range(len(remaining)):
            before, here, after = remaining[position - 1], remaining[position], remaining[(position + 1) % len(remaining)]
            if turn(outline[before], outline[here], outline[after]) <= 1e-12:
                continue
            others = [index for index in remaining if index not in (before, here, after)]
            if any(inside(outline[index], outline[before], outline[here], outline[after]) for index in others):
                continue
            triangles.append((before, here, after))
            remaining.pop(position)
            break
        else:
            # nothing clean left to cut (points on a line): fan out the rest
            triangles += [(remaining[0], remaining[index], remaining[index + 1]) for index in range(1, len(remaining) - 1)]
            return triangles
    triangles.append(tuple(remaining))
    return triangles


def flat(faces, material, outline, height, texture_point_of, facing_up=True):
    """A flat polygon (outline [(x, y), ...] counter-clockwise from above) at `height`, facing up
    or down; texture_point_of(x, y) gives each corner's texture point."""
    normal = [0, 0, 1 if facing_up else -1]
    for triangle in triangulate(outline):
        corners = [[outline[index][0], outline[index][1], height] for index in triangle]
        add_face(faces, material, corners, [normal] * 3, [texture_point_of(corner[0], corner[1]) for corner in corners])


def prism(faces, paint, outline, bottom, top, smooth_degrees=40, top_picture=None):
    """An upright shape: `outline` (counter-clockwise from above) from `bottom` to `top` m. Its
    sides are smooth where the outline bends less than `smooth_degrees`. top_picture: (material,
    texture_point_of(x, y)) for a top with a picture."""
    count = len(outline)
    edge_normals = []
    for index in range(count):
        first, second = outline[index], outline[(index + 1) % count]
        edge_normals.append(normalized([second[1] - first[1], first[0] - second[0], 0]))
    limit = math.cos(math.radians(smooth_degrees))
    for index in range(count):
        following = (index + 1) % count
        normals = []
        for corner_index, own in ((index, edge_normals[index]), (following, edge_normals[index])):
            neighbour = edge_normals[corner_index - 1] if corner_index == index else edge_normals[following]
            normals.append(normalized(add(own, neighbour)) if dot(own, neighbour) > limit else own)
        first, second = outline[index], outline[following]
        corners = [[first[0], first[1], bottom], [second[0], second[1], bottom], [second[0], second[1], top], [first[0], first[1], top]]
        if len(paint) > 2:
            along = min(1.0, math.hypot(second[0] - first[0], second[1] - first[1]) / GRAIN_LENGTH)
            upward = min(1.0, (top - bottom) / GRAIN_LENGTH)
            texture_points = [paint[2](0, 0), paint[2](along, 0), paint[2](along, upward), paint[2](0, upward)]
        else:
            texture_points = [paint[1]] * 4
        add_face(faces, paint[0], corners, [normals[0], normals[1], normals[1], normals[0]], texture_points)
    top_material, texture_point_of = top_picture or (paint[0], lambda point_x, point_y: paint[1])
    flat(faces, top_material, outline, top, texture_point_of)
    flat(faces, paint[0], outline, bottom, lambda point_x, point_y: paint[1], facing_up=False)


def panel(faces, material, texture_corners, center, right, up, width, height):
    """A flat picture: `width` x `height` m around `center`, `right` and `up` its directions; it
    faces right x up. texture_corners: the picture's corners (bottom left, bottom right, top
    right, top left), as Atlas.corners gives them."""
    half_right, half_up = scaled(normalized(right), width / 2), scaled(normalized(up), height / 2)
    corners = [
        subtract(subtract(center, half_right), half_up),
        subtract(add(center, half_right), half_up),
        add(add(center, half_right), half_up),
        add(subtract(center, half_right), half_up),
    ]
    normal = normalized(cross(right, up))
    add_face(faces, material, corners, [normal] * 4, texture_corners)


def moved(faces, turn=0.0, offset=(0, 0, 0), tilt=0.0):
    """`faces` tilted by `tilt` radians around X (+Y goes up), then turned by `turn` radians
    around the up axis (counter-clockwise from above), then shifted by `offset`."""
    tilt_cosine, tilt_sine = math.cos(tilt), math.sin(tilt)
    turn_cosine, turn_sine = math.cos(turn), math.sin(turn)

    def rotated(vector):
        right, back, height = vector[0], vector[1] * tilt_cosine - vector[2] * tilt_sine, vector[1] * tilt_sine + vector[2] * tilt_cosine
        return [right * turn_cosine - back * turn_sine, right * turn_sine + back * turn_cosine, height]

    result = []
    for material, normals, corners, texture_points in faces:
        result.append((material, [rotated(normal) for normal in normals], [add(rotated(corner), offset) for corner in corners], texture_points))
    return result


# == Pictures =================================================================

FONT_FILES = {
    # the first file the system has is used: DejaVu (Linux), then Windows' own
    "serif": ["DejaVuSerif-Bold.ttf", "timesbd.ttf", "georgiab.ttf"],
    "serif-italic": ["DejaVuSerif-BoldItalic.ttf", "timesbi.ttf", "georgiaz.ttf"],
    "sans": ["DejaVuSans-Bold.ttf", "arialbd.ttf"],
    "mono": ["DejaVuSansMono-Bold.ttf", "courbd.ttf"],
    "symbol": ["DejaVuSans.ttf", "seguisym.ttf", "arial.ttf"],
}


def font(style, pixels):
    for file_name in FONT_FILES[style]:
        try:
            return ImageFont.truetype(file_name, max(1, round(pixels)))
        except OSError:
            continue
    return ImageFont.load_default(max(1, round(pixels)))


class Canvas:
    """A picture of `width_m` x `height_m` m, drawn in m: x to the right, y up; `origin` is the m
    point at the bottom left corner. Shapes that cross an edge come back on the other side when
    `tiled` (seamless)."""

    def __init__(self, width_pixels, height_pixels, width_m, height_m, background, tiled=False, origin=(0.0, 0.0)):
        self.width_pixels, self.height_pixels = width_pixels, height_pixels
        self.scale_x = width_pixels * SUPERSAMPLING / width_m
        self.scale_y = height_pixels * SUPERSAMPLING / height_m
        self.width_m, self.height_m = width_m, height_m
        self.origin = origin
        self.tiled = tiled
        self.image = Image.new("RGB", (width_pixels * SUPERSAMPLING, height_pixels * SUPERSAMPLING), background)
        self.draw = ImageDraw.Draw(self.image)

    def offsets(self):
        if not self.tiled:
            return [(0, 0)]
        return [(shift_x, shift_y) for shift_x in (-self.width_m, 0, self.width_m) for shift_y in (-self.height_m, 0, self.height_m)]

    def pixel(self, point, shift=(0, 0)):
        return ((point[0] - self.origin[0] + shift[0]) * self.scale_x, (self.height_m - (point[1] - self.origin[1]) - shift[1]) * self.scale_y)

    def width(self, width_m):
        return max(1, round(width_m * self.scale_x))

    def polygon(self, points, color, outline=None, outline_m=0.0):
        for shift in self.offsets():
            corners = [self.pixel(point, shift) for point in points]
            self.draw.polygon(corners, fill=color)
            if outline:
                self.draw.line(corners + corners[:1], fill=outline, width=self.width(outline_m), joint="curve")

    def rectangle(self, left, bottom, right, top, color):
        self.polygon([(left, bottom), (right, bottom), (right, top), (left, top)], color)

    def outline(self, left, bottom, right, top, color, width_m):
        corners = [(left, bottom), (right, bottom), (right, top), (left, top), (left, bottom)]
        for shift in self.offsets():
            self.draw.line([self.pixel(point, shift) for point in corners], fill=color, width=self.width(width_m), joint="curve")

    def line(self, start, end, color, width_m):
        for shift in self.offsets():
            self.draw.line([self.pixel(start, shift), self.pixel(end, shift)], fill=color, width=self.width(width_m))

    def lines(self, points, color, width_m):
        for shift in self.offsets():
            self.draw.line([self.pixel(point, shift) for point in points], fill=color, width=self.width(width_m), joint="curve")

    def ellipse(self, center, radius_x, radius_y, color, outline=None, outline_m=0.0):
        for shift in self.offsets():
            middle_x, middle_y = self.pixel(center, shift)
            corners = (middle_x - radius_x * self.scale_x, middle_y - radius_y * self.scale_y, middle_x + radius_x * self.scale_x, middle_y + radius_y * self.scale_y)
            self.draw.ellipse(corners, fill=color, outline=outline, width=self.width(outline_m) if outline else 0)

    def arc(self, center, radius, start_degrees, end_degrees, color, width_m):
        """A circle line from `start_degrees` to `end_degrees` (counter-clockwise, 0 is +x)."""
        middle_x, middle_y = self.pixel(center)
        corners = (middle_x - radius * self.scale_x, middle_y - radius * self.scale_y, middle_x + radius * self.scale_x, middle_y + radius * self.scale_y)
        # the picture's y runs down: its angles run the other way
        self.draw.arc(corners, -end_degrees, -start_degrees, fill=color, width=self.width(width_m))

    def leaf(self, center, length, width, turn_degrees, color):
        """A leaf pointed at both ends, `length` x `width` m around `center`, turned
        counter-clockwise from upright."""
        outline = []
        for step in range(17):
            share = step / 16
            outline.append((width / 2 * math.sin(math.pi * share), (share - 0.5) * length))
        outline += [(-across, upward) for across, upward in reversed(outline[1:-1])]
        cosine, sine = math.cos(math.radians(turn_degrees)), math.sin(math.radians(turn_degrees))
        self.polygon([(center[0] + across * cosine - upward * sine, center[1] + across * sine + upward * cosine) for across, upward in outline], color)

    def frame(self, left, bottom, right, top, light, dark, width_m):
        """A raised edge: light on the top and left, dark on the bottom and right."""
        self.rectangle(left, top - width_m, right, top, light)
        self.rectangle(left, bottom, left + width_m, top, light)
        self.rectangle(left, bottom, right, bottom + width_m, dark)
        self.rectangle(right - width_m, bottom, right, top, dark)

    def text(self, center, words, height_m, color, style="serif", turn_degrees=0.0, max_width_m=None):
        """`words` centered on `center`, letters `height_m` m high (smaller to fit `max_width_m`),
        turned counter-clockwise."""
        pixels = height_m * self.scale_y * 1.35
        letters = font(style, pixels)
        left, top, right, bottom = letters.getbbox(words)
        if max_width_m and right - left > max_width_m * self.scale_x:
            letters = font(style, pixels * max_width_m * self.scale_x / (right - left))
            left, top, right, bottom = letters.getbbox(words)
        stamp = Image.new("L", (right - left + 4, bottom - top + 4), 0)
        ImageDraw.Draw(stamp).text((2 - left, 2 - top), words, font=letters, fill=255)
        if turn_degrees:
            stamp = stamp.rotate(turn_degrees, resample=Image.BICUBIC, expand=True)
        middle_x, middle_y = self.pixel(center)
        self.image.paste(Image.new("RGB", stamp.size, color), (round(middle_x - stamp.width / 2), round(middle_y - stamp.height / 2)), stamp)

    def text_on_arc(self, center, radius, words, height_m, color, style="serif"):
        """`words` along a circle above `center`, read from outside: the letters' tops point to
        the middle, the first letter on the right."""
        letters = font(style, height_m * self.scale_y * 1.35)
        widths = [letters.getlength(letter) / self.scale_x for letter in words]
        angle = math.pi / 2 - sum(widths) / radius / 2
        for letter, width in zip(words, widths):
            middle = angle + width / radius / 2
            point = (center[0] + math.cos(middle) * radius, center[1] + math.sin(middle) * radius)
            self.text(point, letter, height_m, color, style, math.degrees(middle + math.pi / 2))
            angle += width / radius

    def picture(self, blur_m=0.0, grain=0.0):
        """The finished picture; grain: how strong a fine noise over it is (cloth, carpet)."""
        image = self.image
        if blur_m:
            image = image.filter(ImageFilter.GaussianBlur(blur_m * self.scale_x))
        image = image.resize((self.width_pixels, self.height_pixels), Image.LANCZOS)
        if grain:
            # made at half the size: softer, and the PNG stays small
            noise = Image.effect_noise((image.width // 2, image.height // 2), grain).resize(image.size, Image.BILINEAR).convert("RGB")
            image = ImageChops.add(image, noise, 1.0, -128)
        return image

    def png(self, blur_m=0.0, grain=0.0):
        return png(self.picture(blur_m, grain))


def png(image):
    buffer = io.BytesIO()
    image.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue()


class Atlas:
    """Many pictures in one (`width` pixels wide): add() and add_color() them by name, pack(), then
    a model's faces point into it with corners(), point() and color()."""

    GAP = 4  # pixels around each picture, filled with its own edge (no colors bleed in)

    def __init__(self, width):
        self.width = width
        self.pictures = {}
        self.places = {}  # name -> (left, top) in pixels
        self.image = None

    def add(self, name, image):
        self.pictures[name] = image.convert("RGB")

    def add_color(self, name, color):
        self.add(name, Image.new("RGB", (16, 16), color))

    def pack(self):
        """Puts every picture in rows, tallest first; the height is a power of two."""
        left, top, row_height = 0, 0, 0
        for name in sorted(self.pictures, key=lambda name: (-self.pictures[name].height, name)):
            picture = self.pictures[name]
            if left + picture.width + 2 * self.GAP > self.width:
                left, top, row_height = 0, top + row_height, 0
            self.places[name] = (left + self.GAP, top + self.GAP)
            left += picture.width + 2 * self.GAP
            row_height = max(row_height, picture.height + 2 * self.GAP)
        height = 1
        while height < top + row_height:
            height *= 2
        self.image = Image.new("RGB", (self.width, height), (0, 0, 0))
        for name, (left, top) in self.places.items():
            picture = self.pictures[name]
            grown = picture.resize((picture.width + 2 * self.GAP, picture.height + 2 * self.GAP), Image.NEAREST)
            self.image.paste(grown, (left - self.GAP, top - self.GAP))
            self.image.paste(picture, (left, top))

    def point(self, name, across, upward):
        """The texture point `across` (0 left .. 1 right) and `upward` (0 bottom .. 1 top) in a
        picture."""
        left, top = self.places[name]
        picture = self.pictures[name]
        pixel_x = left + 0.5 + across * (picture.width - 1)
        pixel_y = top + 0.5 + (1 - upward) * (picture.height - 1)
        return (pixel_x / self.image.width, 1 - pixel_y / self.image.height)

    def corners(self, name):
        return [self.point(name, 0, 0), self.point(name, 1, 0), self.point(name, 1, 1), self.point(name, 0, 1)]

    def color(self, name):
        return self.point(name, 0.5, 0.5)


# == Files ====================================================================


def model(name, node, faces, colors, collision=None):
    """The Collada file of `faces`. name: the mesh's id; node: the name of its node (the game wants
    a number at the end, like casinoSign2); colors: [(material, (r, g, b))] in the order the
    materials are written, the color the game shows before the material is loaded.
    collision: faces of a simple shape the game collides with instead of the model (node
    Colmesh-1, next to start01; the object's collisionType is then "Collision Mesh"); it is never
    drawn."""

    def geometry(mesh, mesh_faces):
        """(the <geometry> of `mesh_faces`, {material: triangle count})"""
        positions, normals, texture_points = [], [], []
        vertex_indices = {}  # (position, normal, texture point) -> index: corners that are alike are written once
        triangle_corners = {material: [] for material, _ in colors}
        for material, normal, corners, face_texture_points in mesh_faces:
            corner_normals = normal if isinstance(normal[0], (list, tuple)) else [normal] * len(corners)
            indices = []
            for corner, corner_normal, texture_point in zip(corners, corner_normals, face_texture_points):
                vertex = (tuple(round(value, 4) for value in corner), tuple(round(value, 3) for value in corner_normal), tuple(round(value, 5) for value in texture_point))
                if vertex not in vertex_indices:
                    vertex_indices[vertex] = len(positions)
                    positions.append(vertex[0])
                    normals.append(vertex[1])
                    texture_points.append(vertex[2])
                indices.append(vertex_indices[vertex])
            for index in range(1, len(corners) - 1):
                triangle_corners[material] += [indices[0], indices[index], indices[index + 1]]

        def triangles(material):
            indices = " ".join("%d %d %d" % (index, index, index) for index in triangle_corners[material])
            return (
                '<triangles material="%s" count="%d">'
                '<input semantic="VERTEX" source="#%s-vertices" offset="0"/>'
                '<input semantic="NORMAL" source="#%s-normals" offset="1"/>'
                '<input semantic="TEXCOORD" source="#%s-uvs" offset="2" set="0"/>'
                "<p>%s</p></triangles>" % (material, len(triangle_corners[material]) // 3, mesh, mesh, mesh, indices)
            )

        def source(kind, values, parameters):
            flat_values = [value for item in values for value in item]
            accessor = "".join('<param name="%s" type="float"/>' % parameter for parameter in parameters)
            return (
                '<source id="%s-%s"><float_array id="%s-%s-array" count="%d">%s</float_array>'
                '<technique_common><accessor source="#%s-%s-array" count="%d" stride="%d">%s'
                "</accessor></technique_common></source>"
                % (mesh, kind, mesh, kind, len(flat_values), number_list(flat_values), mesh, kind, len(values), len(parameters), accessor)
            )

        used = {material: len(corners) // 3 for material, corners in triangle_corners.items() if corners}
        return (
            '<geometry id="%s-mesh" name="%s"><mesh>%s%s%s'
            '<vertices id="%s-vertices"><input semantic="POSITION" source="#%s-positions"/></vertices>'
            "%s</mesh></geometry>"
            % (
                mesh,
                mesh,
                source("positions", positions, "XYZ"),
                source("normals", normals, "XYZ"),
                source("uvs", texture_points, "ST"),
                mesh,
                mesh,
                "".join(triangles(material) for material, _ in colors if material in used),
            ),
            used,
        )

    def effect(material, color):
        return (
            '<effect id="%s-effect"><profile_COMMON><technique sid="common"><lambert>'
            '<diffuse><color sid="diffuse">%s 1</color></diffuse>'
            "</lambert></technique></profile_COMMON></effect>" % (material, number_list(color))
        )

    def instance(mesh, used):
        bindings = "".join('<instance_material symbol="%s" target="#%s"/>' % (material, material) for material, _ in colors if material in used)
        return '<instance_geometry url="#%s-mesh"><bind_material><technique_common>%s</technique_common></bind_material></instance_geometry>' % (mesh, bindings)

    shape, used = geometry(name, faces)
    collision_shape, collision_node = "", ""
    if collision:
        # drawn with no material of its own: it takes the first one of the model
        first = next(material for material, _ in colors if material in used)
        collision_shape, collision_used = geometry(name + "-collision", [(first,) + tuple(face[1:]) for face in collision])
        collision_node = '<node id="Colmesh-1" name="Colmesh-1">%s</node>' % instance(name + "-collision", collision_used)
    written = [(material, color) for material, color in colors if material in used]
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">'
        '<asset><unit name="meter" meter="1"/><up_axis>Z_UP</up_axis></asset>'
        "<library_effects>%s</library_effects>"
        "<library_materials>%s</library_materials>"
        "<library_geometries>%s%s</library_geometries>"
        '<library_visual_scenes><visual_scene id="Scene" name="Scene">'
        '<node id="base00" name="base00"><node id="start01" name="start01">'
        '<node id="%s" name="%s">%s</node></node>%s</node>'
        "</visual_scene></library_visual_scenes>"
        '<scene><instance_visual_scene url="#Scene"/></scene></COLLADA>\n'
        % (
            "".join(effect(material, color) for material, color in written),
            "".join('<material id="%s" name="%s"><instance_effect url="#%s-effect"/></material>' % (material, material, material) for material, _ in written),
            shape,
            collision_shape,
            node,
            node,
            instance(name, used),
            collision_node,
        )
    )


def new_files(folder, prefix, contents):
    """The stem (`prefix`_<id>) for a model's files, <id> from their `contents` (bytes): changed
    content gets new file names, so the game's cache can't show an old version. The files of an
    older version (`prefix`* in `folder`) are removed."""
    digest = hashlib.sha256()
    for content in contents:
        digest.update(content)
    os.makedirs(folder, exist_ok=True)
    for old in glob.glob(os.path.join(folder, prefix + "*")):
        os.remove(old)
    return prefix + "_" + digest.hexdigest()[:8]


def write(folder, name, data):
    with open(os.path.join(folder, name), "wb" if isinstance(data, bytes) else "w") as file:
        file.write(data)


def material(name, persistent_id, stage):
    """One material of a main.materials.json: its name, a fixed id of its own and its first stage."""
    return {
        "name": name,
        "mapTo": name,
        "class": "Material",
        "persistentId": persistent_id,
        "version": 1.5,
        "Stages": [stage, {}, {}, {}],
    }
