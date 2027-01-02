"""File format of a real region for the game: ground, aerial photos, buildings and trees in squares of 1 km.

Local axes as in the game: x east, y up, z south, metres, origin in the middle of the region.
Height grids run from south to north and from west to east.
"""

from __future__ import annotations

import json
import struct
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

FORMAT_VERSION = 1
CELL = 4  # m, grid of the ground
CANOPY_CELL = 20  # m, grid of the height of the woods seen from far away
CHUNK = 1000  # m


@dataclass
class Chunk:
    """One square kilometre. Triangles are lists of corners, clockwise seen from outside as Godot wants them."""

    vertices: np.ndarray = field(default_factory=lambda: np.zeros((0, 3)))
    normals: np.ndarray = field(default_factory=lambda: np.zeros((0, 3)))
    wall_place: np.ndarray = field(default_factory=lambda: np.zeros((0, 2)))  # metres along the wall and above the ground; along = -1 on roofs
    building: np.ndarray = field(default_factory=lambda: np.zeros((0, 2)))  # random number of the building, wall height
    building_top: np.ndarray = field(default_factory=lambda: np.zeros((CHUNK, CHUNK)))  # height at each metre, south to north; 0 without a building
    trees: np.ndarray = field(default_factory=lambda: np.zeros((0, 6)))  # x, y, z, height, crown radius, 1 for a conifer
    photo: Image.Image | None = None  # north up


def _section(values: np.ndarray, kind: str) -> bytes:
    raw = np.ascontiguousarray(values, dtype=kind).tobytes()
    packed = zlib.compress(raw, 6)
    return struct.pack("<II", len(raw), len(packed)) + packed


def write_chunk(folder: Path, column: int, row: int, chunk: Chunk, photo_quality: int = 85) -> None:
    """column counts from the west, row from the south."""
    name = folder / f"{column}_{row}"
    sections = [_section(values, "<f4") for values in (chunk.vertices, chunk.normals, chunk.wall_place, chunk.building)]
    top = np.clip(np.round(chunk.building_top * 100), 0, 65535)
    sections += [_section(top, "<u2"), _section(chunk.trees, "<f4")]
    name.with_suffix(".bin").write_bytes(b"".join(sections))
    if chunk.photo is not None:
        chunk.photo.save(name.with_suffix(".jpg"), quality=photo_quality)


def write_ground(folder: Path, heights: np.ndarray, water: np.ndarray, canopy: np.ndarray, photo: Image.Image) -> None:
    """heights and water: grid of CELL, canopy: grid of CANOPY_CELL, metres above the ground, photo: whole region, north up."""
    rounded = np.round(heights * 64) / 64  # 16 mm, packs well
    east = np.gradient(rounded, CELL, axis=1)
    south = -np.gradient(rounded, CELL, axis=0)
    slope = np.round(np.clip(np.stack([east, south], axis=-1) / 4 + 0.5, 0, 1) * 255)
    sections = [_section(rounded, "<f4"), _section(slope, "u1"), _section(np.where(water, 255, 0), "u1"), _section(np.round(canopy * 8) / 8, "<f4")]
    (folder / "ground.bin").write_bytes(b"".join(sections))
    photo.save(folder / "photo.jpg", quality=85)


def write_description(folder: Path, title: str, columns: int, rows: int, base_height: float, source: str, places: list[dict[str, Any]]) -> None:
    """columns and rows count the squares of 1 km."""
    description = {"format_version": FORMAT_VERSION, "title": title, "chunk_columns": columns, "chunk_rows": rows, "cell": CELL, "canopy_cell": CANOPY_CELL,
                   "base_height": base_height, "source": source, "places": places}
    (folder / "region.json").write_text(json.dumps(description, ensure_ascii=False, indent=1))
