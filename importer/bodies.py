"""Fuselage bodies: outlines for the 3D model and segments for the aerodynamics."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

import numpy as np

OUTLINE_POINTS = 40


@dataclass
class Body:
    name: str
    role: str
    mirrored: bool
    centers: np.ndarray  # n x 3
    half_width: np.ndarray
    half_height: np.ndarray
    outlines: np.ndarray  # n x points x 2, [y, z] relative to the centre, counter-clockwise from behind

    @property
    def section_area(self) -> np.ndarray:
        y, z = self.outlines[:, :, 0], self.outlines[:, :, 1]
        return 0.5 * np.abs(np.sum(y * np.roll(z, -1, axis=1) - np.roll(y, -1, axis=1) * z, axis=1))

    @property
    def perimeter(self) -> np.ndarray:
        return np.sum(np.linalg.norm(np.roll(self.outlines, -1, axis=1) - self.outlines, axis=2), axis=1)

    @property
    def wetted_area(self) -> float:
        return float(np.trapezoid(self.perimeter, self.centers[:, 0]))


def superellipse_outline(a: float, b: float, n: float, n_lower: float | None) -> np.ndarray:
    t = np.linspace(-np.pi / 2, 1.5 * np.pi, OUTLINE_POINTS, endpoint=False)
    exponent = np.where(np.sin(t) >= 0, n, n_lower if n_lower else n)
    exponent = np.maximum(exponent, 0.5)
    y = a * np.sign(np.cos(t)) * np.abs(np.cos(t)) ** (2 / exponent)
    z = b * np.sign(np.sin(t)) * np.abs(np.sin(t)) ** (2 / exponent)
    return np.stack([y, z], axis=1)


def _resample(contour: np.ndarray) -> np.ndarray:
    closed = np.vstack([contour, contour[:1]])
    steps = np.linalg.norm(np.diff(closed, axis=0), axis=1)
    distance = np.concatenate([[0.0], np.cumsum(steps)])
    if distance[-1] == 0:
        return np.repeat(contour[:1], OUTLINE_POINTS, axis=0)
    targets = np.linspace(0, distance[-1], OUTLINE_POINTS, endpoint=False)
    return np.stack([np.interp(targets, distance, closed[:, axis]) for axis in range(2)], axis=1)


def read_bodies(document: dict[str, Any]) -> list[Body]:
    bodies = []
    for name, source in (document.get("fuselages") or {}).items():
        sections = sorted(source["x_secs"], key=lambda s: s["xyz"][0])
        if len(sections) < 2:
            continue
        use_contour = all(s.get("contour") for s in sections)
        outlines = [
            _resample(np.array(s["contour"], dtype=float)) if use_contour
            else superellipse_outline(s["a"], s["b"], s.get("n") or 2.0, s.get("n_lower"))
            for s in sections
        ]
        for mirrored in (False, True) if source.get("symmetric") else (False,):
            flip = np.array([1.0, -1.0 if mirrored else 1.0, 1.0])
            shape = np.array(outlines)
            if mirrored:
                shape = shape[:, ::-1] * np.array([-1.0, 1.0])
            bodies.append(
                Body(
                    name=f"{name} (mirror)" if mirrored else name,
                    role=source.get("role") or "fuselage",
                    mirrored=mirrored,
                    centers=np.array([s["xyz"] for s in sections], dtype=float) * flip,
                    half_width=np.array([s["a"] for s in sections], dtype=float),
                    half_height=np.array([s["b"] for s in sections], dtype=float),
                    outlines=shape,
                )
            )
    return bodies


def aerodynamic_segments(body: Body, count: int = 14) -> list[dict[str, Any]]:
    """Cut a body into segments of equal length. Areas refer to the cross-section normal to x."""
    x = body.centers[:, 0]
    edges = np.linspace(x[0], x[-1], count + 1)
    area = np.interp(edges, x, body.section_area)
    perimeter = np.interp(edges, x, body.perimeter)
    width = 2 * np.interp(edges, x, body.half_width)
    height = 2 * np.interp(edges, x, body.half_height)
    centers = np.stack([np.interp(edges, x, body.centers[:, axis]) for axis in range(3)], axis=1)
    # Potential flow lift is counted up to x0, then the cross-flow separates (Hopkins, NACA RM A51C14,
    # quoted from memory, not checked in the original): x0 / l = 0.378 + 0.527 x1 / l.
    length = edges[-1] - edges[0]
    steepest = edges[np.argmin(np.diff(area))] if np.any(np.diff(area) < 0) else edges[-1]
    separation = edges[0] + length * (0.378 + 0.527 * (steepest - edges[0]) / length)
    segments = []
    for i in range(count):
        middle = 0.5 * (edges[i] + edges[i + 1])
        step = edges[i + 1] - edges[i]
        segments.append(
            {
                "center": 0.5 * (centers[i] + centers[i + 1]),
                "length_m": step,
                "area_front_m2": area[i],
                "area_rear_m2": area[i + 1],
                "width_m": 0.5 * (width[i] + width[i + 1]),
                "height_m": 0.5 * (height[i] + height[i + 1]),
                "wetted_area_m2": 0.5 * (perimeter[i] + perimeter[i + 1]) * step,
                "potential_flow_share": 1.0 if middle < separation else 0.0,
            }
        )
    return segments
