"""3D model as GLB. Nodes of control surfaces have their origin on the hinge so the game can turn them."""

from __future__ import annotations

import colorsys
import json
import struct
import zlib
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from .airfoils import contour_heights
from .bodies import Body
from .surfaces import Device, Surface, section_frame

CHORD_POINTS = 14
MATERIALS = ("base", "accent", "underside", "canopy", "metal")


def to_game_axes(points: np.ndarray) -> np.ndarray:
    """Document (x aft, y right, z up) to Godot (x right, y up, z aft)."""
    return np.asarray(points)[..., [1, 2, 0]]


@dataclass
class Patch:
    grid: np.ndarray  # rows x columns x 3, document frame
    material: str
    flip: bool = False


@dataclass
class Node:
    name: str
    patches: list[Patch]
    pivot: np.ndarray
    hinge_axis: np.ndarray | None = None
    strip_surface: str = ""
    strip_role: str = ""
    right_half: bool = True


def _chord_fractions(start: float, end: float) -> np.ndarray:
    t = np.linspace(0, 1, CHORD_POINTS)
    if start <= 1e-6:  # dense at the leading edge
        t = 1 - np.cos(t * np.pi / 2)
    return start + (end - start) * t


def _section_lines(surface: Surface, s: float, start: float, end: float, side: int, segment: int) -> tuple[np.ndarray, np.ndarray]:
    leading_edge, chord, twist = surface.at(s)
    inside = surface.span_coordinate[segment] * 0.5 + surface.span_coordinate[segment + 1] * 0.5
    chord_dir, normal = section_frame(surface, inside, twist)
    fractions = _chord_fractions(start, end)
    low, high = surface.span_coordinate[segment], surface.span_coordinate[segment + 1]
    share = np.clip((s - low) / (high - low), 0, 1)
    heights = [contour_heights(surface.airfoil_keys[i], tuple(np.round(fractions, 6))) for i in (segment, segment + 1)]
    lines = []
    for index in range(2):
        height = heights[0][index] * (1 - share) + heights[1][index] * share
        lines.append((leading_edge + chord * (fractions[:, None] * chord_dir + height[:, None] * normal)) * np.array([1, side, 1]))
    return lines[0], lines[1]


def _strip_patches(surface: Surface, segment: int, bounds: tuple[float, float], limits, side: int) -> list[Patch]:
    """Skin of one span segment between two chord fractions, closed front and rear."""
    s0, s1 = bounds
    upper0, lower0 = _section_lines(surface, s0, *limits(s0), side, segment)
    upper1, lower1 = _section_lines(surface, s1, *limits(s1), side, segment)
    relative = 0.5 * (s0 + s1) / surface.span_coordinate[-1]
    upright = surface.role == "vertical_tail"
    top = "accent" if (relative > 0.72 or upright and relative > 0.45) else "base"
    bottom = top if upright else ("underside" if 0.35 < relative < 0.72 else top)
    flip = side < 0
    patches = [Patch(np.stack([upper0, upper1]), top, flip), Patch(np.stack([lower0, lower1]), bottom, not flip)]
    for column in (0, -1):
        if limits(s0)[0] > 1e-6 or column == -1:
            wall = np.stack([np.stack([lower0[column], upper0[column]]), np.stack([lower1[column], upper1[column]])])
            patches.append(Patch(wall, top, flip if column == -1 else not flip))
    return patches


def _rib(surface: Surface, segment: int, s: float, limits, side: int, outer: bool) -> Patch:
    upper, lower = _section_lines(surface, s, *limits(s), side, segment)
    return Patch(np.stack([lower, upper]), "base", (side > 0) != outer)


