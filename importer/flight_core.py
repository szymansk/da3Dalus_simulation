"""ctypes access to the C++ flight core, for trim, the neutral point and validation."""

from __future__ import annotations

import ctypes
import json
from pathlib import Path
from typing import Any

import numpy as np

REPOSITORY = Path(__file__).resolve().parent.parent
_DOUBLES = ctypes.POINTER(ctypes.c_double)


def _library() -> ctypes.CDLL:
    path = REPOSITORY / "build" / "libflight_core_c.dylib"
    if not path.exists():
        raise FileNotFoundError(f"{path} is missing; build the project first (see README)")
    library = ctypes.CDLL(str(path))
    library.fc_create.restype = ctypes.c_void_p
    library.fc_create.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int]
    library.fc_destroy.argtypes = [ctypes.c_void_p]
    library.fc_steady_loads.argtypes = [ctypes.c_void_p] + [ctypes.c_double] * 3 + [_DOUBLES] + [ctypes.c_double] * 4 + [_DOUBLES]
    library.fc_trim.argtypes = [ctypes.c_void_p, ctypes.c_double, _DOUBLES]
    library.fc_set_trim.argtypes = [ctypes.c_void_p] + [ctypes.c_double] * 3
    library.fc_launch.argtypes = [ctypes.c_void_p, ctypes.c_double, ctypes.c_double]
    library.fc_place_on_ground.argtypes = [ctypes.c_void_p]
    library.fc_set_weather.argtypes = [ctypes.c_void_p] + [ctypes.c_double] * 4
    library.fc_step.argtypes = [ctypes.c_void_p, ctypes.c_double, _DOUBLES, _DOUBLES]
    return library


class FlightCore:
    STEP_FIELDS = ("north", "east", "down", "qw", "qx", "qy", "qz", "vn", "ve", "vd", "p", "q", "r", "airspeed", "alpha_deg", "beta_deg",
                   "load_factor", "thrust", "propeller_speed", "on_ground", "crashed", "root_moment_right", "root_moment_left")

    def __init__(self, aircraft: dict[str, Any]):
        self._library = _library()
        error = ctypes.create_string_buffer(512)
        self._handle = self._library.fc_create(json.dumps(aircraft).encode(), error, len(error))
        if not self._handle:
            raise ValueError(error.value.decode())
        self.aircraft = aircraft

    def __del__(self) -> None:
        if getattr(self, "_handle", None):
            self._library.fc_destroy(self._handle)

    def steady_loads(self, airspeed: float, alpha_deg: float, beta_deg: float = 0, rates=(0, 0, 0), aileron: float = 0, elevator: float = 0, rudder: float = 0, flap: float = 0) -> np.ndarray:
        out = (ctypes.c_double * 6)()
        self._library.fc_steady_loads(self._handle, airspeed, np.radians(alpha_deg), np.radians(beta_deg), (ctypes.c_double * 3)(*rates), aileron, elevator, rudder, flap, out)
        return np.array(out)

    def coefficients(self, airspeed: float, alpha_deg: float, beta_deg: float = 0, density: float | None = None, **kwargs) -> dict[str, float]:
        """Wind axis lift and drag, body axis moments, referred to wing area, span and mean chord."""
        fx, fy, fz, mx, my, mz = self.steady_loads(airspeed, alpha_deg, beta_deg, **kwargs)
        reference = self.aircraft["reference"]
        density = density or 101325 / (287.05287 * 293.15)
        q_area = 0.5 * density * airspeed**2 * reference["area_m2"]
        a = np.radians(alpha_deg)
        return {
            "CL": (fx * np.sin(a) - fz * np.cos(a)) / q_area, "CD": (-fx * np.cos(a) - fz * np.sin(a)) / q_area, "CY": fy / q_area,
            "Cl": mx / q_area / reference["span_m"], "Cm": my / q_area / reference["chord_m"], "Cn": mz / q_area / reference["span_m"],
        }

    def trim(self, airspeed: float) -> dict[str, float]:
        out = (ctypes.c_double * 5)()
        self._library.fc_trim(self._handle, airspeed, out)
        return dict(zip(("converged", "alpha_deg", "elevator", "thrust", "throttle"), out))

    def set_trim(self, aileron: float, elevator: float, rudder: float) -> None:
        self._library.fc_set_trim(self._handle, aileron, elevator, rudder)

    def launch(self, height: float, speed: float) -> None:
        self._library.fc_launch(self._handle, height, speed)

    def place_on_ground(self) -> None:
        self._library.fc_place_on_ground(self._handle)

    def set_weather(self, wind_speed: float, wind_from_deg: float, gustiness: float, convective_velocity: float) -> None:
        self._library.fc_set_weather(self._handle, wind_speed, wind_from_deg, gustiness, convective_velocity)

    def step(self, dt: float, aileron: float = 0, elevator: float = 0, rudder: float = 0, throttle: float = 0, flap: float = 0) -> dict[str, float]:
        out = (ctypes.c_double * 23)()
        self._library.fc_step(self._handle, dt, (ctypes.c_double * 5)(aileron, elevator, rudder, throttle, flap), out)
        return dict(zip(self.STEP_FIELDS, out))
