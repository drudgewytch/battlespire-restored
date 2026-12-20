extends SceneTree
## Build machine: every shader of the game compiles and draws with a real (software) Vulkan driver.
##   <godot> --path game --script <this file>     errors are printed by the engine as "SHADER ERROR"

func _initialize() -> void:
	# the level's own globals (level_lighting.gd adds them when a level starts)
	var tex := ImageTexture.create_from_image(Image.create(32, 32, false, Image.FORMAT_RGBA8))
	for k: String in ["bs_lights", "bs_haze", "bs_glows"]:
		RenderingServer.global_shader_parameter_add(k, RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, tex)
	for k: String in ["bs_light_count", "bs_glow_count", "bs_original_fog"]:
		RenderingServer.global_shader_parameter_add(k, RenderingServer.GLOBAL_VAR_TYPE_INT, 0)
	for k: String in ["bs_ambient", "bs_fog_start", "bs_far", "bs_time_ms", "bs_ground_low", "bs_ground_band"]:
		RenderingServer.global_shader_parameter_add(k, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 0, 6)
	var n := 0
	for f: String in DirAccess.get_files_at("res://shaders"):
		if f.get_extension() != "gdshader":
			continue
		var sh: Shader = load("res://shaders/" + f)
		if sh.get_mode() != Shader.MODE_SPATIAL:
			continue
		var m := MeshInstance3D.new()
		m.mesh = QuadMesh.new()
		var sm := ShaderMaterial.new()
		sm.shader = sh
		m.material_override = sm
		m.position = Vector3(n % 4 - 1.5, n / 4 - 1.5, 0)
		root.add_child(m)
		n += 1
	for i in 30:
		await process_frame
	print("shaders drawn: ", n)
	quit(0 if n >= 6 else 1)
