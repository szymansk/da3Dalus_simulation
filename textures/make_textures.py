"""Build the surface textures of the arena in Blender.

blender --background --factory-startup --python textures/make_textures.py -- game/textures [name ...]

Every surface is a small scene of real geometry, seen straight from above by a camera without
perspective and lit evenly from all sides. Whatever crosses an edge comes back in on the other side,
so the pictures repeat without a seam. Surface colours are scaled to an average of 0.5 (linear);
the game multiplies them with its own colours.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

import bpy
import numpy as np

EDGE_PIXELS = 1024
rng = np.random.default_rng(5)


class Shape:
    """Collects quads and triangles with one colour per vertex."""

    def __init__(self) -> None:
        self.vertices: list[np.ndarray] = []
        self.faces: list[tuple[int, ...]] = []
        self.colors: list[np.ndarray] = []
        self.count = 0

    def add(self, vertices: np.ndarray, faces: list[tuple[int, ...]], colors: np.ndarray) -> None:
        vertices = np.asarray(vertices, float)
        self.vertices.append(vertices)
        self.faces += [tuple(i + self.count for i in face) for face in faces]
        self.colors.append(np.broadcast_to(np.asarray(colors, float), vertices.shape))
        self.count += len(vertices)

    def strip(self, centers: np.ndarray, sides: np.ndarray, colors: np.ndarray) -> None:
        """Ribbon along the centre line; sides are half widths as vectors."""
        n = len(centers)
        faces = [(2 * i, 2 * i + 1, 2 * i + 3, 2 * i + 2) for i in range(n - 1)]
        self.add(np.stack([centers - sides, centers + sides], 1).reshape(-1, 3), faces, np.repeat(np.broadcast_to(colors, (n, 3)), 2, 0))

    def grid(self, x: np.ndarray, y: np.ndarray, z: np.ndarray, colors: np.ndarray) -> None:
        rows, columns = z.shape
        i = np.arange((rows - 1) * columns).reshape(rows - 1, columns)[:, :-1].ravel()
        faces = list(zip(i.tolist(), (i + 1).tolist(), (i + columns + 1).tolist(), (i + columns).tolist()))
        self.add(np.stack([x, y, z], -1).reshape(-1, 3), faces, colors.reshape(-1, 3))

    def build(self, name: str, is_smooth: bool = True) -> bpy.types.Object:
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(np.concatenate(self.vertices).tolist(), [], self.faces)
        colors = np.concatenate(self.colors)
        attribute = mesh.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
        attribute.data.foreach_set("color", np.concatenate([colors, np.ones((len(colors), 1))], 1).astype(np.float32).ravel())
        if is_smooth:
            mesh.polygons.foreach_set("use_smooth", np.ones(len(mesh.polygons), bool))
        thing = bpy.data.objects.new(name, mesh)
        bpy.context.scene.collection.objects.link(thing)
        return thing


# --- Heights that repeat ---------------------------------------------------------------------------

def noise(cells: float, falloff: float = 2.0, stretch: tuple[float, float] = (1, 1), size: int = EDGE_PIXELS // 2) -> np.ndarray:
    """Repeating noise from 0 to 1 whose largest waves fit `cells` times into the picture."""
    fx, fy = np.meshgrid(np.fft.fftfreq(size, 1 / size), np.fft.fftfreq(size, 1 / size))
    radius = np.hypot(fx * stretch[0], fy * stretch[1])
    spectrum = np.where(radius >= cells * 0.7, np.maximum(radius, 1e-6) ** -falloff, 0)
    values = np.fft.ifft2(np.fft.fft2(rng.standard_normal((size, size))) * spectrum).real
    low, high = np.percentile(values, [1, 99])
    return np.clip((values - low) / (high - low), 0, 1)


def cracks(points: int, stretch: tuple[float, float] = (1, 1), warp: float = 0.02, size: int = EDGE_PIXELS // 2) -> tuple[np.ndarray, np.ndarray]:
    """Distance to the nearest edge between random cells, and a random value per cell."""
    seeds = rng.random((points, 2))
    x, y = np.meshgrid(np.arange(size) / size, np.arange(size) / size)
    x = x + warp * (noise(4, size=size) - 0.5)
    y = y + warp * (noise(4, size=size) - 0.5)
    nearest = np.full((size, size), 9.0)
    second = np.full((size, size), 9.0)
    owner = np.zeros((size, size))
    for seed in seeds:
        dx, dy = np.abs(x - seed[0]) % 1, np.abs(y - seed[1]) % 1
        distance = np.hypot(np.minimum(dx, 1 - dx) * stretch[0], np.minimum(dy, 1 - dy) * stretch[1])
        is_nearer = distance < nearest
        second = np.where(is_nearer, nearest, np.minimum(second, distance))
        owner = np.where(is_nearer, rng.random(), owner)
        nearest = np.minimum(nearest, distance)
    return (second - nearest) * math.sqrt(points), owner


def relief(width: float, heights: np.ndarray, colors: np.ndarray) -> Shape:
    size = len(heights)
    heights = np.pad(heights, ((0, 1), (0, 1)), mode="wrap")
    colors = np.pad(colors, ((0, 1), (0, 1), (0, 0)), mode="wrap")
    x, y = np.meshgrid(np.linspace(0, width, size + 1), np.linspace(0, width, size + 1))
    shape = Shape()
    shape.grid(x, y, heights, colors)
    return shape


def shaded(color: tuple[float, float, float], amount: np.ndarray) -> np.ndarray:
    return np.asarray(color) * amount[..., None]


# --- Surfaces --------------------------------------------------------------------------------------

def meadow() -> tuple[Shape, float]:
    width = 1.0
    ground = noise(6)
    shape = relief(width, 0.012 * ground, shaded((0.09, 0.075, 0.045), 0.5 + 0.7 * ground))
    for i in range(15000):
        root = rng.random(2) * width
        heading, length = rng.random() * 2 * math.pi, rng.uniform(0.04, 0.10)
        steps = np.linspace(0, 1, 6)
        bend = heading + rng.normal(0, 0.5) * steps
        lean = rng.uniform(0.5, 1.3)
        out = length * np.cumsum(np.stack([np.cos(bend), np.sin(bend)], 1), 0) / 6 * math.sin(lean)
        height = 0.01 + length * math.cos(lean) * steps * (1.4 - 0.7 * steps)
        centers = np.column_stack([root + out, np.maximum(height, 0.008)])
        half = rng.uniform(0.0012, 0.0026) * np.sqrt(1 - steps * 0.98)
        sides = np.stack([-np.sin(bend) * half, np.cos(bend) * half, 0.4 * half], 1)
        kind = rng.random()
        color = np.array((0.34, 0.29, 0.13) if kind < 0.07 else (0.13, 0.22, 0.045) if kind < 0.6 else (0.18, 0.25, 0.06))
        shape.strip(centers, sides, color * rng.uniform(0.65, 1.25) * (0.7 + 0.5 * steps[:, None]))
    for i in range(110):  # clover
        x, y = rng.random(2) * width
        turn, size, height = rng.random() * 7, rng.uniform(0.005, 0.009), rng.uniform(0.02, 0.05)
        for leaf in range(3):
            angle = turn + leaf * 2 * math.pi / 3
            rim = np.linspace(0, 2 * math.pi, 10, endpoint=False)
            center = np.array([x + size * math.cos(angle), y + size * math.sin(angle)])
            ring = np.column_stack([center[0] + size * np.cos(rim), center[1] + size * np.sin(rim), np.full(10, height) + 0.002 * np.cos(rim)])
            shape.add(ring, [tuple(range(10))], np.array((0.10, 0.22, 0.06)) * rng.uniform(0.8, 1.2))
    return shape, width


def soil() -> tuple[Shape, float]:
    width = 2.0
    edge, owner = cracks(240, warp=0.05)
    clods = np.clip(edge, 0, 0.5) ** 0.6 * (0.4 + owner)
    fine = noise(24, 1.4)
    heights = 0.05 * clods + 0.018 * fine + 0.03 * noise(3)
    return relief(width, heights, shaded((0.17, 0.115, 0.07), 0.6 + 0.5 * fine + 0.3 * owner)), width


def forest_floor() -> tuple[Shape, float]:
    width = 1.2
    ground = noise(5)
    shape = relief(width, 0.02 * ground, shaded((0.075, 0.05, 0.03), 0.6 + 0.6 * ground))
    palette = np.array([(0.26, 0.14, 0.055), (0.19, 0.10, 0.045), (0.32, 0.20, 0.09), (0.13, 0.08, 0.045), (0.16, 0.17, 0.05)])
    for i in range(1500):
        x, y = rng.random(2) * width
        turn, length, breadth = rng.random() * 7, rng.uniform(0.025, 0.05), rng.uniform(0.35, 0.55)
        along, across = np.meshgrid(np.linspace(-1, 1, 8), np.linspace(-1, 1, 5))
        outline = np.sqrt(np.clip(1 - along**2, 0.0004, 1)) * (1 - 0.25 * along)
        curl = rng.uniform(0.05, 0.4)
        a, b = along * length, across * outline * length * breadth
        z = 0.022 + 0.018 * rng.random() + curl * length * (across**2 * 0.5 + along**2 * 0.4) + a * rng.normal(0, 0.15)
        color = palette[rng.integers(len(palette))] * rng.uniform(0.7, 1.3)
        colors = np.where(np.abs(across)[..., None] < 0.1, color * 1.35, color)
        shape.grid(x + a * math.cos(turn) - b * math.sin(turn), y + a * math.sin(turn) + b * math.cos(turn), z, colors)
    for i in range(1800):  # needles and twigs
        x, y = rng.random(2) * width
        turn, is_twig = rng.random() * 7, i < 60
        length, half = (rng.uniform(0.08, 0.25), 0.003) if is_twig else (rng.uniform(0.015, 0.03), 0.0006)
        s = np.linspace(0, length, 4)
        centers = np.column_stack([x + s * math.cos(turn), y + s * math.sin(turn), np.full(4, 0.05 if is_twig else 0.045) + 0.01 * rng.random()])
        side = np.tile(np.array([-math.sin(turn), math.cos(turn), 0]) * half, (4, 1))
        shape.strip(centers, side, np.array((0.12, 0.085, 0.06) if is_twig else (0.24, 0.13, 0.05)) * rng.uniform(0.7, 1.3))
    return shape, width


def rock() -> tuple[Shape, float]:
    width = 10.0
    coarse, coarse_owner = cracks(26, (1.0, 1.7), 0.14)
    small, small_owner = cracks(170, (1.0, 2.0), 0.07)
    rough = noise(9, 1.7)
    ledge = noise(3, 2.2, (0.45, 1.0))
    heights = 1.1 * ledge + 0.7 * coarse_owner * np.clip(coarse * 3, 0, 1) + 0.22 * small_owner * np.clip(small * 3, 0, 1) + 0.16 * rough
    tone = 0.62 + 0.25 * coarse_owner + 0.15 * small_owner + 0.35 * rough
    colors = shaded((0.31, 0.295, 0.275), tone)
    lichen = np.clip((noise(7, 1.6) - 0.68) * 5, 0, 1)[..., None]
    return relief(width, heights, colors * (1 - 0.5 * lichen) + 0.5 * lichen * np.array((0.27, 0.27, 0.17))), width


def roof_tiles() -> tuple[Shape, float]:
    """Five plain tiles side by side in four rows; the picture is square, a tile is 0.24 m wide and 0.30 m long."""
    width = 1.2
    shape = Shape()
    blotches = noise(5)
    for row in range(4):
        for column in range(5):
            u, v = np.meshgrid(np.linspace(0.015, 0.985, 24), np.linspace(-0.3, 1, 24))
            shift = 0.5 * (row % 2)
            x = (column + shift + u) * 0.24
            y = (row + v) * 0.30
            corner = np.clip((np.abs(u - 0.5) - 0.32) / 0.18, 0, 1)
            lower_edge = -0.3 + 0.16 * corner**2  # rounded lower end
            y = np.maximum(y, (row + lower_edge) * 0.30)
            tilt = 0.030 * (1 - v)
            arch = 0.010 * np.sin(np.pi * u)
            tone = 0.42 * rng.uniform(0.78, 1.22) * (0.8 + 0.4 * blotches[(row * 97) % 512, (column * 101 + 13) % 512])
            grain = 0.9 + 0.2 * rng.random(u.shape)
            shape.grid(x, y, tilt + arch, shaded((1.0, 0.97, 0.94), tone * grain))
    return shape, width


def plaster() -> tuple[Shape, float]:
    width = 2.0
    grain = noise(70, 0.9)
    trowel = noise(6, 1.8)
    return relief(width, 0.010 * grain + 0.012 * trowel, shaded((0.5, 0.49, 0.47), 0.8 + 0.2 * trowel + 0.15 * grain)), width


def bark() -> tuple[Shape, float]:
    width = 0.6
    edge, owner = cracks(130, (3.0, 1.0), 0.09)
    plates = np.clip(edge * 1.6, 0, 1) ** 0.7
    fibres = noise(20, 1.3, (0.3, 2.0))
    heights = 0.035 * plates * (0.6 + 0.6 * owner) + 0.010 * fibres
    return relief(width, heights, shaded((0.22, 0.165, 0.12), 0.35 + 0.6 * plates + 0.3 * fibres)), width


def leaf(shape: Shape, foot: np.ndarray, turn: float, length: float, breadth: float, color: np.ndarray, height: float, tilt: float) -> None:
    along, across = np.meshgrid(np.linspace(0, 1, 12), np.linspace(-1, 1, 7))
    outline = np.sin(np.pi * np.clip(along, 0.02, 0.985) ** 0.8) ** 0.8 * (1 + 0.05 * np.sin(along * 60))
    a, b = along * length, across * outline * length * breadth
    z = height + 0.12 * length * np.abs(across) + tilt * across * length * 0.4 - 0.25 * length * along**2
    veins = np.where(np.abs(across) < 0.1, 1.4, 1.0) * (1 + 0.12 * np.sin(along * 34 - np.abs(across) * 5))
    shape.grid(foot[0] + a * math.cos(turn) - b * math.sin(turn), foot[1] + a * math.sin(turn) + b * math.cos(turn), z, color * veins[..., None])


def leaf_cluster() -> tuple[Shape, float]:
    """Twigs of a broad-leaved tree on a transparent ground, for the cards of the tree crowns."""
    shape, center = Shape(), np.array([0.5, 0.5])
    for i in range(17):
        heading = i * 2 * math.pi / 17 + rng.normal(0, 0.12)
        reach = rng.uniform(0.27, 0.37)
        s = np.linspace(0, 1, 6)
        bend = heading + rng.normal(0, 0.3) * s
        centers = np.column_stack([center + reach * s[:, None] * np.stack([np.cos(bend), np.sin(bend)], 1), 0.05 + 0.10 * rng.random() - 0.05 * s])
        shape.strip(centers, np.stack([-np.sin(bend), np.cos(bend), 0 * s], 1) * 0.004, np.array((0.10, 0.075, 0.05)))
        for k in range(12):
            at = 0.15 + 0.85 * k / 11
            foot = center + reach * at * np.array([math.cos(heading + (bend[-1] - heading) * at), math.sin(heading + (bend[-1] - heading) * at)])
            turn = heading + (0.9 if k % 2 else -0.9) * (1 - 0.6 * at) + rng.normal(0, 0.25)
            color = np.array((0.115, 0.215, 0.05)) * rng.uniform(0.7, 1.3) * np.array((rng.uniform(0.9, 1.25), 1, 1))
            leaf(shape, foot, turn, rng.uniform(0.075, 0.115), rng.uniform(0.27, 0.36), color, 0.1 * rng.random(), rng.normal(0, 0.5))
    return shape, 1.0


def needle_branch() -> tuple[Shape, float]:
    """Branch of a spruce; it grows from the lower edge of the picture to the upper one."""
    shape = Shape()

    def twig(foot: np.ndarray, turn: float, length: float, height: float) -> None:
        direction = np.array([math.cos(turn), math.sin(turn)])
        centers = np.array([[*(foot + direction * s), height] for s in (0, length)])
        shape.strip(centers, np.tile([-direction[1] * 0.0035, direction[0] * 0.0035, 0], (2, 1)), np.array((0.12, 0.08, 0.05)))
        for s in np.arange(0, length, 0.0032):
            for flank in (-1, 1):
                angle = turn + flank * rng.uniform(0.35, 1.0)
                tip = np.array([math.cos(angle), math.sin(angle)]) * rng.uniform(0.028, 0.042)
                base = foot + direction * s
                young = 1 + 0.5 * (s / length) ** 3
                color = np.array((0.045, 0.105, 0.045)) * rng.uniform(0.7, 1.35) * young
                line = np.array([[*base, height], [*(base + tip * 0.6), height + 0.008], [*(base + tip), height + 0.004]])
                side = np.array([-math.sin(angle), math.cos(angle), 0]) * 0.0022
                shape.strip(line, np.outer((1, 1, 0.3), side), color)

    twig(np.array([0.5, 0.0]), math.pi / 2, 0.94, 0.06)
    for k in range(26):
        along = 0.04 + 0.86 * k / 26
        side = 1 if k % 2 else -1
        twig(np.array([0.5, along]), math.pi / 2 - side * rng.uniform(0.75, 0.95), 0.52 * (1 - along) ** 0.8 * rng.uniform(0.85, 1.05) + 0.03, 0.03 * rng.random())
    return shape, 1.0


SURFACES = {f.__name__: f for f in (meadow, soil, forest_floor, rock, roof_tiles, plaster, bark)}
CUTOUTS = {f.__name__: f for f in (leaf_cluster, needle_branch)}


# --- Rendering -------------------------------------------------------------------------------------

def material(kind: str) -> bpy.types.Material:
    made = bpy.data.materials.new(kind)
    made.use_nodes = True
    nodes, links = made.node_tree.nodes, made.node_tree.links
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    if kind == "color":
        shader = nodes.new("ShaderNodeBsdfDiffuse")
        attribute = nodes.new("ShaderNodeVertexColor")
        attribute.layer_name = "Color"
        links.new(attribute.outputs["Color"], shader.inputs["Color"])
    else:
        # The camera looks straight down, so world axes are the axes of the normal map.
        shader = nodes.new("ShaderNodeEmission")
        geometry = nodes.new("ShaderNodeNewGeometry")
        scale = nodes.new("ShaderNodeVectorMath")
        scale.operation = "MULTIPLY_ADD"
        scale.inputs[1].default_value = scale.inputs[2].default_value = (0.5, 0.5, 0.5)
        links.new(geometry.outputs["Normal"], scale.inputs[0])
        links.new(scale.outputs[0], shader.inputs["Color"])
    links.new(shader.outputs[0], output.inputs["Surface"])
    return made


def render(shape: Shape, width: float, kind: str, repeats: bool, folder: Path) -> np.ndarray:
    """Return the picture as linear values, row 0 at the lower edge."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    thing = shape.build("surface")
    thing.data.materials.append(material(kind))
    for dx in (-1, 0, 1) if repeats else ():
        for dy in (-1, 0, 1):
            if dx or dy:
                copy = bpy.data.objects.new("copy", thing.data)
                copy.location = (dx * width, dy * width, 0)
                scene.collection.objects.link(copy)
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = width
    camera.location = (width / 2, width / 2, 20)
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.world = bpy.data.worlds.new("world")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (1, 1, 1, 1)
    scene.render.engine = "CYCLES"
    preferences = bpy.context.preferences.addons["cycles"].preferences
    preferences.compute_device_type = "METAL"
    preferences.get_devices()
    for device in preferences.devices:
        device.use = device.type == "METAL"
    scene.cycles.device = "GPU"
    scene.cycles.samples = 96 if kind == "color" else 32
    scene.cycles.use_denoising = False
    scene.render.resolution_x = scene.render.resolution_y = EDGE_PIXELS
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "Raw"
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_mode = "RGBA"
    path = folder / "render.exr"
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
    image = bpy.data.images.load(str(path))
    values = np.empty(EDGE_PIXELS * EDGE_PIXELS * 4, np.float32)
    image.pixels.foreach_get(values)
    path.unlink()
    return values.reshape(EDGE_PIXELS, EDGE_PIXELS, 4)


