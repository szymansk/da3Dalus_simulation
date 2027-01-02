shader_type spatial;

// Paint seen from far away: strong colours above, black and white bars below.
// Ironed film over ribs on wings and tail: glossy, slightly sunken between the ribs.
uniform int part_kind = 0; // 0 wing or tailplane, 1 upright surface, 2 body
uniform vec3 main_color : source_color = vec3(0.9, 0.1, 0.1);
uniform vec3 second_color : source_color = vec3(0.0, 0.1, 0.4);
uniform vec3 pale_color : source_color = vec3(0.97);
uniform vec3 dark_color : source_color = vec3(0.02, 0.02, 0.04);
uniform vec3 part_offset = vec3(0.0); // origin of this part in the aircraft
uniform float root = 0.0; // where the surface begins and ends along its span
uniform float tip = 1.0;
uniform float rib_spacing = 0.06;

varying vec3 part_position;
varying float upward;

void vertex() {
	part_position = VERTEX;
	upward = NORMAL.y;
}

float band(float at, float from, float to) {
	float soft = max(fwidth(at), 1e-4);
	return smoothstep(from - soft, from + soft, at) * (1.0 - smoothstep(to - soft, to + soft, at));
}

void fragment() {
	vec3 position = part_position + part_offset;
	float along = part_kind == 1 ? position.y : abs(position.x);
	float share = (along - root) / max(tip - root, 1e-3);
	vec3 color;
	if (part_kind == 0) {
		vec3 top = mix(main_color, pale_color, band(share, 0.62, 0.7));
		top = mix(top, second_color, band(share, 0.7, 2.0));
		vec3 bottom = mix(pale_color, dark_color, band(share, 0.2, 0.42) + band(share, 0.64, 0.86));
		color = upward < 0.0 ? bottom : top;
	} else if (part_kind == 1) {
		color = mix(main_color, pale_color, band(share, 0.38, 0.5));
		color = mix(color, second_color, band(share, 0.5, 2.0));
	} else {
		color = mix(dark_color, main_color, smoothstep(-0.55, -0.5, upward));
	}
	ROUGHNESS = 0.35;
	SPECULAR = 0.3;
	if (part_kind != 2) {
		float span_position = part_kind == 1 ? part_position.y : part_position.x;
		float at = fract(span_position / rib_spacing) - 0.5;
		float visible = 1.0 - smoothstep(0.15, 0.5, fwidth(span_position) / rib_spacing);
		float rib = 1.0 - smoothstep(0.02, 0.05, abs(at));
		color *= 1.0 - 0.13 * rib * visible;
		vec3 span_axis = part_kind == 1 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 side = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(span_axis, 0.0)).xyz);
		NORMAL = normalize(NORMAL + side * at * 0.09 * visible * (1.0 - rib));
	}
	ALBEDO = color;
	// Light through the covering keeps the pale bars bright in the shade below the wing.
	EMISSION = part_kind == 0 && upward < 0.0 ? color * vec3(0.36, 0.3, 0.4) : vec3(0.0);
}
