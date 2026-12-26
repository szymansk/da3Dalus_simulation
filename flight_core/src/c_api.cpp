#include <cstring>
#include <exception>

#include "flight_core/simulator.hpp"

using namespace flight_core;

extern "C" {

void *fc_create(const char *aircraft_json, char *error, int error_size) {
    try {
        return new Simulator(Aircraft::from_json(aircraft_json));
    } catch (const std::exception &e) {
        std::strncpy(error, e.what(), error_size - 1);
        return nullptr;
    }
}
void fc_destroy(void *simulator) { delete static_cast<Simulator *>(simulator); }

// Writes force (3) and moment (3) in body axes.
void fc_steady_loads(void *simulator, double airspeed, double alpha, double beta, const double *rates,
                     double aileron, double elevator, double rudder, double flap, double *out) {
    const Loads l = static_cast<Simulator *>(simulator)->steady_loads(airspeed, alpha, beta, {rates[0], rates[1], rates[2]},
                                                                     {aileron, elevator, rudder, 0, flap});
    const double values[6] = {l.force.x, l.force.y, l.force.z, l.moment.x, l.moment.y, l.moment.z};
    std::memcpy(out, values, sizeof values);
}

// Writes converged, angle of attack (deg), elevator, thrust (N), throttle.
void fc_trim(void *simulator, double airspeed, double *out) {
    const TrimResult t = static_cast<Simulator *>(simulator)->trim_level_flight(airspeed);
    const double values[5] = {t.converged ? 1.0 : 0.0, t.angle_of_attack_deg, t.elevator, t.thrust, t.throttle};
    std::memcpy(out, values, sizeof values);
}

void fc_set_trim(void *simulator, double aileron, double elevator, double rudder) {
    static_cast<Simulator *>(simulator)->set_trim({aileron, elevator, rudder, 0, 0});
}

void fc_launch(void *simulator, double height, double speed) {
    static_cast<Simulator *>(simulator)->launch({0, 0, -height}, 0, speed);
}

void fc_place_on_ground(void *simulator) { static_cast<Simulator *>(simulator)->place_on_ground(0, 0, 0); }

void fc_set_weather(void *simulator, double wind_speed, double wind_from_deg, double gustiness, double convective_velocity) {
    Weather w;
    w.wind_speed = wind_speed; w.wind_from_deg = wind_from_deg; w.gustiness = gustiness; w.convective_velocity = convective_velocity;
    static_cast<Simulator *>(simulator)->atmosphere.set_weather(w);
}

// Writes position (3), quaternion wxyz (4), velocity (3), rates (3), airspeed, alpha, beta, load factor, thrust,
// propeller speed, on ground, crashed, right root moment, left root moment.
void fc_step(void *simulator, double dt, const double *commands, double *out) {
    Simulator &s = *static_cast<Simulator *>(simulator);
    s.step(dt, {commands[0], commands[1], commands[2], commands[3], commands[4]});
    const State &st = s.state();
    const Telemetry &t = s.telemetry();
    const double values[23] = {st.position.x, st.position.y, st.position.z, st.attitude.w, st.attitude.x, st.attitude.y, st.attitude.z,
                               st.velocity.x, st.velocity.y, st.velocity.z, st.angular_velocity.x, st.angular_velocity.y, st.angular_velocity.z,
                               t.airspeed, t.angle_of_attack_deg, t.sideslip_deg, t.load_factor, t.thrust, st.propeller_speed,
                               t.on_ground ? 1.0 : 0.0, t.crashed ? 1.0 : 0.0, t.root_moment_right, t.root_moment_left};
    std::memcpy(out, values, sizeof values);
}

}  // extern "C"
