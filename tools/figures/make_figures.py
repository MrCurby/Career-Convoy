"""Makes the people who wait at the bus stops and for a taxi: low poly models for the game.

figure_cast.py says who they are, figure_builder.py how a body, a head and clothes are made.

To see and turn them in Blender:
  blender --factory-startup --python tools/figures/make_figures.py
To write the game's files (without opening Blender):
  blender -b --factory-startup --python tools/figures/make_figures.py -- game
To make the preview pictures, tools/figures/preview_<view>.jpg:
  blender -b --factory-startup --python tools/figures/make_figures.py -- pictures

The game's files, in client/art/shapes/careerConvoy/people/:
  people_<id>.png                 one picture with every color, a small square each
  people_<id>_<name>_<part>.dae   the parts of somebody (see figure_builder.py), each around its joint; a
                                  face for every one of FACES: face_calm, face_happy, ...
  people_<id>_<name>_sit_<seat>.dae  all but the head of somebody who sits, for every one of SEATS
  main.materials.json             the material; figures.lua loads it
  people.json                     the models and everyone's measures, read by figures.lua

<id> comes from the content, like the casino sign's (see tools/signs/make_casino_sign.py).

Needs Blender 5 with Pillow in its Python.
"""
import io
import json
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path[:0] = [HERE, os.path.dirname(HERE)]
import figure_builder  # noqa: E402  (next to this file)
import figure_cast  # noqa: E402  (next to this file)
import game_models  # noqa: E402  (tools/game_models.py)

GAME_FOLDER = "/art/shapes/careerConvoy/people"
OUTPUT_FOLDER = os.path.join(ROOT, "client", GAME_FOLDER.lstrip("/"))
MATERIAL = "careerConvoy_people"
SEAT_BACK, SEAT_GAP = 0.13, 0.02  # m the back is behind and the body below the middle of the game's seat points
COLOR_STEPS = 48  # shades per channel: colors that look alike share a square
SQUARE, SQUARES_ACROSS = 4, 64  # pixels; squares in one row of the picture

GAP = 0.92  # m between two people
LIGHT_RAYS = 28  # rays per face that look for what keeps the light out
LIGHT_REACH = 0.22  # m they look
PICTURE_WIDTH = 1600
# the pictures: degrees the people are turned, and whether only the heads are shown
VIEWS = {"front": (0, False), "back": (180, False), "faces": (0, True)}


# == People ===================================================================


def linear(channel):
    """A channel of a color as Blender calculates with it."""
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def light_rays():
    """Directions spread evenly over the half of a ball above a face."""
    rays = []
    for index in range(LIGHT_RAYS):
        up, angle = 1 - (index + 0.5) / LIGHT_RAYS, index * 2.39996
        across = math.sqrt(1 - up * up)
        rays.append(Vector((across * math.cos(angle), across * math.sin(angle), up)))
    return rays


def light_on(face, surface, rays):
    """How much light reaches a face (0..1): less between an arm and the body or from below."""
    middle = face.calc_center_median() + face.normal * 0.003
    turn, free = face.normal.to_track_quat("Z", "Y"), 0
    for ray in rays:
        direction = turn @ ray
        distance = surface.ray_cast(middle, direction, LIGHT_REACH)[3]
        open_way = 1 if distance is None else min(1, distance / LIGHT_REACH) ** 0.7
        free += ray.z * open_way * (1 if direction.z > -0.3 else 0.75)
    return free / sum(ray.z for ray in rays)


def make_mesh(figure):
    """The figure as a bmesh, and its faces in the figure's order."""
    mesh = bmesh.new()
    corners = [mesh.verts.new(point) for point in figure.points]
    faces = [mesh.faces.new([corners[index] for index in face]) for face in figure.faces]
    mesh.normal_update()
    return mesh, faces


