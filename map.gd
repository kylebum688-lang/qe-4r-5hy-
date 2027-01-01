extends Node3D
## Weathered industrial/tactical chunked arena generator for Godot 4.8.
## Replaces res://map_generator.gd: no neon strips, zero culling holes,
## recessed window bays, rooftop vents, muted concrete/steel PBR materials,
## and mobile-friendly lighting (no SDFGI/SSR/volumetric fog).

const CHUNK_SIZE: float = 160.0
const WORLD_HALF_CHUNKS: int = 2       # 5x5 grid = 800m x 800m
const VIEW_RADIUS_CHUNKS: int = 2
const UPDATE_INTERVAL: float = 0.4

@export var player_path: NodePath
@export var enable_culling: bool = false
@export var map_seed: int = 481926
@export var sun_energy: float = 2.4
@export var enable_fog: bool = true

var _noise_concrete: NoiseTexture2D
var _noise_asphalt: NoiseTexture2D

var mat_ground: StandardMaterial3D
var mat_asphalt: StandardMaterial3D
var mat_curb: StandardMaterial3D
var mat_marking: StandardMaterial3D
var mat_concrete_a: StandardMaterial3D
var mat_concrete_b: StandardMaterial3D
var mat_concrete_dark: StandardMaterial3D
var mat_steel: StandardMaterial3D
var mat_rust: StandardMaterial3D
var mat_hazard: StandardMaterial3D
var mat_window_dark: StandardMaterial3D

var mesh_box: BoxMesh
var loaded_chunks: Dictionary = {}
var last_chunk := Vector2i(999999, 999999)
var timer: float = 0.0

func _ready() -> void:
	_init_noise_textures()
	_init_assets()
	_init_lighting()
	_update_chunks(Vector2i.ZERO, true)

func _init_noise_textures() -> void:
	var n_conc := FastNoiseLite.new()
	n_conc.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_conc.seed = map_seed
	n_conc.frequency = 0.09
	n_conc.fractal_octaves = 3

	_noise_concrete = NoiseTexture2D.new()
	_noise_concrete.noise = n_conc
	_noise_concrete.as_normal_map = true
	_noise_concrete.bump_strength = 0.65
	_noise_concrete.seamless = true

	var n_asph := FastNoiseLite.new()
	n_asph.noise_type = FastNoiseLite.TYPE_CELLULAR
	n_asph.seed = map_seed + 42
	n_asph.frequency = 0.22

	_noise_asphalt = NoiseTexture2D.new()
	_noise_asphalt.noise = n_asph
	_noise_asphalt.as_normal_map = true
	_noise_asphalt.bump_strength = 0.35
	_noise_asphalt.seamless = true

func _init_assets() -> void:
	mesh_box = BoxMesh.new()
	mesh_box.size = Vector3.ONE

	# Grounded industrial palette (warm concrete vs. cool slate asphalt)
	mat_ground = _make_pbr(Color(0.24, 0.23, 0.21), 0.94, 0.0, _noise_concrete, 0.4)
	mat_asphalt = _make_pbr(Color(0.14, 0.15, 0.16), 0.86, 0.04, _noise_asphalt, 0.35)
	mat_curb = _make_pbr(Color(0.42, 0.40, 0.37), 0.88, 0.0, _noise_concrete, 0.45)
	mat_marking = _make_pbr(Color(0.74, 0.66, 0.44), 0.78, 0.0, null, 0.0)

	mat_concrete_a = _make_pbr(Color(0.54, 0.52, 0.48), 0.88, 0.0, _noise_concrete, 0.5)
	mat_concrete_b = _make_pbr(Color(0.44, 0.43, 0.40), 0.90, 0.0, _noise_concrete, 0.55)
	mat_concrete_dark = _make_pbr(Color(0.22, 0.22, 0.21), 0.92, 0.05, _noise_concrete, 0.5)
	mat_steel = _make_pbr(Color(0.32, 0.35, 0.38), 0.48, 0.72, _noise_asphalt, 0.25)
	mat_rust = _make_pbr(Color(0.46, 0.26, 0.18), 0.84, 0.22, _noise_concrete, 0.45)
	mat_hazard = _make_pbr(Color(0.72, 0.52, 0.16), 0.72, 0.10, null, 0.0)
	mat_window_dark = _make_pbr(Color(0.08, 0.10, 0.12), 0.22, 0.35, null, 0.0)