def surface_nodes(surface: Surface) -> list[Node]:
    nodes = []
    grid = surface.span_coordinate
    extra = [0.35 * grid[-1], 0.45 * grid[-1], 0.72 * grid[-1]]
    for side in (1, -1) if surface.symmetric else (1,):
        label = surface.name + ("" if not surface.symmetric else "_right" if side > 0 else "_left")
        fixed = Node(label, [], np.zeros(3))
        for segment in range(len(grid) - 1):
            device = surface.device_at(segment)
            borders = [grid[segment], *[e for e in extra if grid[segment] + 1e-4 < e < grid[segment + 1] - 1e-4], grid[segment + 1]]
            for bounds in zip(borders[:-1], borders[1:]):
                if device is None:
                    fixed.patches += _strip_patches(surface, segment, bounds, lambda s: (0.0, 1.0), side)
                else:
                    fixed.patches += _strip_patches(
                        surface, segment, bounds, lambda s, d=device, k=segment: (0.0, float(np.clip(surface.hinge_at(d, k, s) - 0.004, 1e-4, 1))), side
                    )
        fixed.patches.append(_rib(surface, len(grid) - 2, grid[-1], lambda s: (0.0, 1.0), side, True))
        nodes.append(fixed)
        for number, device in enumerate(surface.devices):
            nodes.append(_device_node(surface, device, f"{label}_{device.role}_{number}", side))
    return nodes


def _hinge_point(surface: Surface, device: Device, segment: int, s: float) -> np.ndarray:
    leading_edge, chord, twist = surface.at(s)
    chord_dir, _ = section_frame(surface, 0.5 * (surface.span_coordinate[segment] + surface.span_coordinate[segment + 1]), twist)
    return leading_edge + chord * surface.hinge_at(device, segment, s) * chord_dir


def _device_node(surface: Surface, device: Device, name: str, side: int) -> Node:
    grid = surface.span_coordinate
    mirror = np.array([1, side, 1])
    start, end = grid[device.first_segment], grid[device.last_segment + 1]
    inner = _hinge_point(surface, device, device.first_segment, start) * mirror
    outer = _hinge_point(surface, device, device.last_segment, end) * mirror
    # The axis runs so that a positive angle lowers the trailing edge (away from the lift side).
    axis = (outer - inner) * side
    axis /= np.linalg.norm(axis)
    node = Node(name, [], 0.5 * (inner + outer), axis, surface.name, device.role, side > 0)
    for segment in range(device.first_segment, device.last_segment + 1):
        def limits(s: float, k: int = segment) -> tuple[float, float]:
            return float(np.clip(surface.hinge_at(device, k, s), 0, 0.9999)), 1.0

        node.patches += _strip_patches(surface, segment, (grid[segment], grid[segment + 1]), limits, side)
        if segment == device.first_segment:
            node.patches.append(_rib(surface, segment, start, limits, side, False))
        if segment == device.last_segment:
            node.patches.append(_rib(surface, segment, end, limits, side, True))
    return node


def body_node(body: Body) -> Node:
    material = {"canopy": "canopy", "spinner": "metal"}.get(body.role, "base")
    rings = np.concatenate([np.repeat(body.centers[:, None, 0:1], body.outlines.shape[1], axis=1), body.centers[:, None, 1:] + body.outlines], axis=2)
    rings = np.concatenate([rings, rings[:, :1]], axis=1)
    patches = [Patch(rings, material, False)]
    for index, flip in ((0, True), (-1, False)):
        center = np.repeat(body.centers[index][None], rings.shape[1], axis=0)
        patches.append(Patch(np.stack([rings[index], center]), material, flip))
    return Node(body.name, patches, np.zeros(3))


