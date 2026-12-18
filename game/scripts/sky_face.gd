extends RefCounted
## The modkit's special/sky faces (not original): a mapper paints a face with special/sky and the
## game draws it as the level's background in that direction (sky_face.gdshader), so it can't be told from the sky
## and hides whatever is behind it. The compiler keeps those faces under the glTF material "modkit_sky"; they are
## ordinary solid faces for collision, bots, sight lines and projectiles.
##
## One material serves every sky face of the loaded level (and its interiors). level_sky.gd gives it the sky's own
## values (image, height, dome, haze, drift) and follow() keeps it on what the environment's background shows: the
## sky, or the plain background colour (no sky, inside an interior, under water) with Godot's fog over it.

const NAME := "modkit_sky"
const SHADER := preload("res://shaders/sky_face.gdshader")
const FAR_SHADER := preload("res://shaders/sky_face_far.gdshader")   # while the volumetric fog is on

static var _mat: ShaderMaterial = null
static var _followed := []   # the environment values last put on the material (follow)


static func material() -> ShaderMaterial:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = SHADER
		_mat.resource_name = NAME
	return _mat


static func is_sky(mat: Material) -> bool:
	return mat != null and String(mat.resource_name) == NAME


## Draw `mi`'s sky surfaces with the sky material; returns how many.
static func paint(mi: MeshInstance3D) -> int:
	var n := 0
	for s in mi.mesh.get_surface_count() if mi.mesh else 0:
		if is_sky(mi.mesh.surface_get_material(s)):
			mi.set_surface_override_material(s, material())
			n += 1
	return n


## The level sky's values (level_sky.gd sets every one of them on both materials).
static func set_param(param: String, value: Variant) -> void:
	material().set_shader_parameter(param, value)


## Match what `env` draws behind the geometry: the sky (BG_SKY with a sky) or the background colour, times the
## background energy, then Godot's fog over the background (fog_sky_affect of the fog colour, when fog is on).
static func follow(env: Environment) -> void:
	if env == null:
		return
	var m := material()
	var use_sky := env.background_mode == Environment.BG_SKY and env.sky != null
	# the volumetric fog (modern lighting under water) can only be had from Godot: the far variant
	var shader: Shader = FAR_SHADER if env.volumetric_fog_enabled and not use_sky else SHADER
	var now := [shader, use_sky, env.background_color, env.background_energy_multiplier, env.fog_light_color,
		env.fog_sky_affect if env.fog_enabled else 0.0]
	if now == _followed:
		return   # called every frame: only a change touches the material
	_followed = now
	if m.shader != shader:
		m.shader = shader   # the values set stay (by name)
	m.set_shader_parameter("use_sky", use_sky)
	m.set_shader_parameter("bg_colour", env.background_color)
	m.set_shader_parameter("energy", env.background_energy_multiplier)
	m.set_shader_parameter("fog_colour", env.fog_light_color)
	m.set_shader_parameter("fog_amount", now[5])