def paint_faces(figure, mesh, faces):
    """The color (red, green, blue, 0..1) of each face: what it is made of, a little lighter or
    darker than its neighbors, and dark where little light comes in."""
    uneven, rays, surface = random.Random(figure.look["name"]), light_rays(), BVHTree.FromBMesh(mesh)
    painted = []
    for face, color in zip(faces, figure.colors):
        light = 0.62 + 0.40 * light_on(face, surface, rays) + uneven.uniform(-0.022, 0.022)
        light *= 0.90 + 0.10 * min(1, face.calc_center_median().z / 0.9)
        painted.append([max(0, min(1, channel * light)) for channel in figure_builder.channels(color)])
    return painted


def make_object(figure, material):
    """One object per person, its colors painted on the faces."""
    name, height = figure.look["name"], figure.look["height"]
    mesh, faces = make_mesh(figure)
    painted = paint_faces(figure, mesh, faces)
    layer = mesh.loops.layers.float_color.new("paint")
    for face, color in zip(faces, painted):
        for loop in face.loops:
            loop[layer] = (*[linear(channel) for channel in color], 1)
    data = bpy.data.meshes.new(name)
    mesh.to_mesh(data)
    mesh.free()
    data.materials.append(material)
    person = bpy.data.objects.new(name, data)
    person.scale = [height / figure_builder.BASE_HEIGHT] * 3
    bpy.context.scene.collection.objects.link(person)
    print(name + ":", sum(len(face.vertices) - 2 for face in data.polygons), "triangles")
    return person


def find_node(tree, kind):
    return next(node for node in tree.nodes if node.type == kind)


def make_material(name, color=None):
    """A matt material in one color; without one it takes the colors painted on the faces."""
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    shader = find_node(material.node_tree, "BSDF_PRINCIPLED")
    shader.inputs["Roughness"].default_value = 0.9
    shader.inputs["Specular IOR Level"].default_value = 0.15
    if color:
        shader.inputs["Base Color"].default_value = [linear(channel) for channel in figure_builder.channels(color)] + [1]
    else:
        painted = material.node_tree.nodes.new("ShaderNodeVertexColor")
        painted.layer_name = "paint"
        material.node_tree.links.new(painted.outputs["Color"], shader.inputs["Base Color"])
    return material


# == Scene ====================================================================


