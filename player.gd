extends CharacterBody3D

@export_group("Identity")
@export var player_name: String = ""
@export var join_banner_duration: float = 3.2

@export_group("Movement")
@export var walk_speed: float = 7.5
@export var sprint_speed: float = 11.5
@export var ads_speed_mult: float = 0.65
@export var jump_velocity: float = 8.2
@export var gravity: float = 22.0
@export var mouse_sensitivity: float = 0.0024
@export var touch_look_sensitivity: float = 0.0048
@export var force_touch_ui: bool = false
@export var always_free_mouse: bool = false
@export var allow_unlocked_drag_look: bool = true

@export_group("Health & Respawn")
@export var max_hp: float = 150.0
@export var respawn_delay: float = 2.5
@export var hit_flash_duration: float = 0.16
@export var hit_flash_color := Color(1.0, 0.15, 0.15, 1.0)

@export_group("Weapon & FX")
@export var weapon_scene: PackedScene
@export var weapon_model_path: NodePath
@export var weapon_rotation_deg := Vector3.ZERO
@export var weapon_scale := Vector3.ONE
@export var custom_muzzle_path: NodePath
@export var custom_ejection_path: NodePath
@export var hip_weapon_pos := Vector3(0.26, -0.21, -0.54)
@export var ads_weapon_pos := Vector3(0.05, -0.14, -0.48)
@export var ads_lerp_speed: float = 18.0
@export var base_fov: float = 78.0
@export var ads_fov: float = 54.0
@export var base_damage: float = 28.0
@export var fire_rate: float = 0.11
@export var mag_size: int = 30
@export var reload_time: float = 1.35
@export var suppressed: bool = false
@export var warmup_fx_on_ready: bool = true

static var _peer_names: Dictionary = {}

var hp: float = 150.0
var is_dead: bool = false
var spawn_pos := Vector3.ZERO

var is_ads: bool = false
var _wants_ads: bool = false
var is_touch_device: bool = false
var mouse_unlocked_by_user: bool = false
var _window_has_focus: bool = true

var ammo: int = 30
var is_reloading: bool = false
var fire_cooldown: float = 0.0
var recoil_pitch: float = 0.0
var gun_kick_z: float = 0.0

var cam: Camera3D
var yaw: float = 0.0
var pitch: float = 0.0

var weapon_anchor: Node3D
var weapon_recoil_pivot: Node3D
var muzzle_socket: Node3D
var ejection_socket: Node3D

static var _shared_flash_streak_tex: ImageTexture
static var _shared_flash_smoke_tex: ImageTexture
static var _shared_hit_flash_mat: StandardMaterial3D

var flash_particles: GPUParticles3D
var smoke_particles: GPUParticles3D
var spark_particles: GPUParticles3D
var casing_particles: GPUParticles3D
var flash_light: OmniLight3D
var flash_timer: float = 0.0

var _hit_flash_timer: float = 0.0
var _mesh_overrides: Array[Dictionary] = []

var hud_layer: CanvasLayer
var crosshair_dot: ColorRect
var hit_vignette: ColorRect
var ammo_label: Label
var hp_bar: ProgressBar
var hp_label: Label
var join_label: Label
var join_timer: float = 0.0
var _announced_join: bool = false
var _local_rig_ready: bool = false
var _camera_retry_frames: int = 0
var _rig_sync_timer: float = 0.0
var _fx_warmed: bool = false

var move_touch_id: int = -1
var look_touch_id: int = -1
var move_origin := Vector2.ZERO
var move_vec := Vector2.ZERO
var look_delta := Vector2.ZERO
var touch_firing: bool = false
var touch_ads_hold: bool = false
var joy_base: Panel
var joy_knob: Panel

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	is_touch_device = force_touch_ui or OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")
	spawn_pos = global_position
	hp = max_hp
	ammo = mag_size
	visible = true

	cam = _find_camera()
	_setup_weapon_and_fx()
	_cache_player_meshes()
	_sync_local_rig_if_ready()

	if warmup_fx_on_ready and not _fx_warmed:
		_fx_warmed = true
		call_deferred("_warmup_fx_once")

func _warmup_fx_once() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return
	var prev_vis := visible
	if flash_light != null:
		var prev_energy := flash_light.light_energy
		flash_light.light_energy = 0.001
		flash_light.visible = true
		_restart_all_particles(true)
		await get_tree().process_frame
		flash_light.visible = false
		flash_light.light_energy = prev_energy
	else:
		_restart_all_particles(true)
	_set_hit_flash_visual(true)
	await get_tree().process_frame
	_set_hit_flash_visual(false)
	visible = prev_vis

