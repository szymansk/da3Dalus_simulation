"""Flying qualities without a picture: natural motions about trimmed level flight and flown manoeuvres, as JSON.

uv run python -m importer.flying_qualities <document.airplane.json> [--inertia ixx iyy izz ixz] [--speed m/s]

The motions come twice: from the linearised steady loads and from the full flight core in the time domain.
The inertia is given in kg m^2 about the centre of gravity as tensor entries; the four values are the
same in the document frame (x aft, z up) and in body axes (x forward, z down).
"""

from __future__ import annotations

import argparse
import copy
import json
from pathlib import Path
from typing import Any

import numpy as np
from scipy.optimize import least_squares

from .document import load_document_file
from .flight_core import FlightCore
from .package import GRAVITY, build_package

STEP_S = 0.005
DOUBLET_HALF_S, DOUBLET_RUDDER = 0.25, 0.4


def with_inertia(package: dict[str, Any], ixx: float, iyy: float, izz: float, ixz_entry: float) -> dict[str, Any]:
    """The package holds the product of inertia, the tensor entry has the opposite sign."""
    return package | {"inertia_kg_m2": {"ixx": ixx, "iyy": iyy, "izz": izz, "ixz": -ixz_entry}}


def describe(eigenvalue: complex) -> dict[str, float]:
    rate, frequency = eigenvalue.real, abs(eigenvalue)
    if abs(eigenvalue.imag) < 1e-6:
        return {"time_constant_s": -1 / rate} if rate < 0 else {"time_to_double_s": np.log(2) / rate}
    return {"frequency_rad_s": frequency, "period_s": 2 * np.pi / abs(eigenvalue.imag), "damping_ratio": -rate / frequency}


def linear_modes(core: FlightCore, speed: float) -> dict[str, Any]:
    """Eigenvalues of the motion about trimmed level flight; thrust stays constant, no unsteady flow."""
    package, trim = core.aircraft, core.trim(speed)
    if not trim["converged"]:
        raise ValueError(f"no level flight at {speed:.1f} m/s")
    mass, inertia = package["mass_kg"], package["inertia_kg_m2"]
    pitch = np.radians(trim["alpha_deg"])

    def loads(u: float, v: float, w: float, rates: np.ndarray) -> np.ndarray:
        airspeed = np.sqrt(u * u + v * v + w * w)
        # steady_loads takes the angle of attack in the plane of symmetry and the sideslip against it.
        return core.steady_loads(airspeed, np.degrees(np.arctan2(w, u)), np.degrees(np.arcsin(v / airspeed)), rates, elevator=trim["elevator"])

    base = np.array([speed * np.cos(pitch), 0, speed * np.sin(pitch), 0, 0, 0])
    steps = np.array([0.02 * speed] * 3 + [0.05 * speed / package["reference"]["span_m"]] * 3)
    slopes = np.stack([(loads(*(base + d)[:3], (base + d)[3:]) - loads(*(base - d)[:3], (base - d)[3:])) / (2 * step) for step, d in zip(steps, np.diag(steps))], axis=1)

    u, w, g = base[0], base[2], GRAVITY
    longitudinal = np.zeros((4, 4))  # u, w, q, pitch
    longitudinal[0, :3] = slopes[0, [0, 2, 4]] / mass
    longitudinal[1, :3] = slopes[2, [0, 2, 4]] / mass
    longitudinal[2, :3] = slopes[4, [0, 2, 4]] / inertia["iyy"]
    longitudinal[0, 2] -= w
    longitudinal[1, 2] += u
    longitudinal[0, 3], longitudinal[1, 3], longitudinal[3, 2] = -g * np.cos(pitch), -g * np.sin(pitch), 1
    lateral = np.zeros((4, 4))  # v, p, r, bank
    lateral[0, :3] = slopes[1, [1, 3, 5]] / mass
    lateral[0, 1] += w
    lateral[0, 2] -= u
    lateral[0, 3] = g * np.cos(pitch)
    tensor = np.array([[inertia["ixx"], -inertia["ixz"]], [-inertia["ixz"], inertia["izz"]]])
    lateral[1:3, :3] = np.linalg.solve(tensor, slopes[[3, 5]][:, [1, 3, 5]])
    lateral[3, 1:3] = 1, np.tan(pitch)

    result: dict[str, Any] = {"speed_m_s": speed, "angle_of_attack_deg": trim["alpha_deg"]}
    values, vectors = np.linalg.eig(lateral)
    swinging = [i for i in range(4) if values[i].imag > 1e-6]
    if swinging:
        i = max(swinging, key=lambda k: abs(values[k]))
        result["dutch_roll"] = describe(values[i]) | {"bank_to_sideslip_ratio": abs(vectors[3, i]) / (abs(vectors[0, i]) / speed)}
    still = sorted((value for value in values if abs(value.imag) <= 1e-6), key=lambda value: abs(value.real))
    if len(still) == 2:
        result["spiral"], result["roll"] = describe(still[0]), describe(still[1])
    pairs = sorted((value for value in np.linalg.eigvals(longitudinal) if value.imag > 1e-6), key=abs)
    if len(pairs) == 2:
        result["phugoid"], result["short_period"] = describe(pairs[0]), describe(pairs[1])
    else:
        result["pitch_eigenvalues"] = [[value.real, value.imag] for value in np.linalg.eigvals(longitudinal)]
    q_area = 0.5 * 1.2041 * speed**2 * package["reference"]["area_m2"] * package["reference"]["span_m"]
    result["body_axes_derivatives_per_rad"] = {"yaw_due_to_sideslip": slopes[5, 1] * speed / q_area, "roll_due_to_sideslip": slopes[3, 1] * speed / q_area}
    return result


