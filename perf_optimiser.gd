extends Node

@export_group("LWRP-Style Performance Profile")
@export var apply_on_boot: bool = true
@export var target_fps: int = 60
@export var render_scale_3d: float = 0.65
@export var prop_cull_distance: float = 95.0
@export var force_disable_shadows: bool = true
@export var force_simple_shading: bool = true
@export var max_particle_amount: int = 8

var _material_cache: Dictionary = {}
var _optimized_count: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not apply_on_boot:
		return

	# Hard-cap CPU/GPU pacing so Intel HD 520 doesn't pin at 100% and stutter.
	Engine.max_fps = target_fps
	call_deferred("_apply_lwrp_profile")

func _apply_lwrp_profile() -> void:
	_apply_viewport_settings()

	var tree := get_tree()
	if tree == null:
		return
	var root := tree.current_scene
	if root == null:
		root = tree.root

	if root != null:
		_optimize_tree(root)

	if not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)

	print("[PerfOptimizer] LWRP profile active | nodes tuned: %d | scale3D: %.2f | cull: %.0fm" % [
		_optimized_count,
		render_scale_3d,
		prop_cull_distance
	])

func _apply_viewport_settings() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_debanding = false
	vp.mesh_lod_threshold = 2.0
	vp.scaling_3d_scale = clampf(render_scale_3d, 0.5, 1.0)
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR

func _on_node_added(node: Node) -> void:
	_optimize_node(node)

func _optimize_tree(node: Node) -> void:
	_optimize_node(node)
	for child in node.get_children():
		_optimize_tree(child)

func _optimize_node(node: Node) -> void:
	if node is WorldEnvironment:
		var we := node as WorldEnvironment
		var env := we.environment
		if env != null:
			env.glow_enabled = false
			env.ssao_enabled = false
			env.ssil_enabled = false
			env.sdfgi_enabled = false
			env.volumetric_fog_enabled = false
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.ambient_light_energy = 0.85
			_optimized_count += 1
		return

	if node is DirectionalLight3D:
		var dl := node as DirectionalLight3D
		if force_disable_shadows:
			dl.shadow_enabled = false
		_optimized_count += 1
		return

	if node is Light3D:
		var l := node as Light3D
		l.shadow_enabled = false
		_optimized_count += 1
		return

	if node is GPUParticles3D:
		var gp := node as GPUParticles3D
		if gp.amount > max_particle_amount:
			gp.amount = max_particle_amount
		_optimized_count += 1
		return

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		if force_disable_shadows:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		# Don't cull or re-shade players/weapons so hit-flash in player.gd stays intact.
		if _is_inside_player(mi):
			return

		# Distance-cull small static props like a lightweight LAN shooter.
		var aabb := mi.get_aabb()
		var size := aabb.size.length()
		if size > 0.0 and size < 18.0:
			mi.visibility_range_end = prop_cull_distance
			mi.visibility_range_end_margin = 8.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED

		if force_simple_shading:
			_simplify_mesh_materials(mi)
		_optimized_count += 1

func _is_inside_player(node: Node) -> bool:
	var cur := node
	while cur != null:
		if cur is CharacterBody3D:
			return true
		cur = cur.get_parent()
	return false

func _simplify_mesh_materials(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	var surf_count := mi.mesh.get_surface_count()
	for i in range(surf_count):
		var mat := mi.get_active_material(i)
		if mat is StandardMaterial3D:
			var sm := mat as StandardMaterial3D
			var key := "%s_%s" % [sm.albedo_color.to_html(false), str(sm.albedo_texture.get_rid()) if sm.albedo_texture != null else "notex"]
			if not _material_cache.has(key):
				var cheap := StandardMaterial3D.new()
				cheap.albedo_color = sm.albedo_color
				cheap.albedo_texture = sm.albedo_texture
				cheap.uv1_scale = sm.uv1_scale
				cheap.roughness = 1.0
				cheap.metallic = 0.0
				cheap.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
				cheap.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
				_material_cache[key] = cheap
			mi.set_surface_override_material(i, _material_cache[key] as Material)
