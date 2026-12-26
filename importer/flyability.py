"""Can a person fly this aircraft? A simple pilot with a reaction delay tries every phase of a flight.

uv run python -m importer.flyability game/aircraft/*
"""

from __future__ import annotations

import argparse
import json
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from typing import Any

import numpy as np

from .flight_core import FlightCore
from .flying_qualities import STEP_S, attitude, heading_deg, steady_roll_rate

REACTION_S = 0.15
WIND_M_S = 3.0


def fly(package: dict[str, Any], start: str, throttle: float, wanted_bank_deg: float = 0.0, wanted_pitch_deg: float = 0.0, seconds: float = 10.0, hands_off: bool = False, gentle: float = 1.0) -> dict[str, float]:
    core = FlightCore(package)
    speed = package["cruise_speed_m_s"]
    trim = core.trim(speed)
    core.set_trim(0, trim["elevator"] if trim["converged"] else 0.0, 0)
    core.set_weather(WIND_M_S if start != "ground" else 0.0, 0, 0.5, 0)
    has_ailerons = any(strip["mix"].get("aileron") for strip in package["strips"])
    if start == "ground":
        core.place_on_ground()
    else:
        core.launch(100, speed if start == "air" else 0.8 * speed)
    # A person moves the stick less on an aircraft that rolls fast.
    calm = min(1.0, 180 / max(1.0, steady_roll_rate(core, speed)["roll_rate_deg_s"])) if has_ailerons else 1.0
    seen: list[tuple[float, float, float, float, float]] = []
    banks, sticks, downs, headings, airborne_after = [], [], [], [], None
    delay = int(REACTION_S / STEP_S)
    commands = (0.0, 0.0, 0.0)
    held, held_pitch = 0.0, 0.0  # a person keeps the stick where it holds the wings level
    for i in range(int(seconds / STEP_S)):
        state = core.step(STEP_S, aileron=commands[0], elevator=commands[1], rudder=commands[2], throttle=throttle * (min(1.0, i * STEP_S / 2) if start == "ground" else 1.0))
        pitch, bank = attitude(state)
        heading = heading_deg(state)
        seen.append((pitch, bank, heading, state["p"], state["q"]))
        banks.append(bank)
        downs.append(state["down"])
        if airborne_after is None:
            headings.append(heading)
        if airborne_after is None and not state["on_ground"]:
            airborne_after = i * STEP_S
        if state["crashed"]:
            break
        if hands_off:
            continue
        pitch, bank, heading, roll_rate, pitch_rate = seen[max(0, i - delay)]
        held = float(np.clip(held + STEP_S * calm * 0.02 * np.clip(wanted_bank_deg - bank, -20, 20), -0.8, 0.8))
        turn = np.clip(calm * (0.012 * (wanted_bank_deg - bank) - 0.05 * roll_rate) + held, -1, 1)
        rudder = float(turn) if not has_ailerons else 0.005 * wanted_bank_deg
        if start == "ground" and state["on_ground"]:
            rudder = float(np.clip(-0.05 * heading - 0.3 * state["r"], -1, 1))
        held_pitch = float(np.clip(held_pitch + STEP_S * 0.015 * np.clip(wanted_pitch_deg - pitch, -20, 20), -0.8, 0.8))
        up = np.clip(gentle * (0.02 * (wanted_pitch_deg - pitch) - 0.06 * pitch_rate) + held_pitch + 0.003 * abs(bank), -1, 1)
        commands = (float(turn), float(up), rudder)
        sticks.append(abs(commands[0] if has_ailerons else commands[2]))
    late = np.array(banks[int(3 / STEP_S):] or banks)
    return {
        "bank_deg": float(np.mean(late)), "largest_bank_deg": float(np.abs(banks).max()), "stick": float(np.mean(sticks[int(3 / STEP_S):] or [0])),
        "height_change_m": float(downs[0] - downs[-1]), "largest_heading_deg": float(np.abs(headings or [0]).max()), "airborne_after_s": airborne_after if airborne_after is not None else np.inf,
        "crashed": float(bool(state["crashed"])),
    }


