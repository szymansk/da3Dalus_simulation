"""Builds the region Karlsruhe, from the Rhine harbour to Pfinztal-Söllingen, from open data of the state survey (LGL).

    uv run --group regions python -m regions.karlsruhe <folder with the downloads> <folder of the region>

The first folder holds raw/{dgm1,dom1,LoD2}_32_<east>_<north>_2_bw.zip and photos/<east>_<north>.jpg.
"""

from __future__ import annotations

import io
import re
import shutil
import sys
import zipfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from typing import Any

import mapbox_earcut
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

from regions import package

WEST, SOUTH, COLUMNS, ROWS = 448, 5422, 23, 10  # km, ETRS89 / UTM 32
MIDDLE_EAST, MIDDLE_NORTH = WEST * 1000 + COLUMNS * 500.0, SOUTH * 1000 + ROWS * 500.0
BASE_HEIGHT = 100.0  # m above sea level that is height 0 in the game
SOURCE = "LGL-BW (2026) Datenlizenz Deutschland - Namensnennung - Version 2.0, www.lgl-bw.de, Daten geändert"
LOWEST_TREE = 3.0
PLACE_CLEARANCE = 22  # m without a building, tree or water around the pilot
# Building functions of the German cadastre with plain walls: garages, sheds, halls, stores, supply buildings.
HALLS = {b"2100", b"2110", b"2111", b"2120", b"2140", b"2143", b"2460", b"2461", b"2462", b"2463", b"2500", b"2513", b"2520", b"2522", b"2523", b"2700", b"2720", b"2721", b"2723"}
# title, pilot, look: UTM east and north
PLACES = [
    ("Rheinhafen", (450_250, 5_429_800), (450_900, 5_429_300)),
    ("Schlossgarten", (456_330, 5_429_520), (456_330, 5_429_000)),
    ("Durlach, Turmberg", (461_550, 5_427_180), (459_000, 5_427_600)),
    ("Pfinztal-Söllingen", (466_300, 5_425_700), (466_700, 5_426_100)),
]

_RING = re.compile(rb"<gml:(exterior|interior)>.*?<gml:posList[^>]*>([^<]*)</gml:posList>", re.S)
_SURFACE = re.compile(rb"<bldg:(Wall|Roof)Surface.*?</bldg:\1Surface>", re.S)
_POLYGON = re.compile(rb"<gml:Polygon.*?</gml:Polygon>", re.S)
_FUNCTION = re.compile(rb"<bldg:function>31001_(\d+)")
_BUILDING = re.compile(rb'<bldg:Building gml:id="([^"]*)".*?</bldg:Building>', re.S)


def _open_tile(source: Path, kind: str, east: int, north: int, ending: str) -> bytes | None:
    """File of one square kilometre out of the archive that holds four of them."""
    even_north, odd_east = north - north % 2, east - (east + 1) % 2
    file = source / "raw" / f"{kind}_32_{odd_east}_{even_north}_2_bw.zip"
    if not file.exists():
        return None
    archive = zipfile.ZipFile(file)
    names = [n for n in archive.namelist() if f"_{east}_{north}_1_" in n and n.endswith(ending)]
    return archive.read(names[0]) if names else None


def read_heights(source: Path, kind: str, east: int, north: int) -> np.ndarray:
    """1 m grid, south to north, nan where the survey has no data."""
    if kind == "dgm1":
        text = _open_tile(source, kind, east, north, ".xyz")
        grid = np.full((1000, 1000), np.nan, np.float32)
        if text:
            values = np.array(text.split(), dtype=np.float64).reshape(-1, 3)
            grid[(values[:, 1] - north * 1000).astype(int), (values[:, 0] - east * 1000).astype(int)] = values[:, 2]
    else:
        data = _open_tile(source, kind, east, north, ".tif")
        grid = np.full((1000, 1000), np.nan, np.float32)
        if data:
            # Pictures at the border of the state are smaller. The world file names the middle of the north-west pixel.
            west, top = (float(v) for v in _open_tile(source, kind, east, north, ".tfw").split()[4:6])
            values = np.array(Image.open(io.BytesIO(data)), np.float32)[::-1]
            column, row = int(west - east * 1000), int(top - north * 1000) - values.shape[0] + 1
            grid[row : row + values.shape[0], column : column + values.shape[1]] = values
    grid[(grid < 0) | (grid > 2000)] = np.nan
    return grid


