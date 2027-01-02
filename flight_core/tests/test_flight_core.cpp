#include <cstdio>
#include <functional>
#include <vector>

#include "flight_core/simulator.hpp"

using namespace flight_core;

namespace {

int failures = 0;

void expect(bool condition, const char *what, double value = 0) {
    std::printf("%s  %s (%.4g)\n", condition ? "ok  " : "FAIL", what, value);
    if (!condition) ++failures;
}
void expect_near(double value, double target, double tolerance, const char *what) {
    expect(std::abs(value - target) <= tolerance, what, value);
}

// Thin symmetric section: lift slope 2 pi, stall at 14 deg, a deflection shifts the zero lift angle.
Polar thin_section() {
    Polar p;
    for (int a = -180; a <= 180; a += 2) p.alpha_deg.push_back(a);
    p.reynolds = {1e5};
    p.deflection_deg = {-20, 0, 20};
    for (double d : p.deflection_deg)
        for (double a : p.alpha_deg) {
            const double effective = a + 0.5 * d;
            const double attached = 2 * kPi * effective * kDegToRad;
            const double separated = std::sin(2 * effective * kDegToRad);
            p.cl.push_back(std::abs(effective) < 14 ? attached : separated);
            p.cd.push_back(0.01 + 1.8 * std::pow(std::sin(a * kDegToRad), 2) * (std::abs(effective) < 14 ? 0 : 1));
            p.cm.push_back(-0.008 * d);
        }
    return p;
}

void add_surface(Aircraft &a, int surface, double x, double z, double span, double chord, int count, ControlMix right, ControlMix left, bool main_wing) {
    const double width = span / count;
    for (int i = 0; i < count; ++i) {
        const double y = -span / 2 + (i + 0.5) * width;
        Strip s;
        s.surface = surface;
        s.bound_left = {x, y - width / 2, z};
        s.bound_right = {x, y + width / 2, z};
        s.quarter_chord = {x, y, z};
        s.three_quarter_chord = {x - chord / 2, y, z};
        s.chord_dir = {-1, 0, 0};
        s.normal_dir = {0, 0, -1};
        s.chord = chord;
        s.width = width;
        s.mix = y > 0 ? right : left;
        s.max_trailing_edge_down_deg = s.max_trailing_edge_up_deg = 20;
        s.span_station = y;
        s.is_main_wing = main_wing;
        a.strips.push_back(s);
    }
}

Aircraft test_aircraft() {
    Aircraft a;
    a.name = "test";
    a.mass = 2;
    a.ixx = 0.10; a.iyy = 0.15; a.izz = 0.24;
    a.reference_area = 0.4; a.reference_span = 1.6; a.reference_chord = 0.25;
    a.cruise_speed = 14;
    a.polars.push_back(thin_section());
    add_surface(a, 0, 0.02, 0, 1.6, 0.25, 20, {-1, 0, 0, 0}, {1, 0, 0, 0}, true);
    add_surface(a, 1, -0.75, 0, 0.5, 0.15, 8, {0, -1, 0, 0}, {0, -1, 0, 0}, false);
    for (int i = 0; i < 6; ++i) {  // fin, lift side is the left
        const double height = 0.03 + i * 0.04;
        Strip s;
        s.surface = 2;
        s.bound_left = {-0.75, 0, -height + 0.02};
        s.bound_right = {-0.75, 0, -height - 0.02};
        s.quarter_chord = {-0.75, 0, -height};
        s.three_quarter_chord = {-0.83, 0, -height};
        s.chord_dir = {-1, 0, 0};
        s.normal_dir = {0, -1, 0};
        s.chord = 0.16; s.width = 0.04;
        s.mix.rudder = 1;
        s.max_trailing_edge_down_deg = s.max_trailing_edge_up_deg = 20;
        a.strips.push_back(s);
    }
    for (const Vec3 &p : {Vec3{0.08, 0.2, 0.2}, Vec3{0.08, -0.2, 0.2}, Vec3{-0.7, 0, 0.05}})
        a.contacts.push_back({p, 900, 25, 0.05, 0.8, true, p.x < 0, "wheel"});
    a.contacts.push_back({{0.3, 0, 0}, 2500, 40, 0, 0.5, false, false, "nose"});
    return a;
}

Aircraft wing_alone() {
    Aircraft a = test_aircraft();
    a.strips.erase(a.strips.begin() + 20, a.strips.end());
    return a;
}

void test_finite_wing() {
    Simulator s(wing_alone());
    const double q_area = 0.5 * s.atmosphere.air_density() * 14 * 14 * 0.4;
    const Loads l = s.steady_loads(14, 4 * kDegToRad, 0, {}, {});
    const double a = 4 * kDegToRad;
    const double cl = (l.force.x * std::sin(a) - l.force.z * std::cos(a)) / q_area;
    const double cd = (-l.force.x * std::cos(a) - l.force.z * std::sin(a)) / q_area;
    const double aspect_ratio = 6.4;
    // Low aspect ratio formula of Helmbold, straight wing.
    const double slope = 2 * kPi * aspect_ratio / (2 + std::sqrt(aspect_ratio * aspect_ratio + 4));
    expect_near(cl / a / slope, 1, 0.05, "lift slope of a rectangular wing against Helmbold");
    const double induced = cd - 0.01;
    expect_near(induced / (cl * cl / (kPi * aspect_ratio)), 1.03, 0.07, "induced drag against CL^2 / (pi AR)");
}

void test_control_directions() {
    Simulator s(test_aircraft());
    Commands c;
    c.aileron = 0.5;
    expect(s.steady_loads(14, 0.03, 0, {}, c).moment.x > 0, "aileron command rolls right");
    c = {}; c.elevator = 0.5;
    expect(s.steady_loads(14, 0.03, 0, {}, c).moment.y > s.steady_loads(14, 0.03, 0, {}, {}).moment.y, "elevator command raises the nose");
    c = {}; c.rudder = 0.5;
    expect(s.steady_loads(14, 0.03, 0, {}, c).moment.z > 0, "rudder command yaws right");
    expect(s.steady_loads(14, 0.03, 0.1, {}, {}).moment.z > 0, "sideslip from the right turns the nose into the wind");
    expect(s.steady_loads(14, 0.06, 0, {}, {}).moment.y < s.steady_loads(14, 0.02, 0, {}, {}).moment.y, "pitch stable");
    expect(s.steady_loads(14, 0.03, 0, {1, 0, 0}, {}).moment.x < 0, "roll damped");
    expect(s.steady_loads(14, 0.03, 0, {0, 1, 0}, {}).moment.y < s.steady_loads(14, 0.03, 0, {}, {}).moment.y, "pitch damped");
    expect(s.steady_loads(14, 0.03, 0, {0, 0, 1}, {}).moment.z < 0, "yaw damped");
    const RotationResponse slow = s.rotation_response(14), fast = s.rotation_response(28);
    expect(slow.acceleration.x > 0 && slow.damping.x > 0 && slow.damping.y > 0 && slow.damping.z > 0, "answers of the turn rates", slow.acceleration.x);
    expect_near(fast.acceleration.z / slow.acceleration.z, 4, 0.3, "control effect grows with the square of the speed");
    expect_near(fast.damping.x / slow.damping.x, 2, 0.2, "damping grows with the speed");
}

void test_trimmed_glide() {
    Simulator s(test_aircraft());
    const TrimResult t = s.trim_level_flight(14);
    expect(t.converged, "trim converges", t.angle_of_attack_deg);
    s.set_trim({0, t.elevator, 0, 0, 0});
    s.launch({0, 0, -100}, 0, 14);
    for (int i = 0; i < 1000; ++i) s.step(0.01, {});
    const Vec3 v = s.state().velocity;
    expect_near(s.telemetry().airspeed, 14, 1.5, "trimmed glide keeps its speed");
    // Without propeller the glide angle equals drag over lift.
    expect_near(v.z / std::hypot(v.x, v.y), t.thrust / (2 * kGravity), 0.02, "glide angle equals drag over weight");
    expect_near(s.telemetry().load_factor, 1, 0.05, "load factor one in steady glide");
}

void test_sideslip() {
    Simulator s(test_aircraft());
    const auto roll = [&](double alpha) {
        return s.steady_loads(14, alpha * kDegToRad, 5 * kDegToRad, {}, {}).moment.x - s.steady_loads(14, alpha * kDegToRad, -5 * kDegToRad, {}, {}).moment.x;
    };
    expect(roll(6) < roll(0) - 1e-3, "lift makes a sideslip to the right roll the aircraft left", roll(6) - roll(0));
}

void test_dynamic_stall() {
    // The wing is turned through the stall quickly and slowly, held at constant speed.
    const auto highest_load = [](double rate_deg_per_s) {
        Simulator s(test_aircraft());
        double highest = 0;
        for (double alpha = 0; alpha < 40; alpha += rate_deg_per_s * 0.001) {
            State state = s.state();
            state.attitude = Quat::from_euler(0, alpha * kDegToRad, 0);
            state.position = {0, 0, -100};
            state.velocity = {14, 0, 0};
            state.angular_velocity = {0, 0, 0};
            s.set_state(state);
            s.step(0.001, {});
            highest = std::max(highest, s.telemetry().load_factor);
        }
        return highest;
    };
    const double slow = highest_load(10), fast = highest_load(200);
    expect(fast > 1.05 * slow && fast < 1.5 * slow, "a quick pull reaches more lift than a slow one", fast / slow);
}

void test_propeller_in_slanted_flow() {
    Aircraft a = test_aircraft();
    Propulsion &p = a.propulsion;
    p.present = true;
    p.diameter = 0.25;
    p.inertia = 1e-4;
    p.position = {0.3, 0, 0};
    p.thrust_dir = {1, 0, 0};
    p.spin_sign = 1;
    p.advance_ratio = {0, 0.8};
    p.thrust_coefficient = {0.1, 0};
    p.power_coefficient = {0.04, 0.01};
    p.motor_kv_rad_per_volt_second = 100;
    p.circuit_resistance = 0.05;
    p.max_current = 40;
    p.battery_cells = 3;
    p.battery_capacity_ah = 2;
    const auto yaw_rate = [&](double spin_sign) {
        a.propulsion.spin_sign = spin_sign;
        a.strips.clear();
        a.body_segments.clear();
        Simulator s(a);
        State state;
        state.position = {0, 0, -100};
        state.attitude = Quat::from_euler(0, 0.3, 0);
        state.velocity = {10, 0, 0};
        state.propeller_speed = 800;
        s.reset(state);
        s.step(0.01, {0, 0, 0, 1, 0});
        return s.state().angular_velocity.z;
    };
    expect(yaw_rate(1) < 0, "a clockwise propeller pulls the nose left at high angle of attack", yaw_rate(1));
    expect_near(yaw_rate(-1), -yaw_rate(1), 1e-6, "the other way round it pulls right");
}

void test_slipstream_path() {
    // Motor tilted 15 degrees down, the tail 1 m behind: straight along the shaft the slipstream would pass above it.
    const auto elevator_response = [](double speed, double throttle) {
        Aircraft a = test_aircraft();
        Propulsion &p = a.propulsion;
        p.present = true;
        p.diameter = 0.25;
        p.inertia = 1e-4;
        p.position = {0.3, 0, 0};
        p.thrust_dir = {std::cos(15 * kDegToRad), 0, std::sin(15 * kDegToRad)};
        p.spin_sign = 1;
        p.advance_ratio = {0, 1.6};
        p.thrust_coefficient = {0.1, 0};
        p.power_coefficient = {0.04, 0.01};
        p.motor_kv_rad_per_volt_second = 100;
        p.circuit_resistance = 0.05;
        p.max_current = 40;
        p.battery_cells = 3;
        p.battery_capacity_ah = 2;
        const auto pitch_rate = [&](double elevator) {
            Simulator s(a);
            State state;
            state.position = {0, 0, -100};
            state.velocity = {speed, 0, 0};
            state.propeller_speed = throttle > 0 ? 900 : 0;
            s.reset(state);
            for (int i = 0; i < 20; ++i) s.step(0.005, {0, elevator, 0, throttle, 0});
            return s.state().angular_velocity.y;
        };
        return pitch_rate(0.2) - pitch_rate(-0.2);
    };
    const double gain = elevator_response(20, 1) / elevator_response(20, 0);
    expect(gain > 1.15, "in flight the slipstream of a tilted motor drifts back onto the tail", gain);
}

void test_ground() {
    Simulator s(test_aircraft());
    s.place_on_ground(0, 0, 1.0);
    for (int i = 0; i < 500; ++i) s.step(0.01, {});
    expect(s.telemetry().on_ground && !s.telemetry().crashed, "stands on its wheels");
    expect(length(s.state().velocity) < 0.02, "comes to rest", length(s.state().velocity));
    s.launch({0, 0, -30}, 0, 14);
    Commands dive;
    dive.elevator = -0.2;  // full deflection would fly an outside loop
    for (int i = 0; i < 1500 && !s.telemetry().crashed; ++i) s.step(0.01, dive);
    expect(s.telemetry().crashed, "a dive into the ground is a crash");
}

void test_hand_throw() {
    Simulator s(test_aircraft());
    Weather w;
    w.wind_speed = 8;
    w.wind_from_deg = 0;
    w.gustiness = 0;
    s.atmosphere.set_weather(w);
    const Vec3 hand{0, 0, -2};
    s.throw_by_hand(hand, 0, 9);
    expect_near(s.state().velocity.x, 9, 1e-9, "the throw counts against the ground");
    s.launch(hand, 0, 9);
    expect(s.state().velocity.x < 5, "the start in the air counts against the air", s.state().velocity.x);
}

void test_shared_air() {
    // Two aircraft at different places and with different time steps meet the same thermals.
    Weather w;
    w.convective_velocity = 2.4;
    w.wind_speed = 2;
    Atmosphere a(7), b(7);
    a.set_weather(w);
    b.set_weather(w);
    b.step(400);
    a.restart_around(5, 0, 0);
    b.restart_around(5, 0, 0);
    for (int i = 0; i < 36000; ++i) {
        a.set_thermal_center(700, -300);
        a.step(1.0 / 60);
    }
    for (int i = 0; i < 72000; ++i) {
        b.set_thermal_center(-500, 900);
        b.step(1.0 / 120);
    }
    double largest = 0;
    for (int i = 0; i < 200; ++i) {
        const Vec3 at{-1000.0 + 10 * i, 5.0 * i - 500, -150};
        largest = std::max(largest, length(a.wind_at(at) - b.wind_at(at)));
    }
    expect(largest < 0.05, "the same air for everybody", largest);
}

void test_wing_failure() {
    Aircraft a = test_aircraft();
    a.ultimate_root_moment = 6;
    Simulator s(a);
    s.launch({0, 0, -100}, 0, 26);
    Commands pull;
    pull.elevator = 1;
    for (int i = 0; i < 100 && !s.telemetry().wing_broken; ++i) s.step(0.01, pull);
    expect(s.telemetry().wing_broken, "the wing breaks above its ultimate root moment");
}

void test_atmosphere() {
    Atmosphere a(3);
    Weather w;
    w.wind_speed = 6;
    w.wind_from_deg = 270;
    w.gustiness = 0;
    a.set_weather(w);
    const Vec3 wind = a.wind_at({0, 0, -10});
    expect_near(wind.y, 6, 1e-6, "west wind blows to the east at 10 m");
    expect(length(a.mean_wind(2)) < 5, "wind is weaker near the ground", length(a.mean_wind(2)));

    w.gustiness = 1;
    a.set_weather(w);
    double sum = 0, squares = 0;
    int count = 0;
    for (int i = 0; i < 40; ++i)
        for (int j = 0; j < 40; ++j, ++count) {
            const double gust = a.wind_at({i * 7.0, j * 7.0, -50.0}).z;
            sum += gust;
            squares += gust * gust;
        }
    expect_near(sum / count, 0, 0.2, "vertical gusts average out");
    expect_near(std::sqrt(squares / count), 0.1 * length(a.mean_wind(6.1)), 0.15, "vertical gust intensity");

    // Check case of the paper (figure 12): w* = 2.56 m/s, zi = 1401 m, z = 280 m, outer radius 79.4 m.
    const double core = thermal_updraft(0, 280, 2.56, 1401, 1, 1);
    const double average = std::cbrt(0.2) * (1 - 0.22) * 2.56;
    expect(core > 2 * average && core < 3 * average, "thermal core is two to three times the average", core);
    expect_near(thermal_updraft(79.4, 280, 2.56, 1401, 1, 1) / core, 0, 0.08, "thermal fades at its outer radius");
    double volume = 0;
    for (double r = 0.5; r < 79.4; r += 1) volume += thermal_updraft(r, 280, 2.56, 1401, 1, 1) * 2 * kPi * r;
    expect_near(volume / (kPi * 79.4 * 79.4) / average, 1, 0.15, "thermal area average matches equation 11");

    Terrain terrain;
    terrain.set({0, 10, 0, 10}, 2, 2, 10, 0, 0);
    expect_near(terrain.height(5, 5), 5, 0.05, "terrain interpolates");
}

// Ridge across a west wind. The exact solution of linear potential flow over H / (1 + (x/L)^2) is known.
void test_flow_over_a_ridge() {
    constexpr int kNodes = 513;
    constexpr double kCell = 4, kHeight = 10, kLength = 60;
    const auto ridge = [&](double (*shape)(double)) {
        std::vector<float> heights;
        for (int r = 0; r < kNodes; ++r)
            for (int c = 0; c < kNodes; ++c) heights.push_back(static_cast<float>(shape((c - kNodes / 2) * kCell)));
        Terrain terrain;
        terrain.set(std::move(heights), kNodes, kNodes, kCell, -kCell * (kNodes / 2), -kCell * (kNodes / 2));
        return terrain;
    };
    const Terrain gentle = ridge([](double x) { return kHeight / (1 + x * x / (kLength * kLength)); });
    const TerrainFlow &flow = gentle.flow(kPi / 2);
    const auto exact = [&](double x, double z) {
        const double a = 1 + z / kLength, b = x / kLength, square = a * a + b * b;
        return Vec3{0, kHeight / kLength * (a * a - b * b) / (square * square), kHeight / kLength * 2 * a * b / (square * square)};
    };
    double worst = 0;
    for (double z : {0.0, 10.0, 30.0, 80.0})
        for (double x = -240; x <= 240; x += 15) worst = std::max(worst, length(flow.disturbance(0, x, z) - exact(x, z)));
    expect(worst < 0.06 * kHeight / kLength, "flow over a gentle ridge matches the exact solution", worst / (kHeight / kLength));

    Atmosphere a(3);
    Weather w;
    w.wind_speed = 8;
    w.wind_from_deg = 270;
    w.gustiness = 0;
    a.terrain = ridge([](double x) { return 20 / (1 + std::pow(x / 25, 4)); });
    a.set_weather(w);
    expect(a.wind_at({0, -25, -25}).z < -1, "wind against a steep ridge rises", a.wind_at({0, -25, -25}).z);
    expect(a.wind_at({0, -45, -12}).z < -0.5, "the lift begins ahead of the slope", a.wind_at({0, -45, -12}).z);
    expect(a.wind_at({0, 25, -25}).z > 0.2, "wind sinks behind the crest", a.wind_at({0, 25, -25}).z);
    expect(a.wind_at({0, 0, -22}).y > a.mean_wind(2).y * 1.2, "wind is faster over the crest", a.wind_at({0, 0, -22}).y);
    expect(a.wind_at({0, 35, -a.terrain.height(0, 35) - 1}).y < 1, "calm or backward wind in the lee", a.wind_at({0, 35, -a.terrain.height(0, 35) - 1}).y);
    // A large grid uses every second node for the flow only; the ground keeps all of them.
    const Vec3 fine = a.wind_at({0, -25, -25});
    std::vector<float> heights;
    for (int r = 0; r < kNodes; ++r)
        for (int c = 0; c < kNodes; ++c) heights.push_back(static_cast<float>(20 / (1 + std::pow((c - kNodes / 2) * kCell / 25, 4))));
    a.terrain.set(std::move(heights), kNodes, kNodes, kCell, -kCell * (kNodes / 2), -kCell * (kNodes / 2), 2);
    expect(length(a.wind_at({0, -25, -25}) - fine) < 0.6, "coarser flow stays close to the fine one", length(a.wind_at({0, -25, -25}) - fine));
    a.terrain = ridge([](double x) { return 20 / (1 + std::pow(x / 25, 4)); });
    const Vec3 above = a.wind_at({0, 0, -600});
    expect(std::abs(above.z) < 0.15, "a small ridge does not reach far up", above.z);
}

}  // namespace

int main() {
    test_finite_wing();
    test_control_directions();
    test_trimmed_glide();
    test_sideslip();
    test_dynamic_stall();
    test_propeller_in_slanted_flow();
    test_slipstream_path();
    test_ground();
    test_hand_throw();
    test_shared_air();
    test_wing_failure();
    test_atmosphere();
    test_flow_over_a_ridge();
    std::printf("%d failures\n", failures);
    return failures == 0 ? 0 : 1;
}