def _triangulate(patch: Patch, origin: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    grid = patch.grid - origin
    rows, columns = grid.shape[:2]
    along_rows, along_columns = np.gradient(grid, axis=0) if rows > 1 else 0, np.gradient(grid, axis=1)
    normals = np.cross(along_columns, along_rows)
    if patch.flip:
        normals = -normals
    size = np.linalg.norm(normals, axis=2, keepdims=True)
    fallback = np.sum(normals, axis=(0, 1))
    fallback = fallback / max(1e-12, np.linalg.norm(fallback))
    normals = np.where(size > 1e-14, normals / np.maximum(size, 1e-14), fallback)
    index = np.arange(rows * columns).reshape(rows, columns)
    a, b, c, d = index[:-1, :-1].ravel(), index[:-1, 1:].ravel(), index[1:, :-1].ravel(), index[1:, 1:].ravel()
    faces = np.concatenate([np.stack([a, b, c], 1), np.stack([b, d, c], 1)])
    if patch.flip:
        faces = faces[:, ::-1]
    return grid.reshape(-1, 3), normals.reshape(-1, 3), faces


def _materials(aircraft_name: str) -> list[dict]:
    hue = (zlib.crc32(aircraft_name.encode()) % 360) / 360
    accent = colorsys.hsv_to_rgb(hue, 0.85, 0.75)
    colors = {"base": ((0.93, 0.93, 0.9), 0.0, 0.45), "accent": (accent, 0.0, 0.4), "underside": ((0.05, 0.07, 0.16), 0.0, 0.45),
              "canopy": ((0.04, 0.08, 0.14), 0.3, 0.08), "metal": ((0.75, 0.75, 0.78), 0.9, 0.25)}
    return [
        {"name": name, "doubleSided": True, "pbrMetallicRoughness": {"baseColorFactor": [*map(float, colors[name][0]), 1.0], "metallicFactor": colors[name][1], "roughnessFactor": colors[name][2]}}
        for name in MATERIALS
    ]


def write_glb(path: Path, aircraft_name: str, nodes: list[Node], center_of_gravity: np.ndarray) -> None:
    binary = bytearray()
    views, accessors, meshes, gltf_nodes = [], [], [], []

    def add(array: np.ndarray, component: int, kind: str, target: int, with_bounds: bool = False) -> int:
        while len(binary) % 4:
            binary.append(0)
        views.append({"buffer": 0, "byteOffset": len(binary), "byteLength": array.nbytes, "target": target})
        binary.extend(array.tobytes())
        accessor = {"bufferView": len(views) - 1, "componentType": component, "count": array.shape[0] if kind != "SCALAR" else array.size, "type": kind}
        if with_bounds:
            accessor |= {"min": array.min(axis=0).tolist(), "max": array.max(axis=0).tolist()}
        accessors.append(accessor)
        return len(accessors) - 1

    for node in nodes:
        origin = node.pivot if node.hinge_axis is not None else center_of_gravity
        primitives = []
        for material_index, material in enumerate(MATERIALS):
            parts = [_triangulate(p, origin) for p in node.patches if p.material == material]
            if not parts:
                continue
            offsets = np.cumsum([0] + [len(p[0]) for p in parts[:-1]])
            positions = to_game_axes(np.concatenate([p[0] for p in parts])).astype("<f4")
            normals = to_game_axes(np.concatenate([p[1] for p in parts])).astype("<f4")
            faces = np.concatenate([p[2] + o for p, o in zip(parts, offsets)]).astype("<u4")
            primitives.append({"attributes": {"POSITION": add(positions, 5126, "VEC3", 34962, True), "NORMAL": add(normals, 5126, "VEC3", 34962)}, "indices": add(faces.ravel(), 5125, "SCALAR", 34963), "material": material_index})
        meshes.append({"name": node.name, "primitives": primitives})
        entry = {"name": node.name, "mesh": len(meshes) - 1}
        if node.hinge_axis is not None:
            entry["translation"] = to_game_axes(node.pivot - center_of_gravity).tolist()
        gltf_nodes.append(entry)
    document = {
        "asset": {"version": "2.0", "generator": "da3Dalus simulation importer"}, "scene": 0,
        "scenes": [{"nodes": list(range(len(gltf_nodes)))}], "nodes": gltf_nodes, "meshes": meshes, "materials": _materials(aircraft_name),
        "buffers": [{"byteLength": len(binary)}], "bufferViews": views, "accessors": accessors,
    }
    text = json.dumps(document, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    binary.extend(b"\0" * (-len(binary) % 4))
    with path.open("wb") as file:
        file.write(struct.pack("<4sII", b"glTF", 2, 12 + 8 + len(text) + 8 + len(binary)))
        file.write(struct.pack("<I4s", len(text), b"JSON") + text)
        file.write(struct.pack("<I4s", len(binary), b"BIN\0") + binary)