def triangulate(rings: list[np.ndarray]) -> tuple[np.ndarray, np.ndarray]:
    """Corners of the triangles and the unit normal of a flat polygon with holes."""
    outer = rings[0]
    following = np.roll(outer, -1, axis=0)
    normal = 0.5 * np.cross(outer - outer[0], following - outer[0]).sum(axis=0)
    length = np.linalg.norm(normal)
    if length < 0.02:
        return np.zeros((0, 3)), normal
    normal /= length
    axis = int(np.abs(normal).argmax())
    flat = np.concatenate(rings)
    ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
    corners = flat[mapbox_earcut.triangulate_float64(np.delete(flat - outer[0], axis, axis=1), ends)]
    a, b, c = corners[0::3], corners[1::3], corners[2::3]
    wrong = np.einsum("ij,j->i", np.cross(b - a, c - a), normal) < 0
    b[wrong], c[wrong] = c[wrong].copy(), b[wrong].copy()
    return corners, normal


def read_buildings(source: Path, east: int, north: int, ground: np.ndarray) -> dict[str, np.ndarray]:
    """Triangles of all buildings and the height of their roofs above the ground, 1 m grid from south to north."""
    text = _open_tile(source, "LoD2", east, north, ".gml") or b""
    top = np.zeros((1000, 1000), np.float32)
    vertices, normals, wall_place, building = [], [], [], []
    for match in _BUILDING.finditer(text):
        pick = (hash_of(match[1]) % 10_007) / 10_007
        function = _FUNCTION.search(match[0])
        if function and function[1] in HALLS:
            pick += 1
        surfaces = []
        for surface in _SURFACE.finditer(match[0]):
            for polygon in _POLYGON.finditer(surface[0]):
                rings = [np.array(r[2].split(), float).reshape(-1, 3)[:-1] for r in _RING.finditer(polygon[0])]
                if rings and all(len(r) >= 3 for r in rings):
                    surfaces.append((surface[1] == b"Roof", rings))
        if not surfaces:
            continue
        lowest = min(r[:, 2].min() for _, rings in surfaces for r in rings)
        wall_tops = [r[:, 2].max() for is_roof, rings in surfaces if not is_roof for r in rings]
        eaves = float(np.median(wall_tops)) - lowest if wall_tops else 3.0
        for is_roof, rings in surfaces:
            corners, normal = triangulate(rings)
            if not len(corners):
                continue
            if is_roof:
                if normal[2] < 0:
                    normal = -normal
                    corners = corners.reshape(-1, 3, 3)[:, ::-1].reshape(-1, 3)
                _draw_roof(top, rings, corners, normal, east * 1000, north * 1000)
                place = np.tile([-1.0, 0.0], (len(corners), 1))
            else:
                along = np.array([-normal[1], normal[0]]) / max(np.hypot(normal[0], normal[1]), 1e-6)
                distance = (corners[:, :2] - rings[0][0, :2]) @ along
                place = np.stack([distance - ((rings[0][:, :2] - rings[0][0, :2]) @ along).min(), corners[:, 2] - lowest], axis=1)
            # Survey axes are counter-clockwise from outside, the game wants clockwise.
            vertices.append(corners.reshape(-1, 3, 3)[:, ::-1].reshape(-1, 3))
            normals.append(np.tile(normal, (len(corners), 1)))
            wall_place.append(place.reshape(-1, 3, 2)[:, ::-1].reshape(-1, 2))
            building.append(np.tile([pick, eaves], (len(corners), 1)))
    if not vertices:
        return {"top": top}
    corners, facing = np.concatenate(vertices), np.concatenate(normals)
    game = np.stack([corners[:, 0] - MIDDLE_EAST, corners[:, 2] - BASE_HEIGHT, MIDDLE_NORTH - corners[:, 1]], axis=1)
    top = np.where(top > 0, np.maximum(top - ground, 0.5), 0)
    return {"vertices": game, "normals": np.stack([facing[:, 0], facing[:, 2], -facing[:, 1]], axis=1),
            "wall_place": np.concatenate(wall_place), "building": np.concatenate(building), "top": top}


