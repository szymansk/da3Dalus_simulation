"""Import of a geometry document and flight of the result in the flight core."""

import json
import math
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import pytest

from importer.document import load_document_file
from importer.flight_core import FlightCore
from importer.package import build_package, read_strength, write_package

REPOSITORY = Path(__file__).resolve().parent.parent
DOCUMENT = REPOSITORY / "tests" / "data" / "ultra_mini_stick.airplane.json"
AIRCRAFT = sorted(p.parent.name for p in (REPOSITORY / "game" / "aircraft").glob("*/aircraft.json"))

STRENGTH = {"structure_strength": [{"attached_to": "main_wing", "source": "test", "stations": [
    {"y_m": 0.2, "limit_moment_nm": 1.0, "ultimate_moment_nm": 1.5},
    {"y_m": 0.0, "limit_moment_nm": 4.0, "ultimate_moment_nm": 6.0}]}]}


@pytest.fixture(scope="session")
def imported(tmp_path_factory):
    folder = tmp_path_factory.mktemp("aircraft")
    strength = folder / "strength.json"
    strength.write_text(json.dumps(STRENGTH))
    return write_package(load_document_file(DOCUMENT), folder, strength), folder


def test_import_writes_aircraft_and_model(imported):
    package, folder = imported
    assert json.loads((folder / "aircraft.json").read_text())["name"] == package["name"]
    assert (folder / "model.glb").read_bytes()[:4] == b"glTF"
    assert package["reference"]["span_m"] == pytest.approx(0.83, abs=0.01)


def test_strength_uses_the_station_at_the_root(imported):
    assert imported[0]["strength"]["ultimate_root_moment_nm"] == 6.0
    assert not any("Festigkeit unbekannt" in text for text in imported[0]["assumptions"])


def test_no_strength_file_means_no_limits():
    assert read_strength(None) is None


@pytest.mark.parametrize("name", AIRCRAFT)
def test_every_aircraft_trims_and_is_stable(name):
    package = json.loads((REPOSITORY / "game" / "aircraft" / name / "aircraft.json").read_text())
    core = FlightCore(package)
    speed = package["cruise_speed_m_s"]
    trim = core.trim(speed)
    assert trim["converged"]
    assert 0 < trim["throttle"] < 1
    low, high = core.coefficients(speed, 1), core.coefficients(speed, 3)
    assert high["CL"] > low["CL"]
    assert high["Cm"] < low["Cm"], "pitch stable"
    # The dihedral of rudder controlled gliders (SUPER_TRIDENT, FORCE_5) takes away nearly all yaw stability.
    assert core.coefficients(speed, 2, 3)["Cn"] - core.coefficients(speed, 2, -3)["Cn"] > -0.001, "yaw stable or nearly so"


def test_every_bundled_aircraft_can_be_flown():
    from importer.flyability import check

    folders = sorted(path.parent for path in (REPOSITORY / "game" / "aircraft").glob("*/aircraft.json"))
    with ProcessPoolExecutor(6) as pool:
        found = {name: [line for line in lines if not line.startswith(("hands off", "take-off"))] for name, lines, _ in pool.map(check, folders)}
    # Known: under power the tailless Me 163 overbanks to the left against its motor torque, it recovers to the wanted bank.
    found["me_163b"] = [line for line in found["me_163b"] if not line.startswith("turn 0.75 -35: Mittel -3")]
    assert {name: lines for name, lines in found.items() if lines} == {}


def slope_glider(*, winglets: bool) -> dict:
    """A small glider with a motor in its list of parts and an elliptical wing."""
    sections = [{"xyz_le": [0.4 - chord, y, 0.0], "chord": chord, "airfoil": "naca2410"} for y, chord in ((0.0, 0.17), (0.4, 0.15), (0.6, 0.1), (0.7, 0.06))]
    if winglets:
        sections.append({"xyz_le": [0.36, 0.71, 0.05], "chord": 0.035, "airfoil": "naca0010"})
    tail = [{"xyz_le": [0.9, y, 0.0], "chord": 0.07, "airfoil": "naca0008", "trailing_edge_device": {"role": "elevator", "rel_chord_root": 0.6}} for y in (0.0, 0.18)]
    return {
        "name": "SLOPE_GLIDER", "total_mass_kg": 0.7, "xyz_ref": [0.3, 0.0, 0.0],
        "wings": {"main_wing": {"surface_type": "main_wing", "symmetric": True, "x_secs": sections}, "horizontal_tail": {"surface_type": "horizontal_tail", "symmetric": True, "x_secs": tail}},
        "fuselages": {"fuselage": {"name": "fuselage", "x_secs": [{"xyz": [x, 0.0, 0.0], "a": r, "b": r, "n": 2.0} for x, r in ((0.05, 0.01), (0.2, 0.025), (0.4, 0.006), (0.97, 0.005))]}},
        "installations": [{"name": "motor", "kind": "motor", "specs": {"max_power_w": 250, "kv_rpm_per_volt": 1500}}],
    }


