extends Node3D
## The water as seen (water.gd holds the rules): the surface plane at the current water
## height (0x71370 / 0x715F4: the renderer's plane, re-set to W every frame, 0x3D473; off with no water, 0x7162C), and
## the underwater view switch by the camera eye (0x1109A, every frame): level_lighting.gd set_underwater, the sky
## off and the background in the underwater haze colour.

const Water := preload("res://scripts/water.gd")
const Settings := preload("res://scripts/settings.gd")
const SHADER := preload("res://shaders/water_surface.gdshader")
const SIZE_M := 1024.0          # code: a quad of +-far x 50 at start-up (0x71370: 76800 units); the port's follows the camera
## The surface is drawn this far (m) under the water's height. Play 4's rising platform rests with its top exactly at
## that height, so the two flickered through each other; the top now shows. Drawing only: the rules keep W.
const DRAWN_UNDER := 0.005

var viewer: Node = null         # level_viewer.gd (lighting, env, level_sky, interiors)
var surface := MeshInstance3D.new()
var material := ShaderMaterial.new()
var underwater := false
var _clock_ms := 0.0


func setup(v: Node) -> void:
	viewer = v
	name = "water_view"
	var pm := PlaneMesh.new()
	pm.size = Vector2(SIZE_M, SIZE_M)
	surface.mesh = pm
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material.shader = SHADER
	# The surface follows the camera, so by its centre it sorted nearest of every see-through thing, drew last and
	# covered a ghost or a spell in front of it with the scene behind. It draws first of them now and writes its depth
	# (the shader's depth_draw_always): what lies in front draws over it, what lies beyond stays under it, as the
	# code's span hook drew the surface over only what lay beyond the plane.
	material.render_priority = RenderingServer.MATERIAL_RENDER_PRIORITY_MIN
	var info: Variant = Data.read_json(Data.levels_dir().path_join("water2.json"))
	var frames := Data.load_png(Data.levels_dir().path_join("water2.png"))
	var table := Data.load_png(Data.levels_dir().path_join("water_001.png"))
	if frames != null:
		material.set_shader_parameter("frames", frames)
	if table != null:
		material.set_shader_parameter("blend_table", table)
	if info is Dictionary:
		material.set_shader_parameter("frame_ms", float(info.get("frame_ms", 142)))
		material.set_shader_parameter("frame_count", float(info.get("frames", 8)))
	surface.material_override = material
	surface.name = "surface"
	add_child(surface)
	refresh(true)


func _process(delta: float) -> void:
	_clock_ms += delta * 1000.0
	material.set_shader_parameter("time_ms", _clock_ms)
	refresh()


## The plane at W (hidden with none) and the underwater switch (eye strictly below the surface, 0x1109A).
func refresh(force := false) -> void:
	_look()
	var w := Water.level
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	surface.visible = w != Water.NONE
	if surface.visible:
		surface.global_position = Vector3(cam.global_position.x if cam else 0.0, Water.surface_y(w) - DRAWN_UNDER,
			cam.global_position.z if cam else 0.0)
	var under := w != Water.NONE and cam != null and cam.global_position.y < Water.surface_y(w)
	if under == underwater and not force:
		return
	underwater = under
	if viewer == null:
		return
	var lighting: Node = viewer.get("lighting")
	if lighting != null:
		lighting.set_underwater(under)
	var env: Environment = viewer.get("env")
	var sky: Node = viewer.get("level_sky")
	if under:
		if env != null:
			env.background_mode = Environment.BG_COLOR
	elif sky != null:
		var interiors: Node = viewer.get("interiors")
		sky.set_zone(str(interiors.zone) if interiors != null else "")
	if env != null and lighting != null:
		env.background_color = lighting.haze_colour()   # code: beyond the far distance only the haze shows
		env.fog_sky_affect = lighting.fog_sky_affect(env)


## The look (Settings.original_water_look, read every frame) and the haze pass at the plane's depth (0x6B4DA), which
## the original lighting's haze tables do; modern lighting leaves the surface to Godot's fog.
func _look() -> void:
	material.set_shader_parameter("original_look", Settings.original_water_look())
	material.set_shader_parameter("tint", Water.tint)   # a modkit map's water_color (alpha 0: the game's own)
	var lighting: Node = viewer.get("lighting") if viewer != null else null
	material.set_shader_parameter("haze_pass", lighting != null and str(lighting.get("mode")) == "original")
