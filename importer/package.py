"""Build one aircraft package: aircraft.json for the flight core and the game, model.glb for the eye."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import numpy as np

from . import mass as mass_model
from .airfoils import section_polar
from .bodies import Body, aerodynamic_segments, read_bodies
from .mesh import Node, body_node, surface_nodes, to_game_axes, write_glb
from .propulsion import build_propulsion, installed
from .surfaces import Surface, control_mix, read_surface, section_frame, strip_edges

GRAVITY = 9.80665
SEA_LEVEL_DENSITY = 1.225
ASSUMED_WING_LOADING_KG_M2 = 4.0
KNOWN_DATA = json.loads((Path(__file__).parent / "known_data.json").read_text(encoding="utf-8"))  # what other sources say about aircraft whose document is silent
GLIDER_ASPECT_RATIO = 8.5
ALL_MOVING_HINGE = 0.03
FIN_IMAGE_SHARE = 0.75  # reaches the yaw stability of the Ultra Stick 120 in the wind tunnel, 0.053 per rad
FULL_IMAGE_DEPTH = 0.25  # depth of the body over height of the fin at the Ultra Stick 120; a thinner body closes the root less
TAILPLANE_IMAGE_SHARE = 0.45  # reaches the vortex lattice for a fin on a thin boom with the tailplane at its root


def to_body(vector: np.ndarray, origin: np.ndarray | float = 0.0) -> list[float]:
    """Document frame (x aft, y right, z up) to body frame (x forward, y right, z down)."""
    shifted = np.asarray(vector, dtype=float) - origin
    return np.round(shifted * np.array([-1.0, 1.0, -1.0]), 6).tolist()


def mean_chord(surface: Surface) -> tuple[float, float]:
    """Mean aerodynamic chord and the x of its leading edge."""
    s = np.linspace(0, surface.span_coordinate[-1], 400)
    chord = np.interp(s, surface.span_coordinate, surface.chord)
    x = np.interp(s, surface.span_coordinate, surface.leading_edge[:, 0])
    area = np.trapezoid(chord, s)
    return float(np.trapezoid(chord**2, s) / area), float(np.trapezoid(chord * x, s) / area)


def build_strips(surface: Surface, surface_index: int, center: np.ndarray, polars: list[dict], polar_index: dict) -> list[dict[str, Any]]:
    strips = []
    edges = strip_edges(surface)
    for side in (1, -1) if surface.symmetric else (1,):
        mirror = np.array([1.0, side, 1.0])
        for low, high in zip(edges[:-1], edges[1:]):
            middle = 0.5 * (low + high)
            segment = surface.segment_at(middle)
            leading_edge, chord, twist = surface.at(middle)
            chord_dir, normal = section_frame(surface, middle, twist)
            device = surface.device_at(segment)
            hinge = surface.hinge_at(device, segment, middle) if device else None
            all_moving = hinge is not None and hinge <= ALL_MOVING_HINGE
            hinge = None if hinge is None or all_moving or hinge >= 0.98 else round(hinge / 0.05) * 0.05
            has_control = all_moving or hinge is not None
            down = device.stop_down_deg if has_control else 0.0
            up = device.stop_up_deg if has_control else 0.0
            near = segment if middle - surface.span_coordinate[segment] < surface.span_coordinate[segment + 1] - middle else segment + 1
            key = (surface.airfoil_keys[near], None if all_moving else hinge, 0.0 if all_moving else down, 0.0 if all_moving else up)
            if key not in polar_index:
                polar_index[key] = len(polars)
                polars.append(section_polar(*key))
            bounds = []
            for s in (low, high):
                edge, edge_chord, edge_twist = surface.at(s)
                bounds.append((edge + 0.25 * edge_chord * section_frame(surface, middle, edge_twist)[0]) * mirror)
            inner, outer = bounds
            # "left" and "right" bound the vortex so that chord x span points to the lift side.
            left, right = (inner, outer) if side > 0 else (outer, inner)
            normal_dir = normal * mirror
            mix = control_mix(surface.role, device.role, side > 0, surface.symmetric) if has_control else {}
            if "rudder" in mix:
                mix["rudder"] = 1.0 if normal_dir[1] < 0 else -1.0
            strips.append(
                {
                    "surface": surface_index, "surface_name": surface.name, "device_role": device.role if has_control else None, "right_half": side > 0,
                    "polar": polar_index[key], "bound_left_m": to_body(left, center), "bound_right_m": to_body(right, center),
                    "quarter_chord_m": to_body((leading_edge + 0.25 * chord * chord_dir) * mirror, center),
                    "three_quarter_chord_m": to_body((leading_edge + 0.75 * chord * chord_dir) * mirror, center),
                    "chord_dir": to_body(chord_dir * mirror), "normal_dir": to_body(normal_dir), "chord_m": chord, "width_m": high - low,
                    "mix": mix, "max_trailing_edge_down_deg": down, "max_trailing_edge_up_deg": up, "all_moving": bool(all_moving),
                    "span_station_m": float(side * leading_edge[1]), "is_main_wing": surface.role == "main_wing",
                }
            )
    return strips


def is_at_root(tailplane: Surface, fin: Surface) -> bool:
    """The tailplane lies at the root of the fin along at least half of its chord."""
    (tail_front, tail_rear), (fin_front, fin_rear) = ((s.leading_edge[0, 0], s.leading_edge[0, 0] + s.chord[0]) for s in (tailplane, fin))
    overlap = min(tail_rear, fin_rear) - max(tail_front, fin_front)
    height = abs(fin.leading_edge[-1, 2] - fin.leading_edge[0, 2])
    return overlap > 0.5 * fin.chord[0] and abs(tailplane.leading_edge[0, 2] - fin.leading_edge[0, 2]) < 0.1 * height


def add_fin_images(strips: list[dict[str, Any]], surfaces: list[Surface], bodies: list[Body], center: np.ndarray) -> None:
    """A fin that stands on the fuselage gets an image below its root, because body and tailplane keep air from flowing around it.

    Fins that reach down behind the body start with a short chord; their area below is already part of the surface.
    """
    for index, surface in enumerate(surfaces):
        root, tip = surface.leading_edge[0], surface.leading_edge[-1]
        height = abs(tip[2] - root[2])
        if surface.symmetric or abs(tip[1] - root[1]) > 0.2 * height or abs(root[1]) > 0.01 or surface.chord[0] < 0.3 * surface.chord.max():
            continue
        for body in (b for b in bodies if b.role == "fuselage"):
            x = np.linspace(root[0], root[0] + surface.chord[0], 9)
            x = x[(x >= body.centers[0, 0]) & (x <= body.centers[-1, 0])]
            if not len(x):
                continue
            bottom, top = (np.interp(x, body.centers[:, 0], body.centers[:, 2] + edge(body.outlines[:, :, 1], axis=1)) for edge in (np.min, np.max))
            if bottom.min() - 0.01 <= root[2] <= top.max() + 0.2 * height:
                share = FIN_IMAGE_SHARE * min(1.0, float(np.mean(top - bottom)) / height / FULL_IMAGE_DEPTH)
                if any(is_at_root(tailplane, surface) for tailplane in surfaces if tailplane.role == "horizontal_tail"):
                    share = max(share, TAILPLANE_IMAGE_SHARE)
                for strip in (s for s in strips if s["surface"] == index):
                    strip["body_image_z_m"], strip["body_image_share"] = float(center[2] - root[2]), share


def build_contacts(surfaces: list[Surface], bodies: list[Body], center: np.ndarray, mass_kg: float, propulsion: dict, has_wheels: bool) -> tuple[list[dict], float]:
    """Wheels (assumed tail wheel gear) and the points that touch the ground in a bad landing."""
    contacts = []
    wheel_stiffness = mass_kg * GRAVITY / 2 / (0.012 * mass_kg ** (1 / 3))
    wheel_damping = 2 * 0.45 * np.sqrt(wheel_stiffness * mass_kg / 2)

    def add(name: str, position: np.ndarray, wheel: bool = False, steerable: bool = False, sliding: float = 0.5) -> None:
        contacts.append(
            {"name": name, "position_m": to_body(position, center), "stiffness_n_m": wheel_stiffness * (1 if wheel else 2.5), "damping_n_s_m": wheel_damping,
             "rolling_friction": 0.06, "sliding_friction": 0.8 if wheel else sliding, "is_wheel": wheel, "is_steerable": steerable}
        )

    main = max((b for b in bodies if b.role == "fuselage"), key=lambda b: b.wetted_area, default=None)
    wing = next(s for s in surfaces if s.role == "main_wing")
    gear_drag_area = 0.0
    if main is not None:
        x = main.centers[:, 0]
        bottom = main.centers[:, 2] + main.outlines[:, :, 1].min(axis=1)
        top = main.centers[:, 2] + main.outlines[:, :, 1].max(axis=1)

        def at(share: float, line: np.ndarray) -> np.ndarray:
            station = x[0] + share * (x[-1] - x[0])
            return np.array([station, 0.0, np.interp(station, x, line)])

        add("fuselage nose", at(0.02, bottom)), add("fuselage belly", np.array([center[0], 0, np.interp(center[0], x, bottom)]), sliding=0.35)
        add("fuselage tail", at(0.97, bottom)), add("canopy", at(0.35, top)), add("fuselage top", at(0.75, top))
        if has_wheels:
            clearance = 0.04 * mass_kg ** (1 / 3)
            wheel_z = min(propulsion["position"][2] - 0.5 * propulsion["diameter_m"] - clearance, np.interp(center[0], x, bottom) - 1.5 * clearance)
            height = center[2] - wheel_z
            wheel_x = center[0] - np.tan(np.radians(17)) * height
            track = 0.13 * 2 * wing.leading_edge[-1, 1]
            for side, name in ((1, "right wheel"), (-1, "left wheel")):
                add(name, np.array([wheel_x, side * track, wheel_z]), wheel=True)
            tail = at(0.94, bottom)
            add("tail wheel", tail - np.array([0, 0, 0.5 * clearance]), wheel=True, steerable=True)
            wheel_diameter = 0.05 * mass_kg ** (1 / 3)
            gear_drag_area = 2 * 0.9 * 0.35 * wheel_diameter**2 + 2 * 1.0 * height * 0.003 * mass_kg ** (1 / 3)
    for surface in surfaces:
        tip = surface.leading_edge[-1] + np.array([0.5 * surface.chord[-1], 0, 0])
        for side in (1, -1) if surface.symmetric else (1,):
            label = surface.name if not surface.symmetric else f"{surface.name} {'right' if side > 0 else 'left'} tip"
            add(label, tip * np.array([1, side, 1]))
    return contacts, float(gear_drag_area)


def reference_center(document: dict[str, Any], assumptions: list[str]) -> np.ndarray | None:
    reference = np.array(document.get("xyz_ref") or [0, 0, 0], dtype=float)
    target = (document.get("design_requirements") or {}).get("cg_target")
    if target and target.get("x_forward_m") is not None:
        reference[0] = 0.5 * (target["x_forward_m"] + target["x_aft_m"])
        return reference
    if np.any(reference != 0):
        return reference
    return None


def neutral_point_x(package: dict[str, Any], center_x: float) -> float:
    from .flight_core import FlightCore

    core = FlightCore(package)
    speed = package["cruise_speed_m_s"]
    low, high = core.coefficients(speed, 1.0), core.coefficients(speed, 3.0)
    margin = -(high["Cm"] - low["Cm"]) / (high["CL"] - low["CL"])
    return center_x + margin * package["reference"]["chord_m"]


# Plans state how far back the centre of gravity is, never how high. The height moves the neutral point at high lift.
CENTER_HEIGHT_NOTES = {
    "estimated": "Höhe des Schwerpunkts nicht gemessen, grobe Schätzung aus dem Dokument",
    "wing_root_nose": "Höhe des Schwerpunkts unbekannt, angenommen auf Höhe der Flügelnase an der Wurzel",
    "zero": "Höhe des Schwerpunkts unbekannt, angenommen auf der Bezugslinie des Dokuments",
}


def raise_cruise_speed_to_trim(package: dict[str, Any]) -> None:
    """Flying wings with little elevon travel cannot hold the high lift of the usual cruise speed; they fly faster."""
    from .flight_core import FlightCore

    core = FlightCore(package)
    for factor in (1.0, 1.1, 1.2, 1.3, 1.4, 1.5):
        speed = factor * package["cruise_speed_m_s"]
        if core.trim(speed)["converged"]:
            package["cruise_speed_m_s"] = speed
            return


def give_v_tail_a_rudder(surfaces: list[Surface], assumptions: list[str]) -> None:
    """Documents may call the devices of a V tail elevators. If nothing else can turn the aircraft, they must be ruddervators."""
    devices = [(surface, device) for surface in surfaces for device in surface.devices]
    if any(device.role not in ("elevator", "flap") for _, device in devices):
        return
    for surface, device in devices:
        if surface.role == "v_tail" and device.role == "elevator":
            device.role = "ruddervator"
            assumptions.append(f"Klappen an {surface.name} steuern Höhe und Seite, das Dokument nennt nur Höhenruder")


def read_strength(path: Path | None) -> dict[str, float] | None:
    """Root bending limits from a structure_strength file of the construction plugin."""
    if path is None:
        return None
    entries = json.loads(path.read_text(encoding="utf-8"))["structure_strength"]
    wing = next(e for e in entries if e["attached_to"] in ("main_wing", "Tragflaeche") or e.get("surface_type") == "main_wing")
    root = min(wing["stations"], key=lambda station: abs(station["y_m"]))
    return {"limit_root_moment_nm": root["limit_moment_nm"], "ultimate_root_moment_nm": root["ultimate_moment_nm"], "source": wing.get("source", "")}


def build_package(document: dict[str, Any], strength_file: Path | None = None) -> tuple[dict[str, Any], list[Node], np.ndarray]:
    assumptions: list[str] = []
    surfaces = [read_surface(name, wing, assumptions) for name, wing in document["wings"].items()]
    give_v_tail_a_rudder(surfaces, assumptions)
    wing = next(s for s in surfaces if s.role == "main_wing")
    bodies = read_bodies(document)
    chord, chord_leading_edge = mean_chord(wing)
    span = 2 * float(wing.leading_edge[-1, 1])
    aspect_ratio = span**2 / wing.area

    documented = mass_model.from_document(document, surfaces, bodies, reference_center(document, []), assumptions)
    mass_kg = documented[0] if documented else document.get("total_mass_kg")
    known = KNOWN_DATA.get(document["name"], {})
    if not mass_kg and "mass_kg" in known:
        mass_kg = known["mass_kg"]
        assumptions.append(f"Fluggewicht nicht im Dokument, {'geschätzt vom da3Dalus-Agenten' if known.get('is_estimated') else 'aus Messung oder Bauplanangabe'}: {mass_kg:.2f} kg")
    if not mass_kg:
        mass_kg = ASSUMED_WING_LOADING_KG_M2 * wing.area * max(0.4, min(1.6, span / 1.5))
        assumptions.append(f"Fluggewicht nicht im Dokument, geschätzt: {mass_kg:.2f} kg")
    stall_speed = np.sqrt(2 * mass_kg * GRAVITY / (SEA_LEVEL_DENSITY * wing.area * 1.1))
    cruise_speed = 1.5 * stall_speed

    main_bodies = [b for b in bodies if b.role in ("fuselage", "spinner")]
    foremost = min(main_bodies, key=lambda b: b.centers[0, 0], default=None)
    nose = foremost.centers[0] if foremost is not None else wing.leading_edge[0]
    has_spinner = any(b.role == "spinner" for b in bodies)
    parts = {part["kind"] for part in document.get("installations") or []}
    # Without a list of parts a spinner tells a motor aircraft. A glider may have a motor for short climbs too.
    is_glider = aspect_ratio > GLIDER_ASPECT_RATIO and "landing_gear" not in parts and ("motor" in parts or not has_spinner)
    propulsion = build_propulsion(document, mass_kg, np.array(nose, dtype=float), is_glider, cruise_speed, assumptions, known.get("propulsion", {}), any(s.role in ("horizontal_tail", "v_tail") for s in surfaces))
    if is_glider:
        assumptions.append(f"Als Segler erkannt (große Streckung, {'kein Fahrwerk in der Teileliste' if 'motor' in parts else 'kein Spinner'}): Klapppropeller, kein Fahrwerk")

    center = documented[1] if documented else reference_center(document, assumptions)
    center_known = center is not None
    if center is None:
        center = np.array([chord_leading_edge + 0.25 * chord, 0.0, float(wing.leading_edge[0, 2])])

    has_landing_gear = "landing_gear" in parts or not is_glider and known.get("has_landing_gear", True)

    def assemble(center: np.ndarray) -> dict[str, Any]:
        polars: list[dict] = []
        polar_index: dict = {}
        strips = [strip for i, s in enumerate(surfaces) for strip in build_strips(s, i, center, polars, polar_index)]
        add_fin_images(strips, surfaces, bodies, center)
        measured = known.get("inertia_kg_m2")
        if measured:
            tensor = np.array([[measured["ixx"], 0.0, measured["ixz"]], [0.0, measured["iyy"], 0.0], [measured["ixz"], 0.0, measured["izz"]]])
        else:
            tensor = documented[2] if documented else mass_model.estimate_inertia(mass_kg, center, surfaces, bodies, np.array(nose), [])
        contacts, gear_drag = build_contacts(surfaces, bodies, center, mass_kg, propulsion, has_wheels=has_landing_gear)
        body_segments = []
        for body in bodies:
            if body.role in ("canopy", "spinner"):
                continue
            for segment in aerodynamic_segments(body):
                body_segments.append({"center_m": to_body(segment.pop("center"), center), **segment})
        return {
            "format": 1, "name": document["name"], "mass_kg": mass_kg,
            # The body frame turns the document frame about y, so the product xz keeps its sign.
            "inertia_kg_m2": {"ixx": tensor[0, 0], "iyy": tensor[1, 1], "izz": tensor[2, 2], "ixz": -tensor[0, 2]},
            "reference": {"area_m2": wing.area, "span_m": span, "chord_m": chord},
            "extra_drag_area_m2": gear_drag + 0.0015 * wing.area, "landing_gear_drag_area_m2": gear_drag, "servo_rate_deg_per_s": 400.0, "cruise_speed_m_s": cruise_speed,
            "half_wing": mass_model.half_wing(document, wing, mass_kg), "strength": read_strength(strength_file), "polars": polars, "strips": strips, "body_segments": body_segments, "contacts": contacts,
            "propulsion": {k: v for k, v in propulsion.items() if k not in ("position", "thrust_direction")}
            | {"position_m": to_body(propulsion["position"], center), "thrust_dir": to_body(propulsion["thrust_direction"])},
            "is_glider": is_glider, "center_of_gravity_document_m": center.tolist(),
        }

    package = assemble(center)
    if not center_known:
        neutral_point = neutral_point_x(package, center[0])
        center = np.array([neutral_point - 0.10 * chord, 0.0, center[2]])
        assumptions.append(f"Schwerpunkt nicht im Dokument: 10 % Stabilitätsmaß vor dem berechneten Neutralpunkt, x = {center[0]:.3f} m")
        package = assemble(center)
    elif not documented and "inertia_kg_m2" not in known:  # both come with a real centre of gravity
        assumptions.append(CENTER_HEIGHT_NOTES[known.get("center_of_gravity_height", "estimated")])
    if "inertia_kg_m2" in known:
        assumptions.append("Trägheit aus Messung am echten Flugzeug, Kopplung zwischen Rollen und Gieren als 0 angenommen")
    elif not documented:
        mass_model.estimate_inertia(mass_kg, center, surfaces, bodies, np.array(nose), assumptions)
    if has_landing_gear:
        assumptions.append("Spornradfahrwerk ergänzt, im Dokument steht keines")
    elif not is_glider:
        assumptions.append("Kein Fahrwerk: Start aus der Hand")
    if package["strength"] is None:
        assumptions.append("Festigkeit unbekannt: Der Flügel kann in der Simulation nicht brechen")

    raise_cruise_speed_to_trim(package)

    nodes = [node for s in surfaces for node in surface_nodes(s)] + [body_node(b) for b in bodies]
    strips = package["strips"]
    package["controls"] = [
        {
            "node": node.name, "axis": to_game_axes(node.hinge_axis).tolist(),
            "strip": next((i for i, s in enumerate(strips) if s["surface_name"] == node.strip_surface and s["device_role"] == node.strip_role and s["right_half"] == node.right_half), -1),
        }
        for node in nodes if node.hinge_axis is not None
    ]
    package["assumptions"] = assumptions
    return package, nodes, center


def write_package(document: dict[str, Any], folder: Path, strength_file: Path | None = None) -> dict[str, Any]:
    package, nodes, center = build_package(document, strength_file)
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "aircraft.json").write_text(json.dumps(package, ensure_ascii=False, separators=(",", ":"), default=lambda value: value.item()), encoding="utf-8")
    write_glb(folder / "model.glb", document["name"], nodes, center)
    return package