func _make_pbr(col: Color, rough: float, metal: float, normal_tex: NoiseTexture2D, n_scale: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	if normal_tex != null:
		m.normal_enabled = true
		m.normal_texture = normal_tex
		m.normal_scale = n_scale
	return m

func _init_lighting() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.22, 0.34, 0.50)
	sky_mat.sky_horizon_color = Color(0.68, 0.70, 0.68)
	sky_mat.ground_bottom_color = Color(0.14, 0.14, 0.13)
	sky_mat.ground_horizon_color = Color(0.38, 0.37, 0.34)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.68
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 5.0

	# Subtle daylight haze separates far blocks naturally
	env.fog_enabled = enable_fog
	env.fog_light_color = Color(0.58, 0.61, 0.63)
	env.fog_density = 0.0011
	env.fog_sky_affect = 0.30

	var we := WorldEnvironment.new()
	we.name = "MapEnvironment"
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "MapSun"
	sun.light_color = Color(1.0, 0.93, 0.82)
	sun.light_energy = sun_energy
	sun.shadow_enabled = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 1.8
	sun.rotation_degrees = Vector3(-38.0, -42.0, 0.0)
	add_child(sun)

func _process(delta: float) -> void:
	timer += delta
	if timer < UPDATE_INTERVAL:
		return
	timer = 0.0

	var pos: Vector3 = _find_player_pos()
	var coord := Vector2i(floori(pos.x / CHUNK_SIZE), floori(pos.z / CHUNK_SIZE))
	if coord != last_chunk:
		last_chunk = coord
		_update_chunks(coord, false)

func _find_player_pos() -> Vector3:
	if player_path != NodePath(""):
		var n := get_node_or_null(player_path)
		if n is Node3D:
			return (n as Node3D).global_position

	var p := get_parent()
	if p:
		for c in p.get_children():
			if c is CharacterBody3D and c.has_method("is_multiplayer_authority"):
				if c.call("is_multiplayer_authority"):
					return (c as Node3D).global_position
	return Vector3.ZERO

func _update_chunks(center: Vector2i, _force: bool) -> void:
	var needed: Dictionary = {}
	var r: int = VIEW_RADIUS_CHUNKS if enable_culling else WORLD_HALF_CHUNKS

	for cx in range(center.x - r, center.x + r + 1):
		for cz in range(center.y - r, center.y + r + 1):
			if abs(cx) > WORLD_HALF_CHUNKS or abs(cz) > WORLD_HALF_CHUNKS:
				continue
			var coord := Vector2i(cx, cz)
			needed[coord] = true
			if not loaded_chunks.has(coord):
				_build_chunk(coord)

	if enable_culling:
		var remove_list: Array[Vector2i] = []
		for k in loaded_chunks.keys():
			if not needed.has(k):
				remove_list.append(k)
		for k in remove_list:
			(loaded_chunks[k] as Node3D).queue_free()
			loaded_chunks.erase(k)

func _build_chunk(coord: Vector2i) -> void:
	var chunk := Node3D.new()
	chunk.name = "Chunk_%d_%d" % [coord.x, coord.y]
	chunk.position = Vector3(coord.x * CHUNK_SIZE, 0.0, coord.y * CHUNK_SIZE)
	add_child(chunk)
	loaded_chunks[coord] = chunk

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(coord) ^ map_seed

	var half: float = CHUNK_SIZE * 0.5

	# 1. Flush concrete yard slab
	_add_box(chunk, Vector3(CHUNK_SIZE, 2.0, CHUNK_SIZE), Vector3(half, -1.0, half), mat_ground)

	# 2. Asphalt cross roads with weathered curbs & faded lane dashes
	_add_box(chunk, Vector3(CHUNK_SIZE, 0.22, 20.0), Vector3(half, 0.11, half), mat_asphalt)
	_add_box(chunk, Vector3(20.0, 0.22, CHUNK_SIZE), Vector3(half, 0.11, half), mat_asphalt)
	_add_box(chunk, Vector3(CHUNK_SIZE, 0.45, 0.9), Vector3(half, 0.22, half - 10.2), mat_curb)
	_add_box(chunk, Vector3(CHUNK_SIZE, 0.45, 0.9), Vector3(half, 0.22, half + 10.2), mat_curb)
	_add_box(chunk, Vector3(0.9, 0.45, CHUNK_SIZE), Vector3(half - 10.2, 0.22, half), mat_curb)
	_add_box(chunk, Vector3(0.9, 0.45, CHUNK_SIZE), Vector3(half + 10.2, 0.22, half), mat_curb)

	for d in range(5):
		var offset: float = 16.0 + d * 30.0
		_add_visual_box(chunk, Vector3(11.0, 0.04, 0.55), Vector3(offset, 0.24, half), mat_marking)
		_add_visual_box(chunk, Vector3(0.55, 0.04, 11.0), Vector3(half, 0.24, offset), mat_marking)

	# 3. Center tactical courtyard & steel gantry beam (no glowing strips)
	_add_box(chunk, Vector3(38.0, 0.5, 38.0), Vector3(half, 0.25, half), mat_concrete_dark)
	_add_box(chunk, Vector3(2.4, 13.0, 2.4), Vector3(half - 14.0, 6.5, half), mat_steel)
	_add_box(chunk, Vector3(2.4, 13.0, 2.4), Vector3(half + 14.0, 6.5, half), mat_steel)
	_add_box(chunk, Vector3(32.0, 2.0, 2.8), Vector3(half, 13.8, half), mat_concrete_dark)
	_add_visual_box(chunk, Vector3(32.2, 0.45, 3.0), Vector3(half, 12.75, half), mat_hazard)

	# 4. Corner industrial buildings with plinth, window bays, and rooftop AC units
	var spots: Array[Vector2] = [
		Vector2(38.0, 38.0),
		Vector2(CHUNK_SIZE - 38.0, 38.0),
		Vector2(38.0, CHUNK_SIZE - 38.0),
		Vector2(CHUNK_SIZE - 38.0, CHUNK_SIZE - 38.0)
	]
	for i in range(spots.size()):
		var s: Vector2 = spots[i]
		var bh: float = rng.randf_range(10.0, 17.0)
		var bw: float = rng.randf_range(18.0, 26.0)
		var bd: float = rng.randf_range(16.0, 24.0)
		var wall_mat: StandardMaterial3D = mat_concrete_a if i % 2 == 0 else mat_concrete_b
		_build_industrial_building(chunk, Vector3(bw, bh, bd), Vector3(s.x, 0.0, s.y), wall_mat, rng)

	# 5. Jersey barriers & steel cargo crates for tactical cover
	for c in range(6):
		var cx: float = rng.randf_range(28.0, CHUNK_SIZE - 28.0)
		var cz: float = rng.randf_range(28.0, CHUNK_SIZE - 28.0)
		if abs(cx - half) < 24.0 or abs(cz - half) < 24.0:
			continue
		if c % 2 == 0:
			# Cargo container
			var c_mat: StandardMaterial3D = mat_rust if c % 4 == 0 else mat_steel
			_add_box(chunk, Vector3(8.5, 3.2, 3.2), Vector3(cx, 1.6, cz), c_mat)
			_add_visual_box(chunk, Vector3(8.6, 0.25, 3.3), Vector3(cx, 3.1, cz), mat_concrete_dark)
		else:
			# Concrete jersey barrier with hazard stripe
			_add_box(chunk, Vector3(7.0, 1.6, 1.2), Vector3(cx, 0.8, cz), mat_concrete_a)
			_add_visual_box(chunk, Vector3(7.05, 0.25, 1.25), Vector3(cx, 1.35, cz), mat_hazard)

