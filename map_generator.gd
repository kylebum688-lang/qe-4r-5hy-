extends Node3D
## Polished chunked Rivals-style arena generator for Godot 4.8.
## Replaces res://map_generator.gd with grounded bases, trim caps, road markings,
## corner pillars, and crisp lighting contrast (no SDFGI/SSR/volumetric fog).

const CHUNK_SIZE: float = 160.0
const WORLD_HALF_CHUNKS: int = 2       # 5x5 grid = 800m x 800m
const VIEW_RADIUS_CHUNKS: int = 2
const UPDATE_INTERVAL: float = 0.4

@export var player_path: NodePath
@export var enable_culling: bool = false
@export var map_seed: int = 481926
@export var sun_energy: float = 2.6
@export var enable_fog: bool = true

var mat_ground: StandardMaterial3D
var mat_tile_alt: StandardMaterial3D
var mat_road: StandardMaterial3D
var mat_curb: StandardMaterial3D
var mat_line: StandardMaterial3D
var mat_base: StandardMaterial3D
var mat_wall_a: StandardMaterial3D
var mat_wall_b: StandardMaterial3D
var mat_cap: StandardMaterial3D
var mat_neon_cyan: StandardMaterial3D
var mat_neon_coral: StandardMaterial3D

var mesh_box: BoxMesh
var loaded_chunks: Dictionary = {}
var last_chunk := Vector2i(999999, 999999)
var timer: float = 0.0

func _ready() -> void:
	_init_assets()
	_init_lighting()
	_update_chunks(Vector2i.ZERO, true)

func _init_assets() -> void:
	mesh_box = BoxMesh.new()
	mesh_box.size = Vector3.ONE

	# Grounded, non-chalky PBR values
	mat_ground = _make_mat(Color(0.11, 0.13, 0.18), 0.86, 0.05)
	mat_tile_alt = _make_mat(Color(0.14, 0.17, 0.23), 0.82, 0.08)
	mat_road = _make_mat(Color(0.18, 0.20, 0.25), 0.78, 0.06)
	mat_curb = _make_mat(Color(0.46, 0.50, 0.58), 0.72, 0.10)
	mat_line = _make_mat(Color(0.88, 0.82, 0.55), 0.55, 0.0)

	mat_base = _make_mat(Color(0.07, 0.08, 0.12), 0.88, 0.15)
	mat_wall_a = _make_mat(Color(0.24, 0.52, 0.86), 0.42, 0.18)
	mat_wall_b = _make_mat(Color(0.84, 0.31, 0.34), 0.42, 0.18)
	mat_cap = _make_mat(Color(0.78, 0.82, 0.88), 0.35, 0.25)

	mat_neon_cyan = _make_emissive(Color(0.14, 0.86, 1.0), 1.85)
	mat_neon_coral = _make_emissive(Color(1.0, 0.34, 0.44), 1.75)

