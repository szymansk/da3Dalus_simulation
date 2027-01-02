class_name Foliage
extends RefCounted
## Trees built from cards that carry pictures of twigs, and tufts of grass.


## Unit tree of height 1 with its foot at the origin.
static func leaf_tree(cards: int, card_size: float, seed_value: int) -> ArrayMesh:
	var builder := MeshBuilder.new()
	var random := RandomNumberGenerator.new()
	random.seed = seed_value
	var bark := Color(0.075, 0.055, 0.04, 0.0)
	builder.tube(Vector3.ZERO, Vector3(0.01, 0.38, 0), 0.028, 0.017, 7, bark)
	var crowns := [[Vector3(0.0, 0.64, 0), 0.26], [Vector3(0.16, 0.52, 0.05), 0.18], [Vector3(-0.13, 0.55, 0.11), 0.19], [Vector3(-0.03, 0.5, -0.17), 0.18], [Vector3(0.04, 0.83, 0.02), 0.15]]
	for crown: Array in crowns:
		builder.tube(Vector3(0.01, 0.34, 0), crown[0], 0.013, 0.004, 5, bark)
	for i in cards:
		var crown: Array = crowns[0] if i % 3 == 0 else crowns[i % crowns.size()]
		var direction := Vector3(random.randfn(), random.randfn() * 0.85 + 0.12, random.randfn()).normalized()
		var at: Vector3 = crown[0] + direction * crown[1] * random.randf_range(0.6, 1.0)
		var outward := (at - Vector3(0, 0.52, 0)).normalized()
		var facing := (direction + Vector3(random.randfn(), random.randfn(), random.randfn()) * 0.45).normalized()
		var right := facing.cross(Vector3.UP if absf(facing.y) < 0.9 else Vector3.RIGHT).normalized()
		var turned := right.rotated(facing, random.randf() * TAU)
		var depth := clampf((at - Vector3(0, 0.55, 0)).length() / 0.36, 0.0, 1.0)
		var shade := lerpf(0.45, 1.0, depth) * lerpf(0.65, 1.1, clampf((at.y - 0.3) / 0.6, 0.0, 1.0)) * random.randf_range(0.85, 1.15)
		builder.card(at, turned * card_size, facing.cross(turned) * card_size, (outward + Vector3(0, 0.35, 0)).normalized(), Color(shade, shade, shade, 1.0))
	return builder.mesh()


## Branches wind up the trunk one by one. Each is a pair of cards folded like a roof, so that it shows from every side.
static func conifer(branches: int, width_share: float, seed_value: int) -> ArrayMesh:
	var builder := MeshBuilder.new()
	var random := RandomNumberGenerator.new()
	random.seed = seed_value
	builder.tube(Vector3.ZERO, Vector3(0, 0.96, 0), 0.018, 0.003, 6, Color(0.07, 0.05, 0.035, 0.0))
	for i in branches:
		var share := (i + 0.5) / branches
		# More branches near the bottom, where they are long and spread over a wide circle.
		var height := 0.07 + 0.88 * pow(share, 1.15)
		var length := (0.2 * (1.0 - height) + 0.025) * random.randf_range(0.8, 1.12)
		var around := i * 2.39996 + random.randf_range(-0.25, 0.25)
		var outward := Vector3(cos(around), 0, sin(around))
		var droop := lerpf(-0.6, 0.6, pow(height, 2.2)) + random.randf_range(-0.1, 0.1)
		var along := (outward + Vector3(0, droop, 0)).normalized()
		var side := Vector3.UP.cross(outward)
		var center := Vector3(0, height, 0) + along * length * 0.5
		var shade := lerpf(0.75, 1.3, height) * random.randf_range(0.8, 1.2)
		for fold: float in [-0.55, 0.55]:
			var across := side.rotated(along, fold)
			builder.card(center, across * length * width_share, along * length * 0.55, (outward * 0.8 + Vector3(0, 0.7, 0)).normalized(), Color(shade, shade, shade, 1.0))
	builder.card(Vector3(0, 0.96, 0), Vector3(0.03, 0, 0), Vector3(0, 0.05, 0), Vector3(0, 0.7, 0.7), Color(1.2, 1.2, 1.2, 1.0))
	return builder.mesh()


## A tuft of blades; UV.y runs from root to tip.
static func grass_tuft(blades: int) -> ArrayMesh:
	var builder := MeshBuilder.new()
	var random := RandomNumberGenerator.new()
	random.seed = 6
	for i in blades:
		var root := Vector3(random.randf_range(-0.1, 0.1), 0, random.randf_range(-0.1, 0.1))
		var side := Vector3.RIGHT.rotated(Vector3.UP, random.randf() * TAU) * 0.009
		var tip := root + Vector3(random.randf_range(-0.07, 0.07), random.randf_range(0.65, 1.0), random.randf_range(-0.07, 0.07))
		builder.blade(root - side, root + side, tip)
	return builder.mesh()