def fly_best(package: dict[str, Any], *arguments: Any, **options: Any) -> dict[str, float]:
    """People get used to an aircraft: the better of a firm and a gentle hand on the elevator counts."""
    return min((fly(package, *arguments, gentle=gentle, **options) for gentle in (1.0, 0.4)), key=lambda r: r["crashed"] * 1000 + r["largest_bank_deg"])


def judge(package: dict[str, Any]) -> dict[str, Any]:
    is_glider, has_wheels = package["is_glider"], any(contact["is_wheel"] for contact in package["contacts"])
    results = {"hands off": fly(package, "air", FlightCore(package).trim(package["cruise_speed_m_s"])["throttle"], seconds=5, hands_off=True)}
    results["glide"] = fly_best(package, "air", 0.0, wanted_pitch_deg=-5)
    for throttle in (0.5, 0.75, 1.0):
        results[f"level {throttle}"] = fly_best(package, "air", throttle, wanted_pitch_deg=10 * throttle)
    for throttle in ((0.0,) if is_glider else ()) + (0.5, 0.75):
        for bank in (-35.0, 35.0):
            results[f"turn {throttle} {bank:+.0f}"] = fly_best(package, "air", throttle, bank, 0 if throttle else -4, seconds=9)
    results["hand launch"] = fly_best(package, "hand", 1.0, wanted_pitch_deg=12, seconds=6)
    if has_wheels:
        tries = [fly(package, "ground", throttle, wanted_pitch_deg=8, seconds=10) for throttle in (1.0, 0.7)]
        results["take-off"] = min(tries, key=lambda r: (r["crashed"], r["airborne_after_s"] > 8, r["largest_bank_deg"] + r["largest_heading_deg"]))
    return results


def complaints(results: dict[str, Any]) -> list[str]:
    found = []
    for name, r in results.items():
        if name == "hands off":
            if r["largest_bank_deg"] > 60:
                found.append(f"{name}: {r['largest_bank_deg']:.0f}° Querlage in 5 s")
        elif name == "take-off":
            if r["crashed"] or r["airborne_after_s"] > 8 or r["largest_heading_deg"] > 45 or r["largest_bank_deg"] > 75:
                found.append(f"{name}: abgehoben nach {r['airborne_after_s']:.1f} s, Kurs am Boden {r['largest_heading_deg']:.0f}°, größte Querlage {r['largest_bank_deg']:.0f}°, Absturz {bool(r['crashed'])}")
        elif name.startswith("turn"):
            wanted = float(name.split()[-1])
            if r["bank_deg"] * np.sign(wanted) < 15 or r["largest_bank_deg"] > 100 or r["crashed"]:
                found.append(f"{name}: Mittel {r['bank_deg']:.0f}°, größte {r['largest_bank_deg']:.0f}°")
        elif abs(r["bank_deg"]) > 20 or r["largest_bank_deg"] > 70 or r["crashed"]:
            found.append(f"{name}: Mittel {r['bank_deg']:.0f}°, größte {r['largest_bank_deg']:.0f}°, Knüppel {r['stick']:.2f}")
    return found


def check(folder: Path) -> tuple[str, list[str], dict[str, Any]]:
    results = judge(json.loads((folder / "aircraft.json").read_text(encoding="utf-8")))
    return folder.name, complaints(results), results


def main() -> None:
    parser = argparse.ArgumentParser(prog="flyability", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folders", type=Path, nargs="+")
    with ProcessPoolExecutor(6) as pool:
        for name, found, _ in pool.map(check, parser.parse_args().folders):
            print(f"{'ok   ' if not found else 'CHECK'} {name}" + "".join(f"\n        {line}" for line in found))


if __name__ == "__main__":
    main()
