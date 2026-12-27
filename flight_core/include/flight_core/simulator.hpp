#pragma once
#include <string>
#include <vector>

#include "flight_core/aircraft.hpp"
#include "flight_core/atmosphere.hpp"

namespace flight_core {

// Pilot commands. Surfaces -1..1, throttle and flap 0..1.
// aileron +1: roll right, elevator +1: nose up, rudder +1: nose right.
struct Commands { double aileron = 0, elevator = 0, rudder = 0, throttle = 0, flap = 0; };

struct State {
    Vec3 position;          // NED, m
    Quat attitude;          // body to world
    Vec3 velocity;          // NED, m/s
    Vec3 angular_velocity;  // body, rad/s
    double propeller_speed = 0;       // rad/s
    double battery_charge_used = 0;   // Ah
};

struct Telemetry {
    double airspeed = 0, angle_of_attack_deg = 0, sideslip_deg = 0, load_factor = 1;
    Vec3 specific_force_g{0, 0, -1};  // body axes, what an accelerometer at the center of gravity measures
    double thrust = 0, motor_current = 0, battery_voltage = 0;
    double root_moment_left = 0, root_moment_right = 0;  // N m, aerodynamic only
    double stalled_share = 0;                            // share of the main wing area past maximum lift
    bool on_ground = false, crashed = false, wing_broken = false;
    double lost_wing_side = 0;  // +1 right, -1 left
    std::string crash_reason;
};

struct Loads { Vec3 force, moment; };  // body frame, about the centre of gravity

struct TrimResult {
    bool converged = false;
    double angle_of_attack_deg = 0, elevator = 0, aileron = 0, thrust = 0, throttle = 0;
};

// Answer of the turn rates about x, y and z to their own control surface and to themselves.
struct RotationResponse {
    Vec3 acceleration;  // rad/s^2 per full aileron, elevator, rudder; never negative
    Vec3 damping;       // 1/s, positive slows the rotation down
};

class Simulator {
public:
    explicit Simulator(Aircraft aircraft, uint32_t seed = 1);

    void step(double dt, const Commands &commands);
    void reset(const State &state);
    void set_state(const State &state) { state_ = state; }  // keeps the air flow, for tests and tools
    void launch(const Vec3 &position, double heading_rad, double airspeed);
    void throw_by_hand(const Vec3 &position, double heading_rad, double ground_speed);  // the wind comes on top of the throw
    void place_on_ground(double north, double east, double heading_rad);

    // Steady aerodynamic loads without propeller, ground and wind. Angular velocity in rad/s.
    Loads steady_loads(double airspeed, double alpha_rad, double beta_rad, const Vec3 &angular_velocity, const Commands &commands);
    TrimResult trim_level_flight(double airspeed);
    RotationResponse rotation_response(double airspeed);
    // Trim is added to the pilot's sticks, as the trim tabs of a transmitter do.
    void set_trim(const Commands &trim) { trim_ = trim; }
    const Commands &trim() const { return trim_; }

    const State &state() const { return state_; }
    const Telemetry &telemetry() const { return telemetry_; }
    const Aircraft &aircraft() const { return aircraft_; }
    // Trailing edge down positive, for strip i, degrees.
    double strip_deflection_deg(size_t strip) const { return deflection_deg_[strip]; }
    const std::vector<double> &circulation() const { return circulation_; }
    void mark_crashed(const std::string &reason);

    Atmosphere atmosphere;

private:
    Vec3 mean_wind_at(const Vec3 &position) const;
    struct Slipstream { double axial = 0, swirl = 0, radius = 0; };
    void build_influence_matrix();
    void substep(double dt, const Commands &commands);
    void move_servos(double dt, const Commands &commands);
    Loads strip_loads(const Vec3 &air_velocity, const Vec3 &angular_velocity, const std::vector<Vec3> *gusts,
                      const Slipstream &slipstream, double induced_factor, double dt, bool to_steady_state);
    Loads body_loads(const Vec3 &air_velocity, const Vec3 &angular_velocity) const;
    Loads propulsion_loads(double dt, double throttle, const Vec3 &air_velocity, Slipstream &slipstream);
    Loads contact_loads(double rudder);
    double battery_open_voltage() const;
    double propeller_coefficient(const std::vector<double> &table, double advance_ratio) const;

    Aircraft aircraft_;
    State state_;
    Telemetry telemetry_;
    Commands trim_;
    std::vector<Vec3> influence_;  // [i * n + j]: velocity at strip i per unit circulation of strip j
    std::vector<Vec3> force_influence_;  // the same at the bound vortex, for the direction of the force
    std::vector<double> circulation_, deflection_deg_, pull_;
    std::vector<double> relaxation_;  // [i * n + j], see build_influence_matrix
    std::vector<Vec3> gusts_;      // wind at each strip relative to the wind at the centre of gravity, body frame
    Vec3 gust_center_;             // wind at the centre of gravity, world frame
    std::vector<double> lagged_alpha_deg_;                     // angle of attack the separation has followed so far
    int gust_countdown_ = 0;
    double lost_wing_side_ = 0;    // +1 right wing gone, -1 left wing gone
};

}  // namespace flight_core
