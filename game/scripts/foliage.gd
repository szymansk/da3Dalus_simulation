class_name Foliage
extends RefCounted
## Leaf textures drawn at start, and trees built from cards that carry them.

const SIZE := 256


## Mown grass seen from above in grey, 0.5 on average. Repeats without a seam.
static func lawn() -> ImageTexture:
	const EDGE := 512
	var shades := PackedFloat32Array()
	shades.resize(EDGE * EDGE)
	shades.fill(0.25)
	var random := RandomNumberGenerator.new()
	random.seed = 9
	for i in 15000:
		var at := Vector2(random.randf(), random.randf()) * EDGE
		var step := Vector2.from_angle(random.randf() * TAU)
		var bend := random.randf_range(-0.03, 0.03)
		var length := random.randi_range(14, 34)
		var shade := lerpf(0.25, 0.85, random.randf()) * (0.6 + 0.4 * i / 15000.0)
		for k in length:
			var bright := shade * lerpf(0.65, 1.2, float(k) / length)
			for side in (2 if k < length * 0.7 else 1):
				shades[posmod(int(at.y), EDGE) * EDGE + posmod(int(at.x) + side, EDGE)] = bright
			at += step
			step = step.rotated(bend)
	var mean := 0.0
	for shade in shades:
		mean += shade / shades.size()
	var bytes := PackedByteArray()
	bytes.resize(shades.size())
	for i in shades.size():
		bytes[i] = int(clampf(shades[i] * 0.5 / mean, 0.0, 1.0) * 255.0)
	var image := Image.create_from_data(EDGE, EDGE, false, Image.FORMAT_L8, bytes)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


static func leaf_cluster() -> ImageTexture:
	var image := _blank(Color(0.10, 0.20, 0.045))
	var random := RandomNumberGenerator.new()
	random.seed = 3
	for i in 150:
		var from_center := sqrt(random.randf()) * 0.4
		var around := random.randf() * TAU
		var center := Vector2(0.5 + from_center * cos(around), 0.5 + from_center * sin(around)) * SIZE
		var direction := Vector2.from_angle(around + random.randf_range(-1.1, 1.1))
		var shade := random.randf_range(0.55, 1.35) * (0.7 + 0.5 * i / 150.0)
		var color := Color(0.115 * shade, 0.225 * shade, 0.05 * shade)
		_leaf(image, center, direction, random.randf_range(13, 21), random.randf_range(6, 9), color)
	return _finish(image)


static func needle_branch() -> ImageTexture:
	var image := _blank(Color(0.035, 0.085, 0.04))
	var random := RandomNumberGenerator.new()
	random.seed = 4
	var stem := Color(0.10, 0.065, 0.04)
	for side_twig in 22:
		var along := 0.04 + 0.9 * side_twig / 22.0
		var side := -1.0 if side_twig % 2 == 0 else 1.0
		var start := Vector2(0.5, 1.0 - along) * SIZE
		var length := SIZE * 0.44 * (1.0 - along * 0.8) * random.randf_range(0.85, 1.1)
		var direction := Vector2(side, -0.75).normalized()
		_line(image, start, start + direction * length, 1.6, stem)
		var needles := int(length / 2.4)
		for k in needles:
			var at := start + direction * length * k / needles
			for flank: float in [-1.0, 1.0]:
				var shade := random.randf_range(0.6, 1.5)
				_line(image, at, at + direction.rotated(flank * 0.8) * random.randf_range(9, 14), 1.1, Color(0.035 * shade, 0.095 * shade, 0.042 * shade))
	_line(image, Vector2(0.5, 1.0) * SIZE, Vector2(0.5, 0.04) * SIZE, 2.5, stem)
	return _finish(image)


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


static func conifer(layers: int, branches: int, seed_value: int) -> ArrayMesh:
	var builder := MeshBuilder.new()
	var random := RandomNumberGenerator.new()
	random.seed = seed_value
	builder.tube(Vector3.ZERO, Vector3(0, 0.96, 0), 0.02, 0.003, 6, Color(0.07, 0.05, 0.035, 0.0))
	for layer in layers:
		var share := float(layer) / layers
		var height := 0.1 + 0.86 * share
		var length := (0.2 * (1.0 - share) + 0.03) * random.randf_range(0.88, 1.08)
		for k in branches:
			var around := TAU * (k + 0.5 * (layer % 2) + random.randf_range(-0.2, 0.2)) / branches
			var outward := Vector3(cos(around), 0, sin(around))
			var droop := lerpf(-0.42, 0.55, share) + random.randf_range(-0.1, 0.1)
			var along := (outward + Vector3(0, droop, 0)).normalized()
			var side := Vector3.UP.cross(outward)
			var center := Vector3(0, height, 0) + along * length * 0.5
			var shade := lerpf(0.7, 1.25, share) * random.randf_range(0.8, 1.2)
			var width := length * 0.6 if branches >= 6 else length * 0.8
			builder.card(center, side * width, along * length * 0.55, (outward * 0.8 + Vector3(0, 0.7, 0)).normalized(), Color(shade, shade, shade, 1.0))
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


static func _blank(fill: Color) -> Image:
	var image := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(fill.linear_to_srgb(), 0.0))
	return image


static func _finish(image: Image) -> ImageTexture:
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


static func _leaf(image: Image, center: Vector2, direction: Vector2, half_length: float, half_width: float, color: Color) -> void:
	var srgb := color.linear_to_srgb()
	for y in range(int(center.y - half_length), int(center.y + half_length) + 1):
		for x in range(int(center.x - half_length), int(center.x + half_length) + 1):
			if x < 0 or y < 0 or x >= SIZE or y >= SIZE:
				continue
			var offset := Vector2(x, y) - center
			var along := offset.dot(direction) / half_length
			var across := absf(offset.cross(direction)) / half_width
			if absf(along) < 1.0 and across < 1.0 - along * along:
				image.set_pixel(x, y, srgb.darkened(0.25) if across < 0.12 else srgb)


static func _line(image: Image, from: Vector2, to: Vector2, width: float, color: Color) -> void:
	var srgb := color.linear_to_srgb()
	var steps := int(from.distance_to(to) * 1.5) + 1
	var half := width / 2.0
	for i in steps + 1:
		var at := from.lerp(to, float(i) / steps)
		for y in range(int(at.y - half), int(at.y + half) + 1):
			for x in range(int(at.x - half), int(at.x + half) + 1):
				if x >= 0 and y >= 0 and x < SIZE and y < SIZE:
					image.set_pixel(x, y, srgb)
