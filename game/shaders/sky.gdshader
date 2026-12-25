shader_type sky;
render_mode use_half_res_pass;

// Clouds are marched through a slab above the condensation level. Cumulus grow above the thermals
// the flight core simulates, so a pilot can look for lift the way it is done on a real slope.
uniform sampler3D cloud_noise : repeat_enable, filter_linear_mipmap;
uniform vec3 sun_direction = vec3(0.4, 0.7, 0.5);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.3;
uniform float cloud_base = 1000.0;
uniform float cloud_depth = 650.0;
uniform vec2 cloud_drift = vec2(0.0);
uniform vec4 cumulus[24];  // x, z of the centre, radius, growth 0..1
uniform int cumulus_count = 0;

const int STEPS = 30;
const float FARTHEST = 15000.0;

vec3 clear_sky(vec3 direction) {
	float up = max(direction.y, 0.0);
	vec3 zenith = vec3(0.10, 0.25, 0.58);
	vec3 horizon = vec3(0.60, 0.72, 0.86);
	vec3 color = mix(horizon, zenith, pow(up, 0.45));
	float toward_sun = max(dot(direction, sun_direction), 0.0);
	color += vec3(1.0, 0.8, 0.55) * (0.10 * pow(toward_sun, 6.0) + 0.35 * pow(toward_sun, 90.0));
	return mix(color, vec3(0.56, 0.60, 0.66), cloud_cover * cloud_cover * 0.75);
}

float density(vec3 p, float detail) {
	float level = (p.y - cloud_base) / cloud_depth;
	if (level < 0.0 || level > 1.0) return 0.0;
	vec2 drifted = p.xz - cloud_drift;
	float large = texture(cloud_noise, vec3(drifted / 5200.0, 0.3)).r;
	float medium = texture(cloud_noise, vec3(drifted / 1700.0, p.y / 1900.0)).r;
	float shape = 0.55 * large + 0.45 * medium;
	float threshold = mix(0.78, 0.22, cloud_cover);
	float amount = smoothstep(threshold, threshold + 0.18, shape) * step(0.01, cloud_cover);
	float top = mix(0.35, 0.95, amount);
	amount *= smoothstep(0.0, 0.06, level) * (1.0 - smoothstep(top * 0.5, top, level));
	for (int i = 0; i < cumulus_count; i++) {
		vec4 c = cumulus[i];
		float radius = c.z * (1.0 - 0.75 * level * level);
		float reach = length(p.xz - c.xy) / radius;
		if (reach < 1.6) {
			float height = 0.25 + 0.5 * c.w;
			amount = max(amount, c.w * (1.0 - smoothstep(0.55, 1.35, reach)) * smoothstep(0.0, 0.05, level) * (1.0 - smoothstep(height * 0.6, height, level)));
		}
	}
	if (amount <= 0.01) return 0.0;
	float erosion = texture(cloud_noise, vec3(drifted, p.y).xzy / 520.0).r;
	erosion = mix(erosion, texture(cloud_noise, vec3(drifted, p.y).xzy / 150.0).r, 0.35 * detail);
	return clamp((amount * 1.7 - erosion * 1.25) * 1.6, 0.0, 1.0);
}

void sky() {
	if (AT_CUBEMAP_PASS) {
		COLOR = EYEDIR.y > 0.0 ? mix(clear_sky(EYEDIR), vec3(0.62, 0.65, 0.70), cloud_cover * 0.6) : vec3(0.12, 0.15, 0.07);
	} else if (AT_HALF_RES_PASS) {
		vec4 result = vec4(0.0);
		vec3 origin = POSITION;
		float to_base = (cloud_base - origin.y) / EYEDIR.y;
		float to_top = (cloud_base + cloud_depth - origin.y) / EYEDIR.y;
		float near = max(min(to_base, to_top), 0.0);
		float far = max(to_base, to_top);
		if (abs(EYEDIR.y) > 0.012 && far > 0.0 && near < FARTHEST) {
			far = min(far, near + 3500.0);
			float jump = (far - near) / float(STEPS);
			float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
			float light_left = 1.0;
			vec3 light = vec3(0.0);
			float glow = 0.35 + 1.1 * pow(max(dot(EYEDIR, sun_direction), 0.0), 5.0);
			for (int i = 0; i < STEPS && light_left > 0.03; i++) {
				vec3 p = origin + EYEDIR * (near + (float(i) + jitter) * jump);
				float d = density(p, 1.0);
				if (d > 0.0) {
					float shade = density(p + sun_direction * 70.0, 0.0) + 1.6 * density(p + sun_direction * 190.0, 0.0);
					float level = (p.y - cloud_base) / cloud_depth;
					float direct = exp(-1.5 * shade) * (1.0 - 0.75 * cloud_cover * cloud_cover);
					vec3 ambient = mix(vec3(0.40, 0.44, 0.52), vec3(0.72, 0.78, 0.88), clamp(level * 1.8, 0.0, 1.0));
					vec3 lit = ambient * 0.75 + vec3(1.0, 0.96, 0.9) * direct * (0.85 + glow * 0.5);
					float kept = exp(-d * jump * 0.02);
					light += light_left * (1.0 - kept) * lit;
					light_left *= kept;
				}
			}
			float fade = exp(-near / 6500.0) * smoothstep(0.012, 0.05, abs(EYEDIR.y));
			result = vec4(light, 1.0 - light_left) * fade;
		}
		COLOR = result.rgb;
		ALPHA = result.a;
	} else {
		vec3 color = clear_sky(EYEDIR);
		float toward_sun = dot(EYEDIR, sun_direction);
		color += vec3(12.0, 10.5, 8.5) * smoothstep(0.99985, 0.99996, toward_sun);
		COLOR = color * (1.0 - HALF_RES_COLOR.a) + HALF_RES_COLOR.rgb;
	}
}