def make_scene():
    """The people side by side on a floor, in the sun. Returns them and the floor."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene, material = bpy.context.scene, make_material("paint")
    people = [make_object(figure_builder.build(look), material) for look in figure_cast.CAST]
    for index, person in enumerate(people):
        person.location.x = (index - (len(people) - 1) / 2) * GAP

    square = bpy.data.meshes.new("floor")
    square.from_pydata([(-40, -40, 0), (40, -40, 0), (40, 40, 0), (-40, 40, 0)], [], [(0, 1, 2, 3)])
    square.materials.append(make_material("floor", "#8d8a84"))
    floor = bpy.data.objects.new("floor", square)
    scene.collection.objects.link(floor)

    light = bpy.data.lights.new("sun", "SUN")
    light.energy, light.angle, light.color = 3.3, 0.02, (1, 0.93, 0.82)
    sun = bpy.data.objects.new("sun", light)
    sun.rotation_euler = (math.radians(48), 0, math.radians(-38))
    scene.collection.objects.link(sun)
    scene.world = bpy.data.worlds.new("sky")
    scene.world.use_nodes = True
    sky = find_node(scene.world.node_tree, "BACKGROUND")
    sky.inputs["Color"].default_value = (0.42, 0.50, 0.58, 1)
    sky.inputs["Strength"].default_value = 0.9
    scene.view_settings.view_transform = "Standard"
    for look, person in zip(figure_cast.CAST, people):
        person.rotation_euler.z = math.radians(look["stand"])
    return people, floor


def make_pictures(people, floor):
    scene, width = bpy.context.scene, len(people) * GAP
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.render.engine = "CYCLES"
    scene.cycles.samples, scene.cycles.max_bounces, scene.cycles.use_denoising = 24, 3, True
    scene.render.resolution_x = PICTURE_WIDTH
    scene.render.image_settings.file_format = "JPEG"
    for view, (turned, heads_only) in VIEWS.items():
        gap = 0.45 if heads_only else GAP
        for index, (look, person) in enumerate(zip(figure_cast.CAST, people)):
            person.rotation_euler.z = math.radians(turned + look["stand"])
            person.location.x = (index - (len(people) - 1) / 2) * gap
            person.location.z = 1.62 * (1 - person.scale.z) if heads_only else 0  # all heads at one height
        floor.hide_render = heads_only
        if heads_only:
            camera.data.type, camera.data.ortho_scale = "ORTHO", len(people) * gap
            camera.location, camera.rotation_euler = (0, -6, 1.66), (math.radians(90), 0, 0)
            scene.render.resolution_y = round(PICTURE_WIDTH * 0.55 / camera.data.ortho_scale)
        else:
            camera.data.type, camera.data.lens = "PERSP", 75
            camera.location = (0, -width * 2.12 - 0.5, 1.45)
            camera.rotation_euler = (Vector((0, 0, 0.90)) - camera.location).to_track_quat("-Z", "Y").to_euler()
            scene.render.resolution_y = round(PICTURE_WIDTH * 2.2 / width)
        scene.render.filepath = os.path.join(HERE, "preview_" + view + ".jpg")
        bpy.ops.render.render(write_still=True)


# == Game =====================================================================


class Palette:
    """One picture with a square of every color the people are painted in."""

    def __init__(self):
        self.places = {}  # color -> number of its square

    def number(self, color):
        """The number of a color's square; they are numbered as they come."""
        color = tuple(round(channel * COLOR_STEPS) for channel in color)
        return self.places.setdefault(color, len(self.places))

    def rows(self):
        """Squares from top to bottom: a power of two, as textures have it."""
        return 2 ** math.ceil(math.log2(max(1, len(self.places) / SQUARES_ACROSS)))

    def texture_point(self, number):
        row, column = divmod(number, SQUARES_ACROSS)
        return ((column + 0.5) / SQUARES_ACROSS, 1 - (row + 0.5) / self.rows())

    def picture(self):
        image = Image.new("RGB", (SQUARES_ACROSS, self.rows()))
        for color, number in self.places.items():
            row, column = divmod(number, SQUARES_ACROSS)
            image.putpixel((column, row), tuple(round(channel * 255 / COLOR_STEPS) for channel in color))
        return image.resize((image.width * SQUARE, image.height * SQUARE), Image.Resampling.NEAREST)


def model_faces(figure, palette, part, joint):
    """The faces of a part as large as the person is, around its joint (a matrix):
    [(normal, corners, number of the color)]."""
    size = figure.look["height"] / figure_builder.BASE_HEIGHT
    mesh, faces = make_mesh(figure)
    to_joint, made = joint.inverted(), []
    for face, color, its_part in zip(faces, paint_faces(figure, mesh, faces), figure.parts):
        if its_part == part:
            corners = [list(to_joint @ corner.co * size) for corner in face.verts]
            made.append((list(to_joint.to_3x3() @ face.normal), corners, palette.number(color)))
    mesh.free()
    return made


def seat_joint(figure):
    """The middle of the game's seat points, as somebody who sits has it: the back touches the backrest."""
    size = figure.look["height"] / figure_builder.BASE_HEIGHT
    back = max(point.y for point in figure.points_of("trunk") if 0.9 < point.z < 1.3)
    return Matrix.Translation((0, back - SEAT_BACK / size, figure_builder.SEAT_BOTTOM + SEAT_GAP / size))


