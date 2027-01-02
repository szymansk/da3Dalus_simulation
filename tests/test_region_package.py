"""Writes a made-up region in the format of the game. Run as a script it leaves the region in a folder."""

import json
import struct
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image

from regions import package


def box(x: float, z: float, base: float, size: float, height: float, pick: float) -> tuple[np.ndarray, ...]:
    """House with a flat roof."""
    corners = [(x, z), (x + size, z), (x + size, z + size), (x, z + size)]
    vertices, normals, place, building = [], [], [], []
    for (ax, az), (bx, bz) in zip(corners, corners[1:] + corners[:1]):
        a, b, c, d = (ax, base, az), (bx, base, bz), (bx, base + height, bz), (ax, base + height, az)
        vertices += [a, b, c, a, c, d]
        normals += [((bz - az) / size, 0, -(bx - ax) / size)] * 6
        place += [(0, 0), (size, 0), (size, height), (0, 0), (size, height), (0, height)]
    a, b, c, d = ((cx, base + height, cz) for cx, cz in corners)
    vertices += [a, b, c, a, c, d]
    normals += [(0, 1, 0)] * 6
    place += [(-1, 0)] * 6
    building += [(pick, height)] * len(vertices)
    return tuple(np.array(v, float) for v in (vertices, normals, place, building))


def write_region(folder: Path, columns: int = 2, rows: int = 1, photo_size: int = 256, houses: int = 5, trees: int = 50) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    random = np.random.default_rng(1)
    width, height = columns * 1000, rows * 1000
    x = np.linspace(-width / 2, width / 2, width // 4 + 1)
    z = np.linspace(height / 2, -height / 2, height // 4 + 1)
    ground = 10 * np.sin(x / 700)[None, :] * np.cos(z / 500)[:, None] + 60 * np.exp(-(((x - width / 3) / 800) ** 2))[None, :]
    water = np.abs(x + width / 2 - 300)[None, :].repeat(len(z), 0) < 100
    ground[water] = -5
    canopy = np.zeros((height // 20 + 1, width // 20 + 1))
    canopy[:, : canopy.shape[1] // 3] = 15
    photo = Image.fromarray((np.array([70, 90, 50]) + random.integers(-15, 15, (rows * 128, columns * 128, 1))).astype("uint8"))
    package.write_ground(folder, ground, water, canopy, photo)
    height_at = lambda px, pz: float(ground[np.abs(z - pz).argmin(), np.abs(x - px).argmin()])  # noqa: E731
    for column in range(columns):
        for row in range(rows):
            west, north = column * 1000 - width / 2, height / 2 - (row + 1) * 1000
            top = np.zeros((1000, 1000))
            parts = []
            for _ in range(houses):
                px, pz = random.integers(20, 970, 2)
                tall = float(random.uniform(4, 18))
                parts.append(box(west + px, north + pz, height_at(west + px, north + pz), 12, tall, float(random.random())))
                top[1000 - pz - 12 : 1000 - pz, px : px + 12] = tall
            place = random.uniform(5, 995, (trees, 2))
            woods = np.array([[west + a, height_at(west + a, north + b), north + b, random.uniform(8, 22), random.uniform(2, 4), random.random() < 0.3] for a, b in place])
            pixels = (np.array([70, 90, 50]) + random.integers(-20, 20, (photo_size, photo_size, 1))).astype("uint8")
            package.write_chunk(folder, column, row, package.Chunk(*(np.concatenate(p) for p in zip(*parts)), building_top=top, trees=woods, photo=Image.fromarray(pixels)))
    places = [{"title": "West", "pilot": [-width / 2 + 450, 0], "look": [0, 0]}, {"title": "Ost", "pilot": [width / 2 - 200, 50], "look": [0, 0]}]
    package.write_description(folder, "Testregion", columns, rows, 100.0, "erfunden", places)


def test_region_can_be_read_back(tmp_path):
    write_region(tmp_path)
    assert json.loads((tmp_path / "region.json").read_text())["chunk_columns"] == 2
    data, sections, at = (tmp_path / "1_0.bin").read_bytes(), [], 0
    while at < len(data):
        raw, packed = struct.unpack_from("<II", data, at)
        sections.append(zlib.decompress(data[at + 8 : at + 8 + packed]))
        assert len(sections[-1]) == raw
        at += 8 + packed
    vertices, normals, place, building = (np.frombuffer(s, "<f4") for s in sections[:4])
    assert len(vertices) == len(normals) == 3 * 30 * 5 and len(place) == len(building) == 2 * 30 * 5
    assert len(sections[4]) == 2_000_000 and np.frombuffer(sections[4], "<u2").max() > 400
    assert len(sections[5]) == 50 * 24
    # Corners run clockwise seen from outside.
    a, b, c = vertices.reshape(-1, 3, 3).transpose(1, 0, 2)
    assert (np.einsum("ij,ij->i", np.cross(b - a, c - a), normals.reshape(-1, 3, 3)[:, 0]) < 0).all()


if __name__ == "__main__":
    write_region(Path(sys.argv[1]), 22, 10, 2048, 700, 4000)
