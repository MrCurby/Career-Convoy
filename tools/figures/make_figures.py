"""Prototype: low poly people to replace the game's own figure (figures.lua) some day.

Nothing of it is in the game yet: the script only builds the people in Blender, to look at them.
figure_cast.py says who they are, figure_builder.py how a body, a head and clothes are made.

To see and turn them in Blender:
  blender --factory-startup --python tools/figures/make_figures.py
To make the preview pictures (tools/figures/preview_<view>.jpg) without opening it:
  blender -b --factory-startup --python tools/figures/make_figures.py -- pictures

Needs Blender 5. It runs with the Python inside Blender, not with python3.
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import figure_builder  # noqa: E402  (next to this file)
import figure_cast  # noqa: E402  (next to this file)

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


def make_object(figure, material):
    """One mesh per person. Every face has its own color: what it is made of, a little lighter or
    darker than its neighbors, and dark where little light comes in."""
    name, height = figure.look["name"], figure.look["height"]
    mesh, uneven, rays = bmesh.new(), random.Random(name), light_rays()
    corners = [mesh.verts.new(point) for point in figure.points]
    faces = [mesh.faces.new([corners[index] for index in face]) for face in figure.faces]
    mesh.normal_update()
    paint, surface = mesh.loops.layers.float_color.new("paint"), BVHTree.FromBMesh(mesh)
    for face, color in zip(faces, figure.colors):
        light = 0.62 + 0.40 * light_on(face, surface, rays) + uneven.uniform(-0.022, 0.022)
        light *= 0.90 + 0.10 * min(1, face.calc_center_median().z / 0.9)
        painted = [linear(max(0, min(1, channel * light))) for channel in figure_builder.channels(color)]
        for loop in face.loops:
            loop[paint] = (*painted, 1)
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


def main():
    people, floor = make_scene()
    if "pictures" in sys.argv[1:]:
        make_pictures(people, floor)


if __name__ == "__main__":
    main()
