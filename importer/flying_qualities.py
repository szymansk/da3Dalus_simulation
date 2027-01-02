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
import subprocess
from pathlib import Path
from typing import Any

import numpy as np
from scipy.optimize import least_squares

from .document import load_document_file
from .flight_core import REPOSITORY, FlightCore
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


def trimmed_flight(core: FlightCore, speed: float) -> dict[str, float]:
    """Elevator for level flight and the load factor per angle of attack there, q CL_alpha / (W/S), with the elevator held."""
    trim = core.trim(speed)
    lift_slope = np.subtract(*(core.coefficients(speed, trim["alpha_deg"] + step, elevator=trim["elevator"])["CL"] for step in (1, -1))) / np.radians(2)
    level_lift = core.coefficients(speed, trim["alpha_deg"], elevator=trim["elevator"])["CL"]  # carries the weight, so the load factor is 1
    return {"elevator_share": trim["elevator"], "static_load_factor_per_alpha_g_rad": lift_slope / level_lift}


def full_elevator(core: FlightCore, speed: float) -> dict[str, dict[str, float]]:
    """S2: pitch acceleration the moment the elevator is at its stop, from trimmed level flight; without servo travel and pitch damping."""
    package, trim = core.aircraft, core.trim(speed)

    def pitching_moment(elevator: float) -> float:
        return core.steady_loads(speed, trim["alpha_deg"], elevator=elevator)[4]

    def deflection_deg(elevator: float) -> float:
        """The largest one of all elevators, trailing edge down positive."""
        deflections = [0.0]
        for strip in package["strips"]:
            share = elevator * strip["mix"].get("elevator", 0)
            deflections.append(share * strip["max_trailing_edge_down_deg" if share > 0 else "max_trailing_edge_up_deg"])
        return max(deflections, key=abs)

    level = pitching_moment(trim["elevator"])
    return {
        name: {"pitch_acceleration_rad_s2": (pitching_moment(stick) - level) / package["inertia_kg_m2"]["iyy"], "deflection_deg": deflection_deg(stick)}
        for name, stick in (("pull", 1.0), ("push", -1.0))
    }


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


def steady_roll_rate(core: FlightCore, speed: float, deflection_deg: float | None = None) -> dict[str, float]:
    """S4: roll rate in deg/s at which the damping balances the ailerons, without sideslip."""
    package, trim = core.aircraft, core.trim(speed)
    full = max(strip["max_trailing_edge_down_deg"] for strip in package["strips"] if strip["mix"].get("aileron"))
    share = 1.0 if deflection_deg is None else deflection_deg / full
    low, high = 0.0, 60.0
    for _ in range(40):
        rate = (low + high) / 2
        moment = core.steady_loads(speed, trim["alpha_deg"], 0, (rate, 0, 0), aileron=share, elevator=trim["elevator"])[3]
        low, high = (rate, high) if moment > 0 else (low, rate)
    return {"deflection_deg": share * full, "speed_m_s": speed, "roll_rate_deg_s": np.degrees(rate), "helix_angle": rate * package["reference"]["span_m"] / (2 * speed)}


def heading_deg(state: dict[str, float]) -> float:
    w, x, y, z = (state[key] for key in ("qw", "qx", "qy", "qz"))
    return float(np.degrees(np.arctan2(2 * (w * z + x * y), 1 - 2 * (y * y + z * z))))


def take_off(package: dict[str, Any], stall_speed: float) -> dict[str, Any]:
    """S9: full throttle with neutral sticks, from the ground for two seconds and thrown at 1.2 times the stall speed."""
    result: dict[str, Any] = {}
    trim = FlightCore(package).trim(1.5 * stall_speed)
    if any(contact["is_wheel"] for contact in package["contacts"]):
        core = FlightCore(package)
        core.set_trim(0, trim["elevator"], 0)
        core.place_on_ground()
        states = [core.step(STEP_S, throttle=1.0) for _ in range(int(2 / STEP_S))]
        result["ground"] = {"heading_change_after_2_s_deg": heading_deg(states[-1]), "speed_after_2_s_m_s": states[-1]["airspeed"], "airborne_after_2_s": not states[-1]["on_ground"], "crashed": bool(states[-1]["crashed"])}
    core = FlightCore(package)
    core.set_trim(0, trim["elevator"], 0)
    core.launch(100, 1.2 * stall_speed)
    states = [core.step(STEP_S, throttle=1.0) for _ in range(int(4 / STEP_S))]
    lowest = max(range(len(states)), key=lambda i: states[i]["down"])
    result["hand_launch"] = {"height_loss_m": max(0.0, states[lowest]["down"] + 100), "bank_after_2_s_deg": attitude(states[int(2 / STEP_S)])[1]}
    return result


