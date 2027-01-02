#include "flight_simulator.hpp"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;
namespace fc = flight_core;

namespace {

Vector3 to_godot(const fc::Vec3 &ned) { return Vector3(ned.y, -ned.z, -ned.x); }
fc::Vec3 to_ned(const Vector3 &v) { return {-v.z, v.x, -v.y}; }

}  // namespace

String FlightSimulator::load_aircraft(const String &aircraft_json, int seed) {
    try {
        auto next = std::make_unique<fc::Simulator>(fc::Aircraft::from_json(aircraft_json.utf8().get_data()), static_cast<uint32_t>(seed));
        next->atmosphere.terrain = terrain_;
        next->atmosphere.set_weather(weather_);
        simulator_ = std::move(next);
        return "";
    } catch (const std::exception &e) {
        return String(e.what());
    }
}

void FlightSimulator::set_terrain(const PackedFloat32Array &heights, int rows, int columns, double cell_size, double origin_north, double origin_east, int flow_step) {
    ERR_FAIL_COND_MSG(heights.size() != int64_t(rows) * columns, "terrain size does not match rows and columns");
    terrain_.set(std::vector<float>(heights.ptr(), heights.ptr() + heights.size()), rows, columns, cell_size, origin_north, origin_east, flow_step);
    if (simulator_) simulator_->atmosphere.terrain = terrain_;
}

void FlightSimulator::set_runway(double half_length_east, double half_width_north) {
    terrain_.set_runway(half_width_north, half_length_east);
    if (simulator_) simulator_->atmosphere.terrain = terrain_;
}

void FlightSimulator::set_surroundings(double roughness, bool has_sea) {
    terrain_.set_roughness(roughness);
    terrain_.set_sea(has_sea);
    if (simulator_) simulator_->atmosphere.terrain = terrain_;
}

void FlightSimulator::set_weather(const Dictionary &w) {
    weather_.wind_speed = w.get("wind_speed", 0.0);
    weather_.wind_from_deg = w.get("wind_from_deg", 0.0);
    weather_.gustiness = w.get("gustiness", 1.0);
    weather_.convective_velocity = w.get("convective_velocity", 0.0);
    weather_.mixing_height = w.get("mixing_height", 1000.0);
    weather_.temperature_c = w.get("temperature_c", 20.0);
    weather_.pressure_hpa = w.get("pressure_hpa", 1013.25);
    if (simulator_) simulator_->atmosphere.set_weather(weather_);
}

void FlightSimulator::launch(const Vector3 &position, double heading_deg, double airspeed) {
    if (simulator_) simulator_->launch(to_ned(position), heading_deg * fc::kDegToRad, airspeed);
}

void FlightSimulator::share_air(const Vector3 &center, int64_t seed) {
    if (!simulator_) return;
    const fc::Vec3 at = to_ned(center);
    simulator_->atmosphere.restart_around(static_cast<uint32_t>(seed), at.x, at.y);
}

void FlightSimulator::release_air() {
    if (simulator_) simulator_->atmosphere.follow_aircraft();
}

void FlightSimulator::advance_air(double delta) {
    if (simulator_) simulator_->atmosphere.step(delta);
}

void FlightSimulator::throw_by_hand(const Vector3 &position, double heading_deg, double ground_speed) {
    if (simulator_) simulator_->throw_by_hand(to_ned(position), heading_deg * fc::kDegToRad, ground_speed);
}

void FlightSimulator::place_on_ground(double east, double south, double heading_deg) {
    if (simulator_) simulator_->place_on_ground(-south, east, heading_deg * fc::kDegToRad);
}

Dictionary FlightSimulator::trim_level_flight(double airspeed) {
    Dictionary out;
    if (!simulator_) return out;
    const fc::TrimResult t = simulator_->trim_level_flight(airspeed);
    out["converged"] = t.converged;
    out["angle_of_attack_deg"] = t.angle_of_attack_deg;
    out["elevator"] = t.elevator;
    out["aileron"] = t.aileron;
    out["throttle"] = t.throttle;
    out["thrust"] = t.thrust;
    return out;
}