func _restart_all_particles(silent_scale: bool) -> void:
	var systems: Array[GPUParticles3D] = [flash_particles, smoke_particles, spark_particles, casing_particles]
	for p in systems:
		if p == null:
			continue
		var orig_scale: Vector3 = p.scale
		if silent_scale:
			p.scale = Vector3.ONE * 0.001
		p.restart()
		if silent_scale:
			p.scale = orig_scale

func _get_shared_hit_flash_material() -> StandardMaterial3D:
	if _shared_hit_flash_mat == null:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = hit_flash_color
		mat.emission_enabled = true
		mat.emission = hit_flash_color
		mat.emission_energy_multiplier = 1.6
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_shared_hit_flash_mat = mat
	return _shared_hit_flash_mat

func _cache_player_meshes() -> void:
	_mesh_overrides.clear()
	_collect_meshes_recursive(self)

func _collect_meshes_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if cam != null and cam.is_ancestor_of(mi):
			return
		_mesh_overrides.append({
			"mesh": mi,
			"orig_override": mi.material_override,
		})
	for child in node.get_children():
		_collect_meshes_recursive(child)

func _set_hit_flash_visual(active: bool) -> void:
	if _mesh_overrides.is_empty():
		_cache_player_meshes()

	var flash_mat := _get_shared_hit_flash_material()
	for entry in _mesh_overrides:
		var mi := entry.get("mesh") as MeshInstance3D
		if mi == null or not is_instance_valid(mi):
			continue
		if active:
			mi.material_override = flash_mat
		else:
			mi.material_override = entry.get("orig_override") as Material

	if hit_vignette != null:
		hit_vignette.visible = active

func _sync_local_rig_if_ready() -> void:
	if cam == null:
		cam = _find_camera()

	var auth_id := _effective_authority_id()
	var sync_node := find_child("*MultiplayerSynchronizer*", true, false) as MultiplayerSynchronizer
	if sync_node != null and sync_node.get_multiplayer_authority() != auth_id:
		sync_node.set_multiplayer_authority(auth_id)

	if _has_local_authority():
		if not _local_rig_ready:
			_local_rig_ready = true
			player_name = _resolve_player_name()
			_build_classic_hud()
			_update_hud()
			if always_free_mouse or is_touch_device:
				_unlock_mouse()
			else:
				_capture_mouse()
			_announce_join_once()
		_claim_camera_now()
	else:
		if _peer_names.has(auth_id):
			player_name = str(_peer_names[auth_id])
		if cam != null:
			cam.current = false

func _claim_camera_now() -> void:
	if cam == null:
		cam = _find_camera()
	if cam == null:
		return
	_disable_other_cameras_in_tree(cam)
	cam.current = true
	cam.make_current()
	cam.fov = base_fov

func _disable_other_cameras_in_tree(keep_cam: Camera3D) -> void:
	var root := get_tree().current_scene
	if root == null:
		root = get_parent()
	if root != null:
		_disable_cameras_recursive(root, keep_cam)

func _disable_cameras_recursive(node: Node, keep_cam: Camera3D) -> void:
	if node is Camera3D and node != keep_cam:
		(node as Camera3D).current = false
	for child in node.get_children():
		_disable_cameras_recursive(child, keep_cam)

func _read_hud_callsign() -> String:
	var root := get_tree().current_scene
	if root == null:
		return ""
	var hud := root.find_child("HUD", true, false)
	if hud == null:
		return ""
	var line := hud.find_child("*Name*", true, false) as LineEdit
	if line == null:
		return ""
	return line.text.strip_edges()

func _resolve_player_name() -> String:
	var peer_id := _effective_authority_id()
	var hud_name := _read_hud_callsign()
	if hud_name != "":
		return hud_name
	if _peer_names.has(peer_id):
		return str(_peer_names[peer_id])
	if multiplayer.has_multiplayer_peer():
		if peer_id == 1:
			return "Host"
		return "Player %d" % peer_id
	var trimmed := player_name.strip_edges()
	return trimmed if trimmed != "" else "Player"

func _effective_authority_id() -> int:
	if name.is_valid_int():
		return int(name)
	return get_multiplayer_authority()

