"""Compare sideslip behaviour of the flight core with AeroSandbox's vortex lattice method.

uv run python -m importer.compare_with_vortex_lattice <document.airplane.json ...>
"""

from __future__ import annotations

import copy
import sys
from pathlib import Path
from typing import Any

import aerosandbox as asb
import numpy as np

from .document import load_document_file
from .flight_core import FlightCore
from .package import build_package

SIDESLIP_DEG = 3


def to_airfoil(airfoil: Any) -> asb.Airfoil:
    if isinstance(airfoil, str):
        return asb.Airfoil(airfoil)
    return asb.Airfoil(airfoil.get("name", "section"), coordinates=np.array(airfoil["coordinates"]))


def main() -> None:
    for path in map(Path, sys.argv[1:]):
        document = load_document_file(path)
        package = build_package(copy.deepcopy(document))[0]
        package["body_segments"] = []  # the vortex lattice holds no fuselage
        core, speed, reference = FlightCore(package), package["cruise_speed_m_s"], package["reference"]
        wings = [
            asb.Wing(name=name, symmetric=wing.get("symmetric", True), xsecs=[
                asb.WingXSec(xyz_le=x["xyz_le"], chord=x["chord"], twist=x.get("twist", 0), airfoil=to_airfoil(x["airfoil"])) for x in wing["x_secs"]
            ])
            for name, wing in document["wings"].items()
        ]
        airplane = asb.Airplane(xyz_ref=package["center_of_gravity_document_m"], wings=wings, s_ref=reference["area_m2"], c_ref=reference["chord_m"], b_ref=reference["span_m"])
        for alpha in (0, 3, 6):
            lattice = [asb.VortexLatticeMethod(airplane, asb.OperatingPoint(velocity=speed, alpha=alpha, beta=b), spanwise_resolution=6, chordwise_resolution=4).run() for b in (SIDESLIP_DEG, -SIDESLIP_DEG)]
            strips = [core.coefficients(speed, alpha, b) for b in (SIDESLIP_DEG, -SIDESLIP_DEG)]
            for label, (right, left) in (("vortex lattice", lattice), ("flight core", strips)):
                step = 2 * np.radians(SIDESLIP_DEG)
                print(f"{package['name']:18s} alpha {alpha}  {label:14s} CL {float(np.squeeze(right['CL'])):.3f}  yaw {float(np.squeeze(right['Cn'] - left['Cn'])) / step:+.4f}  roll {float(np.squeeze(right['Cl'] - left['Cl'])) / step:+.4f} 1/rad")


if __name__ == "__main__":
    main()
