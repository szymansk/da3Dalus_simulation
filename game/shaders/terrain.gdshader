shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D noise_texture : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 runway_half_size = vec2(80.0, 7.0);
uniform vec2 village = vec2(620.0, 330.0);
uniform float far_woods = 0.0;

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = NORMAL;
}

float noise(vec2 p) { return texture(noise_texture, p).r; }

void fragment() {
	vec2 p = world_position.xz;
	float broad = noise(p / 900.0);
	float medium = noise(p / 63.0);
	float fine = noise(p / 7.1);
	float blades = noise(p / 1.3);
	vec3 meadow = mix(vec3(0.10, 0.17, 0.035), vec3(0.21, 0.25, 0.07), medium);
	meadow = mix(meadow, vec3(0.13, 0.21, 0.05), broad);

	// Farm land: strips of different crops away from the field.
	float field_distance = length(vec2(p.x * 0.62, p.y));
	vec2 turned = mat2(vec2(0.96, 0.29), vec2(-0.29, 0.96)) * p;
	vec2 parcel = floor(turned / vec2(148.6, 92.0));
	float pick = fract(sin(dot(parcel, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 crop = pick < 0.3 ? vec3(0.33, 0.27, 0.10) : pick < 0.5 ? vec3(0.09, 0.19, 0.035) : pick < 0.62 ? vec3(0.17, 0.11, 0.065) : pick < 0.7 ? vec3(0.42, 0.38, 0.05) : meadow;
	float rows = 0.93 + 0.07 * sin(turned.y * 2.5);
	float slope = 1.0 - normalize(world_normal).y;
	float farm = smoothstep(210.0, 250.0, field_distance) * (1.0 - smoothstep(0.012, 0.03, slope)) * (1.0 - smoothstep(60.0, 90.0, world_position.y));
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
	float close = 1.0 - smoothstep(30.0, 160.0, length(VERTEX));
	color *= mix(1.0, 0.55 + 0.9 * blades, close * 0.7) * (0.75 + 0.5 * fine);

	// Village road.
	float road = abs(p.y - village.y - 14.0 * sin(p.x * 0.02));
	color = mix(vec3(0.12, 0.12, 0.125), color, clamp(smoothstep(3.0, 3.4, road) + smoothstep(250.0, 260.0, abs(p.x - village.x)), 0.0, 1.0));

	// Woods on far hills, rock and snow on the mountains.
	float height = world_position.y + 90.0 * (medium - 0.5) + 160.0 * (broad - 0.5);
	float woods = far_woods * smoothstep(0.42, 0.5, noise(p / 2600.0) + 0.25 * smoothstep(0.02, 0.1, slope)) * (1.0 - smoothstep(420.0, 520.0, height));
	color = mix(color, vec3(0.035, 0.075, 0.03) * (0.6 + 0.8 * medium), woods);
	color = mix(color, vec3(0.16, 0.18, 0.09), smoothstep(330.0, 480.0, height) * (1.0 - woods));
	vec3 rock = mix(vec3(0.20, 0.19, 0.18), vec3(0.36, 0.34, 0.31), fine * 0.5 + medium * 0.5);
	color = mix(color, rock, smoothstep(0.17, 0.3, slope + 0.12 * (medium - 0.5)) * smoothstep(120.0, 420.0, height + 100.0));
	color = mix(color, vec3(0.86, 0.89, 0.94), smoothstep(700.0, 800.0, height) * (1.0 - smoothstep(0.32, 0.5, slope)));

	ALBEDO = color;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
