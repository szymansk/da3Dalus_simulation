"""Compare lift and drag of the flight core with da3Dalus in the same flight states: same speed, same angle of attack.

uv run python -m importer.compare_lift_with_da3dalus <aircraft folder ...>
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

from .document import call_da3dalus, list_da3dalus_aircraft
from .flight_core import FlightCore

SEA_LEVEL_DENSITY = 1.225  # da3Dalus reckons in the standard atmosphere at 0 m
ANGLES_DEG = (-2, 0, 2, 4, 6, 8, 10, 12, 14, 16, 18)
NAMED = ["max-lift-coefficient", "angle-of-attack-stall", "stall-speed", "lift-curve-slope-best-glide", "zero-lift-angle-best-glide", "minimum-drag-speed"]


def compute(aircraft_id: str, quantities: list[str], values: dict[str, float] | None = None) -> dict[str, float]:
    answer = call_da3dalus("compute", {"aircraft_id": aircraft_id, "quantities": quantities, "values": values})["quantities"]
    result = {}
    for entry in answer:
        interval = entry.get("interval")
        result[entry["slug"]] = entry["value"] if entry.get("value") is not None else tuple(interval[k] for k in ("min", "max")) if interval else entry.get("error")
    return result


def lift_slope_per_rad(core: FlightCore, speed: float) -> tuple[float, float]:
    """Slope and zero-lift angle in degrees, from the line through 0 and 4 degrees."""
    low, high = (core.coefficients(speed, a, density=SEA_LEVEL_DENSITY)["CL"] for a in (0, 4))
    slope = (high - low) / 4
    return np.degrees(slope), -low / slope


def main() -> None:
    packages = Path(__file__).resolve().parent.parent / "game" / "aircraft"
    ids = {a["name"]: a["id"] for a in list_da3dalus_aircraft()}
    for folder in sys.argv[1:]:
        package = json.loads((packages / folder / "aircraft.json").read_text())
        # da3Dalus knows no landing gear.
        package["extra_drag_area_m2"] -= package["landing_gear_drag_area_m2"]
        core, area, aircraft_id = FlightCore(package), package["reference"]["area_m2"], ids[package["name"]]
        named = compute(aircraft_id, NAMED)
        stall_speed, glide_speed = named["stall-speed"], named["minimum-drag-speed"]
        lines = [f"\n{package['name']}  area {area:.4f} m2, mass {package['mass_kg']:.3f} kg"]
        sweep = [(core.coefficients(stall_speed, a, density=SEA_LEVEL_DENSITY)["CL"], a) for a in np.arange(4, 24, 0.5)]
        slope, zero_lift_angle = lift_slope_per_rad(core, glide_speed)
        lines.append(f"  simulation: CLmax {max(sweep)[0]:.3f} at {max(sweep)[1]:.1f} deg, slope {slope:.2f} 1/rad, zero lift at {zero_lift_angle:.2f} deg")
        lines.append(f"  da3Dalus:   {named}")
        for speed in (stall_speed, glide_speed):
            pressure = 0.5 * SEA_LEVEL_DENSITY * speed**2 * area
            for angle in ANGLES_DEG:
                theirs = compute(aircraft_id, ["lift-force", "drag-force"], {"angle-of-attack": angle, "flight-speed": speed})
                ours = core.coefficients(speed, angle, density=SEA_LEVEL_DENSITY)
                try:
                    lift, drag = (theirs[k] / pressure for k in ("lift-force", "drag-force"))
                except TypeError:
                    lines.append(f"  {speed:5.2f} m/s {angle:3d} deg  da3Dalus {theirs}")
                    continue
                lines.append(f"  {speed:5.2f} m/s {angle:3d} deg  CL {ours['CL']:6.3f} / {lift:6.3f}   CD {ours['CD']:.4f} / {drag:.4f}")
        print("\n".join(lines), flush=True)


if __name__ == "__main__":
    main()