def rudder_doublet(core: FlightCore, speed: float, expected_period: float) -> dict[str, Any]:
    """Fly level, kick the rudder both ways, let go, and fit a damped oscillation to the yaw rate."""
    trim = core.trim(speed)
    core.set_trim(0, trim["elevator"], 0)

    def fly(rudder: float) -> np.ndarray:
        core.launch(100, speed)
        rows = []
        for i in range(int((1.2 + 2.5 * expected_period) / STEP_S)):
            time = i * STEP_S - 0.5
            kick = rudder if 0 <= time < DOUBLET_HALF_S else -rudder if DOUBLET_HALF_S <= time < 2 * DOUBLET_HALF_S else 0
            state = core.step(STEP_S, rudder=kick, throttle=trim["throttle"])
            rows.append([time, state["p"], state["r"], state["beta_deg"]])
        return np.array(rows)

    # The flight without a kick holds the drift from propeller torque; the difference is the answer to the rudder.
    answer = fly(DOUBLET_RUDDER)
    answer[:, 1:] -= fly(0)[:, 1:]
    # Two and a half periods: later the slow drift of heading and bank outweighs the damped oscillation.
    begin = 2 * DOUBLET_HALF_S + 0.05
    free = answer[(answer[:, 0] >= begin) & (answer[:, 0] <= begin + 2.5 * expected_period)]
    time = free[:, 0] - free[0, 0]
    yaw = free[:, 2] / np.abs(free[:, 2]).max()

    def basis(parameters: np.ndarray) -> np.ndarray:
        rate, frequency = parameters
        return np.stack([np.exp(rate * time) * np.cos(frequency * time), np.exp(rate * time) * np.sin(frequency * time), np.ones_like(time), time], axis=1)

    def residual(parameters: np.ndarray) -> np.ndarray:
        columns = basis(parameters)
        return columns @ np.linalg.lstsq(columns, yaw, rcond=None)[0] - yaw

    fits = [least_squares(residual, [-0.2 * start, start], bounds=([-60, 0.3], [5, 80])) for start in 2 * np.pi / expected_period * np.array([0.6, 1.0, 1.5])]
    best = min(fits, key=lambda fit: fit.cost)
    rate, frequency = best.x
    kicked = np.abs(answer[(answer[:, 0] >= 0) & (answer[:, 0] <= begin + 2.5 * expected_period)])
    return {
        "period_s": 2 * np.pi / frequency, "damping_ratio": -rate / np.hypot(rate, frequency), "frequency_rad_s": np.hypot(rate, frequency),
        "cycles_to_one_tenth": np.log(10) / -rate * frequency / (2 * np.pi) if rate < 0 else None,
        "largest_yaw_rate_deg_s": np.degrees(kicked[:, 2].max()), "largest_roll_rate_deg_s": np.degrees(kicked[:, 1].max()), "largest_sideslip_deg": kicked[:, 3].max(),
        "fit_error": float(np.sqrt(np.mean(best.fun**2))),
    }