def hash_of(name: bytes) -> int:
    """The same in every run, unlike hash()."""
    value = 0
    for byte in name:
        value = (value * 131 + byte) % 2_147_483_647
    return value


def _draw_roof(top: np.ndarray, rings: list[np.ndarray], corners: np.ndarray, normal: np.ndarray, east: int, north: int) -> None:
    if normal[2] < 0.05:
        return
    outline = rings[0][:, :2] - [east, north]
    low = np.clip(np.floor(outline.min(axis=0)).astype(int), 0, 999)
    high = np.clip(np.ceil(outline.max(axis=0)).astype(int) + 1, 1, 1000)
    mask = Image.new("1", (int(high[0] - low[0]), int(high[1] - low[1])))
    draw = ImageDraw.Draw(mask)
    for index, ring in enumerate(rings):
        draw.polygon([tuple(p) for p in (ring[:, :2] - [east, north] - low - 0.5)], fill=int(index == 0))
    x, y = np.arange(low[0], high[0]) + 0.5 + east, np.arange(low[1], high[1]) + 0.5 + north
    height = corners[0, 2] - (normal[0] * (x[None, :] - corners[0, 0]) + normal[1] * (y[:, None] - corners[0, 1])) / normal[2]
    height = np.clip(height, corners[:, 2].min(), corners[:, 2].max())
    area = top[low[1] : high[1], low[0] : high[0]]
    np.maximum(area, np.where(np.array(mask), height, 0), out=area)


def fill_blank(photo: Image.Image, is_blank: np.ndarray) -> Image.Image:
    """Meadow and scrub in patches instead of white."""
    random = np.random.default_rng(3)
    patches = sum(ndimage.zoom(random.random((n + 1, n + 1)), 2048 / (n + 1), order=1, grid_mode=True, mode="nearest") * share for n, share in ((9, 0.5), (60, 0.3), (700, 0.2)))
    color = np.array([62, 78, 48]) + (patches[..., None] - 0.5) * np.array([80, 76, 50])
    pixels = np.array(photo)
    pixels[is_blank] = np.clip(color, 0, 255)[is_blank]
    return Image.fromarray(pixels)


def find_trees(above: np.ndarray, photo: np.ndarray, ground: np.ndarray, east: int, north: int) -> tuple[np.ndarray, np.ndarray]:
    """Trees at the tops of the surface model, and the height of the plants. above: surface over ground without buildings."""
    red, green, blue = (ndimage.uniform_filter(photo[..., i].astype(np.float32), 5) for i in range(3))
    is_plant = green > 0.97 * np.maximum(red, blue)
    plants = np.where(is_plant & (above < 48), above, 0)
    smooth = ndimage.gaussian_filter(plants, 1.0)
    dense = ndimage.uniform_filter((plants > LOWEST_TREE).astype(np.float32), 41) > 0.75
    is_top = (smooth > LOWEST_TREE) & np.where(dense, smooth == ndimage.maximum_filter(smooth, 7), smooth == ndimage.maximum_filter(smooth, 5))
    rows, columns = np.nonzero(is_top)
    height = np.minimum(ndimage.maximum_filter(plants, 3)[rows, columns], 42)
    # Own rule: pines and firs look darker and bluer from above than leaf trees.
    brightness = (red + green + blue)[rows, columns] / 3
    conifer = (brightness < 62) & (blue[rows, columns] > 0.72 * green[rows, columns]) & (height > 9)
    crown = np.where(dense[rows, columns], 1.0 + 0.15 * height, 1.2 + 0.19 * height) * np.where(conifer, 0.7, 1.0)
    crown = np.minimum(crown, 7.0)
    trees = np.stack([columns + 0.5 + east * 1000 - MIDDLE_EAST, ground[rows, columns] - BASE_HEIGHT, MIDDLE_NORTH - (rows + 0.5 + north * 1000), height, crown, conifer], axis=1)
    return trees.astype(np.float32), plants


