"""Compare the flight core with the calculation core of da3Dalus. Both read the same document."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np

from .document import call_da3dalus, list_da3dalus_aircraft
from .flight_core import FlightCore

QUANTITIES = ["stall-speed", "neutral-point", "max-lift-coefficient", "max-lift-to-drag-ratio", "minimum-drag-speed", "zero-lift-drag-coefficient", "weathercock-stability-md"]


def simulated_values(package: dict) -> dict[str, float]:
    # da3Dalus knows no landing gear, so its drag is left out of the comparison.
    package = package | {"extra_drag_area_m2": package["extra_drag_area_m2"] - package["landing_gear_drag_area_m2"]}
    core = FlightCore(package)
    speed, chord = package["cruise_speed_m_s"], package["reference"]["chord_m"]
    sweep = [core.coefficients(0.75 * speed, a) for a in np.arange(0, 21, 1.0)]
    max_lift = max(c["CL"] for c in sweep)
    low, high = core.coefficients(speed, 1), core.coefficients(speed, 3)
    margin = -(high["Cm"] - low["Cm"]) / (high["CL"] - low["CL"])
    weight = package["mass_kg"] * 9.80665
    density = 101325 / (287.05287 * 293.15)
    glide = []
    for v in np.linspace(0.75, 2.2, 16) * speed:
        trim = core.trim(v)
        if trim["converged"]:
            glide.append((weight / trim["thrust"], v))
    best = max(glide)
    return {
        "stall-speed": float(np.sqrt(2 * weight / (density * package["reference"]["area_m2"] * max_lift))),
        "neutral-point": package["center_of_gravity_document_m"][0] + margin * chord,
        "max-lift-coefficient": max_lift, "max-lift-to-drag-ratio": best[0], "minimum-drag-speed": best[1],
        "zero-lift-drag-coefficient": min(c["CD"] for c in [core.coefficients(1.5 * speed, a) for a in np.arange(-5, 4, 0.5)]),
        "weathercock-stability-md": (core.coefficients(speed, 2, 3)["Cn"] - core.coefficients(speed, 2, -3)["Cn"]) / np.radians(6),
    }


def main() -> None:
    packages = Path(__file__).resolve().parent.parent / "game" / "aircraft"
    ids = {a["name"]: a["id"] for a in list_da3dalus_aircraft()}
    for folder in sys.argv[1:]:
        package = json.loads((packages / folder / "aircraft.json").read_text())
        simulated = simulated_values(package)
        answer = call_da3dalus("compute", {"aircraft_id": ids[package["name"]], "quantities": QUANTITIES})["quantities"]
        print(f"\n{package['name']}  (chord {package['reference']['chord_m']:.3f} m)")
        entries = answer.items() if isinstance(answer, dict) else [(a["slug"], a) for a in answer]
        for slug, entry in entries:
            interval = entry.get("interval") or entry.get("range") or {}
            text = f"{entry['value']:.4g}" if entry.get("value") is not None else f"{interval['min']:.4g} .. {interval['max']:.4g}" if interval else entry.get("status")
            print(f"  {slug:28s} simulation {simulated[slug]:8.4g}   da3Dalus {text} {entry.get('unit')}")


if __name__ == "__main__":
    main()
