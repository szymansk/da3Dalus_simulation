// An aerial photo holds the light of its day: bright ground and blue shade. This takes most of it back.
vec3 photo_surface(vec3 color) {
	float level = dot(color, vec3(0.3, 0.55, 0.15));
	vec3 warm = color * mix(vec3(1.12, 1.0, 0.82), vec3(1.0), smoothstep(0.03, 0.25, level));
	return mix(vec3(level), warm, 1.25) * 0.78 / (0.82 + 0.35 * level);
}