def attitude(state: dict[str, float]) -> tuple[float, float]:
    """Pitch and bank in degrees."""
    w, x, y, z = (state[key] for key in ("qw", "qx", "qy", "qz"))
    return float(np.degrees(np.arcsin(np.clip(2 * (w * y - z * x), -1, 1)))), float(np.degrees(np.arctan2(2 * (w * x + y * z), 1 - 2 * (x * x + y * y))))


def fly_steps(core: FlightCore, speed: float, seconds: float, stick, trim: dict[str, float]) -> list[dict[str, float]]:
    """Launch in level flight and fly with fixed sticks; stick(time, state) gives aileron and elevator."""
    core.set_trim(0, trim["elevator"], 0)
    core.launch(150, speed)
    states: list[dict[str, float]] = []
    for i in range(int(seconds / STEP_S)):
        aileron, elevator = stick(i * STEP_S, states[-1] if states else None)
        state = core.step(STEP_S, aileron=aileron, elevator=elevator, throttle=trim["throttle"])
        states.append(state | dict(zip(("pitch_deg", "bank_deg"), attitude(state))) | {"time": (i + 1) * STEP_S})
        if state["crashed"]:
            break
    return states


def elevator_step(core: FlightCore, speed: float, size: float = 0.1) -> dict[str, Any]:
    """S2: a small pull, as the difference to the flight without it."""
    trim = core.trim(speed)
    pulled = fly_steps(core, speed, 1.5, lambda time, _: (0, size if time >= 0.3 else 0), trim)
    level = fly_steps(core, speed, 1.5, lambda *_: (0, 0), trim)
    times = np.array([state["time"] for state in pulled]) - 0.3
    load, alpha = (np.array([a[key] - b[key] for a, b in zip(pulled, level)]) for key in ("load_factor", "alpha_deg"))
    peak = int(np.argmax(load))
    return {"stick_share": size, "largest_extra_load_factor": load[peak], "time_to_largest_load_factor_s": times[peak], "load_factor_per_degree_of_angle_of_attack": load[peak] / alpha[peak]}


def aileron_step(core: FlightCore, speed: float, size: float) -> dict[str, Any]:
    """S4: from level flight, stick held until the bank has passed 60 degrees."""
    trim = core.trim(speed)
    states = fly_steps(core, speed, 3.0, lambda time, _: (size, 0), trim)
    passed = next((i for i, state in enumerate(states) if state["bank_deg"] >= 60), None)
    flown = states[: passed + 1] if passed is not None else states
    return {
        "stick_share": size, "time_to_60_deg_bank_s": flown[-1]["time"] if passed is not None else None,
        "largest_roll_rate_deg_s": np.degrees(max(state["p"] for state in flown)),
        "largest_sideslip_change_deg": max(abs(state["beta_deg"] - flown[0]["beta_deg"]) for state in flown),
    }


def dive_test(core: FlightCore, speed: float) -> dict[str, Any]:
    """S7: push to 30 degrees nose down, then let go of the elevator; the wings are held level by a simple autopilot."""
    trim, released_at = core.trim(speed), [None]

    def stick(time: float, state: dict[str, float] | None) -> tuple[float, float]:
        if state is None:
            return 0, 0
        if released_at[0] is None and state["pitch_deg"] <= -30:
            released_at[0] = time
        level = float(np.clip(-0.01 * state["bank_deg"] - 0.03 * state["p"], -0.3, 0.3))
        return level, -0.5 if released_at[0] is None else 0

    states = fly_steps(core, speed, 8.0, stick, trim)
    if released_at[0] is None:
        return {"behaviour": "30 degrees not reached"}
    free = [state for state in states if state["time"] > released_at[0]]
    level = next((state for state in free if state["pitch_deg"] >= 0), None)
    steepest = min(state["pitch_deg"] for state in free)
    behaviour = "crashed" if free[-1]["crashed"] and level is None else "pulls out" if level else "steepens" if free[-1]["pitch_deg"] < -35 else "stays in the dive"
    return {
        "behaviour": behaviour, "time_to_level_s": level["time"] - released_at[0] if level else None, "steepest_pitch_deg": steepest,
        "height_loss_m": (level or free[-1])["down"] - free[0]["down"], "largest_load_factor": max(state["load_factor"] for state in free),
    }


