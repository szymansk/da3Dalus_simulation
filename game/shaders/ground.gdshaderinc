// Colour of the ground, shared by the terrain and the blades of grass that grow on it.
uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D meadow_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soil_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D forest_floor_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D woodland : repeat_disable, filter_linear;  // where trees stand
uniform float woodland_size = 4096.0;
uniform vec2 runway_half_size = vec2(80.0, 7.0);
uniform vec2 village = vec2(620.0, 330.0);

float noise(vec2 p) { return texture(noise_texture, p).r; }

// Factor around 1 from a surface texture, in two sizes so that the repetition does not show.
vec3 grain(sampler2D surface, vec2 p, float width) {
	vec2 turned = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p;
	return texture(surface, p / width).rgb + texture(surface, turned / (width * 3.3)).rgb;
}

// p: world x and z. Without details the colour is an average, for the blades of grass.
vec3 ground_color(vec2 p, float height_m, vec3 normal, bool has_details, float view_distance, float far_woods) {
	float up = normal.y;
	float broad = noise(p / 900.0);
	float medium = noise(p / 63.0);
	float fine = noise(p / 7.1);
	vec3 meadow = mix(vec3(0.10, 0.17, 0.035), vec3(0.21, 0.25, 0.07), medium);
	meadow = mix(meadow, vec3(0.13, 0.21, 0.05), broad);

	// Farm land: strips of different crops away from the field.
	float field_distance = length(vec2(p.x * 0.62, p.y));
	vec2 turned = mat2(vec2(0.96, 0.29), vec2(-0.29, 0.96)) * p;
	vec2 parcel = floor(turned / vec2(148.6, 92.0));
	float pick = fract(sin(dot(parcel, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 crop = pick < 0.3 ? vec3(0.33, 0.27, 0.10) : pick < 0.5 ? vec3(0.09, 0.19, 0.035) : pick < 0.62 ? vec3(0.17, 0.11, 0.065) : pick < 0.7 ? vec3(0.42, 0.38, 0.05) : meadow;
	float rows = 0.93 + 0.07 * sin(turned.y * 2.5) * (1.0 - smoothstep(120.0, 350.0, view_distance));
	float slope = 1.0 - up;
	float farm = smoothstep(210.0, 250.0, field_distance) * (1.0 - smoothstep(0.012, 0.03, slope)) * (1.0 - smoothstep(60.0, 90.0, height_m));
	farm *= smoothstep(150.0, 170.0, distance(p, village));
	vec2 edge = abs(fract(turned / vec2(148.6, 92.0)) - 0.5) * vec2(148.6, 92.0);
	float track = step(vec2(148.6, 92.0).y * 0.5 - 1.3, edge.y);
	vec3 color = mix(meadow, mix(crop * rows, meadow * 0.8, track), farm);

	// Mown runway and surroundings.
	vec2 runway = abs(p) - runway_half_size;
	float mown = 1.0 - smoothstep(-0.2, 0.2, max(runway.x, runway.y));
	float stripes = 0.5 + 0.5 * sign(sin(p.y * 3.14159 / 1.75));
	float yard = 1.0 - smoothstep(-2.0, 2.0, max(abs(p.x) - 95.0, abs(p.y + 4.0) - 34.0));
	color = mix(color, vec3(0.14, 0.22, 0.055), yard * 0.8);
	color = mix(color, mix(vec3(0.17, 0.27, 0.07), vec3(0.21, 0.31, 0.09), stripes), mown);
	float variation = 0.75 + 0.5 * fine;
	float closeness = 1.0 - smoothstep(150.0, 400.0, view_distance);
	if (has_details && closeness > 0.0) {
		float is_ploughed = farm * (1.0 - track) * step(0.5, pick) * step(pick, 0.62);
		vec3 surface = is_ploughed < 0.99 ? grain(meadow_texture, p, 1.1) : vec3(1.0);
		if (is_ploughed > 0.01) {
			surface = mix(surface, grain(soil_texture, p, 2.0), is_ploughed);
		}
		color *= mix(vec3(1.0), surface, closeness);
		float litter = texture(woodland, p / woodland_size + 0.5).r;
		litter = smoothstep(0.25, 0.65, litter + 0.35 * (fine - 0.5));
		if (litter > 0.01) {
			color = mix(color, vec3(0.125, 0.095, 0.055) * grain(forest_floor_texture, p, 1.2), litter * 0.85 * closeness);
		}
	}
	color *= variation;

	// Village road.
	float road = abs(p.y - village.y - 14.0 * sin(p.x * 0.02));
	color = mix(vec3(0.12, 0.12, 0.125), color, clamp(smoothstep(3.0, 3.4, road) + smoothstep(250.0, 260.0, abs(p.x - village.x)), 0.0, 1.0));

	// Woods on far hills, rock and snow on the mountains.
	float crag = noise(p / 420.0);
	float level = height_m + 130.0 * (crag - 0.5) + 260.0 * (noise(p / 1900.0) - 0.5);
	float woods = far_woods * smoothstep(0.42, 0.5, noise(p / 2600.0) + 0.25 * smoothstep(0.02, 0.1, slope)) * (1.0 - smoothstep(420.0, 520.0, level));
	color = mix(color, vec3(0.035, 0.075, 0.03) * (0.6 + 0.8 * medium), woods);
	color = mix(color, vec3(0.16, 0.18, 0.09), smoothstep(330.0, 480.0, level) * (1.0 - woods));
	vec3 rock = mix(vec3(0.20, 0.19, 0.18), vec3(0.36, 0.34, 0.31), 0.6 * crag + 0.4 * noise(vec2(p.x + p.y, height_m * 2.5) / 700.0));
	float is_rock = smoothstep(0.17, 0.3, slope + 0.14 * (crag - 0.5)) * smoothstep(120.0, 420.0, level + 100.0);
	if (has_details && is_rock > 0.0) {
		vec2 weight = normal.xz * normal.xz / max(dot(normal.xz, normal.xz), 1e-4);
		rock *= weight.x * grain(rock_texture, vec2(p.y, -height_m), 14.0) + weight.y * grain(rock_texture, vec2(p.x, -height_m), 14.0);
	}
	color = mix(color, rock, is_rock);
	color = mix(color, vec3(0.86, 0.89, 0.94), smoothstep(700.0, 800.0, level) * (1.0 - smoothstep(0.32, 0.5, slope)));

	// Sunlit plants are less saturated than the plain colours above.
	return mix(vec3(dot(color, vec3(0.3, 0.55, 0.15))), color, 0.8);
}