def flare_reserve(core: FlightCore, stall_speed: float) -> dict[str, float]:
    """S10: elevator for level flight at 1.1 times the stall speed. A flown landing would mostly judge the autopilot."""
    trim = core.trim(1.1 * stall_speed)
    return {"elevator_share": trim["elevator"], "elevator_reserve_share": 1 - trim["elevator"], "angle_of_attack_deg": trim["alpha_deg"]} if trim["converged"] else {}


def climb(core: FlightCore, speed: float) -> dict[str, float]:
    """S11: steady climb at full throttle; the autopilot holds the airspeed."""
    trim = core.trim(speed)
    has_ailerons = any(strip["mix"].get("aileron") for strip in core.aircraft["strips"])
    core.set_trim(0, trim["elevator"], 0)
    core.launch(150, speed)
    state, elevator, states = None, 0.0, []
    for _ in range(int(15 / STEP_S)):
        level = 0.0
        if state:
            level = float(np.clip(-0.01 * attitude(state)[1] - 0.03 * state["p"], -0.3, 0.3))
            wanted = np.clip(attitude(state)[0] + 4 * (state["airspeed"] - speed), -30, 80)
            elevator = float(np.clip(elevator + STEP_S * (0.05 * (wanted - attitude(state)[0]) - 1.5 * state["q"]), -0.6, 0.6))
        state = core.step(STEP_S, aileron=level if has_ailerons else 0, rudder=0 if has_ailerons else level, elevator=elevator, throttle=1.0)
        states.append(state)
    last = states[-int(5 / STEP_S):]
    rate, airspeed = -np.mean([s["vd"] for s in last]), np.mean([s["airspeed"] for s in last])
    return {"climb_rate_m_s": rate, "climb_angle_deg": np.degrees(np.arcsin(np.clip(rate / airspeed, -1, 1))), "airspeed_m_s": airspeed}


def loops(package: dict[str, Any], entry_speed: float, elevator: float) -> dict[str, float] | None:
    """One full turn in pitch without losing more than half the entry height; None when it fails."""
    core, throttle = FlightCore(package), 0.0 if package["is_glider"] else 1.0
    core.set_trim(0, core.trim(max(entry_speed, 1.0))["elevator"], 0)
    core.launch(150, entry_speed)
    turned = 0.0
    loads, moments, heights = [], [], []
    for _ in range(int(8 / STEP_S)):
        state = core.step(STEP_S, elevator=elevator, throttle=throttle)
        turned += np.degrees(state["q"]) * STEP_S
        loads.append(state["load_factor"])
        moments.append(max(abs(state["root_moment_right"]), abs(state["root_moment_left"])))
        heights.append(-state["down"])
        if state["crashed"] or min(heights) < 140 or abs(attitude(state)[1]) > 60 and abs(attitude(state)[0]) < 45 and turned < 90:
            return None
        if turned >= 360:
            return {"elevator_share": elevator, "largest_load_factor": max(loads), "largest_root_moment_nm": max(moments), "height_m": max(heights) - 150}
    return None


def smallest_loop(package: dict[str, Any], stall_speed: float) -> dict[str, Any]:
    """S11: slowest level entry from which a loop succeeds, at full throttle (gliders without power), over several constant elevator positions."""
    for speed in np.arange(1.1, 4.01, 0.1) * stall_speed:
        for elevator in (0.3, 0.5, 0.7, 1.0):
            flown = loops(package, float(speed), elevator)
            if flown:
                return {"possible": True, "entry_speed_m_s": float(speed), "entry_speed_over_stall_speed": float(speed / stall_speed)} | flown
    return {"possible": False}


