@tool
extends CSGCombiner3D

@export var block_size: Vector3 = Vector3(4.0, 2.0, 4.0)
@export var grass_color: Color = Color(0.28, 0.72, 0.28)
@export var grass_highlight: Color = Color(0.38, 0.82, 0.35)
@export var dirt_color: Color = Color(0.41, 0.28, 0.17)
@export var grass_cap_thickness: float = 0.25
@export var enable_collision: bool = true

var _dirt_box: CSGBox3D
var _grass_cap: CSGBox3D

func _ready() -> void:
	use_collision = enable_collision
	operation = CSGShape3D.OPERATION_UNION
	_build_roblox_default_grass()

func _build_roblox_default_grass() -> void:
	for child in get_children():
		child.queue_free()

	var cap_h := clampf(grass_cap_thickness, 0.05, block_size.y * 0.5)
	var dirt_h := maxf(0.2, block_size.y - cap_h)

	_dirt_box = CSGBox3D.new()
	_dirt_box.name = "DirtBase"
	_dirt_box.size = Vector3(block_size.x, dirt_h, block_size.z)
	_dirt_box.position = Vector3(0.0, -cap_h * 0.5, 0.0)
	_dirt_box.material = _make_dirt_material()
	add_child(_dirt_box)

	_grass_cap = CSGBox3D.new()
	_grass_cap.name = "GrassCap"
	_grass_cap.size = Vector3(block_size.x, cap_h, block_size.z)
	_grass_cap.position = Vector3(0.0, dirt_h * 0.5, 0.0)
	_grass_cap.material = _make_grass_material()
	add_child(_grass_cap)

func _make_grass_material() -> StandardMaterial3D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.06
	noise.fractal_octaves = 2
	noise.seed = 42

	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in range(size):
		for x in range(size):
			var n := (noise.get_noise_2d(float(x), float(y)) + 1.0) * 0.5
			img.set_pixel(x, y, grass_color.lerp(grass_highlight, clampf(n, 0.0, 1.0)))

	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.roughness = 0.88
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(0.25, 0.25, 0.25)
	return mat

func _make_dirt_material() -> StandardMaterial3D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.08
	noise.fractal_octaves = 2
	noise.seed = 99

	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in range(size):
		for x in range(size):
			var n := (noise.get_noise_2d(float(x), float(y)) + 1.0) * 0.5
			var dark := dirt_color.darkened(0.14)
			var light := dirt_color.lightened(0.08)
			img.set_pixel(x, y, dark.lerp(light, clampf(n, 0.0, 1.0)))

	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.roughness = 0.96
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(0.3, 0.3, 0.3)
	return mat