func _build_industrial_building(parent: Node3D, size: Vector3, base_pos: Vector3, wall_mat: StandardMaterial3D, rng: RandomNumberGenerator) -> void:
	var plinth_h: float = 1.2
	var parapet_h: float = 0.9
	var body_h: float = maxf(size.y - plinth_h - parapet_h, 3.0)

	# Grounded dark concrete foundation
	_add_box(parent, Vector3(size.x + 0.6, plinth_h, size.z + 0.6), base_pos + Vector3(0.0, plinth_h * 0.5, 0.0), mat_concrete_dark)
	# Main wall block
	_add_box(parent, Vector3(size.x, body_h, size.z), base_pos + Vector3(0.0, plinth_h + body_h * 0.5, 0.0), wall_mat)
	# Parapet roof lip
	_add_box(parent, Vector3(size.x + 0.5, parapet_h, size.z + 0.5), base_pos + Vector3(0.0, plinth_h + body_h + parapet_h * 0.5, 0.0), mat_concrete_dark)

	# Dark window strips along front & back facades
	var floor_y: float = plinth_h + 2.8
	while floor_y < plinth_h + body_h - 1.5:
		_add_visual_box(parent, Vector3(size.x - 3.6, 1.5, 0.18), base_pos + Vector3(0.0, floor_y, size.z * 0.5 + 0.06), mat_window_dark)
		_add_visual_box(parent, Vector3(size.x - 3.6, 1.5, 0.18), base_pos + Vector3(0.0, floor_y, -size.z * 0.5 - 0.06), mat_window_dark)
		floor_y += 4.2

	# Rooftop AC / vent units to break up the flat silhouette
	var roof_y: float = plinth_h + body_h + parapet_h
	var vent_x: float = rng.randf_range(-size.x * 0.25, size.x * 0.25)
	var vent_z: float = rng.randf_range(-size.z * 0.25, size.z * 0.25)
	_add_box(parent, Vector3(3.6, 1.6, 2.8), base_pos + Vector3(vent_x, roof_y + 0.8, vent_z), mat_steel)
	_add_visual_box(parent, Vector3(2.2, 0.2, 2.2), base_pos + Vector3(vent_x, roof_y + 1.65, vent_z), mat_concrete_dark)

func _add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: StandardMaterial3D) -> void:
	var body := StaticBody3D.new()
	body.position = pos

	var mi := MeshInstance3D.new()
	mi.mesh = mesh_box
	mi.scale = size
	mi.material_override = mat
	body.add_child(mi)

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)

	parent.add_child(body)

func _add_visual_box(parent: Node3D, size: Vector3, pos: Vector3, mat: StandardMaterial3D) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh_box
	mi.scale = size
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
