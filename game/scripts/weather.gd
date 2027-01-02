class_name Weather
extends Node3D
## Weather settings, sun, sky and clouds. The air itself moves in the flight core.

const PRESETS := {
	"Ruhiger Morgen": {"wind_speed": 0.8, "wind_from_deg": 270.0, "gustiness": 0.5, "convective_velocity": 0.0, "mixing_height": 900.0, "cloud_cover": 0.12, "temperature_c": 14.0},
	"Leichter Wind": {"wind_speed": 3.0, "wind_from_deg": 260.0, "gustiness": 1.0, "convective_velocity": 0.8, "mixing_height": 1000.0, "cloud_cover": 0.25, "temperature_c": 20.0},
	"Thermiktag": {"wind_speed": 1.8, "wind_from_deg": 240.0, "gustiness": 1.0, "convective_velocity": 2.4, "mixing_height": 1500.0, "cloud_cover": 0.18, "temperature_c": 26.0},
	"Hangwind Süd": {"wind_speed": 8.0, "wind_from_deg": 180.0, "gustiness": 1.0, "convective_velocity": 0.5, "mixing_height": 1100.0, "cloud_cover": 0.35, "temperature_c": 16.0},
	"Böiger Seitenwind": {"wind_speed": 7.0, "wind_from_deg": 200.0, "gustiness": 1.8, "convective_velocity": 1.0, "mixing_height": 1000.0, "cloud_cover": 0.6, "temperature_c": 13.0},
	"Seewind": {"wind_speed": 7.0, "wind_from_deg": 270.0, "gustiness": 0.6, "convective_velocity": 0.0, "mixing_height": 900.0, "cloud_cover": 0.3, "temperature_c": 17.0},
	"Bedeckt": {"wind_speed": 4.0, "wind_from_deg": 300.0, "gustiness": 1.0, "convective_velocity": 0.0, "mixing_height": 700.0, "cloud_cover": 0.95, "temperature_c": 10.0},
}
const MOST_CUMULUS := 24


static func preset_name(values: Dictionary) -> String:
	for title: String in PRESETS:
		if PRESETS[title] == values:
			return title
	return "Eigene Einstellung"


var settings: Dictionary = PRESETS["Leichter Wind"].duplicate()

var _sun := DirectionalLight3D.new()
var _environment := Environment.new()
var _sky_material := ShaderMaterial.new()
var _drift := Vector2.ZERO
var _shadow_material := ShaderMaterial.new()
var _shadow_map := SubViewport.new()


## Share of the sunlight that reaches the ground, 1 = no cloud, over 12 km around the field.
func cloud_shadow_texture() -> Texture2D:
	return _shadow_map.get_texture()


## Side of the square that the shadows of the clouds cover.
func set_shadow_size(size: float) -> void:
	_shadow_material.set_shader_parameter("map_size", size)


func _set_cloud_parameter(parameter: StringName, value: Variant) -> void:
	_sky_material.set_shader_parameter(parameter, value)
	_shadow_material.set_shader_parameter(parameter, value)


func _ready() -> void:
	_shadow_map.size = Vector2i(256, 256)
	_shadow_map.disable_3d = true
	_shadow_map.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_shadow_material.shader = load("res://shaders/cloud_shadow_map.gdshader")
	var canvas := ColorRect.new()
	canvas.size = Vector2(256, 256)
	canvas.material = _shadow_material
	_shadow_map.add_child(canvas)
	add_child(_shadow_map)
	_sun.rotation = Vector3(deg_to_rad(-46), deg_to_rad(38), 0)
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 420.0
	_sun.directional_shadow_split_1 = 0.03
	_sun.directional_shadow_split_2 = 0.12
	_sun.directional_shadow_split_3 = 0.4
	_sun.shadow_bias = 0.05
	_sun.shadow_normal_bias = 2.5
	add_child(_sun)
	_sky_material.shader = load("res://shaders/sky.gdshader")
	_set_cloud_parameter("cloud_noise", _cloud_noise())
	_set_cloud_parameter("sun_direction", _sun.basis.z)
	var sky := Sky.new()
	sky.sky_material = _sky_material
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	_environment.background_mode = Environment.BG_SKY
	_environment.sky = sky
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	_environment.tonemap_exposure = 1.0
	_environment.tonemap_white = 6.0
	_environment.glow_enabled = true
	_environment.glow_intensity = 0.35
	_environment.glow_bloom = 0.02
	_environment.glow_hdr_threshold = 1.2
	_environment.fog_enabled = true
	_environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	_environment.fog_light_color = Color(0.62, 0.72, 0.85)
	_environment.fog_sky_affect = 0.0
	var world := WorldEnvironment.new()
	world.environment = _environment
	add_child(world)
	apply()


func apply() -> void:
	var cover: float = settings.cloud_cover
	_sun.light_energy = lerpf(1.45, 0.15, smoothstep(0.35, 1.0, cover))
	_sun.light_color = Color(1.0, 0.95, 0.87)
	_environment.fog_density = lerpf(0.00006, 0.00016, cover)
	_environment.fog_light_color = Color(0.60, 0.71, 0.86).lerp(Color(0.6, 0.63, 0.68), cover)
	_environment.ambient_light_energy = 0.75
	_set_cloud_parameter("cloud_cover", cover)
	# Near the field every cumulus marks a simulated thermal. Farther out only the look counts.
	var convection := clampf(settings.convective_velocity / 2.4, 0.0, 1.0)
	_set_cloud_parameter("distant_cloud_cover", maxf(cover, 0.42 * convection))
	_set_cloud_parameter("cloud_base", settings.mixing_height)


func update(simulator: FlightSimulator, delta: float) -> void:
	var aircraft := simulator.get_transform().origin
	var base: float = settings.mixing_height
	var wind := simulator.wind_at(Vector3(0, minf(base, 300.0), 0))
	_drift += Vector2(wind.x, wind.z) * delta
	_set_cloud_parameter("cloud_drift", _drift)
	var spots := PackedVector4Array()
	spots.resize(MOST_CUMULUS)
	var count := 0
	if settings.convective_velocity > 0.6:
		var thermals := Array(simulator.get_thermals(base))
		thermals.sort_custom(func(a: Vector3, b: Vector3) -> bool: return Vector2(a.x - aircraft.x, a.z - aircraft.z).length_squared() < Vector2(b.x - aircraft.x, b.z - aircraft.z).length_squared())
		for thermal: Vector3 in thermals:
			if count == MOST_CUMULUS or thermal.y < 0.05:
				continue
			spots[count] = Vector4(thermal.x, thermal.z, 170.0 + 0.16 * base, clampf(thermal.y, 0.0, 1.0))
			count += 1
	_set_cloud_parameter("cumulus", spots)
	_set_cloud_parameter("cumulus_count", count)


func _cloud_noise() -> ImageTexture3D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	noise.frequency = 0.045
	noise.fractal_octaves = 3
	noise.seed = 4
	var size := 64
	var images := noise.get_seamless_image_3d(size, size, size, false, 0.2)
	var texture := ImageTexture3D.new()
	texture.create(images[0].get_format(), size, size, size, false, images)
	return texture