func _announce_join_once() -> void:
	if _announced_join:
		return
	_announced_join = true
	var peer_id := multiplayer.get_unique_id() if multiplayer.has_multiplayer_peer() else 1
	_peer_names[peer_id] = player_name
	var msg := "%s joined the game" % player_name
	if multiplayer.has_multiplayer_peer():
		rpc("_rpc_register_name", peer_id, player_name)
		rpc("_rpc_show_join_message", msg)
	else:
		_show_local_join_banner(msg)

@rpc("any_peer", "call_local", "reliable")
func _rpc_register_name(peer_id: int, callsign: String) -> void:
	_peer_names[peer_id] = callsign
	if _effective_authority_id() == peer_id:
		player_name = callsign

@rpc("any_peer", "call_local", "reliable")
func _rpc_show_join_message(msg: String) -> void:
	var local_player := _find_local_player()
	if local_player != null:
		local_player._show_local_join_banner(msg)

func _find_local_player() -> CharacterBody3D:
	if _has_local_authority() and hud_layer != null:
		return self
	var parent := get_parent()
	if parent == null:
		return null
	for child in parent.get_children():
		if child is CharacterBody3D:
			var p := child as CharacterBody3D
			if p._has_local_authority() and p.hud_layer != null:
				return p
	return null

func _show_local_join_banner(msg: String) -> void:
	if join_label == null:
		return
	join_label.text = msg
	join_label.modulate.a = 1.0
	join_label.visible = true
	join_timer = join_banner_duration

func _has_local_authority() -> bool:
	if not multiplayer.has_multiplayer_peer():
		return true
	var my_id := multiplayer.get_unique_id()
	if name.is_valid_int() and int(name) == my_id:
		return true
	return is_multiplayer_authority()

func apply_damage(amount: float) -> void:
	if is_dead or amount <= 0.0:
		return
	if multiplayer.has_multiplayer_peer():
		if _has_local_authority():
			_apply_damage_local(amount)
		else:
			rpc_id(get_multiplayer_authority(), "_rpc_take_damage", amount)
	else:
		_apply_damage_local(amount)

@rpc("any_peer", "call_local", "reliable")
func _rpc_take_damage(amount: float) -> void:
	if not _has_local_authority():
		return
	_apply_damage_local(amount)

func _apply_damage_local(amount: float) -> void:
	if is_dead:
		return
	hp = maxf(0.0, hp - amount)
	_trigger_hit_flash_local()
	if multiplayer.has_multiplayer_peer():
		rpc("_rpc_hit_flash")
		rpc("_rpc_sync_hp", hp, is_dead)
	_update_hud()
	if hp <= 0.0:
		_die()

@rpc("any_peer", "call_local", "unreliable")
func _rpc_hit_flash() -> void:
	_trigger_hit_flash_local()

func _trigger_hit_flash_local() -> void:
	_hit_flash_timer = hit_flash_duration
	_set_hit_flash_visual(true)

@rpc("any_peer", "call_local", "reliable")
func _rpc_sync_hp(new_hp: float, dead_state: bool) -> void:
	hp = new_hp
	is_dead = dead_state
	_update_hud()

func _die() -> void:
	is_dead = true
	touch_firing = false
	_wants_ads = false
	is_ads = false
	velocity = Vector3.ZERO
	_hit_flash_timer = 0.0
	_set_hit_flash_visual(false)
	if multiplayer.has_multiplayer_peer():
		rpc("_rpc_sync_hp", 0.0, true)
	_update_hud()
	await get_tree().create_timer(respawn_delay).timeout
	global_position = spawn_pos
	hp = max_hp
	ammo = mag_size
	is_reloading = false
	is_dead = false
	if multiplayer.has_multiplayer_peer():
		rpc("_rpc_sync_hp", hp, false)
	_update_hud()

func _unlock_mouse() -> void:
	mouse_unlocked_by_user = true
	_wants_ads = false
	is_ads = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _capture_mouse() -> void:
	if always_free_mouse or is_touch_device or is_dead or not _window_has_focus:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	mouse_unlocked_by_user = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_window_has_focus = false
		_unlock_mouse()
	elif what == NOTIFICATION_WM_WINDOW_FOCUS_IN or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_window_has_focus = true

func _input(event: InputEvent) -> void:
	if not _has_local_authority():
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.keycode == KEY_ESCAPE or k.keycode == KEY_F12 or k.keycode == KEY_QUOTELEFT:
			_unlock_mouse()
			get_viewport().set_input_as_handled()
			return

	if is_touch_device or is_dead:
		return

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var can_look: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		if not can_look and allow_unlocked_drag_look and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			can_look = true
		if can_look:
			var sens: float = mouse_sensitivity
			if is_ads:
				sens *= 0.6
			yaw -= mm.relative.x * sens
			pitch = clampf(pitch - mm.relative.y * sens, -1.45, 1.45)

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_wants_ads = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and not always_free_mouse:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				_window_has_focus = true
				_capture_mouse()