def stall(core: FlightCore, speed: float, aileron_offset: float) -> dict[str, float]:
    """S3, one flight: idle, 0.5 m/s slower every second with level wings; sticks to neutral one second after the stall."""
    trim = core.trim(speed)
    trim["throttle"] = 0.0
    stalled_at: list[float | None] = [None]

    def stick(time: float, state: dict[str, float] | None) -> tuple[float, float]:
        if state is None:
            return 0, 0
        if stalled_at[0] is None and time > 1 and state["alpha_deg"] > 8 and np.degrees(state["q"]) < -15:
            stalled_at[0] = time
        if stalled_at[0] is not None:
            return 0, held[0] if time < stalled_at[0] + 1 else 0
        held[0] = float(np.clip(held[0] + STEP_S * (0.25 * (state["airspeed"] - (speed - 0.5 * time)) - 1.0 * state["q"]), -0.3, 1))
        return float(np.clip(aileron_offset - 0.01 * state["bank_deg"] - 0.03 * state["p"], -0.3, 0.3)), held[0]

    held = [0.0]
    states = fly_steps(core, speed, 25.0, stick, trim)
    if stalled_at[0] is None:
        return {"stalled": False, "lowest_airspeed_m_s": min(state["airspeed"] for state in states), "largest_angle_of_attack_deg": max(state["alpha_deg"] for state in states)}
    before = [state for state in states if state["time"] <= stalled_at[0]]
    after = [state for state in states if state["time"] > stalled_at[0]]
    recovered = next((state for state in after if state["time"] > stalled_at[0] + 1 and state["vd"] <= 0), after[-1])
    return {
        "stalled": True, "lowest_airspeed_m_s": min(state["airspeed"] for state in before), "largest_angle_of_attack_deg": max(state["alpha_deg"] for state in before),
        "bank_after_1_s_deg": next((state for state in after if state["time"] >= stalled_at[0] + 1), after[-1])["bank_deg"], "height_loss_m": recovered["down"] - before[-1]["down"],
    }


def stall_scatter(package: dict[str, Any], speed: float) -> dict[str, Any]:
    """S3 with small constant aileron errors, because which wing drops hangs on small asymmetries."""
    flights = [stall(FlightCore(package), speed, offset) for offset in (-0.04, -0.02, 0.0, 0.02, 0.04)]
    keys = [key for key in ("lowest_airspeed_m_s", "largest_angle_of_attack_deg", "bank_after_1_s_deg", "height_loss_m") if all(key in flight for flight in flights)]
    return {"flights": len(flights), "stalled": sum(flight["stalled"] for flight in flights)} | {key: [min(f[key] for f in flights), max(f[key] for f in flights)] for key in keys}


def rounded(value: Any) -> Any:
    if isinstance(value, dict):
        return {key: rounded(entry) for key, entry in value.items()}
    if isinstance(value, list):
        return [rounded(entry) for entry in value]
    return float(f"{value:.4g}") if isinstance(value, (float, np.floating)) else value


def evaluate(package: dict[str, Any], speed: float | None = None) -> dict[str, Any]:
    speed = speed or package["cruise_speed_m_s"]
    linear = linear_modes(FlightCore(package), speed)
    result = {"mass_kg": package["mass_kg"], "inertia_kg_m2": package["inertia_kg_m2"], "linear": linear}
    if "dutch_roll" in linear:
        result["rudder_doublet"] = rudder_doublet(FlightCore(package), speed, linear["dutch_roll"]["period_s"])
    result["elevator_step"] = elevator_step(FlightCore(package), speed)
    has_ailerons = any(strip["mix"].get("aileron") for strip in package["strips"])
    result["aileron_steps"] = [] if not has_ailerons else [aileron_step(FlightCore(package), speed, size) for size in (0.3, 1.0)]
    result["dive_test"] = dive_test(FlightCore(package), speed)
    result["stall"] = stall_scatter(package, speed)
    return rounded(result)


def main() -> None:
    parser = argparse.ArgumentParser(prog="flying_qualities", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("document", type=Path)
    parser.add_argument("--inertia", nargs=4, type=float, metavar=("IXX", "IYY", "IZZ", "IXZ"), help="tensor entries in kg m^2")
    parser.add_argument("--speed", type=float, help="airspeed in m/s, default 1.5 times the stall speed")
    arguments = parser.parse_args()
    package = build_package(copy.deepcopy(load_document_file(arguments.document)))[0]
    if arguments.inertia:
        package = with_inertia(package, *arguments.inertia)
    result = {"name": package["name"], "inertia_is_estimated": not arguments.inertia and any("Trägheitsmomente" in a for a in package["assumptions"])}
    print(json.dumps(result | evaluate(package, arguments.speed), indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