def convert_square(task: tuple[Path, Path, int, int]) -> dict[str, Any]:
    source, target, column, row = task
    east, north = WEST + column, SOUTH + row
    ground, surface = read_heights(source, "dgm1", east, north), read_heights(source, "dom1", east, north)
    gaps = np.isnan(ground)
    if gaps.any():
        filled = ground[tuple(ndimage.distance_transform_edt(gaps, return_distances=False, return_indices=True))] if not gaps.all() else np.full_like(ground, BASE_HEIGHT)
        ground = filled
    surface = np.where(np.isnan(surface), ground, surface)
    parts = read_buildings(source, east, north, ground)
    photo_file = source / "photos" / f"{east}_{north}.jpg"
    photo = Image.open(photo_file).convert("RGB")
    is_blank = np.array(photo).min(axis=2) > 252
    if is_blank.mean() > 0.02:  # beyond the border of the state
        photo = fill_blank(photo, is_blank)
        photo.save(target / f"{column}_{row}.jpg", quality=88)
    else:
        shutil.copy(photo_file, target / f"{column}_{row}.jpg")
    small = np.array(photo.resize((1000, 1000), Image.Resampling.BOX))[::-1]
    near_building = ndimage.binary_dilation(parts["top"] > 0, iterations=2)
    trees, plants = find_trees(np.where(near_building, 0, surface - ground), small, ground, east, north)
    chunk = package.Chunk(building_top=parts.pop("top"), trees=trees, **parts)
    package.write_chunk(target, column, row, chunk)
    np.savez(target / f"work_{column}_{row}.npz", ground=ground, plants=plants.astype(np.float32), gaps=gaps, buildings=near_building, photo=np.array(photo.resize((250, 250), Image.Resampling.BOX)))
    return {"square": (column, row), "corners": len(chunk.vertices), "trees": len(trees), "gaps": int(gaps.sum())}


def find_water(ground: np.ndarray, buildings: np.ndarray, gaps: np.ndarray, photo: np.ndarray) -> np.ndarray:
    """Lakes, rivers and docks: level to a millimetre per metre, even, and greener than red. photo: 1 pixel for 4 m, north up."""
    mean = ndimage.uniform_filter(ground, 9)
    spread = np.sqrt(np.maximum(ndimage.uniform_filter((ground - mean) ** 2, 9), 0))
    slopes = []
    for width in (15, 31):
        wide = ndimage.uniform_filter(ground, width)
        slopes.append(np.hypot(np.gradient(wide, axis=0), np.gradient(wide, axis=1)))
    red, green = (ndimage.uniform_filter(photo[::-1, :, i].astype(np.float32), 5) for i in (0, 1))
    greener = np.kron(green - red, np.ones((4, 4), np.float32))
    bright = np.kron(green, np.ones((4, 4), np.float32))
    even = (spread < 0.03) & ((slopes[0] < 0.0016) | (slopes[1] < 0.0012)) & (greener > 0) & ~gaps
    even = ndimage.binary_opening(even, iterations=5)
    areas, count = ndimage.label(even)
    names = np.arange(1, count + 1)
    sizes, built, green_lead, brightness = (ndimage.mean(values, areas, names) if values is not even else ndimage.sum_labels(even, areas, names) for values in (even, buildings, greener, bright))
    is_water = (sizes > 2500) & (built < 0.1) & (brightness < 145) & ((green_lead > 7) | ((green_lead > 1.5) & (brightness < 100)))
    water = np.isin(areas, np.nonzero(is_water)[0] + 1)
    # Grow to the shore: everything nearby on the same level.
    distance, nearest = ndimage.distance_transform_edt(~water, return_indices=True)
    level = np.abs(mean - mean[tuple(nearest)]) < 0.15
    return ndimage.binary_dilation(water | (level & ((distance < 25) & (spread < 0.08) | (distance < 150) & (spread < 0.03))), iterations=2)


