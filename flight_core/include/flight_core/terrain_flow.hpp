#pragma once
#include <vector>

#include "flight_core/math3d.hpp"

// How hills bend the wind: potential flow over the ground for one wind direction, with a separation bubble behind
// steep slopes. World frame: x north, y east, z down (NED), metres.
namespace flight_core {

class TerrainFlow {
public:
    // Same layout as Terrain: rows run north, columns run east. toward: direction the wind blows to, rad.
    TerrainFlow(const std::vector<float> &heights, int rows, int columns, double cell_size, double origin_north,
                double origin_east, double toward);

    double toward() const { return toward_; }
    // Height of the separation bubble. The outer flow follows its top instead of the ground, m.
    double bubble(double north, double east) const;
    // Extra wind as a share of the undisturbed wind speed.
    Vec3 disturbance(double north, double east, double height_above_bubble) const;

private:
    void find_separation(const std::vector<float> &heights);
    void solve();
    void locate(double north, double east, int &row, int &column, double &row_share, double &column_share) const;

    int rows_, columns_;
    double cell_size_, origin_north_, origin_east_, toward_;
    std::vector<float> surface_, bubble_;
    std::vector<float> field_;  // level, row, column, then north, east and up component
};

}  // namespace flight_core