Dictionary FlightSimulator::rotation_response(double airspeed) {
    Dictionary out;
    if (!simulator_) return out;
    const fc::RotationResponse r = simulator_->rotation_response(airspeed);
    out["acceleration"] = Vector3(r.acceleration.x, r.acceleration.y, r.acceleration.z);  // roll, pitch, yaw
    out["damping"] = Vector3(r.damping.x, r.damping.y, r.damping.z);
    return out;
}

void FlightSimulator::set_trim(double aileron, double elevator, double rudder) {
    if (simulator_) simulator_->set_trim({aileron, elevator, rudder, 0, 0});
}

void FlightSimulator::step(double dt, double aileron, double elevator, double rudder, double throttle, double flap) {
    if (simulator_) simulator_->step(dt, {aileron, elevator, rudder, throttle, flap});
}

void FlightSimulator::mark_crashed(const String &reason) {
    if (simulator_) simulator_->mark_crashed(reason.utf8().get_data());
}

Transform3D FlightSimulator::get_transform() const {
    if (!simulator_) return Transform3D();
    const fc::State &s = simulator_->state();
    const Vector3 right = to_godot(s.attitude.rotate({0, 1, 0}));
    const Vector3 up = to_godot(s.attitude.rotate({0, 0, -1}));
    const Vector3 aft = to_godot(s.attitude.rotate({-1, 0, 0}));
    return Transform3D(Basis(right, up, aft), to_godot(s.position));
}

Vector3 FlightSimulator::get_velocity() const { return simulator_ ? to_godot(simulator_->state().velocity) : Vector3(); }
double FlightSimulator::get_propeller_speed() const { return simulator_ ? simulator_->state().propeller_speed : 0; }

Dictionary FlightSimulator::get_telemetry() const {
    Dictionary out;
    if (!simulator_) return out;
    const fc::Telemetry &t = simulator_->telemetry();
    const fc::State &s = simulator_->state();
    const fc::Aircraft &a = simulator_->aircraft();
    out["airspeed"] = t.airspeed;
    out["angle_of_attack_deg"] = t.angle_of_attack_deg;
    out["sideslip_deg"] = t.sideslip_deg;
    out["load_factor"] = t.load_factor;
    // Body axes: x forward, y right, z down.
    out["specific_force_g"] = Vector3(t.specific_force_g.x, t.specific_force_g.y, t.specific_force_g.z);
    out["body_rates_deg_s"] = Vector3(s.angular_velocity.x, s.angular_velocity.y, s.angular_velocity.z) / fc::kDegToRad;
    out["thrust"] = t.thrust;
    out["motor_current"] = t.motor_current;
    out["battery_voltage"] = t.battery_voltage;
    out["battery_left"] = a.propulsion.present ? fc::clamp(1 - s.battery_charge_used / a.propulsion.battery_capacity_ah, 0, 1) : 0.0;
    out["propeller_rpm"] = s.propeller_speed * 60 / (2 * fc::kPi);
    out["root_moment"] = std::max(std::abs(t.root_moment_left), std::abs(t.root_moment_right));
    out["stalled_share"] = t.stalled_share;
    out["on_ground"] = t.on_ground;
    out["crashed"] = t.crashed;
    out["wing_broken"] = t.wing_broken;
    out["lost_wing_side"] = t.lost_wing_side;
    out["crash_reason"] = String::utf8(t.crash_reason.c_str());
    out["climb_rate"] = -s.velocity.z;
    out["height_above_ground"] = -s.position.z - terrain_.height(s.position.x, s.position.y);
    return out;
}

PackedFloat32Array FlightSimulator::get_strip_deflections() const {
    PackedFloat32Array out;
    if (!simulator_) return out;
    const size_t count = simulator_->aircraft().strips.size();
    out.resize(count);
    for (size_t i = 0; i < count; ++i) out[i] = simulator_->strip_deflection_deg(i);
    return out;
}

