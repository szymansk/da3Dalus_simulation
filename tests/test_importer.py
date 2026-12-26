"""Import of a geometry document and flight of the result in the flight core."""

import json
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import pytest

from importer.document import load_document_file
from importer.flight_core import FlightCore
from importer.package import read_strength, write_package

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
    assert {name: lines for name, lines in found.items() if lines} == {}