func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _find_camera() -> Camera3D:
	var found := find_child("*Camera3D*", true, false)
	if found is Camera3D:
		return found as Camera3D
	for c in get_children():
		if c is Camera3D:
			return c as Camera3D
		if c is Node3D:
			for sub in c.get_children():
				if sub is Camera3D:
					return sub as Camera3D
	return null

func _init_fx_textures() -> void:
	if _shared_flash_streak_tex != null and _shared_flash_smoke_tex != null:
		return

	var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	for y in range(128):
		var v := (float(y) / 127.0) * 2.0 - 1.0
		for x in range(128):
			var u := (float(x) / 127.0) * 2.0 - 1.0
			var angle := atan2(v, u)
			var dist := sqrt(u * u + v * v)
			var prongs := absf(cos(angle * 2.5)) * 0.55 + absf(sin(angle * 4.0)) * 0.25
			var forward_spike := exp(-pow(angle * 4.2, 2.0)) * (1.0 - clampf(u * 0.5 + 0.5, 0.0, 1.0))
			var envelope := clampf(1.0 - dist * 1.15, 0.0, 1.0)
			var core := exp(-dist * dist * 18.0)
			var alpha := clampf((prongs * 0.65 + forward_spike * 0.8 + core) * envelope, 0.0, 1.0)
			var heat := clampf(core * 1.3 + prongs * 0.4, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, lerpf(0.45, 0.96, heat), lerpf(0.12, 0.78, heat), alpha))
	_shared_flash_streak_tex = ImageTexture.create_from_image(img)

	var s_img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in range(64):
		var v := (float(y) / 63.0) * 2.0 - 1.0
		for x in range(64):
			var u := (float(x) / 63.0) * 2.0 - 1.0
			var d := sqrt(u * u + v * v)
			var a := clampf(pow(maxf(0.0, 1.0 - d), 2.2), 0.0, 1.0)
			s_img.set_pixel(x, y, Color(0.82, 0.84, 0.88, a))
	_shared_flash_smoke_tex = ImageTexture.create_from_image(s_img)

func _setup_weapon_and_fx() -> void:
	_init_fx_textures()

	var parent_node: Node3D = self
	var anchor_pos := Vector3(0.26, 1.35, -0.62)
	if cam != null:
		parent_node = cam
		anchor_pos = hip_weapon_pos

	weapon_anchor = Node3D.new()
	weapon_anchor.name = "WeaponAnchor"
	weapon_anchor.position = anchor_pos
	parent_node.add_child(weapon_anchor)

	weapon_recoil_pivot = Node3D.new()
	weapon_recoil_pivot.name = "WeaponRecoilPivot"
	weapon_anchor.add_child(weapon_recoil_pivot)

	var gun_node: Node3D = null
	if weapon_scene != null:
		var inst := weapon_scene.instantiate()
		if inst is Node3D:
			gun_node = inst as Node3D
	elif weapon_model_path != NodePath(""):
		var custom_gun := get_node_or_null(weapon_model_path)
		if custom_gun is Node3D:
			gun_node = custom_gun as Node3D
			if gun_node.get_parent() != null:
				gun_node.get_parent().remove_child(gun_node)

	if gun_node != null:
		weapon_recoil_pivot.add_child(gun_node)
		gun_node.position = Vector3.ZERO
		gun_node.rotation_degrees = weapon_rotation_deg
		gun_node.scale = weapon_scale

	if custom_muzzle_path != NodePath("") and get_node_or_null(custom_muzzle_path) is Node3D:
		muzzle_socket = get_node_or_null(custom_muzzle_path) as Node3D
		if muzzle_socket.get_parent() != null:
			muzzle_socket.get_parent().remove_child(muzzle_socket)
		weapon_recoil_pivot.add_child(muzzle_socket)
	else:
		muzzle_socket = Marker3D.new()
		muzzle_socket.name = "MuzzleSocket"
		muzzle_socket.position = Vector3(0.0, 0.02, -0.72)
		weapon_recoil_pivot.add_child(muzzle_socket)

	if custom_ejection_path != NodePath("") and get_node_or_null(custom_ejection_path) is Node3D:
		ejection_socket = get_node_or_null(custom_ejection_path) as Node3D
		if ejection_socket.get_parent() != null:
			ejection_socket.get_parent().remove_child(ejection_socket)
		weapon_recoil_pivot.add_child(ejection_socket)
	else:
		ejection_socket = Marker3D.new()
		ejection_socket.name = "EjectionSocket"
		ejection_socket.position = Vector3(0.04, 0.02, -0.06)
		weapon_recoil_pivot.add_child(ejection_socket)

	flash_particles = _make_flash_particles()
	muzzle_socket.add_child(flash_particles)

	smoke_particles = _make_smoke_particles()
	muzzle_socket.add_child(smoke_particles)

	spark_particles = _make_spark_particles()
	muzzle_socket.add_child(spark_particles)

	casing_particles = _make_casing_particles()
	ejection_socket.add_child(casing_particles)

	flash_light = OmniLight3D.new()
	flash_light.light_color = Color(1.0, 0.68, 0.34)
	flash_light.light_energy = 3.2
	flash_light.omni_range = 4.5
	flash_light.shadow_enabled = false
	flash_light.visible = false
	muzzle_socket.add_child(flash_light)