def gusts(package: dict[str, Any], speed: float, wind_speed: float, flights: int = 12) -> dict[str, float]:
    """S12: scatter over several four second flights with fixed sticks at 50 m, against a flight in calm air."""
    core = FlightCore(package)
    trim = core.trim(speed)
    core.set_trim(0, trim["elevator"], 0)

    def fly() -> np.ndarray:
        core.launch(50, speed)
        rows = []
        for _ in range(int(4 / STEP_S)):
            state = core.step(STEP_S, throttle=trim["throttle"])
            rows.append([*attitude(state), heading_deg(state), np.degrees(state["r"]), state["load_factor"]])
        return np.array(rows[int(0.3 / STEP_S):])  # without the jump into the gusty air at launch

    core.set_weather(0, 0, 0, 0)
    calm = fly()
    core.set_weather(wind_speed, 0, 1.0, 0)
    differences = np.array([fly() - calm for _ in range(flights)])
    spread = np.sqrt(np.mean(differences**2, axis=(0, 1)))
    return {"mean_wind_m_s": wind_speed, "pitch_deg": spread[0], "bank_deg": spread[1], "yaw_angle_deg": spread[2], "yaw_rate_deg_s": spread[3],
            "largest_load_factor": float((differences[:, :, 4] + calm[:, 4]).max()), "smallest_load_factor": float((differences[:, :, 4] + calm[:, 4]).min())}


def rounded(value: Any) -> Any:
    if isinstance(value, dict):
        return {key: rounded(entry) for key, entry in value.items()}
    if isinstance(value, list):
        return [rounded(entry) for entry in value]
    return float(f"{value:.4g}") if isinstance(value, (float, np.floating)) else value


def evaluate(package: dict[str, Any], speed: float | None = None) -> dict[str, Any]:
    speed = speed or package["cruise_speed_m_s"]
    linear = linear_modes(FlightCore(package), speed)
    result = {"mass_kg": package["mass_kg"], "inertia_kg_m2": package["inertia_kg_m2"], "linear": linear, "trim": trimmed_flight(FlightCore(package), speed)}
    if "dutch_roll" in linear:
        result["rudder_doublet"] = rudder_doublet(FlightCore(package), speed, linear["dutch_roll"]["period_s"])
    result["full_elevator"] = full_elevator(FlightCore(package), speed)
    result["elevator_step"] = elevator_step(FlightCore(package), speed)
    has_ailerons = any(strip["mix"].get("aileron") for strip in package["strips"])
    result["aileron_steps"] = [] if not has_ailerons else [aileron_step(FlightCore(package), speed, size) for size in (0.3, 1.0)]
    result["dive_test"] = dive_test(FlightCore(package), speed)
    result["stall"] = stall_scatter(package, speed)
    stall_speed = package["cruise_speed_m_s"] / 1.5
    if has_ailerons:
        result["steady_roll"] = steady_roll_rate(FlightCore(package), speed)
    if not package.get("is_glider"):
        result["take_off"] = take_off(package, stall_speed)
        result["climb"] = climb(FlightCore(package), speed)
    result["flare"] = flare_reserve(FlightCore(package), stall_speed)
    result["loop"] = smallest_loop(package, stall_speed)
    result["gusts"] = [gusts(package, speed, wind_speed) for wind_speed in (3.0, 7.0)]
    return rounded(result)


def package_with_cg(document: dict[str, Any], cg_x_m: float | None = None) -> dict[str, Any]:
    """The aircraft with its centre of gravity moved, as by shifting the battery."""
    document = copy.deepcopy(document)
    if cg_x_m is not None:
        document["design_requirements"] = (document.get("design_requirements") or {}) | {"cg_target": {"x_forward_m": cg_x_m, "x_aft_m": cg_x_m}}
    package = build_package(document)[0]
    if cg_x_m is not None and abs(package["center_of_gravity_document_m"][0] - cg_x_m) > 1e-4:
        raise SystemExit("Alle Massen im Dokument sind bekannt, der Schwerpunkt folgt aus ihnen und lässt sich nicht vorgeben")
    return package


