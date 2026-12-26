#include "flight_core/aircraft.hpp"

#include <nlohmann/json.hpp>
#include <stdexcept>

namespace flight_core {
namespace {

using json = nlohmann::json;

Vec3 vec3(const json &j) { return {j.at(0).get<double>(), j.at(1).get<double>(), j.at(2).get<double>()}; }

struct GridPosition { size_t low, high; double fraction; };

GridPosition locate(const std::vector<double> &grid, double value) {
    if (grid.size() == 1 || value <= grid.front()) return {0, 0, 0.0};
    if (value >= grid.back()) return {grid.size() - 1, grid.size() - 1, 0.0};
    const size_t high = std::upper_bound(grid.begin(), grid.end(), value) - grid.begin();
    return {high - 1, high, (value - grid[high - 1]) / (grid[high] - grid[high - 1])};
}

}  // namespace

Polar::Coefficients Polar::lookup(double alpha_deg_value, double reynolds_value, double deflection) const {
    const GridPosition a = locate(alpha_deg, alpha_deg_value);
    GridPosition r = locate(reynolds, reynolds_value);
    if (r.low != r.high) {  // interpolate over log(Re)
        r.fraction = std::log(reynolds_value / reynolds[r.low]) / std::log(reynolds[r.high] / reynolds[r.low]);
    }
    const GridPosition d = locate(deflection_deg, deflection);
    const auto sample = [&](const std::vector<double> &table) {
        const auto at = [&](size_t di, size_t ri, size_t ai) {
            return table[(di * reynolds.size() + ri) * alpha_deg.size() + ai];
        };
        const auto along_alpha = [&](size_t di, size_t ri) {
            return at(di, ri, a.low) * (1 - a.fraction) + at(di, ri, a.high) * a.fraction;
        };
        const auto along_reynolds = [&](size_t di) {
            return along_alpha(di, r.low) * (1 - r.fraction) + along_alpha(di, r.high) * r.fraction;
        };
        return along_reynolds(d.low) * (1 - d.fraction) + along_reynolds(d.high) * d.fraction;
    };
    return {sample(cl), sample(cd), sample(cm)};
}

Aircraft Aircraft::from_json(const std::string &text) {
    const json j = json::parse(text);
    Aircraft a;
    a.name = j.at("name").get<std::string>();
    a.mass = j.at("mass_kg");
    const auto &inertia = j.at("inertia_kg_m2");
    a.ixx = inertia.at("ixx"); a.iyy = inertia.at("iyy"); a.izz = inertia.at("izz"); a.ixz = inertia.at("ixz");
    const auto &reference = j.at("reference");
    a.reference_area = reference.at("area_m2");
    a.reference_span = reference.at("span_m");
    a.reference_chord = reference.at("chord_m");
    a.extra_drag_area = j.value("extra_drag_area_m2", 0.0);
    a.servo_rate_deg_per_s = j.value("servo_rate_deg_per_s", 400.0);
    a.cruise_speed = j.at("cruise_speed_m_s");
    if (j.contains("half_wing")) {
        a.half_wing_mass = j["half_wing"].at("mass_kg");
        a.half_wing_center = j["half_wing"].at("center_y_m");
    }
    if (j.contains("strength") && !j["strength"].is_null()) {
        a.limit_root_moment = j["strength"].value("limit_root_moment_nm", 0.0);
        a.ultimate_root_moment = j["strength"].value("ultimate_root_moment_nm", 0.0);
    }
    for (const auto &p : j.at("polars")) {
        Polar polar;
        polar.alpha_deg = p.at("alpha_deg").get<std::vector<double>>();
        polar.reynolds = p.at("reynolds").get<std::vector<double>>();
        polar.deflection_deg = p.at("deflection_deg").get<std::vector<double>>();
        polar.cl = p.at("cl").get<std::vector<double>>();
        polar.cd = p.at("cd").get<std::vector<double>>();
        polar.cm = p.at("cm").get<std::vector<double>>();
        const size_t expected = polar.alpha_deg.size() * polar.reynolds.size() * polar.deflection_deg.size();
        if (expected == 0 || polar.cl.size() != expected || polar.cd.size() != expected || polar.cm.size() != expected)
            throw std::runtime_error("polar table size does not match its axes");
        a.polars.push_back(std::move(polar));
    }
    for (const auto &s : j.at("strips")) {
        Strip strip;
        strip.surface = s.at("surface");
        strip.polar = s.at("polar");
        if (strip.polar < 0 || strip.polar >= static_cast<int>(a.polars.size()))
            throw std::runtime_error("strip names an unknown polar");
        strip.bound_left = vec3(s.at("bound_left_m"));
        strip.bound_right = vec3(s.at("bound_right_m"));
        strip.quarter_chord = vec3(s.at("quarter_chord_m"));
        strip.three_quarter_chord = vec3(s.at("three_quarter_chord_m"));
        strip.chord_dir = normalized(vec3(s.at("chord_dir")));
        strip.normal_dir = normalized(vec3(s.at("normal_dir")));
        strip.chord = s.at("chord_m");
        strip.width = s.at("width_m");
        const auto &mix = s.at("mix");
        strip.mix = {mix.value("aileron", 0.0), mix.value("elevator", 0.0), mix.value("rudder", 0.0), mix.value("flap", 0.0)};
        strip.max_trailing_edge_down_deg = s.value("max_trailing_edge_down_deg", 0.0);
        strip.max_trailing_edge_up_deg = s.value("max_trailing_edge_up_deg", 0.0);
        strip.all_moving = s.value("all_moving", false);
        strip.span_station = s.at("span_station_m");
        strip.is_main_wing = s.value("is_main_wing", false);
        strip.body_image_z = s.value("body_image_z_m", 0.0);
        strip.body_image_share = s.value("body_image_share", 0.0);
        a.strips.push_back(strip);
    }
    for (const auto &b : j.at("body_segments")) {
        a.body_segments.push_back({vec3(b.at("center_m")), b.at("length_m"), b.at("area_front_m2"), b.at("area_rear_m2"),
                                   b.at("width_m"), b.at("height_m"), b.at("wetted_area_m2"),
                                   b.at("potential_flow_share")});
    }
    for (const auto &c : j.at("contacts")) {
        a.contacts.push_back({vec3(c.at("position_m")), c.at("stiffness_n_m"), c.at("damping_n_s_m"),
                              c.at("rolling_friction"), c.at("sliding_friction"), c.at("is_wheel"),
                              c.at("is_steerable"), c.at("name")});
    }
    if (j.contains("propulsion") && !j["propulsion"].is_null()) {
        const auto &p = j["propulsion"];
        Propulsion &out = a.propulsion;
        out.present = true;
        out.folding = p.at("folding");
        out.position = vec3(p.at("position_m"));
        out.thrust_dir = normalized(vec3(p.at("thrust_dir")));
        out.diameter = p.at("diameter_m");
        out.inertia = p.at("inertia_kg_m2");
        out.spin_sign = p.value("spin_sign", 1.0);
        out.advance_ratio = p.at("advance_ratio").get<std::vector<double>>();
        out.thrust_coefficient = p.at("thrust_coefficient").get<std::vector<double>>();
        out.power_coefficient = p.at("power_coefficient").get<std::vector<double>>();
        out.motor_kv_rad_per_volt_second = p.at("motor_kv_rpm_per_volt").get<double>() * 2 * kPi / 60;
        out.circuit_resistance = p.at("circuit_resistance_ohm");
        out.no_load_current = p.at("no_load_current_a");
        out.max_current = p.at("max_current_a");
        out.battery_cells = p.at("battery_cells");
        out.battery_capacity_ah = p.at("battery_capacity_ah");
    }
    if (!(a.mass > 0) || !(a.ixx > 0) || !(a.iyy > 0) || !(a.izz > 0) || a.strips.empty())
        throw std::runtime_error("aircraft needs a positive mass and inertia and at least one strip");
    return a;
}

}  // namespace flight_core