func _make_flash_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 3
	p.lifetime = 0.05
	p.local_coords = true

	var mat := ParticleProcessMaterial.new()
	mat.direction = Vector3(0.0, 0.0, -1.0)
	mat.spread = 4.0
	mat.initial_velocity_min = 0.0
	mat.initial_velocity_max = 0.0
	mat.gravity = Vector3.ZERO
	mat.angle_min = -25.0
	mat.angle_max = 25.0
	mat.scale_min = 0.85
	mat.scale_max = 1.25
	p.process_material = mat

	var q := QuadMesh.new()
	q.size = Vector2(0.46, 0.24)
	q.orientation = PlaneMesh.FACE_Y
	var q_mat := StandardMaterial3D.new()
	q_mat.albedo_texture = _shared_flash_streak_tex
	q_mat.emission_enabled = true
	q_mat.emission_texture = _shared_flash_streak_tex
	q_mat.emission_energy_multiplier = 4.5
	q_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	q_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	q_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	q_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	q_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	q.material = q_mat
	p.draw_pass_1 = q
	return p

func _make_smoke_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 0.85
	p.amount = 8
	p.lifetime = 0.45

	var mat := ParticleProcessMaterial.new()
	mat.direction = Vector3(0.0, 0.25, -1.0)
	mat.spread = 28.0
	mat.initial_velocity_min = 1.4
	mat.initial_velocity_max = 3.4
	mat.gravity = Vector3(0.0, 0.85, 0.0)
	mat.scale_min = 0.5
	mat.scale_max = 1.8
	mat.color = Color(0.76, 0.78, 0.82, 0.30)
	p.process_material = mat

	var q := QuadMesh.new()
	q.size = Vector2(0.24, 0.24)
	var q_mat := StandardMaterial3D.new()
	q_mat.albedo_texture = _shared_flash_smoke_tex
	q_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	q_mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	q_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	q_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	q.material = q_mat
	p.draw_pass_1 = q
	return p

func _make_spark_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = 6
	p.lifetime = 0.14

	var mat := ParticleProcessMaterial.new()
	mat.direction = Vector3(0.0, 0.05, -1.0)
	mat.spread = 38.0
	mat.initial_velocity_min = 6.0
	mat.initial_velocity_max = 12.5
	mat.gravity = Vector3(0.0, -7.0, 0.0)
	p.process_material = mat

	var bm := BoxMesh.new()
	bm.size = Vector3(0.016, 0.016, 0.13)
	var b_mat := StandardMaterial3D.new()
	b_mat.albedo_color = Color(1.0, 0.74, 0.35, 1.0)
	b_mat.emission_enabled = true
	b_mat.emission = Color(1.0, 0.62, 0.20)
	b_mat.emission_energy_multiplier = 3.2
	b_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.material = b_mat
	p.draw_pass_1 = bm
	return p

func _make_casing_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = 1
	p.lifetime = 0.75

	var mat := ParticleProcessMaterial.new()
	mat.direction = Vector3(1.0, 0.85, -0.25)
	mat.spread = 18.0
	mat.initial_velocity_min = 2.6
	mat.initial_velocity_max = 3.8
	mat.angular_velocity_min = -18.0
	mat.angular_velocity_max = 18.0
	mat.gravity = Vector3(0.0, -14.0, 0.0)
	p.process_material = mat

	var cm := CylinderMesh.new()
	cm.top_radius = 0.007
	cm.bottom_radius = 0.007
	cm.height = 0.038
	var c_mat := StandardMaterial3D.new()
	c_mat.albedo_color = Color(0.84, 0.66, 0.24)
	c_mat.metallic = 0.92
	c_mat.roughness = 0.26
	cm.material = c_mat
	p.draw_pass_1 = cm
	return p

