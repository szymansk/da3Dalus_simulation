#include "flight_core/simulator.hpp"

#include <array>

namespace flight_core {
namespace {

constexpr double kSubstep = 0.001;            // s
constexpr int kGustInterval = 4;              // substeps between wind samples
constexpr double kCrashSpeedBody = 4.0;       // m/s, normal speed of a point that is not a wheel
constexpr double kCrashSpeedWheel = 5.0;      // m/s
constexpr double kFoldingBrake = 300;         // rad/s^2, the motor brake stops a folding propeller
constexpr double kStallLagChords = 4.5;       // travel in chords until separation follows the angle of attack
constexpr double kAttachedSlope = 0.1;        // lift coefficient per degree while the flow is still attached
constexpr double kStaticFrictionSpeed = 0.15; // m/s, regularisation of Coulomb friction

// Induced velocity per unit circulation of a straight filament from a point to infinity.
Vec3 semi_infinite_filament(const Vec3 &start, const Vec3 &direction, const Vec3 &point, double core) {
    const Vec3 r = point - start;
    const double distance = std::sqrt(dot(r, r) + core * core);
    const double along = dot(direction, r);
    return cross(direction, r) * (1 / (4 * kPi * distance * std::max(distance - along, 1e-9)));
}

Vec3 finite_filament(const Vec3 &a, const Vec3 &b, const Vec3 &point, double core) {
    const Vec3 r1 = point - a, r2 = point - b, r0 = b - a;
    const Vec3 c = cross(r1, r2);
    const double l1 = length(r1), l2 = length(r2);
    const double denominator = dot(c, c) + core * core * dot(r0, r0);
    if (denominator < 1e-12 || l1 < 1e-9 || l2 < 1e-9) return {};
    return c * (dot(r0, r1 * (1 / l1) - r2 * (1 / l2)) / (4 * kPi * denominator));
}

}  // namespace

Simulator::Simulator(Aircraft aircraft, uint32_t seed) : atmosphere(seed), aircraft_(std::move(aircraft)) {
    const size_t n = aircraft_.strips.size();
    circulation_.assign(n, 0);
    deflection_deg_.assign(n, 0);
    gusts_.assign(n, {});
    pull_.assign(n, 0);
    lagged_alpha_deg_.assign(n, std::nan(""));
    build_influence_matrix();
}

void Simulator::build_influence_matrix() {
    const auto &strips = aircraft_.strips;
    const size_t n = strips.size();
    const Vec3 downstream{-1, 0, 0};
    influence_.assign(n * n, {});
    force_influence_.assign(n * n, {});
    for (size_t i = 0; i < n; ++i) {
        // Weissinger's method: the wash is taken at three quarters of the chord, bound vortices included.
        // It holds the section's own two-dimensional share, which the polars already contain; the
        // diagonal takes that share out again. This stays valid for swept and slender surfaces.
        const Vec3 &p = strips[i].three_quarter_chord;
        for (size_t j = 0; j < n; ++j) {
            const bool same_surface = strips[i].surface == strips[j].surface;
            const double core = same_surface ? 1e-4 : 0.5 * strips[j].width;
            const Vec3 &a = strips[j].bound_left, &b = strips[j].bound_right;
            const auto trailing = [&](const Vec3 &at) {
                return semi_infinite_filament(b, downstream, at, core) - semi_infinite_filament(a, downstream, at, core);
            };
            Vec3 v = trailing(p);
            v += finite_filament(a, b, p, core);
            // The body closes the root of a fin: an image of the fin below it, weaker than behind an endless wall.
            const bool has_image = same_surface && strips[j].body_image_share > 0;
            const Vec3 image_left{b.x, b.y, 2 * strips[j].body_image_z - b.z}, image_right{a.x, a.y, 2 * strips[j].body_image_z - a.z};
            const auto image_trailing = [&](const Vec3 &at) {
                return (semi_infinite_filament(image_right, downstream, at, core) - semi_infinite_filament(image_left, downstream, at, core)) * strips[j].body_image_share;
            };
            if (has_image) v += image_trailing(p) + finite_filament(image_left, image_right, p, core) * strips[j].body_image_share;
            if (i == j) v += strips[i].normal_dir * (1 / (kPi * strips[i].chord));
            // Body axes (x forward, z down) are a rotation of the geometry frame, so signs carry over.
            influence_[i * n + j] = v;
            // The force acts on the bound vortex, so its direction follows from the wash there.
            const Vec3 &q = strips[i].quarter_chord;
            Vec3 at_bound = trailing(q);
            if (!same_surface) at_bound += finite_filament(a, b, q, core);
            if (has_image) at_bound += image_trailing(q);
            force_influence_[i * n + j] = at_bound;
        }
    }
    // The circulation relaxes along (I + G)^-1 with the inviscid lift slope 2 pi, where G is the effect
    // of the wash on the circulation. Without it narrow strips on a deep chord would oscillate.
    std::vector<double> m(n * n);
    relaxation_.assign(n * n, 0.0);
    for (size_t i = 0; i < n; ++i) {
        for (size_t j = 0; j < n; ++j)
            m[i * n + j] = (i == j ? 1.0 : 0.0) - kPi * strips[i].chord * dot(influence_[i * n + j], strips[i].normal_dir);
        relaxation_[i * n + i] = 1;
    }
    for (size_t column = 0; column < n; ++column) {  // Gauss-Jordan with row pivoting
        size_t pivot = column;
        for (size_t row = column + 1; row < n; ++row)
            if (std::abs(m[row * n + column]) > std::abs(m[pivot * n + column])) pivot = row;
        for (size_t k = 0; k < n && pivot != column; ++k) {
            std::swap(m[pivot * n + k], m[column * n + k]);
            std::swap(relaxation_[pivot * n + k], relaxation_[column * n + k]);
        }
        const double scale = 1 / m[column * n + column];
        for (size_t k = 0; k < n; ++k) { m[column * n + k] *= scale; relaxation_[column * n + k] *= scale; }
        for (size_t row = 0; row < n; ++row) {
            const double factor = m[row * n + column];
            if (row == column || factor == 0) continue;
            for (size_t k = 0; k < n; ++k) {
                m[row * n + k] -= factor * m[column * n + k];
                relaxation_[row * n + k] -= factor * relaxation_[column * n + k];
            }
        }
    }
}

void Simulator::reset(const State &state) {
    state_ = state;
    telemetry_ = {};
    std::fill(circulation_.begin(), circulation_.end(), 0.0);
    std::fill(lagged_alpha_deg_.begin(), lagged_alpha_deg_.end(), std::nan(""));
    std::fill(deflection_deg_.begin(), deflection_deg_.end(), 0.0);
    lost_wing_side_ = 0;
    gust_countdown_ = 0;
}

void Simulator::launch(const Vec3 &position, double heading_rad, double airspeed) {
    State s;
    s.position = position;
    const TrimResult trim = trim_level_flight(airspeed);
    const double pitch = trim.converged ? trim.angle_of_attack_deg * kDegToRad : 0.05;
    s.attitude = Quat::from_euler(0, pitch, heading_rad);
    s.velocity = Vec3{airspeed * std::cos(heading_rad), airspeed * std::sin(heading_rad), 0} + mean_wind_at(position);
    reset(s);
}

void Simulator::throw_by_hand(const Vec3 &position, double heading_rad, double ground_speed) {
    const Vec3 direction{std::cos(heading_rad), std::sin(heading_rad), 0};
    launch(position, heading_rad, std::max(1.0, ground_speed - dot(mean_wind_at(position), direction)));
    state_.velocity = direction * ground_speed;
}

Vec3 Simulator::mean_wind_at(const Vec3 &position) const {
    return atmosphere.mean_wind(std::max(0.0, -position.z - atmosphere.terrain.height(position.x, position.y)));
}

void Simulator::place_on_ground(double north, double east, double heading_rad) {
    // Three wheels define the resting attitude; without wheels the body lies level.
    double pitch = 0, lowest = 0;
    const ContactPoint *front = nullptr, *rear = nullptr;
    for (const auto &c : aircraft_.contacts) {
        if (!c.is_wheel) continue;
        if (!front || c.position.x > front->position.x) front = &c;
        if (!rear || c.position.x < rear->position.x) rear = &c;
    }
    if (front && rear && front != rear)
        pitch = std::atan2(front->position.z - rear->position.z, front->position.x - rear->position.x);
    const Quat attitude = Quat::from_euler(0, pitch, heading_rad);
    for (const auto &c : aircraft_.contacts) lowest = std::max(lowest, attitude.rotate(c.position).z);
    State s;
    s.attitude = attitude;
    s.position = {north, east, -atmosphere.terrain.height(north, east) - lowest};
    reset(s);
}

void Simulator::mark_crashed(const std::string &reason) {
    if (telemetry_.crashed) return;
    telemetry_.crashed = true;
    telemetry_.crash_reason = reason;
}

void Simulator::move_servos(double dt, const Commands &c) {
    const double aileron = clamp(c.aileron + trim_.aileron, -1, 1);
    const double elevator = clamp(c.elevator + trim_.elevator, -1, 1);
    const double rudder = clamp(c.rudder + trim_.rudder, -1, 1);
    const double flap = clamp(c.flap, 0, 1);
    for (size_t i = 0; i < aircraft_.strips.size(); ++i) {
        const Strip &s = aircraft_.strips[i];
        const double command = clamp(s.mix.aileron * aileron + s.mix.elevator * elevator + s.mix.rudder * rudder + s.mix.flap * flap, -1, 1);
        const double target = command >= 0 ? command * s.max_trailing_edge_down_deg : command * s.max_trailing_edge_up_deg;
        const double limit = aircraft_.servo_rate_deg_per_s * dt;
        deflection_deg_[i] += clamp(target - deflection_deg_[i], -limit, limit);
    }
}

Loads Simulator::strip_loads(const Vec3 &air_velocity, const Vec3 &angular_velocity, const std::vector<Vec3> *gusts,
                             const Slipstream &slipstream, double induced_factor, double dt, bool to_steady_state) {
    const auto &strips = aircraft_.strips;
    const size_t n = strips.size();
    const double density = atmosphere.air_density(), viscosity = atmosphere.dynamic_viscosity();
    Loads total;
    double moment_left = 0, moment_right = 0, stalled_area = 0, wing_area = 0;
    std::vector<double> &pull = pull_;  // step towards the quasi-steady circulation, before relaxation
    for (size_t i = 0; i < n; ++i) {
        const Strip &s = strips[i];
        if (s.is_main_wing && lost_wing_side_ * s.span_station > 0) { pull[i] = 0; circulation_[i] = 0; continue; }
        // Air flow relative to the strip. The three-quarter chord point senses rotation (thin airfoil theory).
        Vec3 flow = -(air_velocity + cross(angular_velocity, s.three_quarter_chord));
        if (gusts) flow += (*gusts)[i];
        if (slipstream.radius > 0) {
            const Vec3 offset = s.quarter_chord - aircraft_.propulsion.position;
            const Vec3 axis = aircraft_.propulsion.thrust_dir;
            // The slipstream drifts with its own speed plus the air flow, not straight along a tilted shaft.
            const Vec3 drift = -air_velocity - axis * slipstream.axial;
            const double drift_speed = length(drift);
            const Vec3 centre_line = drift_speed > 0.1 ? drift * (1 / drift_speed) : -axis;
            if (dot(offset, axis) < 0) {
                const Vec3 radial = offset - centre_line * dot(offset, centre_line);
                const double radius = length(radial);
                const double inside = clamp((slipstream.radius + 0.5 * s.width - radius) / s.width, 0, 1);
                flow += axis * (-slipstream.axial * inside);
                // The slipstream turns with the propeller; +x spin is clockwise seen from behind.
                if (radius > 1e-3) flow += cross(axis, radial * (1 / radius)) * (slipstream.swirl * inside);
            }
        }
        Vec3 induced, induced_at_bound;
        for (size_t j = 0; j < n; ++j) {
            induced += influence_[i * n + j] * circulation_[j];
            induced_at_bound += force_influence_[i * n + j] * circulation_[j];
        }
        const Vec3 force_flow = flow + induced_at_bound * induced_factor;
        flow += induced * induced_factor;

        Vec3 chord_dir = s.chord_dir, normal_dir = s.normal_dir;
        double polar_deflection = deflection_deg_[i];
        if (s.all_moving) {  // the whole section turns
            const double d = deflection_deg_[i] * kDegToRad;
            chord_dir = s.chord_dir * std::cos(d) - s.normal_dir * std::sin(d);
            normal_dir = s.normal_dir * std::cos(d) + s.chord_dir * std::sin(d);
            polar_deflection = 0;
        }
        const double along = dot(flow, chord_dir), up = dot(flow, normal_dir);
        const double speed = std::sqrt(along * along + up * up);
        if (speed < 0.05) { pull[i] = 0; circulation_[i] = 0; continue; }
        const double alpha_deg = std::atan2(up, along) / kDegToRad;
        // Dynamic stall after the idea of Goman and Khrabrov: separation follows the angle of attack late, while
        // attached lift follows at once. A quick pull reaches more lift than the polar, recovery takes longer.
        double &lagged = lagged_alpha_deg_[i];
        if (to_steady_state || std::isnan(lagged)) lagged = alpha_deg;
        const double ahead = std::remainder(alpha_deg - lagged, 360.0);
        if (!to_steady_state) lagged = std::remainder(lagged + ahead * std::min(1.0, dt * speed / (kStallLagChords * s.chord)), 360.0);
        auto c = aircraft_.polars[s.polar].lookup(lagged, density * speed * s.chord / viscosity, polar_deflection);
        c.cl += kAttachedSlope * clamp(ahead, -8, 8) * clamp((35 - std::abs(alpha_deg)) / 15, 0, 1);
        const double steady = 0.5 * speed * s.chord * c.cl;
        // First order lag of the circulation, about two chords of travel (stands in for Wagner's function).
        const double share = to_steady_state ? 0.3 : std::min(0.3, dt * speed / (2 * s.chord));
        pull[i] = (steady - circulation_[i]) * share;

        const double area = s.chord * s.width;
        const double q_area = 0.5 * density * speed * speed * area;
        const double force_along = dot(force_flow, chord_dir), force_up = dot(force_flow, normal_dir);
        const double force_speed = std::max(0.05, std::hypot(force_along, force_up));
        const Vec3 drag_dir = (chord_dir * force_along + normal_dir * force_up) * (1 / force_speed);
        const Vec3 lift_dir = (normal_dir * force_along - chord_dir * force_up) * (1 / force_speed);
        const Vec3 force = lift_dir * (density * speed * circulation_[i] * s.width) + drag_dir * (q_area * c.cd);
        // A positive section moment turns the nose towards the lift side, about normal x chord.
        const Vec3 span_axis = cross(normal_dir, chord_dir);
        total.force += force;
        total.moment += cross(s.quarter_chord, force) + span_axis * (q_area * s.chord * c.cm);
        // The trailing vortices run along the rear three quarters of the chord. Air crossing them in a
        // sideslip lifts one end of the strip and lowers the other.
        const Vec3 lift_on_vortex = cross(flow, chord_dir * (0.75 * s.chord)) * (density * circulation_[i]);
        total.moment += cross(s.bound_right - s.bound_left, lift_on_vortex);

        if (s.is_main_wing) {
            wing_area += area;
            const double side = lagged > 0 ? 1 : -1, reynolds = density * speed * s.chord / viscosity;
            const auto lift_at = [&](double angle) { return side * aircraft_.polars[s.polar].lookup(angle, reynolds, polar_deflection).cl; };
            const bool past_maximum = std::abs(lagged) > 8 && lift_at(lagged + side) < lift_at(lagged);
            if (past_maximum) stalled_area += area;
            const double bending = -force.z * std::abs(s.span_station);
            (s.span_station > 0 ? moment_right : moment_left) += bending;
        }
    }
    for (size_t i = 0; i < n; ++i) {
        double change = 0;
        for (size_t j = 0; j < n; ++j) change += relaxation_[i * n + j] * pull[j];
        circulation_[i] += change;
    }
    if (!to_steady_state) {
        telemetry_.root_moment_left = moment_left;
        telemetry_.root_moment_right = moment_right;
        telemetry_.stalled_share = wing_area > 0 ? stalled_area / wing_area : 0;
    }
    return total;
}

Loads Simulator::body_loads(const Vec3 &air_velocity, const Vec3 &angular_velocity) const {
    const double density = atmosphere.air_density(), viscosity = atmosphere.dynamic_viscosity();
    Loads total;
    double nose = -1e9, tail = 1e9;
    for (const auto &b : aircraft_.body_segments) {
        nose = std::max(nose, b.center.x);
        tail = std::min(tail, b.center.x);
    }
    const double body_length = std::max(0.1, nose - tail);
    for (const auto &b : aircraft_.body_segments) {
        const Vec3 flow = -(air_velocity + cross(angular_velocity, b.center));
        const Vec3 cross_flow{0, flow.y, flow.z};
        const double cross_speed = length(cross_flow);
        Vec3 force;
        // Slender body theory: side force from the growth of the cross-section (area_rear - area_front).
        force += cross_flow * (density * std::max(0.0, -flow.x) * (b.area_rear - b.area_front) * b.potential_flow_share);
        // Viscous cross-flow drag of a finite cylinder.
        const double facing = cross_speed > 1e-6 ? (std::abs(flow.y) * b.height + std::abs(flow.z) * b.width) / cross_speed : 0;
        force += cross_flow * (0.5 * density * 1.2 * 0.65 * facing * b.length * cross_speed);
        // Turbulent skin friction with a form factor of 1.3.
        const double axial_speed = std::abs(flow.x);
        if (axial_speed > 0.1) {
            const double re = std::max(2e4, density * axial_speed * body_length / viscosity);
            const double friction = 0.455 / std::pow(std::log10(re), 2.58);
            force.x += 0.5 * density * flow.x * axial_speed * 1.3 * friction * b.wetted_area;
        }
        total.force += force;
        total.moment += cross(b.center, force);
    }
    const double speed = length(air_velocity);
    total.force += air_velocity * (-0.5 * density * speed * aircraft_.extra_drag_area);
    return total;
}

double Simulator::battery_open_voltage() const {
    const Propulsion &p = aircraft_.propulsion;
    const double left = clamp(1 - state_.battery_charge_used / std::max(1e-6, p.battery_capacity_ah), 0, 1);
    // LiPo cell voltage over the remaining charge: common shape, not measured for one cell type.
    static const std::array<double, 6> charge{0, 0.05, 0.2, 0.5, 0.8, 1};
    static const std::array<double, 6> voltage{3.0, 3.5, 3.7, 3.82, 4.0, 4.2};
    size_t i = 1;
    while (i + 1 < charge.size() && left > charge[i]) ++i;
    const double f = (left - charge[i - 1]) / (charge[i] - charge[i - 1]);
    return p.battery_cells * (voltage[i - 1] + f * (voltage[i] - voltage[i - 1]));
}

double Simulator::propeller_coefficient(const std::vector<double> &table, double j) const {
    const auto &grid = aircraft_.propulsion.advance_ratio;
    if (j <= grid.front()) return table.front();
    if (j >= grid.back()) return table.back();
    const size_t high = std::upper_bound(grid.begin(), grid.end(), j) - grid.begin();
    const double f = (j - grid[high - 1]) / (grid[high] - grid[high - 1]);
    return table[high - 1] * (1 - f) + table[high] * f;
}

Loads Simulator::propulsion_loads(double dt, double throttle, const Vec3 &air_velocity, Slipstream &slipstream) {
    const Propulsion &p = aircraft_.propulsion;
    telemetry_.thrust = 0;
    telemetry_.motor_current = 0;
    if (!p.present) return {};
    const double open_voltage = battery_open_voltage();
    const double omega = state_.propeller_speed;
    double current = (open_voltage * throttle - omega / p.motor_kv_rad_per_volt_second) / p.circuit_resistance;
    current = throttle > 0.02 ? clamp(current, 0, p.max_current) : 0;  // the controller does not brake
    const double motor_torque = current > 0 ? std::max(0.0, current - p.no_load_current) / p.motor_kv_rad_per_volt_second : 0;
    const double inflow = dot(air_velocity, p.thrust_dir);
    const double density = atmosphere.air_density();
    const double turns = omega / (2 * kPi);
    double thrust = 0, load_torque = 0;
    const bool folded = p.folding && current <= 0;
    if (!folded) {
        const double safe_turns = std::max(turns, 1.0);
        const double j = inflow / (safe_turns * p.diameter);
        const double scale = density * safe_turns * safe_turns * std::pow(p.diameter, 4);
        thrust = propeller_coefficient(p.thrust_coefficient, j) * scale;
        load_torque = propeller_coefficient(p.power_coefficient, j) * scale * p.diameter / (2 * kPi);
    }
    if (folded) load_torque = p.inertia * kFoldingBrake;
    const double before = state_.propeller_speed;
    state_.propeller_speed = std::max(0.0, omega + (motor_torque - load_torque) / p.inertia * dt);
    state_.battery_charge_used += current * throttle * dt / 3600;
    const double shaft_torque = motor_torque;

    Loads out;
    out.force = p.thrust_dir * thrust;
    out.moment = cross(p.position, out.force);
    out.moment += p.thrust_dir * (-p.spin_sign * shaft_torque);
    const Vec3 spin = p.thrust_dir * (p.spin_sign * p.inertia * 0.5 * (before + state_.propeller_speed));
    out.moment += -cross(state_.angular_velocity, spin);

    // In a slanted inflow the advancing blade meets faster air than the retreating one. The difference at 70 %
    // of the radius moves the thrust sideways (P-factor) and leaves a net drag of the blades across the shaft.
    const Vec3 hub_velocity = air_velocity + cross(state_.angular_velocity, p.position);
    const Vec3 across = hub_velocity - p.thrust_dir * dot(hub_velocity, p.thrust_dir);
    const double across_speed = length(across), radius = 0.35 * p.diameter;
    if (!folded && turns > 5 && across_speed > 0.05) {
        const double change = std::min(0.5, across_speed / (omega * radius));
        const auto at_speed = [&](const std::vector<double> &table, double factor) {
            const double local = turns * factor;
            return propeller_coefficient(table, inflow / (local * p.diameter)) * density * local * local * std::pow(p.diameter, 4);
        };
        const double thrust_change = 0.5 * (at_speed(p.thrust_coefficient, 1 + change) - at_speed(p.thrust_coefficient, 1 - change));
        const double torque_change = 0.5 * p.diameter / (2 * kPi) * (at_speed(p.power_coefficient, 1 + change) - at_speed(p.power_coefficient, 1 - change));
        const Vec3 direction = across * (1 / across_speed);
        const Vec3 advancing_side = cross(direction, p.thrust_dir) * p.spin_sign;
        const Vec3 blade_drag = direction * (-0.5 * torque_change / radius);
        out.force += blade_drag;
        out.moment += cross(p.position, blade_drag) + cross(advancing_side, p.thrust_dir) * (0.5 * radius * thrust_change);
    }

    if (thrust > 0) {
        const double disc = kPi * p.diameter * p.diameter / 4;
        const double axial = std::max(0.0, inflow);
        const double at_disc = 0.5 * (-axial + std::sqrt(axial * axial + 2 * thrust / (density * disc)));
        // Fully contracted slipstream of momentum theory.
        slipstream.axial = 2 * at_disc;
        slipstream.radius = 0.5 * p.diameter * std::sqrt((axial + at_disc) / std::max(0.1, axial + 2 * at_disc));
        const double mass_flow = density * disc * std::max(0.5, axial + at_disc);
        slipstream.swirl = p.spin_sign * load_torque / (mass_flow * 0.67 * slipstream.radius);
    }
    telemetry_.thrust = thrust;
    telemetry_.motor_current = current;
    telemetry_.battery_voltage = open_voltage - current * throttle * 0.3 * p.circuit_resistance;
    return out;
}

Loads Simulator::contact_loads(double rudder) {
    Loads total;  // force in the world frame, moment in the body frame
    telemetry_.on_ground = false;
    for (const ContactPoint &c : aircraft_.contacts) {
        const Vec3 arm = state_.attitude.rotate(c.position);
        const Vec3 p = state_.position + arm;
        const double depth = p.z + atmosphere.terrain.height(p.x, p.y) + atmosphere.terrain.bump(p.x, p.y);
        if (depth <= 0) continue;
        const Vec3 up = atmosphere.terrain.up_normal(p.x, p.y);
        const Vec3 v = state_.velocity + state_.attitude.rotate(cross(state_.angular_velocity, c.position));
        const double sink = -dot(v, up);
        if (sink > (c.is_wheel ? kCrashSpeedWheel : kCrashSpeedBody)) mark_crashed(c.name);
        const double normal = clamp(c.stiffness * depth + c.damping * sink, 0, 60 * aircraft_.mass * kGravity);
        const Vec3 slide = v + up * sink;
        Vec3 friction;
        if (c.is_wheel) {
            const double steer = c.is_steerable ? rudder * 20 * kDegToRad * (c.position.x < 0 ? -1 : 1) : 0;
            Vec3 forward = state_.attitude.rotate({std::cos(steer), std::sin(steer), 0});
            forward = normalized(forward - up * dot(forward, up));
            const Vec3 side = cross(up, forward);
            const double vf = dot(slide, forward), vs = dot(slide, side);
            friction = forward * (-c.rolling_friction * (atmosphere.terrain.is_mown(p.x, p.y) ? 1.0 : 2.2) * normal * std::tanh(vf / kStaticFrictionSpeed)) +
                       side * (-c.sliding_friction * normal * std::tanh(vs / kStaticFrictionSpeed));
        } else {
            const double vs = length(slide);
            if (vs > 1e-6) friction = slide * (-c.sliding_friction * normal * std::tanh(vs / kStaticFrictionSpeed) / vs);
        }
        const Vec3 force = up * normal + friction;
        total.force += force;
        total.moment += cross(c.position, state_.attitude.inverse_rotate(force));
        telemetry_.on_ground = true;
    }
    return total;
}

void Simulator::substep(double dt, const Commands &commands) {
    move_servos(dt, commands);
    if (gust_countdown_-- <= 0) {
        gust_countdown_ = kGustInterval - 1;
        for (size_t i = 0; i < gusts_.size(); ++i)
            gusts_[i] = atmosphere.wind_at(state_.position + state_.attitude.rotate(aircraft_.strips[i].quarter_chord));
        const Vec3 center = atmosphere.wind_at(state_.position);
        for (Vec3 &g : gusts_) g = state_.attitude.inverse_rotate(g - center);
        gust_center_ = center;
    }
    const Vec3 air_velocity = state_.attitude.inverse_rotate(state_.velocity - gust_center_);
    const double airspeed = length(air_velocity);

    // The wake model assumes flow along the body axis. It fades out in hover and in deep stall.
    const double axial_share = airspeed > 0.5 ? clamp(air_velocity.x / airspeed, 0, 1) : 0;
    const double height = -state_.position.z - atmosphere.terrain.height(state_.position.x, state_.position.y);
    const double r = 16 * std::max(0.02, height) / std::max(0.1, aircraft_.reference_span);
    const double ground_effect = r * r / (1 + r * r);  // McCormick's factor on the induced velocity
    const double induced_factor = axial_share * axial_share * ground_effect;

    Slipstream slipstream;
    const double throttle = telemetry_.crashed ? 0 : clamp(commands.throttle, 0, 1);
    Loads loads = propulsion_loads(dt, throttle, air_velocity, slipstream);
    const Loads strips = strip_loads(air_velocity, state_.angular_velocity, &gusts_, slipstream, induced_factor, dt, false);
    const Loads body = body_loads(air_velocity, state_.angular_velocity);
    const Loads contact = contact_loads(clamp(commands.rudder + trim_.rudder, -1, 1));
    loads.force += strips.force + body.force;
    loads.moment += strips.moment + body.moment + contact.moment;

    telemetry_.airspeed = airspeed;
    telemetry_.angle_of_attack_deg = airspeed > 0.5 ? std::atan2(air_velocity.z, air_velocity.x) / kDegToRad : 0;
    telemetry_.sideslip_deg = airspeed > 0.5 ? std::asin(clamp(air_velocity.y / airspeed, -1, 1)) / kDegToRad : 0;
    const Vec3 contact_body = state_.attitude.inverse_rotate(contact.force);
    telemetry_.load_factor = -(loads.force.z + contact_body.z) / (aircraft_.mass * kGravity);
    telemetry_.specific_force_g = (loads.force + contact_body) * (1 / (aircraft_.mass * kGravity));

    // The wing's own mass resists the acceleration and relieves its root.
    const double relief = aircraft_.half_wing_mass * aircraft_.half_wing_center * telemetry_.load_factor * kGravity;
    telemetry_.root_moment_left -= relief;
    telemetry_.root_moment_right -= relief;

    if (aircraft_.ultimate_root_moment > 0 && !telemetry_.wing_broken) {
        const double worst = std::max(std::abs(telemetry_.root_moment_left), std::abs(telemetry_.root_moment_right));
        if (worst > aircraft_.ultimate_root_moment) {
            telemetry_.wing_broken = true;
            lost_wing_side_ = std::abs(telemetry_.root_moment_right) >= std::abs(telemetry_.root_moment_left) ? 1 : -1;
            telemetry_.lost_wing_side = lost_wing_side_;
        }
    }

    // Semi-implicit Euler for the rigid body.
    const Vec3 acceleration = (state_.attitude.rotate(loads.force) + contact.force) * (1 / aircraft_.mass) + Vec3{0, 0, kGravity};
    state_.velocity += acceleration * dt;
    state_.position += state_.velocity * dt;

    const Vec3 &w = state_.angular_velocity;
    const Vec3 momentum{aircraft_.ixx * w.x - aircraft_.ixz * w.z, aircraft_.iyy * w.y, aircraft_.izz * w.z - aircraft_.ixz * w.x};
    const Vec3 m = loads.moment - cross(w, momentum);
    const double determinant = aircraft_.ixx * aircraft_.izz - aircraft_.ixz * aircraft_.ixz;
    state_.angular_velocity += Vec3{(aircraft_.izz * m.x + aircraft_.ixz * m.z) / determinant, m.y / aircraft_.iyy,
                                    (aircraft_.ixz * m.x + aircraft_.ixx * m.z) / determinant} * dt;
    const Vec3 half = state_.angular_velocity * (0.5 * dt);
    state_.attitude = state_.attitude * Quat{1, half.x, half.y, half.z};
    state_.attitude.normalize();
}

void Simulator::step(double dt, const Commands &commands) {
    const int count = std::max(1, static_cast<int>(std::lround(dt / kSubstep)));
    atmosphere.set_thermal_center(state_.position.x, state_.position.y);
    atmosphere.step(dt);
    for (int i = 0; i < count; ++i) substep(dt / count, commands);
}

Loads Simulator::steady_loads(double airspeed, double alpha, double beta, const Vec3 &angular_velocity, const Commands &commands) {
    const auto saved_circulation = circulation_;
    const auto saved_deflection = deflection_deg_;
    const auto saved_alpha = lagged_alpha_deg_;
    move_servos(1e3, commands);
    const Vec3 v{airspeed * std::cos(alpha) * std::cos(beta), airspeed * std::sin(beta), airspeed * std::sin(alpha) * std::cos(beta)};
    Loads loads;
    for (int i = 0; i < 120; ++i) loads = strip_loads(v, angular_velocity, nullptr, {}, 1, 0, true);
    const Loads body = body_loads(v, angular_velocity);
    loads.force += body.force;
    loads.moment += body.moment;
    circulation_ = saved_circulation;
    deflection_deg_ = saved_deflection;
    lagged_alpha_deg_ = saved_alpha;
    return loads;
}

RotationResponse Simulator::rotation_response(double airspeed) {
    const TrimResult level = trim_level_flight(airspeed);
    const double alpha = level.converged ? level.angle_of_attack_deg * kDegToRad : 0;
    Commands trimmed;
    trimmed.elevator = level.converged ? level.elevator : 0;
    constexpr double kDeflection = 0.1;
    const double rate = 0.05 * airspeed / aircraft_.reference_span;
    const auto slopes = [&](const Vec3 &turn, const Commands &change, double step) {
        Commands up = trimmed, down = trimmed;
        up.aileron += change.aileron, up.elevator += change.elevator, up.rudder += change.rudder;
        down.aileron -= change.aileron, down.elevator -= change.elevator, down.rudder -= change.rudder;
        return (steady_loads(airspeed, alpha, 0, turn, up).moment - steady_loads(airspeed, alpha, 0, -turn, down).moment) * (0.5 / step);
    };
    const Commands trim = trim_;
    trim_ = {};
    RotationResponse r;
    r.acceleration.x = std::abs(slopes({}, {kDeflection, 0, 0, 0, 0}, kDeflection).x) / aircraft_.ixx;
    r.acceleration.y = std::abs(slopes({}, {0, kDeflection, 0, 0, 0}, kDeflection).y) / aircraft_.iyy;
    r.acceleration.z = std::abs(slopes({}, {0, 0, kDeflection, 0, 0}, kDeflection).z) / aircraft_.izz;
    r.damping.x = -slopes({rate, 0, 0}, {}, rate).x / aircraft_.ixx;
    r.damping.y = -slopes({0, rate, 0}, {}, rate).y / aircraft_.iyy;
    r.damping.z = -slopes({0, 0, rate}, {}, rate).z / aircraft_.izz;
    trim_ = trim;
    return r;
}

TrimResult Simulator::trim_level_flight(double airspeed) {
    const Commands saved = trim_;
    trim_ = {};
    double alpha = 3 * kDegToRad, elevator = 0;
    const double weight = aircraft_.mass * kGravity;
    TrimResult result;
    Loads loads;
    const auto residual = [&](double a, double e) {
        Commands c;
        c.elevator = e;
        loads = steady_loads(airspeed, a, 0, {}, c);
        const double lift = loads.force.x * std::sin(a) - loads.force.z * std::cos(a);
        return std::array<double, 2>{lift / weight - 1, loads.moment.y / (weight * aircraft_.reference_chord)};
    };
    for (int iteration = 0; iteration < 25; ++iteration) {
        const auto f = residual(alpha, elevator);
        if (std::abs(f[0]) < 1e-3 && std::abs(f[1]) < 1e-3) { result.converged = true; break; }
        const double da = 0.2 * kDegToRad, de = 0.02;
        const auto fa = residual(alpha + da, elevator), fe = residual(alpha, elevator + de);
        const double a11 = (fa[0] - f[0]) / da, a12 = (fe[0] - f[0]) / de, a21 = (fa[1] - f[1]) / da, a22 = (fe[1] - f[1]) / de;
        const double determinant = a11 * a22 - a12 * a21;
        if (std::abs(determinant) < 1e-12) break;
        alpha = clamp(alpha - clamp((f[0] * a22 - f[1] * a12) / determinant, -0.05, 0.05), -0.2, 0.3);
        elevator = clamp(elevator - clamp((a11 * f[1] - a21 * f[0]) / determinant, -0.4, 0.4), -1, 1);
    }
    residual(alpha, elevator);
    const double drag = -loads.force.x * std::cos(alpha) - loads.force.z * std::sin(alpha);
    result.angle_of_attack_deg = alpha / kDegToRad;
    result.elevator = elevator;
    result.thrust = drag;
    const Propulsion &p = aircraft_.propulsion;
    if (p.present) {  // propeller speed for the thrust, then the motor equation for the throttle
        double low = 1, high = 1000;
        const double density = atmosphere.air_density();
        for (int i = 0; i < 60; ++i) {
            const double turns = 0.5 * (low + high);
            const double t = propeller_coefficient(p.thrust_coefficient, airspeed / (turns * p.diameter)) * density * turns * turns * std::pow(p.diameter, 4);
            (t < drag ? low : high) = turns;
        }
        const double torque = propeller_coefficient(p.power_coefficient, airspeed / (high * p.diameter)) * density * high * high * std::pow(p.diameter, 5) / (2 * kPi);
        const double current = torque * p.motor_kv_rad_per_volt_second + p.no_load_current;
        // Aileron against the motor torque, from the roll moment per aileron.
        Commands roll;
        roll.elevator = elevator;
        const double neutral = steady_loads(airspeed, alpha, 0, {}, roll).moment.x;
        roll.aileron = 0.2;
        const double per_aileron = (steady_loads(airspeed, alpha, 0, {}, roll).moment.x - neutral) / 0.2;
        if (per_aileron > 1e-6) result.aileron = clamp(p.spin_sign * torque / per_aileron, -0.3, 0.3);
        result.throttle = clamp((2 * kPi * high / p.motor_kv_rad_per_volt_second + current * p.circuit_resistance) / battery_open_voltage(), 0, 1);
    }
    trim_ = saved;
    return result;
}

}  // namespace flight_core