def estimated_inputs(package: dict[str, Any]) -> list[str]:
    signs = {"control_travel": "Ruderausschlag", "mass": "Fluggewicht nicht im Dokument, geschätzt", "inertia": "Trägheitsmomente", "missing_mass": "Ohne Masse", "propulsion": "Propeller nicht im Dokument", "landing_gear": "fahrwerk ergänzt"}
    return [name for name, sign in signs.items() if any(sign in line for line in package["assumptions"])]


def core_version() -> str:
    described = subprocess.run(["git", "describe", "--tags", "--always", "--dirty"], cwd=REPOSITORY, capture_output=True, text=True)
    return described.stdout.strip() or "unknown"


# Key figure -> place in the result of evaluate, unit, scenario, inputs it hangs on, whether it is confirmed.
MASS_INPUTS = ("inertia", "missing_mass")
# At Reynolds numbers around 50000 the methods differ by a factor of two and none is checked against a measurement.
CONTROL_EFFECTIVENESS = "control_effectiveness"
KEY_FIGURES = {
    "phugoid_period": ("linear.phugoid.period_s", "s", "S1", (), True),
    "phugoid_damping_ratio": ("linear.phugoid.damping_ratio", "1", "S1", (), True),
    "short_period_frequency": ("linear.short_period.frequency_rad_s", "rad/s", "S2", MASS_INPUTS, True),
    "short_period_damping_ratio": ("linear.short_period.damping_ratio", "1", "S2", MASS_INPUTS, True),
    "roll_time_constant": ("linear.roll.time_constant_s", "s", "S4", MASS_INPUTS, True),
    "spiral_time_to_double": ("linear.spiral.time_to_double_s", "s", "S6", (), True),
    "spiral_time_constant": ("linear.spiral.time_constant_s", "s", "S6", (), True),
    "dutch_roll_period": ("linear.dutch_roll.period_s", "s", "S5", MASS_INPUTS, True),
    "dutch_roll_damping_ratio": ("linear.dutch_roll.damping_ratio", "1", "S5", MASS_INPUTS, False),
    "load_factor_per_degree": ("elevator_step.load_factor_per_degree_of_angle_of_attack", "g/deg", "S2", MASS_INPUTS, True),
    "full_pull_pitch_acceleration": ("full_elevator.pull.pitch_acceleration_rad_s2", "rad/s2", "S2", (*MASS_INPUTS, "control_travel", CONTROL_EFFECTIVENESS), False),
    "full_push_pitch_acceleration": ("full_elevator.push.pitch_acceleration_rad_s2", "rad/s2", "S2", (*MASS_INPUTS, "control_travel", CONTROL_EFFECTIVENESS), False),
    "static_load_factor_per_alpha": ("trim.static_load_factor_per_alpha_g_rad", "g/rad", "S2", (), True),
    "time_to_60_deg_bank": ("aileron_steps.1.time_to_60_deg_bank_s", "s", "S4", (*MASS_INPUTS, CONTROL_EFFECTIVENESS), False),
    "steady_roll_rate": ("steady_roll.roll_rate_deg_s", "deg/s", "S4", (CONTROL_EFFECTIVENESS,), False),
    "dive_recovery_time": ("dive_test.time_to_level_s", "s", "S7", (), True),
    "dive_recovery_height_loss": ("dive_test.height_loss_m", "m", "S7", (), True),
    "stall_height_loss": ("stall.height_loss_m.1", "m", "S3", MASS_INPUTS, True),
    "stall_bank_after_1_s": ("stall.bank_after_1_s_deg.1", "deg", "S3", MASS_INPUTS, False),
    "ground_run_heading_change": ("take_off.ground.heading_change_after_2_s_deg", "deg", "S9", (*MASS_INPUTS, "propulsion", "landing_gear"), False),
    "hand_launch_height_loss": ("take_off.hand_launch.height_loss_m", "m", "S9", ("propulsion",), True),
    "trim_elevator_share": ("trim.elevator_share", "1", "S1", ("control_travel", CONTROL_EFFECTIVENESS), True),  # of the full travel, positive raises the nose
    "flare_elevator_reserve": ("flare.elevator_reserve_share", "1", "S10", ("control_travel", CONTROL_EFFECTIVENESS), True),
    "climb_angle": ("climb.climb_angle_deg", "deg", "S11", ("propulsion",), False),
    "loop_entry_speed": ("loop.entry_speed_m_s", "m/s", "S11", ("propulsion",), False),
    "gust_bank_scatter": ("gusts.1.bank_deg", "deg", "S12", MASS_INPUTS, True),
    "gust_yaw_rate_scatter": ("gusts.1.yaw_rate_deg_s", "deg/s", "S12", MASS_INPUTS, False),
}


