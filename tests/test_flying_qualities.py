"""Natural motions about level flight, linearised and flown."""

import copy
from pathlib import Path

import pytest

from importer.document import load_document_file
from importer.flying_qualities import evaluate, key_figures, with_inertia
from importer.package import build_package

DOCUMENT = Path(__file__).resolve().parent / "data" / "ultra_mini_stick.airplane.json"


@pytest.fixture(scope="module")
def package():
    return build_package(copy.deepcopy(load_document_file(DOCUMENT)))[0]


def test_linear_and_flown_dutch_roll_agree(package):
    result = evaluate(package)
    linear, flown = result["linear"]["dutch_roll"], result["rudder_doublet"]
    assert flown["period_s"] == pytest.approx(linear["period_s"], rel=0.12)
    assert flown["damping_ratio"] == pytest.approx(linear["damping_ratio"], abs=0.06)
    assert flown["fit_error"] < 0.05


def test_yaw_inertia_lengthens_the_dutch_roll(package):
    inertia = package["inertia_kg_m2"]
    heavy = with_inertia(package, inertia["ixx"], inertia["iyy"], 1.3 * inertia["izz"], -inertia["ixz"])
    ratio = evaluate(heavy)["linear"]["dutch_roll"]["period_s"] / evaluate(package)["linear"]["dutch_roll"]["period_s"]
    assert 1.05 < ratio < 1.3**0.5 + 0.02


def test_flown_manoeuvres_give_plausible_values(package):
    result = evaluate(package)
    assert 0.05 < result["elevator_step"]["load_factor_per_degree_of_angle_of_attack"] < 0.4
    assert 3 < result["trim"]["static_load_factor_per_alpha_g_rad"] < 20
    gentle, full = result["aileron_steps"]
    assert full["largest_roll_rate_deg_s"] > 2 * gentle["largest_roll_rate_deg_s"]
    assert result["dive_test"]["behaviour"] == "pulls out"


def test_key_figures_carry_their_origin(package):
    record = key_figures(package, evaluate(package), "abc")
    figures = {figure["name"]: figure for figure in record["figures"]}
    assert record["geometry_sha256"] == "abc"
    assert {figure["scenario"] for figure in record["figures"]} >= {"S1", "S2", "S4", "S5", "S7", "S12"}
    assert figures["dutch_roll_damping_ratio"]["confidence"] == "not_confirmed"
    assert all(figure["unit"] and figure["core_version"] and figure["conditions"]["mass_kg"] > 0 for figure in record["figures"])


def test_full_elevator_turns_the_nose_and_names_its_deflection(package):
    figures = {figure["name"]: figure for figure in key_figures(package, evaluate(package))["figures"]}
    pull, push = figures["full_pull_pitch_acceleration"], figures["full_push_pitch_acceleration"]
    assert pull["value"] > 0 > push["value"]
    # Trailing edge down is positive, so a pull moves a tailplane's elevator the other way.
    assert pull["conditions"]["elevator_deflection_deg"] < 0 < push["conditions"]["elevator_deflection_deg"]
    assert pull["sensitivity"]["inertia_plus_30_percent"] == pytest.approx(pull["value"] / 1.3, rel=0.02)