func _unhandled_input(event: InputEvent) -> void:
	if not _has_local_authority() or is_dead:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == KEY_R:
			_start_reload()

	if is_touch_device:
		if event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			var vp_w: float = get_viewport().get_visible_rect().size.x
			if st.pressed:
				if st.position.x < vp_w * 0.42 and move_touch_id == -1:
					move_touch_id = st.index
					move_origin = st.position
					move_vec = Vector2.ZERO
					if joy_base:
						joy_base.visible = true
						joy_base.position = move_origin - joy_base.size * 0.5
						joy_knob.position = (joy_base.size - joy_knob.size) * 0.5
				elif st.position.x >= vp_w * 0.42 and look_touch_id == -1:
					look_touch_id = st.index
			else:
				if st.index == move_touch_id:
					move_touch_id = -1
					move_vec = Vector2.ZERO
					if joy_base:
						joy_base.visible = false
				elif st.index == look_touch_id:
					look_touch_id = -1
		elif event is InputEventScreenDrag:
			var sd := event as InputEventScreenDrag
			if sd.index == move_touch_id:
				var max_r: float = 56.0
				var raw: Vector2 = sd.position - move_origin
				if raw.length() > max_r:
					raw = raw.normalized() * max_r
				move_vec = raw / max_r
				if joy_knob and joy_base:
					joy_knob.position = (joy_base.size - joy_knob.size) * 0.5 + raw
			elif sd.index == look_touch_id:
				look_delta += sd.relative

func _physics_process(delta: float) -> void:
	if flash_timer > 0.0:
		flash_timer = maxf(0.0, flash_timer - delta)
		if flash_timer == 0.0 and flash_light:
			flash_light.visible = false

	if _hit_flash_timer > 0.0:
		_hit_flash_timer = maxf(0.0, _hit_flash_timer - delta)
		if hit_vignette != null:
			hit_vignette.modulate.a = clampf(_hit_flash_timer / maxf(0.01, hit_flash_duration), 0.0, 1.0) * 0.35
		if _hit_flash_timer == 0.0:
			_set_hit_flash_visual(false)

	if join_timer > 0.0 and join_label != null:
		join_timer = maxf(0.0, join_timer - delta)
		join_label.modulate.a = clampf(join_timer / 0.8, 0.0, 1.0)
		if join_timer == 0.0:
			join_label.visible = false

	if not _has_local_authority():
		if cam != null and cam.current:
			cam.current = false
		return

	if not _local_rig_ready:
		_sync_local_rig_if_ready()
	else:
		_rig_sync_timer += delta
		if _rig_sync_timer >= 0.5:
			_rig_sync_timer = 0.0
			_sync_local_rig_if_ready()

	if _camera_retry_frames < 30:
		_camera_retry_frames += 1
		if cam != null and not cam.current:
			_claim_camera_now()

	if always_free_mouse and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	if is_dead:
		velocity.x = 0.0
		velocity.z = 0.0
		if not is_on_floor():
			velocity.y -= gravity * delta
		move_and_slide()
		return

	var ads_input: bool = touch_ads_hold if is_touch_device else (_wants_ads and _window_has_focus)
	is_ads = ads_input and not is_reloading

	if look_delta != Vector2.ZERO:
		var t_sens: float = touch_look_sensitivity
		if is_ads:
			t_sens *= 0.6
		yaw -= look_delta.x * t_sens
		pitch = clampf(pitch - look_delta.y * t_sens, -1.45, 1.45)
		look_delta = Vector2.ZERO

	recoil_pitch = lerpf(recoil_pitch, 0.0, clampf(delta * 10.0, 0.0, 1.0))
	gun_kick_z = lerpf(gun_kick_z, 0.0, clampf(delta * 20.0, 0.0, 1.0))

	rotation.y = yaw
	var blend: float = clampf(delta * ads_lerp_speed, 0.0, 1.0)
	if cam != null:
		cam.rotation.x = clampf(pitch + recoil_pitch, -1.48, 1.48)
		var target_fov: float = ads_fov if is_ads else base_fov
		cam.fov = lerpf(cam.fov, target_fov, blend)

	if weapon_anchor != null and cam != null:
		var base_pos: Vector3 = ads_weapon_pos if is_ads else hip_weapon_pos
		weapon_anchor.position = weapon_anchor.position.lerp(base_pos, blend)

	if weapon_recoil_pivot != null:
		var max_kick: float = 0.014 if is_ads else 0.055
		weapon_recoil_pivot.position = Vector3(0.0, 0.0, clampf(gun_kick_z, 0.0, max_kick))

	if crosshair_dot != null:
		crosshair_dot.visible = not is_ads

	if not is_on_floor():
		velocity.y -= gravity * delta
	elif not is_touch_device and (Input.is_action_just_pressed("ui_accept") or Input.is_key_pressed(KEY_SPACE)):
		velocity.y = jump_velocity

	var input_dir := Vector2.ZERO
	if not is_touch_device:
		var ix: float = (1.0 if Input.is_key_pressed(KEY_D) else 0.0) - (1.0 if Input.is_key_pressed(KEY_A) else 0.0)
		var iz: float = (1.0 if Input.is_key_pressed(KEY_S) else 0.0) - (1.0 if Input.is_key_pressed(KEY_W) else 0.0)
		input_dir = Vector2(ix, iz).normalized()
	else:
		input_dir = move_vec

	var sprinting: bool = (not is_ads) and (Input.is_key_pressed(KEY_SHIFT) or move_vec.length() > 0.88)
	var speed: float = walk_speed
	if sprinting:
		speed = sprint_speed
	if is_ads:
		speed *= ads_speed_mult

	var move_dir: Vector3 = transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)
	if move_dir.length() > 1.0:
		move_dir = move_dir.normalized()

	velocity.x = lerpf(velocity.x, move_dir.x * speed, clampf(delta * 12.0, 0.0, 1.0))
	velocity.z = lerpf(velocity.z, move_dir.z * speed, clampf(delta * 12.0, 0.0, 1.0))
	move_and_slide()

	fire_cooldown = maxf(0.0, fire_cooldown - delta)
	var mouse_ok: bool = (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED) or always_free_mouse
	var wants_fire: bool = touch_firing or (not is_touch_device and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and mouse_ok)
	if wants_fire and fire_cooldown <= 0.0 and not is_reloading:
		_fire_shot()