def key_figures(package: dict[str, Any], result: dict[str, Any], geometry_sha256: str | None = None) -> dict[str, Any]:
    """The record agreed with da3Dalus (da3Dalus#1589): one entry per key figure, the set belongs to one geometry."""

    def look_up(tree: Any, path: str) -> Any:
        for key in path.split("."):
            tree = tree[int(key)] if isinstance(tree, list) and int(key) < len(tree) else tree.get(key) if isinstance(tree, dict) else None
        return tree

    speed, estimated, version = result["linear"]["speed_m_s"], estimated_inputs(package), core_version()
    varied = {}
    if any(name in estimated for name in MASS_INPUTS):
        for label, factor in (("inertia_minus_30_percent", 0.7), ("inertia_plus_30_percent", 1.3)):
            scaled = package | {"inertia_kg_m2": {key: factor * value for key, value in package["inertia_kg_m2"].items()}}
            varied[label] = rounded({"linear": linear_modes(FlightCore(scaled), speed), "full_elevator": full_elevator(FlightCore(scaled), speed)})
    conditions = {"mass_kg": package["mass_kg"], "cg_x_m": round(float(package["center_of_gravity_document_m"][0]), 5)}
    speeds = {"S3": None, "S9": None, "S10": round(1.1 * package["cruise_speed_m_s"] / 1.5, 3), "S11": None}
    figures = []
    for name, (path, unit, scenario, inputs, is_confirmed) in KEY_FIGURES.items():
        value = look_up(result, path)
        if value is None:
            continue
        figure = {
            "name": name, "value": value, "unit": unit, "scenario": scenario, "conditions": {"speed_m_s": speeds.get(scenario, speed)} | conditions,
            "method": "linear" if path.startswith(("linear", "steady_roll", "flare", "trim", "full_elevator")) else "flown", "estimated_inputs": [i for i in ("mass", *inputs) if i in estimated or i == CONTROL_EFFECTIVENESS],
            "confidence": "ok" if is_confirmed else "not_confirmed", "core_version": version,
        }
        sensitivity = {label: look_up(tree, path) for label, tree in varied.items()}
        if path.startswith("full_elevator"):
            figure["conditions"]["elevator_deflection_deg"] = look_up(result, path.rsplit(".", 1)[0] + ".deflection_deg")  # trailing edge down positive
        if path.startswith(("linear", "full_elevator")) and sensitivity and None not in sensitivity.values():  # a motion can change its kind
            figure["sensitivity"] = sensitivity
        figures.append(figure)
    return {"geometry_sha256": geometry_sha256, "aircraft": package["name"], "figures": figures}


def main() -> None:
    parser = argparse.ArgumentParser(prog="flying_qualities", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("document", type=Path)
    parser.add_argument("--inertia", nargs=4, type=float, metavar=("IXX", "IYY", "IZZ", "IXZ"), help="tensor entries in kg m^2")
    parser.add_argument("--speed", type=float, help="airspeed in m/s, default 1.5 times the stall speed")
    parser.add_argument("--cg", type=float, metavar="X", help="x of the centre of gravity in m in the axes of the document, default the middle of its target range")
    parser.add_argument("--key-figures", action="store_true", help="only the record for da3Dalus")
    parser.add_argument("--geometry-sha256", help="state of the geometry in da3Dalus the document was exported from")
    arguments = parser.parse_args()
    document = load_document_file(arguments.document)
    package = package_with_cg(document, arguments.cg)
    if arguments.inertia:
        package = with_inertia(package, *arguments.inertia)
    result = evaluate(package, arguments.speed)
    if arguments.key_figures:
        result = key_figures(package, result, arguments.geometry_sha256)
    else:
        result = {"name": package["name"], "estimated_inputs": estimated_inputs(package)} | result
    print(json.dumps(result, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
