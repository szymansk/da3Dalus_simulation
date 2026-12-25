"""Mass, centre of gravity and moments of inertia, from the document where it has them, else estimated."""

from __future__ import annotations

from typing import Any

import numpy as np

from .bodies import Body
from .surfaces import Surface

# Estimated shares of the flying mass (own estimate for electric balsa or foam models, no reference).
WING_SHARE, BODY_SHARE, MOTOR_SHARE, EQUIPMENT_SHARE = 0.30, 0.22, 0.12, 0.10
TAIL_AREA_DENSITY_RATIO = 0.75


def surface_points(surface: Surface, count: int = 16) -> tuple[np.ndarray, np.ndarray]:
    """Points at 42 % chord with their share of the surface area, both halves."""
    edges = np.linspace(0, surface.span_coordinate[-1], count + 1)
    points, weights = [], []
    for low, high in zip(edges[:-1], edges[1:]):
        leading_edge, chord, _ = surface.at(0.5 * (low + high))
        point = leading_edge + np.array([0.42 * chord, 0, 0])
        for side in (1, -1) if surface.symmetric else (1,):
            points.append(point * np.array([1, side, 1]))
            weights.append(chord * (high - low))
    weights = np.array(weights)
    return np.array(points), weights / weights.sum()


def half_wing(document: dict[str, Any], wing: Surface, mass_kg: float) -> dict[str, float]:
    """Mass of one wing half and its distance from the symmetry plane, for the relief of the wing root."""
    known = sum(e["mass_kg"] for e in document.get("structure_mass") or [] if e["attached_to"] == wing.name)
    points, weights = surface_points(wing)
    return {"mass_kg": 0.5 * (known or WING_SHARE * mass_kg), "center_y_m": float(weights @ np.abs(points[:, 1]))}


def inertia_tensor(points: np.ndarray, masses: np.ndarray, center: np.ndarray) -> np.ndarray:
    r = points - center
    return np.einsum("i,ijk->jk", masses, np.einsum("ij,ij->i", r, r)[:, None, None] * np.eye(3) - r[:, :, None] * r[:, None, :])


def from_document(document: dict[str, Any], surfaces: list[Surface], bodies: list[Body]) -> tuple[float, np.ndarray, np.ndarray] | None:
    """Sum the placed parts and airframe masses, if the document covers the whole aircraft."""
    structure = document.get("structure_mass") or []
    installations = document.get("installations") or []
    covered = {entry["attached_to"] for entry in structure if not entry.get("device")}
    needed = {s.name for s in surfaces} | {b.name for b in bodies if b.role == "fuselage"}
    if not installations or not needed <= covered or any(p.get("position_m") is None or p.get("mass_kg") is None for p in installations):
        return None
    points, masses = [], []
    by_name = {s.name: s for s in surfaces}
    for entry in structure:
        if entry["attached_to"] in by_name and not entry.get("device"):
            spread, weights = surface_points(by_name[entry["attached_to"]])
            spread = spread + (np.array(entry["cg_m"]) - weights @ spread)
            points.extend(spread)
            masses.extend(weights * entry["mass_kg"])
        else:
            points.append(np.array(entry["cg_m"], dtype=float))
            masses.append(entry["mass_kg"])
    for part in installations:
        points.append(np.array(part["position_m"], dtype=float))
        masses.append(part["mass_kg"] * part.get("quantity", 1))
    points, masses = np.array(points), np.array(masses)
    center = masses @ points / masses.sum()
    return float(masses.sum()), center, inertia_tensor(points, masses, center)


def estimate_inertia(mass_kg: float, center: np.ndarray, surfaces: list[Surface], bodies: list[Body], nose: np.ndarray, assumptions: list[str]) -> np.ndarray:
    """Spread the mass over wing, tail, body, motor and equipment; the battery balances the aircraft."""
    wing = next(s for s in surfaces if s.role == "main_wing")
    points, masses = [], []
    for surface in surfaces:
        share = WING_SHARE * (1.0 if surface is wing else TAIL_AREA_DENSITY_RATIO * surface.area / wing.area)
        spread, weights = surface_points(surface)
        points.extend(spread)
        masses.extend(weights * share * mass_kg)
    main_bodies = [b for b in bodies if b.role == "fuselage"]
    total_wetted = sum(b.wetted_area for b in main_bodies)
    for body in main_bodies:
        x = np.linspace(body.centers[0, 0], body.centers[-1, 0], 16)
        weights = np.interp(x, body.centers[:, 0], body.perimeter)
        weights /= weights.sum()
        spread = np.stack([np.interp(x, body.centers[:, 0], body.centers[:, axis]) for axis in range(3)], axis=1)
        points.extend(spread)
        masses.extend(weights * BODY_SHARE * mass_kg * body.wetted_area / total_wetted)
    points.append(nose)
    masses.append(MOTOR_SHARE * mass_kg)
    points.append(center)
    masses.append(EQUIPMENT_SHARE * mass_kg)
    battery_mass = mass_kg - sum(masses)
    moment = np.array(masses) @ np.array(points)[:, 0]
    battery_x = (center[0] * mass_kg - moment) / battery_mass
    body_end = max((b.centers[-1, 0] for b in main_bodies), default=nose[0] + 2 * (center[0] - nose[0]))
    placed = float(np.clip(battery_x, nose[0], body_end))
    if abs(placed - battery_x) > 0.005:
        assumptions.append("Der Soll-Schwerpunkt ist mit der geschätzten Massenverteilung allein über den Akku nicht erreichbar; er wird trotzdem verwendet")
    points.append(np.array([placed, 0.0, center[2]]))
    masses.append(battery_mass)
    tensor = inertia_tensor(np.array(points), np.array(masses), center)
    assumptions.append("Trägheitsmomente aus geschätzter Massenverteilung")
    return tensor
