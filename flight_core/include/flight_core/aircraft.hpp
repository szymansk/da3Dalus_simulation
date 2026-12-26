#pragma once
#include <string>
#include <vector>

#include "flight_core/math3d.hpp"

// Aircraft description read from the importer's aircraft.json.
// Body frame: x forward, y right, z down, origin at the centre of gravity. SI units.
namespace flight_core {

// Section polar over angle of attack, Reynolds number and control deflection.
struct Polar {
    std::vector<double> alpha_deg, reynolds, deflection_deg;
    std::vector<double> cl, cd, cm;  // [deflection][reynolds][alpha]
    struct Coefficients { double cl, cd, cm; };
    Coefficients lookup(double alpha_deg_value, double reynolds_value, double deflection_deg_value) const;
};

// Share of each pilot command in the deflection of one strip.
struct ControlMix { double aileron = 0, elevator = 0, rudder = 0, flap = 0; };

struct Strip {
    int surface = 0;
    int polar = 0;
    Vec3 bound_left, bound_right;  // ends of the quarter chord line
    Vec3 quarter_chord, three_quarter_chord;
    Vec3 chord_dir;   // leading edge to trailing edge
    Vec3 normal_dir;  // direction of positive lift
    double chord = 0, width = 0;
    ControlMix mix;
    double max_trailing_edge_down_deg = 0, max_trailing_edge_up_deg = 0;
    bool all_moving = false;
    double span_station = 0;  // signed distance from the symmetry plane, m
    bool is_main_wing = false;
    double body_image_z = 0, body_image_share = 0;  // fin on a body: height of its root and strength of its image
};

struct BodySegment {
    Vec3 center;
    double length = 0;
    double area_front = 0, area_rear = 0;
    double width = 0, height = 0, wetted_area = 0;
    double potential_flow_share = 1;  // 0 behind the assumed separation point
};

struct Propulsion {
    bool present = false;
    bool folding = false;
    Vec3 position;
    Vec3 thrust_dir{1, 0, 0};
    double diameter = 0, inertia = 0;
    double spin_sign = 1;  // +1: clockwise seen from behind
    std::vector<double> advance_ratio, thrust_coefficient, power_coefficient;
    double motor_kv_rad_per_volt_second = 0, circuit_resistance = 0, no_load_current = 0, max_current = 0;
    int battery_cells = 0;
    double battery_capacity_ah = 0;
};

struct ContactPoint {
    Vec3 position;
    double stiffness = 0, damping = 0;
    double rolling_friction = 0, sliding_friction = 0;
    bool is_wheel = false, is_steerable = false;
    std::string name;
};

struct Aircraft {
    std::string name;
    double mass = 0;
    double ixx = 0, iyy = 0, izz = 0, ixz = 0;
    double reference_area = 0, reference_span = 0, reference_chord = 0;
    double extra_drag_area = 0;
    double servo_rate_deg_per_s = 400;
    double cruise_speed = 0;
    double limit_root_moment = 0, ultimate_root_moment = 0;  // 0: unknown
    double half_wing_mass = 0, half_wing_center = 0;         // kg, distance from the symmetry plane in m
    std::vector<Polar> polars;
    std::vector<Strip> strips;
    std::vector<BodySegment> body_segments;
    std::vector<ContactPoint> contacts;
    Propulsion propulsion;

    static Aircraft from_json(const std::string &text);
};

}  // namespace flight_core
