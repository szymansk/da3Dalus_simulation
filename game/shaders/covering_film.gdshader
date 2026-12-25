shader_type spatial;

// Ironed film over ribs: glossy, slightly sunken between the ribs.
uniform vec3 base_color : source_color = vec3(0.9);
uniform float rib_spacing = 0.06;
uniform vec3 span_axis = vec3(1.0, 0.0, 0.0);

varying vec3 model_position;

void vertex() {
	model_position = VERTEX;
}

void fragment() {
	float at = fract(dot(model_position, span_axis) / rib_spacing) - 0.5;
	float visible = 1.0 - smoothstep(0.15, 0.5, fwidth(dot(model_position, span_axis)) / rib_spacing);
	float rib = 1.0 - smoothstep(0.02, 0.05, abs(at));
	ALBEDO = base_color * (1.0 - 0.13 * rib * visible);
	vec3 side = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(span_axis, 0.0)).xyz);
	NORMAL = normalize(NORMAL + side * at * 0.09 * visible * (1.0 - rib));
	ROUGHNESS = 0.22;
	SPECULAR = 0.5;
}
