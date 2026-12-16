"""Shared parts of the scripts that make game models (tools/signs/, tools/casino/).

A model is a list of faces: (material, normal, corners, texture points), each face a flat
quadrangle with its 4 corners counter-clockwise seen from the side it faces. model() writes them
as a Collada file the game reads (base00 > start01 > <node>), material() one entry of a
main.materials.json.

Not run on its own: the scripts import it (sys.path gets this folder).
"""


def subtract(first, second):
    return [first[axis] - second[axis] for axis in range(3)]


def cross(first, second):
    return [first[1] * second[2] - first[2] * second[1], first[2] * second[0] - first[0] * second[2], first[0] * second[1] - first[1] * second[0]]


def dot(first, second):
    return sum(first[axis] * second[axis] for axis in range(3))


def number_list(values):
    return " ".join("%g" % value for value in values)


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


def model(name, node, faces, colors):
    """The Collada file of `faces`. name: the mesh's id; node: the name of its node (the game wants
    a number at the end, like casinoSign2); colors: [(material, (r, g, b))] in the order the
    materials are written, the color the game shows before the material is loaded."""
    positions, normals, texture_points = [], [], []
    triangle_corners = {material: [] for material, _ in colors}
    for material, normal, corners, face_texture_points in faces:
        first = len(positions)
        for corner, texture_point in zip(corners, face_texture_points):
            positions.append(corner)
            normals.append(normal)
            texture_points.append(texture_point)
        for one, two, three in ((0, 1, 2), (0, 2, 3)):
            triangle_corners[material] += [first + one, first + two, first + three]

    def triangles(material):
        indices = " ".join("%d %d %d" % (index, index, index) for index in triangle_corners[material])
        return (
            '<triangles material="%s" count="%d">'
            '<input semantic="VERTEX" source="#%s-vertices" offset="0"/>'
            '<input semantic="NORMAL" source="#%s-normals" offset="1"/>'
            '<input semantic="TEXCOORD" source="#%s-uvs" offset="2" set="0"/>'
            "<p>%s</p></triangles>" % (material, len(triangle_corners[material]) // 3, name, name, name, indices)
        )

    def source(kind, values, parameters):
        flat = [value for item in values for value in item]
        accessor = "".join('<param name="%s" type="float"/>' % parameter for parameter in parameters)
        return (
            '<source id="%s-%s"><float_array id="%s-%s-array" count="%d">%s</float_array>'
            '<technique_common><accessor source="#%s-%s-array" count="%d" stride="%d">%s'
            "</accessor></technique_common></source>"
            % (name, kind, name, kind, len(flat), number_list(flat), name, kind, len(values), len(parameters), accessor)
        )

    def effect(material, color):
        return (
            '<effect id="%s-effect"><profile_COMMON><technique sid="common"><lambert>'
            '<diffuse><color sid="diffuse">%s 1</color></diffuse>'
            "</lambert></technique></profile_COMMON></effect>" % (material, number_list(color))
        )

    used = [(material, color) for material, color in colors if triangle_corners[material]]
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">'
        '<asset><unit name="meter" meter="1"/><up_axis>Z_UP</up_axis></asset>'
        "<library_effects>%s</library_effects>"
        "<library_materials>%s</library_materials>"
        '<library_geometries><geometry id="%s-mesh" name="%s"><mesh>%s%s%s'
        '<vertices id="%s-vertices"><input semantic="POSITION" source="#%s-positions"/></vertices>'
        "%s</mesh></geometry></library_geometries>"
        '<library_visual_scenes><visual_scene id="Scene" name="Scene">'
        '<node id="base00" name="base00"><node id="start01" name="start01">'
        '<node id="%s" name="%s">'
        '<instance_geometry url="#%s-mesh"><bind_material><technique_common>%s'
        "</technique_common></bind_material></instance_geometry>"
        "</node></node></node></visual_scene></library_visual_scenes>"
        '<scene><instance_visual_scene url="#Scene"/></scene></COLLADA>\n'
        % (
            "".join(effect(material, color) for material, color in used),
            "".join('<material id="%s" name="%s"><instance_effect url="#%s-effect"/></material>' % (material, material, material) for material, _ in used),
            name,
            name,
            source("positions", positions, "XYZ"),
            source("normals", normals, "XYZ"),
            source("uvs", texture_points, "ST"),
            name,
            name,
            "".join(triangles(material) for material, _ in used),
            node,
            node,
            name,
            "".join('<instance_material symbol="%s" target="#%s"/>' % (material, material) for material, _ in used),
        )
    )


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