func _make_mat(col: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m

func _make_emissive(col: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	return m

func _init_lighting() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.07, 0.12, 0.26)
	sky_mat.sky_horizon_color = Color(0.36, 0.49, 0.72)
	sky_mat.ground_bottom_color = Color(0.05, 0.06, 0.09)
	sky_mat.ground_horizon_color = Color(0.18, 0.22, 0.32)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 4.5

	# Subtle bloom so only trim strips glow, keeping cover crisp
	env.glow_enabled = true
	env.glow_intensity = 0.32
	env.glow_strength = 0.75
	env.glow_bloom = 0.15
	env.glow_hdr_threshold = 1.25

	# Depth fog separates far chunks without washing near cover
	env.fog_enabled = enable_fog
	env.fog_light_color = Color(0.24, 0.34, 0.54)
	env.fog_density = 0.0014
	env.fog_sky_affect = 0.35

	var we := WorldEnvironment.new()
	we.name = "MapEnvironment"
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "MapSun"
	sun.light_color = Color(1.0, 0.95, 0.88)
	sun.light_energy = sun_energy
	sun.shadow_enabled = true
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 1.1
	sun.shadow_blur = 1.6
	sun.rotation_degrees = Vector3(-42.0, -38.0, 0.0)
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
	var trim_mat: StandardMaterial3D = mat_neon_cyan if (coord.x + coord.y) % 2 == 0 else mat_neon_coral

	# 1. Ground slab + subtle 4x4 deck panels for scale
	_add_box(chunk, Vector3(CHUNK_SIZE, 2.0, CHUNK_SIZE), Vector3(half, -1.0, half), mat_ground)
	var panel_step: float = CHUNK_SIZE * 0.25
	for px in range(4):
		for pz in range(4):
			if (px + pz) % 2 == 0:
				var cx: float = (px + 0.5) * panel_step
				var cz: float = (pz + 0.5) * panel_step
				_add_visual_box(chunk, Vector3(panel_step - 2.2, 0.08, panel_step - 2.2), Vector3(cx, 0.04, cz), mat_tile_alt)

	# 2. Cross highways with curbs & dashed center lines
	_add_box(chunk, Vector3(CHUNK_SIZE, 0.24, 20.0), Vector3(half, 0.12, half), mat_road)
	_add_box(chunk, Vector3(20.0, 0.24, CHUNK_SIZE), Vector3(half, 0.12, half), mat_road)
	_add_box(chunk, Vector3(CHUNK_SIZE, 0.55, 1.0), Vector3(half, 0.28, half - 10.2), mat_curb)
	_add_box(chunk, Vector3(CHUNK_SIZE, 0.55, 1.0), Vector3(half, 0.28, half + 10.2), mat_curb)
	_add_box(chunk, Vector3(1.0, 0.55, CHUNK_SIZE), Vector3(half - 10.2, 0.28, half), mat_curb)
	_add_box(chunk, Vector3(1.0, 0.55, CHUNK_SIZE), Vector3(half + 10.2, 0.28, half), mat_curb)

	for d in range(5):
		var offset: float = 16.0 + d * 30.0
		_add_visual_box(chunk, Vector3(12.0, 0.06, 0.7), Vector3(offset, 0.27, half), mat_line)
		_add_visual_box(chunk, Vector3(0.7, 0.06, 12.0), Vector3(half, 0.27, offset), mat_line)

	# 3. Center arena pad + framed portal arch
	_add_box(chunk, Vector3(40.0, 1.2, 40.0), Vector3(half, 0.6, half), mat_curb)
	_add_visual_box(chunk, Vector3(36.0, 0.14, 36.0), Vector3(half, 1.26, half), mat_base)
	_build_trimmed_block(chunk, Vector3(4.2, 15.0, 4.2), Vector3(half - 14.5, 1.2, half), mat_cap, trim_mat)
	_build_trimmed_block(chunk, Vector3(4.2, 15.0, 4.2), Vector3(half + 14.5, 1.2, half), mat_cap, trim_mat)
	_add_box(chunk, Vector3(34.0, 2.4, 4.2), Vector3(half, 17.4, half), mat_base)
	_add_visual_box(chunk, Vector3(34.6, 0.45, 4.6), Vector3(half, 18.7, half), trim_mat)

	# 4. Corner buildings with plinths, recessed band, and roof caps
	var spots: Array[Vector2] = [
		Vector2(38.0, 38.0),
		Vector2(CHUNK_SIZE - 38.0, 38.0),
		Vector2(38.0, CHUNK_SIZE - 38.0),
		Vector2(CHUNK_SIZE - 38.0, CHUNK_SIZE - 38.0)
	]
	for i in range(spots.size()):
		var s: Vector2 = spots[i]
		var bh: float = rng.randf_range(10.0, 18.0)
		var bw: float = rng.randf_range(18.0, 26.0)
		var wall_mat: StandardMaterial3D = mat_wall_a if i % 2 == 0 else mat_wall_b
		_build_trimmed_block(chunk, Vector3(bw, bh, bw), Vector3(s.x, 0.0, s.y), wall_mat, trim_mat)

	# 5. Waist-high cover barriers with dark bases & top strips
	for c in range(6):
		var cx: float = rng.randf_range(28.0, CHUNK_SIZE - 28.0)
		var cz: float = rng.randf_range(28.0, CHUNK_SIZE - 28.0)
		if abs(cx - half) < 24.0 or abs(cz - half) < 24.0:
			continue
		var c_mat: StandardMaterial3D = mat_wall_a if c % 2 == 0 else mat_wall_b
		_build_trimmed_block(chunk, Vector3(9.0, 3.0, 2.8), Vector3(cx, 0.0, cz), c_mat, trim_mat)

func _build_trimmed_block(parent: Node3D, size: Vector3, base_pos: Vector3, body_mat: StandardMaterial3D, trim_mat: StandardMaterial3D) -> void:
	var plinth_h: float = minf(1.1, size.y * 0.25)
	var cap_h: float = minf(0.9, size.y * 0.16)
	var mid_h: float = maxf(size.y - plinth_h - cap_h, 0.5)

	# Grounded dark footing so the block never floats
	_add_box(parent, Vector3(size.x + 0.5, plinth_h, size.z + 0.5), base_pos + Vector3(0.0, plinth_h * 0.5, 0.0), mat_base)
	# Main colored body
	_add_box(parent, Vector3(size.x, mid_h, size.z), base_pos + Vector3(0.0, plinth_h + mid_h * 0.5, 0.0), body_mat)
	# Roof cap + thin neon edge strip
	_add_box(parent, Vector3(size.x + 0.6, cap_h, size.z + 0.6), base_pos + Vector3(0.0, plinth_h + mid_h + cap_h * 0.5, 0.0), mat_cap)
	_add_visual_box(parent, Vector3(size.x + 0.72, 0.22, size.z + 0.72), base_pos + Vector3(0.0, plinth_h + mid_h + 0.1, 0.0), trim_mat)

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
