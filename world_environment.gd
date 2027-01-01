extends WorldEnvironment

@export var apply_low_lag_on_ready: bool = true
@export var sky_top_color := Color(0.22, 0.52, 0.96, 1.0)
@export var sky_horizon_color := Color(0.72, 0.86, 1.0, 1.0)
@export var ground_horizon_color := Color(0.58, 0.76, 0.95, 1.0)
@export var ground_bottom_color := Color(0.28, 0.34, 0.42, 1.0)

func _ready() -> void:
	if not apply_low_lag_on_ready:
		return
	_apply_roblox_sky_and_perf()

func _apply_roblox_sky_and_perf() -> void:
	var env := environment
	if env == null:
		env = Environment.new()
		environment = env

	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = sky_top_color
	sky_mat.sky_horizon_color = sky_horizon_color
	sky_mat.sky_curve = 0.12
	sky_mat.ground_horizon_color = ground_horizon_color
	sky_mat.ground_bottom_color = ground_bottom_color

	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.85
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED

	env.glow_enabled = false
	env.ssao_enabled = false
	env.ssil_enabled = false
	env.sdfgi_enabled = false
	env.volumetric_fog_enabled = false

	var vp := get_viewport()
	if vp != null:
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		vp.use_debanding = false
