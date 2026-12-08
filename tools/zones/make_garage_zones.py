#!/usr/bin/env python3
"""Generates the enlarged garage computer zones on West Coast USA.

Background: "Use computer" only appears when you stand on foot in the zone
"<name>Computer_area_<n>" (BeamNGGameplayArea). In the original the zones are about
2 x 1.4 m – you have to stand exactly in front of the computer.

This script reads BeamNG's original file (garage_interactions.original.json, from
content/levels/west_coast_usa.zip) and writes a version in which only the zones are larger.
Everything else (icons, IDs, rotation) stays exactly the same.

Every zone starts at the computer and reaches into the room (not through the wall to the
outside). The direction "into the room" follows from the side of the computer icon on which
the original zone lies.

'scale' are half edge lengths (that's how gameplay/markers/walkingMarker.lua calculates).

After a BeamNG update that changes this file:
  1. copy the new original file from west_coast_usa.zip to garage_interactions.original.json
     (levels/west_coast_usa/main/MissionGroup/career_garage/garage_interactions/items.level.json)
  2. python3 tools/zones/make_garage_zones.py
  3. tools/package.sh
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ORIGINAL = os.path.join(HERE, "garage_interactions.original.json")
OUTPUT = os.path.join(ROOT, "client", "levels", "west_coast_usa", "main", "MissionGroup",
                      "career_garage", "garage_interactions", "items.level.json")

# Size of the new zone (half edge lengths in meters):
WIDTH = 7.0    # across the computer: 14 m wide
DEPTH = 6.0    # from the computer into the room: 12 m deep ...
BEHIND = 1.0   # ... of which 1 m behind/next to the computer, so you can also stand to the side
MIN_HEIGHT = 2.0  # half height: reaches over steps and ramps


def axes(rotation):
    """Local X and Y axis (columns of the rotation matrix), horizontal only."""
    x_axis = (rotation[0], rotation[3])
    y_axis = (rotation[1], rotation[4])
    return x_axis, y_axis


def dot(first, second):
    return first[0] * second[0] + first[1] * second[1]


def enlarge(area, icon):
    position, rotation, scale = area["position"], area["rotationMatrix"], area["scale"]
    x_axis, y_axis = axes(rotation)
    # from the computer marker to the original zone = direction into the room
    into_room = (position[0] - icon["position"][0], position[1] - icon["position"][1])
    along_x, along_y = dot(into_room, x_axis), dot(into_room, y_axis)
    if abs(along_y) >= abs(along_x):
        depth_axis, sign, depth_index, width_index = y_axis, (1 if along_y >= 0 else -1), 1, 0
    else:
        depth_axis, sign, depth_index, width_index = x_axis, (1 if along_x >= 0 else -1), 0, 1
    # the zone starts BEHIND meters behind the computer and reaches DEPTH*2 - BEHIND into the room
    offset = DEPTH - BEHIND
    center_x = icon["position"][0] + depth_axis[0] * sign * offset
    center_y = icon["position"][1] + depth_axis[1] * sign * offset
    new_scale = [0.0, 0.0, max(scale[2], MIN_HEIGHT)]
    new_scale[depth_index] = DEPTH
    new_scale[width_index] = WIDTH
    enlarged = dict(area)
    enlarged["position"] = [round(center_x, 6), round(center_y, 6), position[2]]
    enlarged["scale"] = [round(value, 6) for value in new_scale]
    return enlarged


def main():
    with open(ORIGINAL, encoding="utf-8") as original_file:
        objects = [json.loads(line) for line in original_file if line.strip()]
    by_name = {level_object["name"]: level_object for level_object in objects}
    lines, changed = [], 0
    for level_object in objects:
        name = level_object["name"]
        if level_object.get("class") == "BeamNGGameplayArea" and "Computer_area_" in name:
            icon = by_name.get(name.replace("_area_", "_icon_"))
            if icon is None:
                sys.exit(f"no icon for {name}")
            level_object = enlarge(level_object, icon)
            changed += 1
        lines.append(json.dumps(level_object, separators=(",", ":"), ensure_ascii=False))
    os.makedirs(os.path.dirname(OUTPUT), exist_ok=True)
    with open(OUTPUT, "w", encoding="utf-8") as output_file:
        output_file.write("\n".join(lines) + "\n")
    print(f"{changed} computer zones enlarged -> {os.path.relpath(OUTPUT, ROOT)}")


if __name__ == "__main__":
    main()