def find_clearing(room: np.ndarray, east: float, north: float) -> tuple[float, float]:
    """Nearest open spot. room: distance to the next obstacle, 1 m grid."""
    rows, columns = np.nonzero(room > PLACE_CLEARANCE)
    best = np.hypot(columns - east, rows - north).argmin()
    return float(columns[best]) + 0.5, float(rows[best]) + 0.5


def join(target: Path) -> None:
    """Ground of the whole region from the squares."""
    height, width = ROWS * 1000, COLUMNS * 1000
    ground, plants = np.zeros((height, width), np.float32), np.zeros((height, width), np.float32)
    buildings, gaps = np.zeros((height, width), bool), np.zeros((height, width), bool)
    photo = np.zeros((ROWS * 250, COLUMNS * 250, 3), np.uint8)
    for column in range(COLUMNS):
        for row in range(ROWS):
            work = np.load(target / f"work_{column}_{row}.npz")
            place = np.s_[row * 1000 : (row + 1) * 1000, column * 1000 : (column + 1) * 1000]
            ground[place], plants[place], buildings[place], gaps[place] = (work[name] for name in ("ground", "plants", "buildings", "gaps"))
            photo[(ROWS - 1 - row) * 250 : (ROWS - row) * 250, column * 250 : (column + 1) * 250] = work["photo"]
    water = find_water(ground, buildings, gaps, photo)

    def at_nodes(values: np.ndarray, cell: int) -> np.ndarray:
        padded = np.pad(values, cell // 2, mode="edge")
        return padded.reshape(height // cell + 1, cell, width // cell + 1, cell).mean(axis=(1, 3))

    nodes = at_nodes(ground, package.CELL) - BASE_HEIGHT
    package.write_ground(target, nodes, at_nodes(water.astype(np.float32), package.CELL) > 0.5, at_nodes(plants, package.CANOPY_CELL), Image.fromarray(photo))
    room = ndimage.distance_transform_edt(~(buildings | water | (plants > 1.5)))
    pilots = [find_clearing(room, east - WEST * 1000, north - SOUTH * 1000) for _, (east, north), _ in PLACES]
    places = [{"title": title, "pilot": [pilot[0] - width / 2, height / 2 - pilot[1]], "look": [look[0] - MIDDLE_EAST, MIDDLE_NORTH - look[1]]} for (title, _, look), pilot in zip(PLACES, pilots)]
    package.write_description(target, "Karlsruhe bis Pfinztal", COLUMNS, ROWS, BASE_HEIGHT, SOURCE, places)


def main() -> None:
    source, target = Path(sys.argv[1]), Path(sys.argv[2])
    target.mkdir(parents=True, exist_ok=True)
    tasks = [(source, target, column, row) for column in range(COLUMNS) for row in range(ROWS)]
    if "--join-only" in sys.argv:
        tasks = []
    with ProcessPoolExecutor(5) as pool:
        for result in pool.map(convert_square, tasks):
            print(result, flush=True)
    join(target)
    if "--keep-work" not in sys.argv:
        for file in target.glob("work_*.npz"):
            file.unlink()


if __name__ == "__main__":
    main()
