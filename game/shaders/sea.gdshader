shader_type spatial;

// Sea at height 0 with waves that roll east onto the beach and break in shallow water.
#include "res://shaders/sunlight.gdshaderinc"

uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D bed_map : filter_linear, repeat_disable;  // height of the ground, rows run north
uniform float bed_map_half = 768.0;
uniform float wind_speed = 8.0;

varying vec3 world_position;

float noise(vec2 p) { return texture(noise_texture, p).r; }

float depth_at(vec2 p) {
	float depth = -texture(bed_map, vec2(p.x, -p.y) / (2.0 * bed_map_half) + 0.5).r;
	// Beyond the map: open water around the ends of the island and tidal flats behind it.
	depth = p.x > bed_map_half ? 2.4 : depth;
	return mix(depth, 5.0, smoothstep(2000.0, 2300.0, abs(p.y)));
}

// Phase of the swell in wave lengths. Waves become shorter and turn towards the beach as the water gets shallow.
float swell_phase(vec2 p, float depth) {
	float bend = 0.22 * sin(p.y / 113.0) + 0.16 * sin(p.y / 47.0 + 1.6 * sin(p.y / 171.0)) + 0.05 * sin(p.y / 11.0 + p.x / 23.0);
	return p.x / 31.0 + bend + 1.1 * exp(-depth / 1.4) - TIME / 6.2;
}

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float depth = depth_at(world_position.xz);
	float reach = 1.0 - smoothstep(500.0, 700.0, max(abs(world_position.x), abs(world_position.z)));
	float phase = fract(swell_phase(world_position.xz, depth));
	// Steep front towards the beach, long back.
	float crest = phase < 0.75 ? smoothstep(0.0, 0.75, phase) : 1.0 - smoothstep(0.75, 1.0, phase);
	float tall = min(0.10 * wind_speed, 0.55 * max(depth, 0.0)) * smoothstep(0.1, 0.8, depth);
	VERTEX.y += (crest - 0.35) * tall * reach;
	world_position.y = VERTEX.y;
}

void fragment() {
	vec2 p = world_position.xz;
	float distance_to_eye = length(VERTEX);
	float depth = depth_at(p);
	float strength = clamp(wind_speed / 10.0, 0.15, 1.5);
	float fading = 1.0 / (1.0 + distance_to_eye / 420.0);

	// Wind waves on two scales as slopes of moving noise.
	vec2 drift = vec2(TIME, 0.12 * TIME);
	vec2 slope = vec2(0.0);
	for (int i = 0; i < 3; i++) {
		float size = i == 0 ? 210.0 : i == 1 ? 61.0 : 17.0;
		float speed = i == 0 ? 4.6 : i == 1 ? 2.4 : 1.1;
		vec2 q = (mat2(vec2(0.96, 0.28 * float(i - 1)), vec2(-0.28 * float(i - 1), 0.96)) * p * vec2(1.7, 1.0) - drift * speed) / size;
		float e = 0.006;
		float here = noise(q);
		slope += vec2(noise(q + vec2(e, 0.0)) - here, noise(q + vec2(0.0, e)) - here) * 2.2;
	}
	vec3 wave_normal = normalize(cross(dFdy(world_position), dFdx(world_position)));
	wave_normal = wave_normal.y < 0.0 ? -wave_normal : wave_normal;
	wave_normal = mix(vec3(0.0, 1.0, 0.0), wave_normal, 1.0 - smoothstep(150.0, 450.0, distance_to_eye));
	vec3 up = normalize(wave_normal + vec3(-slope.x, 0.0, -slope.y) * strength * mix(0.35, 1.0, fading));

	vec3 deep = vec3(0.012, 0.055, 0.065);
	vec3 shallow = vec3(0.115, 0.17, 0.125);
	vec3 color = mix(shallow, deep, smoothstep(0.3, 5.5, depth + 1.2 * (noise(p / 90.0) - 0.5)));
	color = mix(vec3(0.27, 0.235, 0.16), color, smoothstep(0.0, 0.7, depth));

	// Breakers: a white roller at the front, then a carpet of foam that tears open.
	float phase = fract(swell_phase(p, depth));
	float lace = noise(p / 13.0 - vec2(TIME * 0.05, 0.0)) * 0.55 + noise(p / 3.7) * 0.45;
	// Every wave breaks early in some places and late in others.
	float wave = floor(swell_phase(p, depth)) * 2.1;
	float line = 0.5 + 0.2 * sin(p.y / 57.0 + wave) + 0.12 * sin(p.y / 19.0 - 1.7 * wave) + 0.12 * (lace - 0.5);
	float surf_zone = smoothstep(0.02, 0.15, depth) * (1.0 - smoothstep(1.0, 1.7, depth + 3.4 * (line - 0.5) - 0.06 * (wind_speed - 8.0)));
	float roller = smoothstep(0.66, 0.74, phase) * (1.0 - smoothstep(0.88, 0.97, phase));
	float carpet = smoothstep(0.25, 0.72, phase) * smoothstep(0.60, 0.74, lace + 0.24 * phase);
	float foam = surf_zone * max(roller * smoothstep(0.25, 0.45, lace), carpet * 0.75);
	foam = max(foam, smoothstep(0.22, 0.02, depth) * smoothstep(0.45, 0.6, lace));
	// White horses on open water from about 5 m/s.
	float horses = noise((p * vec2(2.2, 1.0) - drift * 3.2) / 130.0) * 0.6 + noise((p - drift * 2.0) / 23.0) * 0.4;
	float threshold = mix(0.80, 0.63, clamp((wind_speed - 5.0) / 8.0, 0.0, 1.0));
	foam = max(foam, smoothstep(threshold, threshold + 0.05, horses) * step(5.0, wind_speed) * 0.8 * smoothstep(1.5, 3.0, depth));
	color = mix(color, vec3(0.82, 0.85, 0.85), foam);

	ALBEDO = color;
	NORMAL = normalize((VIEW_MATRIX * vec4(up, 0.0)).xyz);
	ROUGHNESS = mix(mix(0.32, 0.12, fading), 0.9, foam);
	SPECULAR = 0.5;
}

void light() {
	float sun = light_through_clouds(world_position.xz) * ATTENUATION;
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * sun * LIGHT_COLOR / PI;
	vec3 half_way = normalize(VIEW + LIGHT);
	float shine = pow(max(dot(NORMAL, half_way), 0.0), mix(90.0, 420.0, 1.0 - ROUGHNESS));
	SPECULAR_LIGHT += shine * (1.0 - ROUGHNESS) * sun * LIGHT_COLOR * 1.6;
}
