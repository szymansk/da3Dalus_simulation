"""Airfoil contours and section polars (NeuralFoil through AeroSandbox)."""

from __future__ import annotations

import json
from functools import lru_cache
from typing import Any

import aerosandbox as asb
import numpy as np

ALPHA_GRID_DEG = np.unique(
    np.concatenate([np.arange(-180, -30, 7.5), np.arange(-30, -14, 2.0), np.arange(-14, 18.01, 1.0), np.arange(20, 31, 2.0), np.arange(37.5, 180.1, 7.5)])
)
# Close together from 45000 to 180000, where laminar separation makes the maximum lift jump.
REYNOLDS_GRID = np.array([1.5e4, 3e4, 4.5e4, 6e4, 7e4, 8e4, 1e5, 1.3e5, 1.8e5, 2.5e5, 5e5, 1.2e6])


def airfoil_key(airfoil: Any) -> str:
    return airfoil if isinstance(airfoil, str) else json.dumps(airfoil["coordinates"])


@lru_cache(maxsize=512)
def make_airfoil(key: str) -> asb.Airfoil:
    if key.startswith("["):
        return asb.Airfoil(name="document", coordinates=np.array(json.loads(key)))
    return asb.Airfoil(key.lower())


@lru_cache(maxsize=512)
def _kulfan(key: str) -> asb.KulfanAirfoil:
    return make_airfoil(key).normalize().to_kulfan_airfoil()


@lru_cache(maxsize=512)
def contour_heights(key: str, stations: tuple[float, ...]) -> tuple[np.ndarray, np.ndarray]:
    """Upper and lower contour heights at chord stations 0..1."""
    coordinates = np.asarray(make_airfoil(key).coordinates, dtype=float)
    nose = int(np.argmin(coordinates[:, 0]))
    upper, lower = coordinates[: nose + 1][::-1], coordinates[nose:]
    x = np.array(stations)
    heights = []
    for side in (upper, lower):
        order = np.argsort(side[:, 0], kind="stable")
        heights.append(np.interp(x, side[order, 0], side[order, 1]))
    if np.mean(heights[0]) < np.mean(heights[1]):
        heights.reverse()
    return heights[0], heights[1]


@lru_cache(maxsize=512)
def section_polar(key: str, hinge: float | None, max_down_deg: float, max_up_deg: float) -> dict[str, Any]:
    """Coefficients over deflection, Reynolds number and angle of attack for one section."""
    if hinge is None or (max_down_deg == 0 and max_up_deg == 0):
        deflections = np.array([0.0])
    else:
        deflections = np.unique(np.concatenate([np.linspace(-max_up_deg, 0, 4), np.linspace(0, max_down_deg, 4)]))
    d, r, a = np.meshgrid(deflections, REYNOLDS_GRID, ALPHA_GRID_DEG, indexing="ij")
    cl, cd, cm = (np.empty(d.shape) for _ in range(3))
    for index, deflection in enumerate(deflections):
        surfaces = [] if hinge is None or deflection == 0 else [asb.ControlSurface(deflection=float(deflection), hinge_point=float(hinge))]
        aero = _kulfan(key).get_aero_from_neuralfoil(
            alpha=a[index].ravel(), Re=r[index].ravel(), mach=0.0, model_size="medium", control_surfaces=surfaces
        )
        cl[index], cd[index], cm[index] = (np.asarray(aero[k]).reshape(a[index].shape) for k in ("CL", "CD", "CM"))
    return {
        "alpha_deg": ALPHA_GRID_DEG.tolist(),
        "reynolds": REYNOLDS_GRID.tolist(),
        "deflection_deg": deflections.tolist(),
        "cl": np.round(cl, 5).ravel().tolist(),
        "cd": np.round(cd, 6).ravel().tolist(),
        "cm": np.round(cm, 5).ravel().tolist(),
    }