Vector3 FlightSimulator::wind_at(const Vector3 &position) const {
    return simulator_ ? to_godot(simulator_->atmosphere.wind_at(to_ned(position))) : Vector3();
}

double FlightSimulator::terrain_height(double east, double south) const { return terrain_.height(-south, east); }

PackedVector3Array FlightSimulator::get_thermals(double height) const {
    PackedVector3Array out;
    if (!simulator_ || weather_.convective_velocity <= 0) return out;
    for (const fc::Thermal &t : simulator_->atmosphere.thermals()) {
        const fc::Vec3 c = simulator_->atmosphere.thermal_center(t, height);
        const double envelope = simulator_->atmosphere.thermal_envelope(t);
        out.push_back(Vector3(c.y, envelope * t.strength_gain, -c.x));
    }
    return out;
}

void FlightSimulator::_bind_methods() {
    ClassDB::bind_method(D_METHOD("load_aircraft", "aircraft_json", "seed"), &FlightSimulator::load_aircraft, DEFVAL(7));
    ClassDB::bind_method(D_METHOD("set_terrain", "heights", "rows", "columns", "cell_size", "origin_north", "origin_east", "flow_step"), &FlightSimulator::set_terrain, DEFVAL(1));
    ClassDB::bind_method(D_METHOD("set_runway", "half_length_east", "half_width_north"), &FlightSimulator::set_runway);
    ClassDB::bind_method(D_METHOD("set_surroundings", "roughness_length", "has_sea"), &FlightSimulator::set_surroundings);
    ClassDB::bind_method(D_METHOD("set_weather", "weather"), &FlightSimulator::set_weather);
    ClassDB::bind_method(D_METHOD("launch", "position", "heading_deg", "airspeed"), &FlightSimulator::launch);
    ClassDB::bind_method(D_METHOD("share_air", "center", "seed"), &FlightSimulator::share_air);
    ClassDB::bind_method(D_METHOD("release_air"), &FlightSimulator::release_air);
    ClassDB::bind_method(D_METHOD("advance_air", "delta"), &FlightSimulator::advance_air);
    ClassDB::bind_method(D_METHOD("throw_by_hand", "position", "heading_deg", "ground_speed"), &FlightSimulator::throw_by_hand);
    ClassDB::bind_method(D_METHOD("place_on_ground", "east", "south", "heading_deg"), &FlightSimulator::place_on_ground);
    ClassDB::bind_method(D_METHOD("trim_level_flight", "airspeed"), &FlightSimulator::trim_level_flight);
    ClassDB::bind_method(D_METHOD("rotation_response", "airspeed"), &FlightSimulator::rotation_response);
    ClassDB::bind_method(D_METHOD("set_trim", "aileron", "elevator", "rudder"), &FlightSimulator::set_trim);
    ClassDB::bind_method(D_METHOD("step", "dt", "aileron", "elevator", "rudder", "throttle", "flap"), &FlightSimulator::step);
    ClassDB::bind_method(D_METHOD("mark_crashed", "reason"), &FlightSimulator::mark_crashed);
    ClassDB::bind_method(D_METHOD("get_transform"), &FlightSimulator::get_transform);
    ClassDB::bind_method(D_METHOD("get_velocity"), &FlightSimulator::get_velocity);
    ClassDB::bind_method(D_METHOD("get_telemetry"), &FlightSimulator::get_telemetry);
    ClassDB::bind_method(D_METHOD("get_strip_deflections"), &FlightSimulator::get_strip_deflections);
    ClassDB::bind_method(D_METHOD("get_propeller_speed"), &FlightSimulator::get_propeller_speed);
    ClassDB::bind_method(D_METHOD("wind_at", "position"), &FlightSimulator::wind_at);
    ClassDB::bind_method(D_METHOD("terrain_height", "east", "south"), &FlightSimulator::terrain_height);
    ClassDB::bind_method(D_METHOD("get_thermals", "height_above_ground"), &FlightSimulator::get_thermals);
}
