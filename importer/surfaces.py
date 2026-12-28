"""Lifting surfaces: sections of the document to a sampled half, and to aerodynamic strips."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

import numpy as np

from .airfoils import airfoil_key

MIN_SECTION_SPACING_M = 1e-6
# Assumed stops for control surfaces whose document gives none, degrees (down, up).
ASSUMED_STOPS_DEG = {"aileron": (20, 20), "elevator": (20, 20), "stabilator": (10, 10), "rudder": (28, 28), "flap": (30, 0), "elevon": (20, 20), "flaperon": (20, 20), "ruddervator": (20, 20)}


@dataclass
class Device:
    """One trailing edge device: a run of neighbouring segments with the same role."""

    role: str
    first_segment: int
    last_segment: int
    hinge_inner: list[float] = field(default_factory=list)
    hinge_outer: list[float] = field(default_factory=list)
    stop_down_deg: float = 0.0
    stop_up_deg: float = 0.0
    stops_assumed: bool = False


@dataclass
class Surface:
    """One stored half of a wing. Span coordinate s runs along the leading edge projection from the root."""

    name: str
    role: str
    symmetric: bool
    leading_edge: np.ndarray  # n x 3, document frame, m
    chord: np.ndarray
    twist_deg: np.ndarray
    airfoil_keys: list[str]
    devices: list[Device]

    @property
    def span_coordinate(self) -> np.ndarray:
        steps = np.hypot(np.diff(self.leading_edge[:, 1]), np.diff(self.leading_edge[:, 2]))
        return np.concatenate([[0.0], np.cumsum(steps)])

    @property
    def half_area(self) -> float:
        return float(np.trapezoid(self.chord, self.span_coordinate))

    @property
    def area(self) -> float:
        return self.half_area * (2 if self.symmetric else 1)

    def at(self, s: float) -> tuple[np.ndarray, float, float]:
        grid = self.span_coordinate
        leading_edge = np.array([np.interp(s, grid, self.leading_edge[:, axis]) for axis in range(3)])
        return leading_edge, float(np.interp(s, grid, self.chord)), float(np.interp(s, grid, self.twist_deg))

    def segment_at(self, s: float) -> int:
        return int(np.clip(np.searchsorted(self.span_coordinate, s, side="right") - 1, 0, len(self.chord) - 2))

    def device_at(self, segment: int) -> Device | None:
        return next((d for d in self.devices if d.first_segment <= segment <= d.last_segment), None)

    def hinge_at(self, device: Device, segment: int, s: float) -> float:
        grid = self.span_coordinate
        index = segment - device.first_segment
        share = (s - grid[segment]) / max(1e-9, grid[segment + 1] - grid[segment])
        return device.hinge_inner[index] * (1 - share) + device.hinge_outer[index] * share


def read_surface(name: str, wing: dict[str, Any], assumptions: list[str]) -> Surface:
    sections = wing["x_secs"]
    keep = [0]
    for index in range(1, len(sections)):  # drop sections that coincide in span
        a, b = np.array(sections[keep[-1]]["xyz_le"]), np.array(sections[index]["xyz_le"])
        if np.hypot(*(b - a)[1:]) > MIN_SECTION_SPACING_M:
            keep.append(index)
    if len(keep) < 2:
        raise ValueError(f"surface {name!r} has no span")
    devices: list[Device] = []
    for position, index in enumerate(keep[:-1]):
        source = sections[index].get("trailing_edge_device")
        if not source or not source.get("role"):
            continue
        role = source["role"]
        if role == "other" and source.get("name") in ("aileron", "elevator", "rudder", "elevon", "flaperon", "ruddervator", "flap"):
            role = source["name"]
        inner = source.get("rel_chord_root")
        inner = 0.75 if inner is None else float(inner)
        outer = source.get("rel_chord_tip")
        outer = inner if outer is None else float(outer)
        if not devices or devices[-1].role != role or devices[-1].last_segment != position - 1:
            devices.append(Device(role, position, position))
        device = devices[-1]
        device.last_segment = position
        device.hinge_inner.append(inner)
        device.hinge_outer.append(outer)
        device.stop_down_deg = max(device.stop_down_deg, abs(source.get("positive_deflection_deg") or 0.0))
        device.stop_up_deg = max(device.stop_up_deg, abs(source.get("negative_deflection_deg") or 0.0))
    for device in devices:
        if device.stop_down_deg == 0 and device.stop_up_deg == 0:
            device.stop_down_deg, device.stop_up_deg = ASSUMED_STOPS_DEG.get(device.role, (20, 20))
            device.stops_assumed = True
            assumptions.append(f"Ruderausschlag {device.role} an {name} angenommen: {device.stop_down_deg}° / {device.stop_up_deg}°")
    chosen = [sections[i] for i in keep]
    return Surface(
        name=name,
        role=wing.get("surface_type") or "main_wing",
        symmetric=bool(wing.get("symmetric")),
        leading_edge=np.array([s["xyz_le"] for s in chosen], dtype=float),
        chord=np.array([s["chord"] for s in chosen], dtype=float),
        twist_deg=np.array([s.get("twist") or 0.0 for s in chosen], dtype=float),
        airfoil_keys=[airfoil_key(s["airfoil"]) for s in chosen],
        devices=devices,
    )


def section_frame(surface: Surface, s: float, twist_deg: float) -> tuple[np.ndarray, np.ndarray]:
    """Chord direction (aft) and normal (lift side) at a span coordinate of the stored half."""
    segment = surface.segment_at(s)
    step = surface.leading_edge[segment + 1] - surface.leading_edge[segment]
    span = np.array([0.0, step[1], step[2]])
    span /= np.linalg.norm(span)
    x_axis = np.array([1.0, 0.0, 0.0])
    flat_normal = np.cross(x_axis, span)
    angle = np.radians(twist_deg)
    chord_dir = np.cos(angle) * x_axis - np.sin(angle) * flat_normal
    normal = np.cos(angle) * flat_normal + np.sin(angle) * x_axis
    return chord_dir, normal


STRIPS_PER_HALF = {"main_wing": 14, "tandem_wing": 12, "canard": 6, "horizontal_tail": 7, "v_tail": 7, "vertical_tail": 7, "winglet": 4}


WINGLET_BEND_DEG = 30.0  # against the wing inside of it, in one kink or in several steps
WINGLET_SEARCH_FROM = 0.7  # share of the half span
STRIPS_PER_WINGLET = 4


def winglet_start(surface: Surface) -> float | None:
    """Span coordinate where the outer end of a wing turns up or down into a winglet."""
    grid = surface.span_coordinate
    steps = np.diff(surface.leading_edge[:, 1:], axis=0)
    slope_deg = np.degrees(np.arctan2(steps[:, 1], steps[:, 0]))
    outer = int(np.searchsorted(grid, WINGLET_SEARCH_FROM * grid[-1], side="right")) - 1
    bend_deg = np.abs(slope_deg[outer:] - slope_deg[outer])
    if surface.role != "main_wing" or bend_deg[-1] <= WINGLET_BEND_DEG:
        return None
    return float(grid[outer + np.flatnonzero(bend_deg > WINGLET_BEND_DEG / 3)[0]])


def strip_edges(surface: Surface) -> np.ndarray:
    """Strip borders: about equal widths, with a border at every end of a control surface and at a winglet."""
    grid = surface.span_coordinate
    total = grid[-1]
    borders = {0.0, total}
    for device in surface.devices:
        borders.update((float(grid[device.first_segment]), float(grid[device.last_segment + 1])))
    winglet = winglet_start(surface)
    if winglet is not None:
        total = winglet
        borders = {border for border in borders if border < winglet} | {winglet}
    width = total / STRIPS_PER_HALF.get(surface.role, 6)
    ordered = [0.0]
    for border in sorted(borders)[1:]:  # merge borders closer than a third of a strip
        if border - ordered[-1] > width / 3:
            ordered.append(border)
    ordered[-1] = total
    edges = [0.0]
    for low, high in zip(ordered[:-1], ordered[1:]):
        count = max(1, round((high - low) / width))
        edges.extend(np.linspace(low, high, count + 1)[1:])
    if winglet is not None:
        edges.extend(np.linspace(winglet, grid[-1], STRIPS_PER_WINGLET + 1)[1:])
    return np.array(edges)


def control_mix(surface_role: str, device_role: str, right_half: bool, symmetric: bool) -> dict[str, float]:
    """Share of each pilot command in the deflection, trailing edge down positive.

    Commands: aileron +1 rolls right, elevator +1 raises the nose, rudder +1 yaws right.
    """
    side = 1.0 if right_half else -1.0
    pitch = 1.0 if surface_role == "canard" else -1.0
    if device_role == "aileron":
        return {"aileron": -side}
    if device_role in ("elevator", "stabilator"):
        return {"elevator": pitch}
    if device_role == "rudder":
        # On a fin the lift side is the left, so a trailing edge moved right counts as "down".
        if surface_role == "v_tail" and symmetric:
            return {"rudder": side}
        return {"rudder": 1.0}
    if device_role == "flap":
        return {"flap": 1.0}
    if device_role == "elevon":
        return {"elevator": -1.0, "aileron": -side}
    if device_role == "flaperon":
        return {"flap": 0.5, "aileron": -side}
    if device_role == "ruddervator":
        return {"elevator": -1.0, "rudder": side}
    return {}
