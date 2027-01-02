#include "flight_core/atmosphere.hpp"

#include <array>

namespace flight_core {
namespace {

constexpr int kBoxNodes = 64;
constexpr double kBoxSpacing = 1.5;        // m
constexpr double kTurbulenceLength = 18.0; // m, integral scale of the stored field
// Own estimates for the bubble behind a steep slope, as shares of the wind at 10 m.
constexpr double kBackflow = 0.2;
constexpr double kWakeTurbulence = 0.15;
constexpr double kThermalLeanSpeedFloor = 1.5;

int wrap(int i) { return ((i % kBoxNodes) + kBoxNodes) % kBoxNodes; }

}  // namespace

void Terrain::set(std::vector<float> heights, int rows, int columns, double cell_size, double origin_north, double origin_east, int flow_step) {
    heights_ = heights.empty() ? nullptr : std::make_shared<const std::vector<float>>(std::move(heights));
    flow_step_ = flow_step;
    rows_ = rows; columns_ = columns; cell_size_ = cell_size;
    origin_north_ = origin_north; origin_east_ = origin_east;
    flow_.reset();
}

const TerrainFlow &Terrain::flow(double toward) const {
    if (flow_ && std::abs(flow_->toward() - toward) <= 1e-6) return *flow_;
    const int rows = (rows_ - 1) / flow_step_ + 1, columns = (columns_ - 1) / flow_step_ + 1;
    std::vector<float> coarse(static_cast<size_t>(rows) * columns);
    for (int r = 0; r < rows; ++r)
        for (int c = 0; c < columns; ++c)
            coarse[static_cast<size_t>(r) * columns + c] = (*heights_)[static_cast<size_t>(r) * flow_step_ * columns_ + c * flow_step_];
    flow_ = std::make_shared<TerrainFlow>(coarse, rows, columns, cell_size_ * flow_step_, origin_north_, origin_east_, toward);
    return *flow_;
}

double Terrain::height(double north, double east) const {
    if (!heights_) return 0;
    const double r = clamp((north - origin_north_) / cell_size_, 0, rows_ - 1.001);
    const double c = clamp((east - origin_east_) / cell_size_, 0, columns_ - 1.001);
    const int ri = static_cast<int>(r), ci = static_cast<int>(c);
    const double fr = r - ri, fc = c - ci;
    const auto at = [&](int row, int column) { return static_cast<double>((*heights_)[static_cast<size_t>(row) * columns_ + column]); };
    return (at(ri, ci) * (1 - fc) + at(ri, ci + 1) * fc) * (1 - fr) + (at(ri + 1, ci) * (1 - fc) + at(ri + 1, ci + 1) * fc) * fr;
}

bool Terrain::is_mown(double north, double east) const {
    return std::abs(north) <= runway_half_north_ && std::abs(east) <= runway_half_east_;
}

double Terrain::bump(double north, double east) const {
    if (runway_half_east_ <= 0) return 0;  // perfectly even ground without a runway
    // Own estimate: about 3 mm on mown turf and 10 mm on a meadow, waves of 0.6 to 3 m.
    const double wave = std::sin(2.1 * north + 0.7 * east) + std::sin(3.7 * east - 1.3 * north + 1.0) +
                        0.6 * std::sin(8.3 * east + 2.9 * north + 2.0) + 0.4 * std::sin(10.1 * north - 5.3 * east);
    return wave * (is_mown(north, east) ? 0.0015 : 0.005);
}

Vec3 Terrain::up_normal(double north, double east) const {
    const double d = std::max(0.5, cell_size_ * 0.5);
    const double slope_north = (height(north + d, east) - height(north - d, east)) / (2 * d);
    const double slope_east = (height(north, east + d) - height(north, east - d)) / (2 * d);
    return normalized({-slope_north, -slope_east, -1});
}

double thermal_updraft(double distance, double height, double convective_velocity, double mixing_height,
                       double strength_gain, double radius_gain) {
    const double z = height / mixing_height;
    if (z <= 0 || z >= 1 || convective_velocity <= 0) return 0;
    const double outer = std::max(10.0, 0.102 * std::cbrt(z) * (1 - 0.25 * z) * mixing_height * radius_gain);
    const double ratio = outer < 600 ? 0.0011 * outer + 0.14 : 0.8;
    const double inner = ratio * outer;
    const double average = std::cbrt(z) * (1 - 1.1 * z) * convective_velocity * strength_gain;
    const double peak = 3 * average * (outer * outer * outer - outer * outer * inner) /
                        (outer * outer * outer - inner * inner * inner);
    // Shape constants k1..k4. k4 is taken from the script in appendix B of the paper: its table 3
    // prints other k4 values, with which the profile does not vanish at the outer radius.
    static const std::array<std::array<double, 5>, 7> shape = {{{0.14, 1.5352, 2.5826, -0.0113, -0.1950},
                                                                {0.25, 1.5265, 3.6054, -0.0176, -0.1265},
                                                                {0.36, 1.4866, 4.8356, -0.0320, -0.0818},
                                                                {0.47, 1.2042, 7.7904, 0.0848, -0.0445},
                                                                {0.58, 0.8816, 13.9720, 0.3404, -0.0216},
                                                                {0.69, 0.7067, 23.9940, 0.5689, -0.0099},
                                                                {0.80, 0.6189, 42.7965, 0.7157, -0.0033}}};
    size_t row = 0;
    while (row + 1 < shape.size() && ratio >= 0.5 * (shape[row][0] + shape[row + 1][0])) ++row;
    const double r = distance / outer;
    const double bell = std::max(0.0, 1 / (1 + std::pow(shape[row][1] * std::abs(r + shape[row][3]), shape[row][2])) + shape[row][4] * r);
    double downdraft = 0;
    if (z > 0.5 && z <= 0.9 && distance > inner && r < 2)
        downdraft = std::min(0.0, 2.5 * (z - 0.5) * kPi / 6 * std::sin(kPi * r));
    return peak * bell + average * downdraft;
}

Atmosphere::Atmosphere(uint32_t seed) : random_(seed) {
    build_turbulence_box(seed);
    set_weather(weather_);
}

// Periodic, divergence-free velocity field with a von Karman energy spectrum from random Fourier modes.
void Atmosphere::build_turbulence_box(uint32_t seed) {
    std::mt19937 generator(seed);
    std::uniform_real_distribution<double> uniform(0, 1);
    constexpr int kModes = 160;
    const double base_wavenumber = 2 * kPi / (kBoxNodes * kBoxSpacing);
    turbulence_.assign(static_cast<size_t>(kBoxNodes) * kBoxNodes * kBoxNodes * 3, 0.f);
    std::vector<double> field(turbulence_.size(), 0.0);
    for (int mode = 0; mode < kModes; ++mode) {
        // Magnitudes spread over the resolved range on a log scale, rounded to periodic wave vectors.
        const double magnitude = std::exp(std::log(1.0) + (mode + 0.5) / kModes * std::log(kBoxNodes / 5.0));
        const double cos_polar = 2 * uniform(generator) - 1, azimuth = 2 * kPi * uniform(generator);
        const double sin_polar = std::sqrt(1 - cos_polar * cos_polar);
        const int kx = static_cast<int>(std::lround(magnitude * sin_polar * std::cos(azimuth)));
        const int ky = static_cast<int>(std::lround(magnitude * sin_polar * std::sin(azimuth)));
        const int kz = static_cast<int>(std::lround(magnitude * cos_polar));
        if (kx == 0 && ky == 0 && kz == 0) continue;
        const Vec3 direction = normalized({double(kx), double(ky), double(kz)});
        const Vec3 helper = std::abs(direction.z) < 0.9 ? Vec3{0, 0, 1} : Vec3{1, 0, 0};
        const Vec3 e1 = normalized(cross(direction, helper)), e2 = cross(direction, e1);
        const double angle = 2 * kPi * uniform(generator);
        const Vec3 polarization = e1 * std::cos(angle) + e2 * std::sin(angle);
        const double k = base_wavenumber * length({double(kx), double(ky), double(kz)});
        const double kl = 1.339 * kTurbulenceLength * k;
        const double energy = std::pow(kl, 4) / std::pow(1 + kl * kl, 17.0 / 6.0);
        const double amplitude = std::sqrt(energy * k);  // log spacing: band width grows with k
        const double phase = 2 * kPi * uniform(generator);
        std::array<double, kBoxNodes> cosine, sine;
        for (int i = 0; i < kBoxNodes; ++i) {
            cosine[i] = std::cos(2 * kPi * i / kBoxNodes);
            sine[i] = std::sin(2 * kPi * i / kBoxNodes);
        }
        const double cos_phase = std::cos(phase), sin_phase = std::sin(phase);
        size_t index = 0;
        for (int iz = 0; iz < kBoxNodes; ++iz)
            for (int iy = 0; iy < kBoxNodes; ++iy)
                for (int ix = 0; ix < kBoxNodes; ++ix) {
                    const int turn = wrap(kx * ix + ky * iy + kz * iz);
                    const double value = amplitude * (cosine[turn] * cos_phase - sine[turn] * sin_phase);
                    field[index++] += polarization.x * value;
                    field[index++] += polarization.y * value;
                    field[index++] += polarization.z * value;
                }
    }
    std::array<double, 3> square_sum{};
    for (size_t i = 0; i < field.size(); ++i) square_sum[i % 3] += field[i] * field[i];
    const double nodes = field.size() / 3.0;
    for (size_t i = 0; i < field.size(); ++i)
        turbulence_[i] = static_cast<float>(field[i] / std::sqrt(square_sum[i % 3] / nodes));
}

void Atmosphere::set_weather(const Weather &weather) {
    const bool convection_changed = weather.convective_velocity != weather_.convective_velocity ||
                                    weather.mixing_height != weather_.mixing_height;
    weather_ = weather;
    const double kelvin = weather.temperature_c + 273.15;
    density_ = weather.pressure_hpa * 100 / (287.05287 * kelvin);
    viscosity_ = 1.458e-6 * std::pow(kelvin, 1.5) / (kelvin + 110.4);  // Sutherland
    if (convection_changed) reseed_thermals(static_cast<uint32_t>(random_()));
}

Thermal Atmosphere::make_thermal(bool at_random_age) {
    std::uniform_real_distribution<double> uniform(0, 1);
    Thermal t;
    t.north = thermal_center_north_ + (2 * uniform(random_) - 1) * thermal_half_width_;
    t.east = thermal_center_east_ + (2 * uniform(random_) - 1) * thermal_half_width_;
    t.lifetime = 300 + 900 * uniform(random_);  // the paper names 5 to 30 min
    t.age = at_random_age ? uniform(random_) * t.lifetime : 0;
    t.strength_gain = 0.7 + 0.6 * uniform(random_);
    t.radius_gain = 0.8 + 0.4 * uniform(random_);
    return t;
}

void Atmosphere::reseed_thermals(uint32_t seed) {
    random_.seed(seed);
    thermals_.clear();
    if (weather_.convective_velocity <= 0) return;
    // Eq. 20 of the paper with the outer radius at 0.4 zi, where the spacing was measured.
    const double outer = std::max(10.0, 0.102 * std::cbrt(0.4) * 0.9 * weather_.mixing_height);
    const double area = 4 * thermal_half_width_ * thermal_half_width_;
    const int count = static_cast<int>(clamp(std::lround(0.6 * area / (weather_.mixing_height * outer)), 1, 60));
    for (int i = 0; i < count; ++i) thermals_.push_back(make_thermal(true));
}

void Atmosphere::restart_around(uint32_t seed, double north, double east) {
    is_centre_fixed_ = false;
    set_thermal_center(north, east);
    is_centre_fixed_ = true;
    time_ = 0;
    reseed_thermals(seed);
}

void Atmosphere::step(double dt) {
    time_ += dt;
    const Vec3 drift = mean_wind(0.3 * weather_.mixing_height);
    for (Thermal &t : thermals_) {
        t.age += dt;
        t.north += drift.x * dt;
        t.east += drift.y * dt;
        if (t.age > t.lifetime) t = make_thermal(false);
        const double width = 2 * thermal_half_width_;
        t.north -= width * std::round((t.north - thermal_center_north_) / width);
        t.east -= width * std::round((t.east - thermal_center_east_) / width);
    }
}

Vec3 Atmosphere::mean_wind(double height_above_ground) const {
    const double h = clamp(height_above_ground, 0, 500);
    const double roughness = terrain.roughness();
    const double speed = weather_.wind_speed * std::log((h + roughness) / roughness) / std::log((10 + roughness) / roughness);
    const double toward = (weather_.wind_from_deg + 180) * kDegToRad;
    return {speed * std::cos(toward), speed * std::sin(toward), 0};
}

double Atmosphere::thermal_envelope(const Thermal &t) const {
    return terrain.is_water(t.north, t.east) ? 0 : clamp(std::min(t.age, t.lifetime - t.age) / 60.0, 0, 1);
}

Vec3 Atmosphere::thermal_center(const Thermal &t, double height_above_ground) const {
    const double rise_speed = std::max(kThermalLeanSpeedFloor, weather_.convective_velocity);
    const Vec3 lean = mean_wind(0.5 * height_above_ground) * (height_above_ground / rise_speed);
    return {t.north + lean.x, t.east + lean.y, 0};
}

Vec3 Atmosphere::unit_turbulence(const Vec3 &p) const {
    // Frozen field carried along by the mean wind (Taylor's hypothesis).
    const Vec3 carried = mean_wind(20) * time_;
    const double gx = (p.x - carried.x) / kBoxSpacing, gy = (p.y - carried.y) / kBoxSpacing, gz = p.z / kBoxSpacing;
    const int x0 = static_cast<int>(std::floor(gx)), y0 = static_cast<int>(std::floor(gy)), z0 = static_cast<int>(std::floor(gz));
    const double fx = gx - x0, fy = gy - y0, fz = gz - z0;
    Vec3 sum;
    for (int corner = 0; corner < 8; ++corner) {
        const int dx = corner & 1, dy = (corner >> 1) & 1, dz = corner >> 2;
        const double weight = (dx ? fx : 1 - fx) * (dy ? fy : 1 - fy) * (dz ? fz : 1 - fz);
        const size_t node = 3 * ((static_cast<size_t>(wrap(z0 + dz)) * kBoxNodes + wrap(y0 + dy)) * kBoxNodes + wrap(x0 + dx));
        sum += Vec3{turbulence_[node], turbulence_[node + 1], turbulence_[node + 2]} * weight;
    }
    return sum;
}

Vec3 Atmosphere::wind_at(const Vec3 &p) const {
    const double ground = terrain.height(p.x, p.y);
    const double agl = std::max(0.0, -p.z - ground);
    Vec3 wind = mean_wind(agl);

    // Hills: the air rises in front of them, speeds up over the crest and separates behind steep slopes.
    double wake = 0;
    if (weather_.wind_speed > 0 && !terrain.is_flat()) {
        const TerrainFlow &flow = terrain.flow((weather_.wind_from_deg + 180) * kDegToRad);
        const double bubble = flow.bubble(p.x, p.y);
        const double speed = length(wind);
        const Vec3 along = speed > 0 ? wind * (1 / speed) : Vec3{};
        Vec3 extra = flow.disturbance(p.x, p.y, -p.z - ground - bubble);
        extra += along * std::max(0.0, 0.1 - 1 - dot(extra, along));  // linear theory must not turn the wind around
        wind += extra * speed;
        if (bubble > 0.05) {
            const double size = std::min(1.0, bubble / 2);
            const double share = clamp(agl / bubble, 0, 1);
            wind = wind * (1 - size * (1 + kBackflow) * (1 - share * share * (3 - 2 * share)));
            const double away = (agl / bubble - 1) / 0.6;
            wake = size * kWakeTurbulence * weather_.wind_speed * std::exp(-away * away);
        }
    }

    if (weather_.convective_velocity > 0) {
        double updraft = 0;
        for (const Thermal &t : thermals_) {
            const Vec3 center = thermal_center(t, agl);
            const double distance = std::hypot(p.x - center.x, p.y - center.y);
            if (distance > 600) continue;
            const double envelope = thermal_envelope(t);
            updraft += envelope * thermal_updraft(distance, agl, weather_.convective_velocity, weather_.mixing_height,
                                                  t.strength_gain, t.radius_gain);
        }
        const double environment_sink = 0.08 * weather_.convective_velocity * std::min(1.0, agl / 50);
        wind.z -= updraft - environment_sink;
    }

    // Low altitude intensities of MIL-F-8785C (feet), plus a share from convection.
    const double feet = clamp(agl, 3, 300) / 0.3048;
    const double sigma_vertical = 0.1 * length(mean_wind(6.1));
    const double sigma_horizontal = sigma_vertical / std::pow(0.177 + 0.000823 * feet, 0.4);
    const double sigma_convective = 0.15 * weather_.convective_velocity;
    const double near_ground = clamp(agl / 3, 0.2, 1);
    const Vec3 unit = unit_turbulence(p);
    const double gain = weather_.gustiness;
    const double horizontal = gain * std::hypot(sigma_horizontal, sigma_convective, wake);
    const double vertical = gain * near_ground * std::hypot(sigma_vertical, sigma_convective, wake);
    wind += {unit.x * horizontal, unit.y * horizontal, unit.z * vertical};
    return wind;
}

}  // namespace flight_core
