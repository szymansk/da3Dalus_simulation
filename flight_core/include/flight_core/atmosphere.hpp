#pragma once
#include <cstdint>
#include <memory>
#include <random>
#include <vector>

#include "flight_core/math3d.hpp"
#include "flight_core/terrain_flow.hpp"

// Wind, turbulence, thermals and terrain. World frame: x north, y east, z down (NED), metres.
namespace flight_core {

class Terrain {
public:
    // Row-major heights: heights[row * columns + column], rows run north, columns run east.
    // flow_step: the flow over the hills uses every n-th node, for large grids.
    void set(std::vector<float> heights, int rows, int columns, double cell_size, double origin_north, double origin_east, int flow_step = 1);
    double height(double north, double east) const;
    bool is_flat() const { return !heights_; }
    Vec3 up_normal(double north, double east) const;  // NED, pointing up
    // Half extent of the mown runway around the origin. Grass outside is rougher and rolls harder.
    void set_runway(double half_north, double half_east) { runway_half_north_ = half_north; runway_half_east_ = half_east; }
    bool is_mown(double north, double east) const;
    double bump(double north, double east) const;     // unevenness a wheel feels, m
    // Ground at height 0 is water: no thermals rise there.
    void set_sea(bool has_sea) { has_sea_ = has_sea; }
    bool is_water(double north, double east) const { return has_sea_ && height(north, east) <= 0.01; }
    // Roughness length of the ground the wind comes over, m.
    void set_roughness(double length) { roughness_ = length; }
    double roughness() const { return roughness_; }
    // Flow over the hills for a wind direction, rad. Computed once for each direction, then kept.
    const TerrainFlow &flow(double toward) const;

private:
    std::shared_ptr<const std::vector<float>> heights_;  // shared, because a region has millions of nodes
    int rows_ = 0, columns_ = 0;
    int flow_step_ = 1;
    double cell_size_ = 1, origin_north_ = 0, origin_east_ = 0;
    double runway_half_north_ = 0, runway_half_east_ = 0;
    double roughness_ = 0.05;  // open grassland
    bool has_sea_ = false;
    mutable std::shared_ptr<const TerrainFlow> flow_;
};

struct Weather {
    double wind_speed = 0;          // m/s at 10 m above ground
    double wind_from_deg = 0;       // meteorological: direction the wind comes from
    double gustiness = 1;           // multiplier on the turbulence intensity
    double convective_velocity = 0; // w*, m/s; 0 switches thermals off
    double mixing_height = 1000;    // zi, m
    double temperature_c = 20;
    double pressure_hpa = 1013.25;
};

struct Thermal {
    double north = 0, east = 0;  // centre at ground level
    double age = 0, lifetime = 900;
    double strength_gain = 1, radius_gain = 1;
};

// Updraft of one thermal after Allen, AIAA 2006-1510 (NASA NTRS 20060004052), eqs. 11 to 18.
double thermal_updraft(double distance, double height, double convective_velocity, double mixing_height,
                       double strength_gain, double radius_gain);

class Atmosphere {
public:
    explicit Atmosphere(uint32_t seed = 1);
    void set_weather(const Weather &weather);
    const Weather &weather() const { return weather_; }
    void set_thermal_area(double half_width) { thermal_half_width_ = half_width; }
    // The thermals fill a square around this place, normally the aircraft.
    void set_thermal_center(double north, double east) {
        if (is_centre_fixed_) return;
        thermal_center_north_ = north;
        thermal_center_east_ = east;
    }
    void reseed_thermals(uint32_t seed);
    // From now on the air depends only on the seed, the place and the time, not on where the aircraft flies.
    void restart_around(uint32_t seed, double north, double east);
    void follow_aircraft() { is_centre_fixed_ = false; }
    void step(double dt);

    double air_density() const { return density_; }
    double dynamic_viscosity() const { return viscosity_; }
    Vec3 mean_wind(double height_above_ground) const;
    Vec3 wind_at(const Vec3 &position) const;
    const std::vector<Thermal> &thermals() const { return thermals_; }
    // Thermals lean with the wind; this is the centre at a height above ground.
    double thermal_envelope(const Thermal &thermal) const;  // 0 to 1: grows, fades and dies over water
    Vec3 thermal_center(const Thermal &thermal, double height_above_ground) const;

    Terrain terrain;

private:
    void build_turbulence_box(uint32_t seed);
    Vec3 unit_turbulence(const Vec3 &position) const;
    Thermal make_thermal(bool at_random_age);

    Weather weather_;
    double density_ = 1.225, viscosity_ = 1.81e-5;
    double time_ = 0;
    bool is_centre_fixed_ = false;
    double thermal_half_width_ = 1500, thermal_center_north_ = 0, thermal_center_east_ = 0;
    std::vector<float> turbulence_;  // three components per node, unit variance
    std::vector<Thermal> thermals_;
    std::mt19937 random_;
};

}  // namespace flight_core