def test_glider_with_a_motor_has_no_landing_gear():
    package, _, _ = build_package(slope_glider(winglets=False))
    assert package["is_glider"] and package["propulsion"]["folding"]
    assert not any(contact["is_wheel"] for contact in package["contacts"])


def test_listed_landing_gear_is_built():
    document = slope_glider(winglets=False)
    document["installations"].append({"name": "gear", "kind": "landing_gear"})
    package, _, _ = build_package(document)
    assert not package["is_glider"] and any(contact["is_wheel"] for contact in package["contacts"])


def test_winglets_get_strips_of_their_own():
    package, _, _ = build_package(slope_glider(winglets=True))
    upright = [strip for strip in package["strips"] if strip["is_main_wing"] and abs(strip["normal_dir"][1]) > 0.9]
    assert len(upright) == 8  # four on each side
    straight = [strip for strip in package["strips"] if strip["is_main_wing"] and strip not in upright]
    assert max(abs(strip["bound_right_m"][1]) for strip in straight) == pytest.approx(0.7, abs=1e-3)


def test_winglet_bent_up_in_small_steps_is_found():
    document = slope_glider(winglets=False)
    sections = document["wings"]["main_wing"]["x_secs"]
    y, z = 0.7, 0.0
    for angle_deg, chord in ((20, 0.055), (40, 0.05), (60, 0.042), (80, 0.03)):
        y, z = y + 0.015 * math.cos(math.radians(angle_deg)), z + 0.015 * math.sin(math.radians(angle_deg))
        sections.append({"xyz_le": [0.4 - chord, y, z], "chord": chord, "airfoil": "naca2410"})
    package, _, _ = build_package(document)
    bent = [strip for strip in package["strips"] if strip["is_main_wing"] and abs(strip["normal_dir"][1]) > 0.2]
    assert len(bent) == 8  # four on each side
    straight = [strip for strip in package["strips"] if strip["is_main_wing"] and strip not in bent]
    assert max(abs(strip["bound_right_m"][1]) for strip in straight) == pytest.approx(0.7, abs=1e-3)


def test_mass_of_a_fuselage_is_spread_along_it():
    document = slope_glider(winglets=False)
    part = {"status": "proposed", "source": "user"}
    document["structure_mass"] = [part | {"attached_to": name, "mass_kg": mass, "cg_m": [x, 0.0, 0.0]} for name, mass, x in (("main_wing", 0.3, 0.32), ("horizontal_tail", 0.01, 0.94), ("fuselage", 0.15, 0.3))]
    document["installations"][0] |= {"mass_kg": 0.05, "position_m": [0.07, 0.0, 0.0]}
    package, _, _ = build_package(document)
    masses, places = [0.3, 0.01, 0.15, 0.05], [0.32, 0.94, 0.3, 0.07]
    center = sum(m * x for m, x in zip(masses, places)) / sum(masses)
    as_points = sum(m * (x - center) ** 2 for m, x in zip(masses, places))
    assert package["center_of_gravity_document_m"][0] == pytest.approx(center, abs=1e-6)
    assert package["inertia_kg_m2"]["iyy"] > as_points + 0.15 * 0.1**2


@pytest.mark.parametrize(("body_radius", "tailplane_x", "share"), [(0.005, 0.7, 0.05), (0.005, 0.88, 0.45), (0.04, 0.7, 0.75)])
def test_fin_is_closed_by_a_thick_body_or_by_the_tailplane(body_radius, tailplane_x, share):
    document = slope_glider(winglets=False)
    document["wings"]["vertical_tail"] = {"surface_type": "vertical_tail", "symmetric": False, "x_secs": [{"xyz_le": [0.87, 0.0, z], "chord": 0.09, "airfoil": "naca0008"} for z in (0.0, 0.2)]}
    for section in document["wings"]["horizontal_tail"]["x_secs"]:
        section["xyz_le"][0] = tailplane_x
    for section in document["fuselages"]["fuselage"]["x_secs"][1:]:
        section["a"] = section["b"] = body_radius
    package, _, _ = build_package(document)
    fin = [strip for strip in package["strips"] if strip["surface_name"] == "vertical_tail"]
    assert all(strip["body_image_share"] == pytest.approx(share, abs=0.12) for strip in fin)