def to_srgb(linear: np.ndarray) -> np.ndarray:
    linear = np.clip(linear, 0, 1)
    return np.where(linear < 0.0031308, 12.92 * linear, 1.055 * linear ** (1 / 2.4) - 0.055)


def save(values: np.ndarray, path: Path) -> None:
    """Write values from 0 to 1 unchanged."""
    has_alpha = values.shape[-1] == 4
    image = bpy.data.images.new(path.stem, EDGE_PIXELS, EDGE_PIXELS, alpha=has_alpha)
    image.colorspace_settings.name = "Non-Color"
    image.alpha_mode = "CHANNEL_PACKED"
    if not has_alpha:
        values = np.concatenate([values, np.ones((*values.shape[:2], 1))], -1)
    image.pixels.foreach_set(values.astype(np.float32).ravel())
    image.filepath_raw = str(path)
    image.file_format = "PNG" if has_alpha else "JPEG"
    image.save(quality=90)


def spread_color(values: np.ndarray) -> np.ndarray:
    """Fill the clear parts with the average colour, so that no dark rim appears in small mip levels."""
    alpha = values[..., 3:]
    color = np.where(alpha > 0.01, values[..., :3] / np.maximum(alpha, 0.01), 0)
    average = (color * alpha).sum((0, 1)) / alpha.sum()
    return np.concatenate([to_srgb(np.where(alpha > 0.01, color, average)), alpha], -1)


def main() -> None:
    arguments = sys.argv[sys.argv.index("--") + 1:]
    folder = Path(arguments[0]).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    for name in arguments[1:] or [*SURFACES, *CUTOUTS]:
        if name in CUTOUTS:
            shape, width = CUTOUTS[name]()
            save(spread_color(render(shape, width, "color", False, folder)), folder / f"{name}.png")
        else:
            shape, width = SURFACES[name]()
            color = render(shape, width, "color", True, folder)[..., :3]
            save(to_srgb(color * 0.5 / color.mean((0, 1))), folder / f"{name}.jpg")
            normal = render(shape, width, "normal", True, folder)[..., :3]
            save(np.clip(normal, 0, 1), folder / f"{name}_normal.jpg")
        print("made", name, flush=True)


main()
