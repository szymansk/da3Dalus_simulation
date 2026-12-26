#include "flight_core/terrain_flow.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <thread>

namespace flight_core {
namespace {

using Complex = std::complex<float>;

// Steepest descent of the streamline behind a crest: 14 deg after Kroy, Sauermann and Herrmann, arXiv cond-mat/0101380.
constexpr double kSeparationSlope = 0.249;
constexpr double kTaperShare = 0.08;  // the ground fades to an even level at the rim, because the solution repeats there
// Heights above the surface at which the flow is stored, in cells.
constexpr std::array<double, 10> kLevels = {0, 1, 2, 4, 7, 12, 20, 34, 58, 100};

void transform(Complex *values, int count, int stride, const std::vector<Complex> &turns, std::vector<Complex> &work) {
    work.resize(count);
    int bits = 0;
    while ((1 << bits) < count) ++bits;
    for (int i = 0; i < count; ++i) {
        int reversed = 0;
        for (int b = 0; b < bits; ++b) reversed |= ((i >> b) & 1) << (bits - 1 - b);
        work[reversed] = values[static_cast<size_t>(i) * stride];
    }
    for (int size = 2; size <= count; size *= 2) {
        const int half = size / 2, step = count / size;
        for (int start = 0; start < count; start += size)
            for (int i = 0; i < half; ++i) {
                const Complex a = work[start + i], b = work[start + i + half], t = turns[i * step];
                const Complex turned(b.real() * t.real() - b.imag() * t.imag(), b.real() * t.imag() + b.imag() * t.real());
                work[start + i] = a + turned;
                work[start + i + half] = a - turned;
            }
    }
    for (int i = 0; i < count; ++i) values[static_cast<size_t>(i) * stride] = work[i];
}

// Without scaling. sign -1 leads to wave numbers, +1 back to places.
void transform_grid(std::vector<Complex> &grid, int n, int sign) {
    std::vector<Complex> turns(n / 2 + 1), work;
    for (int i = 0; i < n / 2; ++i) turns[i] = std::polar(1.f, static_cast<float>(sign * 2 * kPi * i / n));
    for (int row = 0; row < n; ++row) transform(&grid[static_cast<size_t>(row) * n], n, 1, turns, work);
    for (int column = 0; column < n; ++column) transform(&grid[column], n, n, turns, work);
}

}  // namespace

TerrainFlow::TerrainFlow(const std::vector<float> &heights, int rows, int columns, double cell_size, double origin_north,
                         double origin_east, double toward)
    : rows_(rows), columns_(columns), cell_size_(cell_size), origin_north_(origin_north), origin_east_(origin_east), toward_(toward) {
    find_separation(heights);
    solve();
    bubble_ = std::move(surface_);
    for (size_t i = 0; i < bubble_.size(); ++i) bubble_[i] -= heights[i];
}

// Goes downwind cell by cell. Where the ground falls away faster than the streamline can, a bubble fills the gap.
void TerrainFlow::find_separation(const std::vector<float> &heights) {
    surface_ = heights;
    const double north = std::cos(toward_), east = std::sin(toward_);
    const bool along_rows = std::abs(north) >= std::abs(east);
    const double main = along_rows ? north : east, side = along_rows ? east : north;
    const int count = along_rows ? rows_ : columns_, width = along_rows ? columns_ : rows_;
    const double shift = side / std::abs(main), drop = kSeparationSlope * cell_size_ / std::abs(main);
    const auto index = [&](int i, int j) { return static_cast<size_t>(along_rows ? i : j) * columns_ + (along_rows ? j : i); };
    for (int step = 1; step < count; ++step) {
        const int here = main > 0 ? step : count - 1 - step, before = main > 0 ? here - 1 : here + 1;
        for (int j = 0; j < width; ++j) {
            const double from = clamp(j - shift, 0, width - 1.0);
            const int low = std::min(static_cast<int>(from), std::max(0, width - 2)), high = std::min(low + 1, width - 1);
            const double share = from - low;
            const double carried = surface_[index(before, low)] * (1 - share) + surface_[index(before, high)] * share - drop;
            float &level = surface_[index(here, j)];
            level = std::max(level, static_cast<float>(carried));
        }
    }
}

// Linear potential flow over a wavy surface: a wave of the ground with the wave vector k disturbs the air like
// exp(-|k| height). The vertical wind at the surface follows the slope.
void TerrainFlow::solve() {
    int n = 1;
    while (n < std::max(rows_, columns_) - 1) n *= 2;
    const size_t nodes = static_cast<size_t>(rows_) * columns_;
    field_.assign(kLevels.size() * nodes * 3, 0.f);
    if (n < 8) return;

    double rim = 0;
    for (int c = 0; c < columns_; ++c) rim += surface_[c] + surface_[(rows_ - 1) * static_cast<size_t>(columns_) + c];
    for (int r = 0; r < rows_; ++r) rim += surface_[r * static_cast<size_t>(columns_)] + surface_[r * static_cast<size_t>(columns_) + columns_ - 1];
    rim /= 2.0 * (rows_ + columns_);
    const auto fade = [](int i, int count) {
        const double share = std::min(i, count - 1 - i) / (kTaperShare * (count - 1));
        return share >= 1 ? 1.0 : 0.5 - 0.5 * std::cos(kPi * share);
    };
    std::vector<Complex> ground(static_cast<size_t>(n) * n);
    for (int r = 0; r < std::min(rows_, n); ++r)
        for (int c = 0; c < std::min(columns_, n); ++c)
            ground[static_cast<size_t>(r) * n + c] = static_cast<float>((surface_[static_cast<size_t>(r) * columns_ + c] - rim) * fade(r, rows_) * fade(c, columns_));
    transform_grid(ground, n, -1);

    const double wind_north = std::cos(toward_), wind_east = std::sin(toward_), base = 2 * kPi / (n * cell_size_);
    const auto solve_level = [&](size_t level) {
        std::vector<Complex> horizontal(ground.size()), vertical(ground.size());
        const float scale = 1.f / (static_cast<float>(n) * n);
        for (int r = 0; r < n; ++r) {
            const double k_north = base * (r <= n / 2 ? r : r - n);
            for (int c = 0; c < n; ++c) {
                const double k_east = base * (c <= n / 2 ? c : c - n), k = std::hypot(k_north, k_east);
                if (k == 0 || r == n / 2 || c == n / 2) continue;
                const size_t i = static_cast<size_t>(r) * n + c;
                const double along = k_north * wind_north + k_east * wind_east;
                const Complex wave = ground[i] * static_cast<float>(scale * std::exp(-k * kLevels[level] * cell_size_) * along);
                // Both horizontal components are real, so one transform carries them as real and imaginary part.
                horizontal[i] = wave * Complex(static_cast<float>(k_north / k), static_cast<float>(k_east / k));
                vertical[i] = wave * Complex(0, 1);
            }
        }
        transform_grid(horizontal, n, 1);
        transform_grid(vertical, n, 1);
        for (int r = 0; r < rows_; ++r)
            for (int c = 0; c < columns_; ++c) {
                const size_t from = static_cast<size_t>(r % n) * n + c % n;
                float *to = &field_[(level * nodes + static_cast<size_t>(r) * columns_ + c) * 3];
                to[0] = horizontal[from].real();
                to[1] = horizontal[from].imag();
                to[2] = vertical[from].real();
            }
    };
    std::vector<std::thread> workers;
    for (size_t level = 0; level < kLevels.size(); ++level) workers.emplace_back(solve_level, level);
    for (std::thread &worker : workers) worker.join();
}

void TerrainFlow::locate(double north, double east, int &row, int &column, double &row_share, double &column_share) const {
    const double r = clamp((north - origin_north_) / cell_size_, 0, rows_ - 1.001);
    const double c = clamp((east - origin_east_) / cell_size_, 0, columns_ - 1.001);
    row = static_cast<int>(r);
    column = static_cast<int>(c);
    row_share = r - row;
    column_share = c - column;
}

double TerrainFlow::bubble(double north, double east) const {
    int r, c;
    double fr, fc;
    locate(north, east, r, c, fr, fc);
    const auto at = [&](int row, int column) { return static_cast<double>(bubble_[static_cast<size_t>(row) * columns_ + column]); };
    return (at(r, c) * (1 - fc) + at(r, c + 1) * fc) * (1 - fr) + (at(r + 1, c) * (1 - fc) + at(r + 1, c + 1) * fc) * fr;
}

Vec3 TerrainFlow::disturbance(double north, double east, double height_above_bubble) const {
    int r, c;
    double fr, fc;
    locate(north, east, r, c, fr, fc);
    const double level = std::max(0.0, height_above_bubble / cell_size_), top = kLevels.back();
    if (level >= 2 * top) return {};
    const double fade = level > top ? 2 - level / top : 1;
    size_t low = 0;
    while (low + 2 < kLevels.size() && level >= kLevels[low + 1]) ++low;
    const double share = clamp((level - kLevels[low]) / (kLevels[low + 1] - kLevels[low]), 0, 1);
    Vec3 sum;
    for (int corner = 0; corner < 8; ++corner) {
        const int dr = corner & 1, dc = (corner >> 1) & 1, dl = corner >> 2;
        const double weight = (dr ? fr : 1 - fr) * (dc ? fc : 1 - fc) * (dl ? share : 1 - share);
        const float *v = &field_[((low + dl) * static_cast<size_t>(rows_) * columns_ + static_cast<size_t>(r + dr) * columns_ + c + dc) * 3];
        sum += Vec3{v[0], v[1], -v[2]} * weight;
    }
    return sum * fade;
}

}  // namespace flight_core
