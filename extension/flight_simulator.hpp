#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <memory>

#include "flight_core/simulator.hpp"

// Godot access to the flight core.
// World: x east, y up, z south. Model: x right, y up, z aft. The core uses NED and forward-right-down.
class FlightSimulator : public godot::RefCounted {
    GDCLASS(FlightSimulator, godot::RefCounted)

public:
    // Returns an empty string, or what is wrong with the aircraft file.
    godot::String load_aircraft(const godot::String &aircraft_json, int seed);
    void set_terrain(const godot::PackedFloat32Array &heights, int rows, int columns, double cell_size, double origin_north, double origin_east, int flow_step);
    void set_runway(double half_length_east, double half_width_north);
    void set_surroundings(double roughness, bool has_sea);
    void set_weather(const godot::Dictionary &weather);

    void launch(const godot::Vector3 &position, double heading_deg, double airspeed);
    void share_air(const godot::Vector3 &center, int64_t seed);
    void release_air();
    void advance_air(double delta);
    void throw_by_hand(const godot::Vector3 &position, double heading_deg, double ground_speed);
    void place_on_ground(double east, double south, double heading_deg);
    godot::Dictionary trim_level_flight(double airspeed);
    godot::Dictionary rotation_response(double airspeed);
    void set_trim(double aileron, double elevator, double rudder);
    void step(double dt, double aileron, double elevator, double rudder, double throttle, double flap);
    void mark_crashed(const godot::String &reason);

    godot::Transform3D get_transform() const;
    godot::Vector3 get_velocity() const;
    godot::Dictionary get_telemetry() const;
    godot::PackedFloat32Array get_strip_deflections() const;
    double get_propeller_speed() const;
    godot::Vector3 wind_at(const godot::Vector3 &position) const;
    double terrain_height(double east, double south) const;
    // One entry per thermal: x and z of the centre at the height, y = strength 0..1.
    godot::PackedVector3Array get_thermals(double height_above_ground) const;

protected:
    static void _bind_methods();

private:
    std::unique_ptr<flight_core::Simulator> simulator_;
    flight_core::Terrain terrain_;
    flight_core::Weather weather_;
};
