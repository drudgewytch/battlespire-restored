extends Node
const Settings := preload("res://scripts/settings.gd")
const LevelLighting := preload("res://scripts/level_lighting.gd")
const SkyFace := preload("res://scripts/sky_face.gd")
## The level's sky: the original draws a tiled image on a plane above the eye, behind
## everything, unlit, hazed by the view depth, drifting one texel per 150 ms (0x72198), switched off inside interiors
## (0x131DD). Ported as a Godot sky shader that intersects each view ray with that plane. The modkit's sky faces
## (sky_face.gd) draw the same colour by direction: every value set here goes to their material too.

const SCROLL_MS := 150.0     # code: both scroll periods set to 150 at level start
const UNITS := 100.0

var env: Environment = null
var material: ShaderMaterial = null
var _bg := Color.BLACK
var _height_units := 600.0
var _far_units := 1336
var lighting: Node = null    # level_lighting.gd: the fog distances (view distance, atmosphere)
var _fog := []               # the two last sent
## The original's flat plane 6 m up reads as a low ceiling at modern resolutions; the modern sky maps the same image
## onto a dome (the clouds curve down to the horizon). Original mode keeps the original's plane.
var _clock := 0.0


## Use `info` ({"image", "height"} from the level JSON, or null). False when the level has no sky.
func setup(environment: Environment, info: Variant, far_units: int, haze: Color) -> bool:
	env = environment
	_bg = haze
	if not (info is Dictionary):
		_param("sky_tex", null)
		SkyFace.follow(env)
		return false
	var png := Data.build_dir.path_join("levels/sky").path_join("%s_0_0.png" % str(info["image"]))
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/original_sky.gdshader")
	_param("sky_tex", Data.load_png(png) if FileAccess.file_exists(png) else null)
	_height_units = float(info["height"])
	_far_units = far_units
	set_original(Settings.original_fog())
	_param("haze_colour", haze)
	_param("scroll", 0.0)
	var sky := Sky.new()
	sky.sky_material = material
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	env.sky = sky
	set_zone("")
	return true


## The original's sky (6 m plane, 1:1 image, 50 x F wide) or the modern one.
func set_original(on: bool) -> void:
	if material == null:
		return
	_param("dome", not on)
	_param("height_m", _height_units / UNITS)
	_param("extent_m", 50.0 * _far_units / UNITS)   # code: the plane spans 50 x F


func set_zone(zone: String) -> void:
	if env == null or material == null:
		return
	env.background_mode = Environment.BG_SKY if zone == "" else Environment.BG_COLOR
	env.background_color = _bg
	env.fog_sky_affect = LevelLighting.fog_sky_affect(env)   # modern fog: the sky unfogged, a plain background fogged
	SkyFace.follow(env)


func tick(ms: float) -> void:
	_clock += ms
	if material:
		_param("scroll", fmod(_clock / SCROLL_MS, 256.0))
	SkyFace.follow(env)   # the faces show what the background shows now (sky or colour, fog; set by lighting, water)


## A value of the sky shader, on the sky and on the sky faces alike.
func _param(param: String, value: Variant) -> void:
	if material:
		material.set_shader_parameter(param, value)
	SkyFace.set_param(param, value)


func _process(delta: float) -> void:
	tick(delta * 1000.0)


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_aim)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_aim)


## What the haze over the sky needs, once the frame's camera is final: the walls' fog distances, and the way the camera
## looks (a sky shader can't read it).
func _aim() -> void:
	if material == null:
		return
	if lighting != null and _fog != [lighting.effective_fog_start(), lighting.effective_far()]:
		_fog = [lighting.effective_fog_start(), lighting.effective_far()]
		_param("fog_start", float(_fog[0]))
		_param("fog_far", float(_fog[1]))
	var cam := get_viewport().get_camera_3d()
	if cam:
		material.set_shader_parameter("look", -cam.global_transform.basis.z.normalized())