def measures(look, standing, seats):
    """What figures.lua needs to move somebody, in m: points are {left, ahead, up}."""
    size = look["height"] / figure_builder.BASE_HEIGHT
    joints = {part: joint.translation for part, joint in standing.joints.items()}

    def metres(length):
        return round(length * size, 4)

    def point(place):
        return {"left": metres(place.x), "ahead": metres(-place.y), "up": metres(place.z)}

    feet = {}
    for name, side in (("left", 1), ("right", -1)):
        foot = figure_builder.foot_of(standing, side)
        feet[name] = {**point(foot.ankle), "turnedOut": round(math.radians(foot.turned_out), 4)}
    person = {
        "slow": look.get("slow", False),
        "waves": look.get("waves"),
        "carries": {name: name in look["carries"] for name in ("left", "right")},
        "hips": metres(figure_builder.HIP),
        "head": point(joints["head"] - joints["trunk"]),
        "shoulders": {name: point(joints[name + "_arm"] - joints["trunk"]) for name in ("left", "right")},
        "thighs": {name: point(joints[name + "_thigh"] - joints["trunk"]) for name in ("left", "right")},
        "feet": feet,
        "thigh": metres(figure_builder.THIGH),
        "ankle": metres(figure_builder.ANKLE),
        "heel": metres(figure_builder.HEEL * look.get("feet", 1)),
        "toes": metres(figure_builder.TOES * look.get("feet", 1)),
        "reach": metres(look.get("reach", figure_builder.REACH)),
        "seatHead": {name: point(joints["head"] - joint.translation) for name, joint in seats.items()},
    }
    return {key: value for key, value in person.items() if value is not None}


def make_game_files():
    palette, models, people = Palette(), {}, {}
    for look in figure_cast.CAST:
        name, standing = look["name"], figure_builder.build(look)
        parts = {part: (standing, part, joint) for part, joint in standing.joints.items() if part != "face"}
        for face in figure_builder.FACES:
            parts["face_" + face] = (figure_builder.build(look, face=face), "face", standing.joints["face"])
        seats = {}
        for seat in figure_builder.SEATS:
            sitting = figure_builder.build(look, seat)
            seats[seat] = seat_joint(sitting)
            parts["sit_" + seat] = (sitting, "trunk", seats[seat])
        for part, (figure, kind, joint) in parts.items():
            models[name, part] = model_faces(figure, palette, kind, joint)
        people[name] = measures(look, standing, seats)
    picture = io.BytesIO()
    palette.picture().save(picture, "PNG")
    shapes = {}
    for key, faces in models.items():
        textured = [(MATERIAL, normal, corners, [palette.texture_point(number)] * len(corners)) for normal, corners, number in faces]
        shapes[key] = game_models.model("_".join(key), "person2", textured, [(MATERIAL, (0.5, 0.5, 0.5))])
    stem = game_models.new_files(OUTPUT_FOLDER, "people", [picture.getvalue()] + [shape.encode() for shape in shapes.values()])
    for (name, part), shape in shapes.items():
        file = "%s_%s_%s.dae" % (stem, name, part)
        game_models.write(OUTPUT_FOLDER, file, shape)
        people[name].setdefault("shapes", {})[part] = GAME_FOLDER + "/" + file
    game_models.write(OUTPUT_FOLDER, stem + ".png", picture.getvalue())
    stage = {"baseColorMap": "%s/%s.png" % (GAME_FOLDER, stem), "roughnessFactor": 0.9, "metallicFactor": 0}
    material = game_models.material(MATERIAL, "7e1c5b94-2f3a-4d86-b0c7-91a4e6d3f258", stage)
    game_models.write(OUTPUT_FOLDER, "main.materials.json", json.dumps({MATERIAL: material}, indent=2) + "\n")
    game_models.write(OUTPUT_FOLDER, "people.json", json.dumps({"material": MATERIAL, "people": people}, indent=2) + "\n")
    print(stem + ":", len(shapes), "models,", len(palette.places), "colors")


def main():
    if "game" in sys.argv[1:]:
        make_game_files()
        return
    people, floor = make_scene()
    if "pictures" in sys.argv[1:]:
        make_pictures(people, floor)


if __name__ == "__main__":
    main()