func _fire_shot() -> void:
	if ammo <= 0:
		_start_reload()
		return

	ammo -= 1
	fire_cooldown = fire_rate
	gun_kick_z = 0.014 if is_ads else (0.032 if suppressed else 0.055)
	recoil_pitch += 0.011 if is_ads else (0.014 if suppressed else 0.018)

	if multiplayer.has_multiplayer_peer():
		rpc("_rpc_muzzle_fx", suppressed)
	else:
		_trigger_local_muzzle_fx(suppressed)

	if cam != null:
		var spread: float = 0.003 if is_ads else 0.022
		var dir: Vector3 = (-cam.global_transform.basis.z + cam.global_transform.basis.x * randf_range(-spread, spread) + cam.global_transform.basis.y * randf_range(-spread, spread)).normalized()
		var query := PhysicsRayQueryParameters3D.create(cam.global_position, cam.global_position + dir * 250.0)
		query.exclude = [self]
		var result := get_world_3d().direct_space_state.intersect_ray(query)
		if result and result.collider and result.collider.has_method("apply_damage"):
			result.collider.call("apply_damage", base_damage)

	_update_hud()
	if ammo <= 0:
		_start_reload()

@rpc("any_peer", "call_local", "unreliable")
func _rpc_muzzle_fx(is_suppressed: bool) -> void:
	_trigger_local_muzzle_fx(is_suppressed)

func _trigger_local_muzzle_fx(is_suppressed: bool) -> void:
	if flash_particles:
		flash_particles.scale = Vector3.ONE * (0.35 if is_suppressed else 1.0)
		flash_particles.restart()
	if smoke_particles:
		smoke_particles.restart()
	if spark_particles and not is_suppressed:
		spark_particles.restart()
	if casing_particles:
		casing_particles.restart()
	if flash_light:
		flash_light.light_energy = 0.6 if is_suppressed else 3.2
		flash_light.omni_range = 2.0 if is_suppressed else 4.5
		flash_light.visible = true
		flash_timer = 0.035

