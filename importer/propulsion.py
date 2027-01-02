"""Propeller curves from blade element momentum theory, and a powertrain estimate for documents without one."""

from __future__ import annotations

from typing import Any

import aerosandbox as asb
import numpy as np

INCH = 0.0254
FASTEST_TIP_M_S = 190.0
ASSUMED_SIDE_THRUST_DEG = 2.0
ADVANCE_RATIO_GRID = np.round(np.arange(0.0, 1.61, 0.05), 3)


def propeller_curves(diameter_m: float, pitch_m: float, blades: int = 2, turns_per_s: float = 130.0) -> dict[str, list[float]]:
    """Thrust and power coefficient over the advance ratio (T = ct rho n^2 D^4, P = cp rho n^3 D^5)."""
    radius = diameter_m / 2
    r = np.linspace(0.18, 0.985, 24) * radius
    dr = np.gradient(r)
    # Planform of common RC electric propellers: widest near 40 % radius, narrow tip.
    chord = diameter_m * np.interp(r / radius, [0.15, 0.4, 0.75, 1.0], [0.065, 0.085, 0.062, 0.025])
    blade_angle = np.arctan(pitch_m / (2 * np.pi * r))
    alpha_grid = np.linspace(-90, 90, 181)
    tip_speed = np.pi * turns_per_s * diameter_m
    reynolds = max(2e4, 0.7 * tip_speed * 0.07 * diameter_m / 1.5e-5)
    aero = asb.Airfoil("naca4410").get_aero_from_neuralfoil(alpha=alpha_grid, Re=reynolds, mach=0.0)
    lift, drag = np.asarray(aero["CL"]), np.asarray(aero["CD"])
    omega = 2 * np.pi * turns_per_s
    solidity = blades * chord / (2 * np.pi * r)
    ct, cp = [], []
    for advance_ratio in ADVANCE_RATIO_GRID:
        speed = advance_ratio * turns_per_s * diameter_m

        def residual(phi: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
            alpha = np.degrees(blade_angle - phi)
            cl, cd = np.interp(alpha, alpha_grid, lift), np.interp(alpha, alpha_grid, drag)
            cn = cl * np.cos(phi) - cd * np.sin(phi)
            ctan = cl * np.sin(phi) + cd * np.cos(phi)
            sin_phi = np.where(np.abs(np.sin(phi)) < 1e-6, 1e-6, np.sin(phi))
            tip = np.exp(-np.clip(blades / 2 * (radius - r) / (r * np.abs(sin_phi)), 1e-9, 50))
            loss = np.clip(2 / np.pi * np.arccos(np.clip(tip, 0, 1)), 0.05, 1)
            return cn, ctan, loss, sin_phi, alpha

        # Solve axial momentum per annulus for the induced speed by bisection: thrust of the blades
        # falls with the inflow, thrust of the momentum balance rises.
        low, high = np.full_like(r, -0.6 * speed - 1e-3), np.full_like(r, 0.6 * tip_speed)
        for _ in range(50):
            induced = 0.5 * (low + high)
            axial = speed + induced
            phi = np.arctan2(axial, omega * r)
            cn, ctan, loss, _, _ = residual(phi)
            relative = axial**2 + (omega * r) ** 2
            blade = 0.5 * solidity * 2 * np.pi * r * relative * cn
            momentum = 4 * np.pi * r * loss * np.abs(axial) * induced
            high = np.where(momentum > blade, induced, high)
            low = np.where(momentum > blade, low, induced)
        thrust = np.sum(0.5 * 1.225 * relative * blades * chord * cn * dr)
        torque = np.sum(0.5 * 1.225 * relative * blades * chord * ctan * r * dr)
        ct.append(thrust / (1.225 * turns_per_s**2 * diameter_m**4))
        cp.append(2 * np.pi * torque / (1.225 * turns_per_s**2 * diameter_m**5))
    return {"advance_ratio": ADVANCE_RATIO_GRID.tolist(), "thrust_coefficient": np.round(ct, 5).tolist(), "power_coefficient": np.round(cp, 5).tolist()}


def curves_from_table(table: dict[str, Any]) -> dict[str, list[float]]:
    """Use the measured block with the middle propeller speed of a document's table."""
    blocks = sorted(table["blocks"], key=lambda block: block["rpm"])
    block = blocks[len(blocks) // 2]
    return {"advance_ratio": block["j"], "thrust_coefficient": block["ct"], "power_coefficient": block["cp"]}


def installed(document: dict[str, Any], kind: str) -> dict[str, Any] | None:
    parts = [p for p in document.get("installations") or [] if p["kind"] == kind]
    return parts[0] if len(parts) == 1 else None


def build_propulsion(document: dict[str, Any], mass_kg: float, nose_m: np.ndarray, is_glider: bool, cruise_speed: float, assumptions: list[str], known_propulsion: dict[str, Any], has_tail: bool) -> dict[str, Any]:
    """Physics data of the powertrain in the document frame. Missing parts are estimated and declared."""
    motor, battery, propeller = (installed(document, kind) for kind in ("motor", "battery", "propeller"))
    motor_specs = (motor or {}).get("specs") or {}
    battery_specs = (battery or {}).get("specs") or known_propulsion.get("battery") or {}
    propeller_specs = (propeller or {}).get("specs") or known_propulsion.get("propeller") or {}

    power_w = motor_specs.get("max_power_w") or (150.0 if is_glider else 260.0) * mass_kg  # electrical input power
    cells = battery_specs.get("cells") or int(np.clip(round(1.9 + 1.0 * np.sqrt(mass_kg)), 2, 12))
    volts = 3.7 * cells
    if "diameter_in" in propeller_specs:
        diameter = propeller_specs["diameter_in"] * INCH
        pitch = (propeller_specs.get("pitch_in") or 0.6 * propeller_specs["diameter_in"]) * INCH
    else:
        # Own rule through the known propellers of model aircraft: 6 in at 0.15 kg, 7 in at 1.2 kg, 13 in at 3.7 kg, 14 in at 8.95 kg.
        diameter = float(np.clip(8.5 * mass_kg ** 0.33, 4.5, 24)) * INCH
        pitch = 0.65 * diameter
    if propeller_specs.get("table"):
        curves = curves_from_table(propeller_specs["table"])
    else:
        curves = propeller_curves(diameter, pitch, propeller_specs.get("blades") or 2)
    # Shaft power at full throttle fixes the propeller speed, the voltage then the motor constant.
    shaft_power = 0.75 * power_w
    # Small propellers on heavy aircraft would have to turn too fast for the estimated power.
    if not motor_specs.get("max_power_w"):
        fastest_turns = FASTEST_TIP_M_S / (np.pi * diameter)
        shaft_power = min(shaft_power, 1.225 * curves["power_coefficient"][0] * fastest_turns**3 * diameter**5)
        power_w = shaft_power / 0.75
    static_turns = (shaft_power / (1.225 * curves["power_coefficient"][0] * diameter**5)) ** (1 / 3)
    kv = motor_specs.get("kv_rpm_per_volt") or static_turns * 60 / (0.8 * volts)
    current = power_w / volts
    resistance = 1.25 * motor_specs["rm_ohm"] if motor_specs.get("rm_ohm") else 0.12 * volts / current
    capacity_ah = battery_specs["capacity_mah"] / 1000 if battery_specs.get("capacity_mah") else current * 0.10
    blade_mass = 0.035 * (diameter / 0.33) ** 2.6

    missing = [label for label, part in (("Motor", motor_specs), ("Akku", battery_specs), ("Propeller", propeller_specs)) if not part]
    if missing:
        assumptions.append(
            f"{', '.join(missing)} nicht im Dokument, geschätzt: {power_w:.0f} W, {cells}S, {capacity_ah * 1000:.0f} mAh, "
            f"Propeller {diameter / INCH:.1f}x{pitch / INCH:.1f} Zoll, {kv:.0f} U/min je V"
        )
    thrust_direction = np.array([-1.0, 0.0, 0.0])
    if not motor and not is_glider and has_tail:
        # Common practice against the pull to the left of a right turning propeller. Flying wings lack the lever arm.
        side = np.radians(ASSUMED_SIDE_THRUST_DEG)
        thrust_direction = np.array([-np.cos(side), np.sin(side), 0.0])
        assumptions.append(f"Motor {ASSUMED_SIDE_THRUST_DEG:.0f}° nach rechts gezogen, wie bei Modellen üblich")
    if motor and motor.get("rotation_deg"):
        rx, ry, rz = np.radians(motor["rotation_deg"])
        rot_y = np.array([[np.cos(ry), 0, np.sin(ry)], [0, 1, 0], [-np.sin(ry), 0, np.cos(ry)]])
        rot_z = np.array([[np.cos(rz), -np.sin(rz), 0], [np.sin(rz), np.cos(rz), 0], [0, 0, 1]])
        thrust_direction = rot_z @ rot_y @ thrust_direction
    return {
        "folding": is_glider,
        "position": np.array(propeller["position_m"]) if propeller and propeller.get("position_m") else nose_m,
        "thrust_direction": thrust_direction,
        "diameter_m": diameter,
        "inertia_kg_m2": blade_mass * diameter**2 / 12,
        "spin_sign": 1.0,
        **curves,
        "motor_kv_rpm_per_volt": kv,
        "circuit_resistance_ohm": resistance,
        "no_load_current_a": motor_specs.get("io_no_load_a") or 0.03 * current,
        "max_current_a": 1.4 * current,
        "battery_cells": cells,
        "battery_capacity_ah": capacity_ah,
        "is_estimated": bool(missing),
    }
