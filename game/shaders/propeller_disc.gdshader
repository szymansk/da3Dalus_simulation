shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform float strength = 0.0;

void fragment() {
	float radius = length(UV - 0.5) * 2.0;
	float tip = smoothstep(0.93, 0.97, radius) * 0.18;
	ALBEDO = mix(vec3(0.12), vec3(0.85, 0.8, 0.5), smoothstep(0.92, 0.95, radius));
	ALPHA = strength * (0.14 + tip) * (1.0 - smoothstep(0.98, 1.0, radius));
}