func _start_reload() -> void:
	if is_reloading or ammo >= mag_size:
		return
	is_reloading = true
	is_ads = false
	_update_hud()
	await get_tree().create_timer(reload_time).timeout
	ammo = mag_size
	is_reloading = false
	_update_hud()

func _update_hud() -> void:
	if ammo_label:
		ammo_label.text = "RELOAD" if is_reloading else "%d / %d" % [ammo, mag_size]
	if hp_bar:
		hp_bar.max_value = max_hp
		hp_bar.value = hp
		var ratio := hp / maxf(1.0, max_hp)
		var fill := hp_bar.get_theme_stylebox("fill") as StyleBoxFlat
		if fill:
			if ratio > 0.5:
				fill.bg_color = Color(0.20, 0.86, 0.45)
			elif ratio > 0.25:
				fill.bg_color = Color(0.95, 0.72, 0.18)
			else:
				fill.bg_color = Color(0.90, 0.24, 0.24)
	if hp_label:
		hp_label.text = "RESPAWNING..." if is_dead else "HP %d" % ceili(hp)

func _build_classic_hud() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "ClassicHUD"
	add_child(hud_layer)

	hit_vignette = ColorRect.new()
	hit_vignette.color = Color(0.95, 0.08, 0.08, 1.0)
	hit_vignette.modulate.a = 0.0
	hit_vignette.visible = false
	hit_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	hit_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(hit_vignette)

	join_label = Label.new()
	join_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	join_label.position = Vector2(20, 18)
	join_label.visible = false
	join_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	join_label.add_theme_color_override("font_color", Color(0.88, 0.96, 0.92, 1.0))
	join_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	join_label.add_theme_constant_override("shadow_offset_y", 2)
	hud_layer.add_child(join_label)

	crosshair_dot = ColorRect.new()
	crosshair_dot.color = Color(1, 1, 1, 0.85)
	crosshair_dot.size = Vector2(4, 4)
	crosshair_dot.set_anchors_preset(Control.PRESET_CENTER)
	crosshair_dot.position = Vector2(-2, -2)
	crosshair_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(crosshair_dot)

	var hp_bg := StyleBoxFlat.new()
	hp_bg.bg_color = Color(0.08, 0.10, 0.12, 0.72)
	hp_bg.set_corner_radius_all(3)

	var hp_fill := StyleBoxFlat.new()
	hp_fill.bg_color = Color(0.20, 0.86, 0.45)
	hp_fill.set_corner_radius_all(3)

	hp_bar = ProgressBar.new()
	hp_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_bar.position = Vector2(20, -42)
	hp_bar.size = Vector2(190, 18)
	hp_bar.show_percentage = false
	hp_bar.max_value = max_hp
	hp_bar.value = hp
	hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_bar.add_theme_stylebox_override("background", hp_bg)
	hp_bar.add_theme_stylebox_override("fill", hp_fill)
	hud_layer.add_child(hp_bar)

	hp_label = Label.new()
	hp_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_label.position = Vector2(22, -64)
	hp_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(hp_label)

	ammo_label = Label.new()
	ammo_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ammo_label.position = Vector2(-120, -40)
	ammo_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(ammo_label)

	if is_touch_device:
		joy_base = Panel.new()
		joy_base.size = Vector2(120, 120)
		joy_base.visible = false
		joy_base.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud_layer.add_child(joy_base)

		joy_knob = Panel.new()
		joy_knob.size = Vector2(48, 48)
		joy_knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
		joy_base.add_child(joy_knob)

		var fire_btn := _make_btn("FIRE", Vector2(-120, -140), Vector2(96, 96))
		fire_btn.button_down.connect(func() -> void: touch_firing = true)
		fire_btn.button_up.connect(func() -> void: touch_firing = false)
		hud_layer.add_child(fire_btn)

		var ads_btn := _make_btn("ADS", Vector2(-216, -128), Vector2(76, 76))
		ads_btn.button_down.connect(func() -> void: touch_ads_hold = true)
		ads_btn.button_up.connect(func() -> void: touch_ads_hold = false)
		hud_layer.add_child(ads_btn)

		var jump_btn := _make_btn("JMP", Vector2(-112, -236), Vector2(72, 72))
		jump_btn.pressed.connect(func() -> void:
			if is_on_floor():
				velocity.y = jump_velocity
		)
		hud_layer.add_child(jump_btn)

func _make_btn(txt: String, pos: Vector2, sz: Vector2) -> Button:
	var b := Button.new()
	b.text = txt
	b.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	b.position = pos
	b.size = sz
	return b
