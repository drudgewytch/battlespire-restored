extends Node
## The original's lighting for a level (GAME.EXE): replaces the level's
## textured materials with original_light.gdshader, keeps the light list (with the game's flicker and the
## player's light) in a small texture shared through global shader parameters, and sets the haze and fog.
## The static functions mirror the shader maths for tests.

const ItemTint := preload("res://scripts/item_tint.gd")
const ModLevel := preload("res://scripts/mod_level.gd")
const PC := preload("res://scripts/player_constants.gd")
const SHADER := preload("res://shaders/original_light.gdshader")
const SPRITE_SHADER := preload("res://shaders/original_sprite.gdshader")
const MARKERS := ["start", "rstart", "bstart", "restart", "trigger", "stuff", "monster1", "monster2", "user"]   # code: never drawn
const CAP := 16128            # code: total light cap
const MAX_LIGHTS := 128       # code: at most 127 level lights a frame (+ the player's)
const PLAYER_BRIT := 40       # code: the player's light (0x3D2E3)
const PLAYER_R := 384
const REMOTE_BRIT := 100      # code (0x63A39 -> 0x72C1C): a remote player's lantern
const REMOTE_R := 256
const REMOTE_UP := 0.60       # code (0x3DCAD): 60 units above the feet

static var _p: Array = []     # the flicker table P[256]
static var _globals_added := false   # the global shader parameters exist (added once per run)

var lights: Array = []        # [{pos: Vector3 (units, Godot axes), r: int, brit: int, gx: int, gz: int}]
var ambient := CAP
var fog_start := 999488
var far := 1000000
var player: Node3D = null     # carries the player's light (eye height)
var shader_materials: Array = []
var _model_mats := {}         # run-time models' materials (light_model): texture path -> ShaderMaterial or null
var light_count := 0
## Atmosphere (opt-in, non-original): "dark" scales ambient and light radii down, turns the player's
## light off and pulls the haze in. Classic is the original exactly.
const DARK := {"ambient": 0.4, "radius": 0.8, "haze": 0.75}
var atmosphere := "classic"
var view_scale := 2           # haze distances: x 2 modern, x 1 in the original fog mode
var original_fog := false     # the original's fog: band, cut-off and x 1 (an option; see settings.gd)
var flats: Array = []         # the drawn decorative flats (MeshInstance3D, meta "file")
var _live: Array = []         # [[pos (units), radius, brit], ...] as uploaded this frame (for sprite_tint)          # lights uploaded last frame (level lights + the player's)
var _img := Image.create(MAX_LIGHTS, 2, false, Image.FORMAT_RGBAF)
var _tex: ImageTexture
var _clock_ms := 0.0
var _haze_img: Image = null
var _haze_name := "555"
var _base := {}               # the level's own view while an interior's is in use (set_zone)
var light_zone := ""          # the group whose lights are in use ("" = the level; else an interior, interiors.gd)
var zone_lights: Array = []   # the lights of light_zone (code: only the current group is walked, 0x3DE51)


## Light reaching `point` (units) from [[pos (units), radius (units), brit], ...] plus ambient (code), plus a
## face's own light `own` (plane header byte 1, 0-63; code 0x8D010: the total starts at own << 8 + ambient).
static func light_total(point: Vector3, list: Array, amb: int, own := 0) -> int:
	var total := float(amb + (own << 8))
	for l: Array in list:
		var d2 := point.distance_squared_to(l[0])
		var r2: float = float(l[1]) * float(l[1])
		if d2 < r2:
			total += float(l[2]) * 512.0 * (1.0 - d2 / r2)
	return int(minf(total, CAP))


static func shade_level(total: int) -> int:
	return mini(total, CAP) >> 9


## The shade level (0-31) at `point` (units) by the original's light model, whatever the drawing mode: the ambient (the
## atmosphere's), the current zone's lights unflickered, and the player's light at the eye when `lantern` (as _push
## places it). For the port's Stealth check (port design: monster_ai.gd hide_chance).
func shade_at(point: Vector3, lantern: bool) -> int:
	var total := effective_ambient()
	for l: Dictionary in zone_lights:
		var r := float(l["r"]) * (DARK["radius"] if atmosphere == "dark" else 1.0)
		var d2 := point.distance_squared_to(l["pos"])
		if d2 < r * r:
			total += float(l["brit"]) * 512.0 * (1.0 - d2 / (r * r))
	if lantern:   # the player's light at the eye, 72 units above the feet (as _push; was 95); counted in every atmosphere
		total += PLAYER_BRIT * 512.0 * (1.0 - 72.0 * 72.0 / float(PLAYER_R * PLAYER_R))
	return shade_level(int(minf(total, CAP)))


## Shadow (stealth.gd): the level's own ambient for the zone in use (under water too), never the Dark atmosphere's, so
## every machine and LIGHTING mode measures the same darkness.
func stealth_ambient() -> int:
	return ambient


## Shadow (stealth.gd): the lights reaching `point` (units) as [[pos (units), radius, brit], ...]: the zone's lights
## unflickered (none under water, code 0x3DAD4), every remote lantern and flag light (group "net_lantern"), and the
## local player's lantern at the eye when lit (whatever the atmosphere) unless `skip` is that player (it passes its
## own).
func stealth_lights(point: Vector3, skip: Node = null) -> Array:
	var out: Array = []
	if not underwater:
		for l: Dictionary in zone_lights:
			var r := float(l["r"])
			if point.distance_squared_to(l["pos"]) < r * r:
				out.append([l["pos"], r, l["brit"]])
	if is_inside_tree() and not underwater:
		for n: Node3D in get_tree().get_nodes_in_group("net_lantern"):
			var at: Vector3 = (n.global_position + Vector3(0, float(n.get_meta("light_up", REMOTE_UP)), 0)) * 100.0
			out.append([at, float(n.get_meta("light_r", REMOTE_R)), int(n.get_meta("light_brit", REMOTE_BRIT))])
	if player != null and is_instance_valid(player) and player != skip and player.get("lantern") == true \
			and not underwater and not bool(player.get("dead")):
		out.append([(player.global_position + Vector3(0, PC.EYE_HEIGHT, 0)) * 100.0, float(PLAYER_R), PLAYER_BRIT])
	return out


## Haze row for a view depth (units): 31 (clear) up to the fog start, down to 1 at the far distance (code).
static func fog_row(z: float, start: int, far_units: int) -> int:
	if z <= start:
		return 31
	return clampi(int((3968.0 - 3840.0 * (z - start) / float(far_units - start)) / 128.0), 1, 31)


static func flicker_table() -> Array:
	if _p.is_empty():
		var sd := 1
		for i in 256:
			sd = (sd * 0x41C64E6D + 0x3039) & 0xFFFFFFFF   # code: Watcom rand, srand(1)
			_p.append(((sd >> 16) & 0x7FFF) & 0xFF)
	return _p


## The flickering radius (code, 0x55858 as shipped: a stepped random value, new every 80 ms).
static func flicker_radius(radius: int, x: int, z: int, t_ms: int) -> int:
	var p := flicker_table()
	var n: int = p[((((x ^ z) >> 8) + int(p[(t_ms / 80) & 0xFF])) & 0xFF)]
	return (radius * (256 - (n >> 4))) >> 8


func setup(level_root: Node3D, meta: Dictionary) -> void:
	modkit = int(meta.get("modkit", 0)) > 0
	var lit: Dictionary = meta.get("lighting", {})
	ambient = int(lit.get("ambient", CAP))
	fog_start = int(lit.get("fog_start", 999488))
	far = int(lit.get("far", 1000000))
	_measure_ground(level_root)
	var flames := _flame_points(level_root, meta)
	var flat_flames := _flame_flats(meta)
	for l: Dictionary in meta.get("lights", []):
		var p: Array = l["pos"]
		var pos := Vector3(p[0], p[1], p[2]) * 100.0
		var at_flame := false
		for f: Vector3 in flames:
			at_flame = at_flame or f.distance_to(pos / 100.0) <= FLAME_NEAR
		var colour := FLAME_WARM if at_flame else Color.WHITE   # modern mode's light colour
		for ff: Dictionary in flat_flames:
			if ff["pos"].distance_to(pos / 100.0) <= FLAME_NEAR:
				colour = ff["colour"]   # a flame flat's light takes the flame's colour
				ff["lit"] = true
		var own := l.get("colour") is Array and (l["colour"] as Array).size() == 3   # a map kit light's colour
		if own:
			colour = Color(float(l["colour"][0]), float(l["colour"][1]), float(l["colour"][2]))
		lights.append({"pos": pos, "r": clampi(int(l["radius"]), 16, 1024), "brit": int(l["brightness"]),
			"gx": int(round(pos.x)), "gz": int(round(-pos.z)),   # game x, z for the flicker hash
			"zone": str(l.get("zone", "")), "flicker": at_flame or bool(l.get("flicker", false)), "colour": colour,
			"own_colour": own, "no_shadow": bool(l.get("no_shadow", false))})
	for ff: Dictionary in flat_flames:   # a flame flat with no light of its own gets one (modern mode only)
		if not ff["lit"]:
			flame_sources.append({"pos": ff["pos"], "colour": ff["colour"], "zone": ff["zone"], "source": "flame_flat"})
	set_light_zone("")
	_tex = ImageTexture.create_from_image(_img)
	_haze_name = str(lit.get("haze", "555"))
	_globals(_haze_name)
	_apply_materials(level_root, meta.get("materials", {}))
	_build_flats(meta.get("flats", []))
	add_to_group("level_lighting")
	_push()


## Decorative flats (everything but markers), drawn as the original does (sprite shader).
func _build_flats(list: Array) -> void:
	var dir := Data.levels_dir().path_join("flats")
	var mats := {}
	for f: Dictionary in list:
		var file := str(f.get("file", "")).to_lower()
		if file in MARKERS or f.get("pos") == null:
			continue
		var nm := file.to_upper()
		if not mats.has(nm):
			var shade: Variant = Data.read_json(dir.path_join(nm + ".shade.json"))
			var idx := Data.load_png(dir.path_join(nm + ".idx.png"))
			var lut := Data.load_png(dir.path_join(nm + ".lut.png"))
			if not (shade is Dictionary) or idx == null or lut == null:
				mats[nm] = null
			else:
				var sm := ShaderMaterial.new()
				sm.shader = SPRITE_SHADER
				sm.set_shader_parameter("idx_tex", idx)
				sm.set_shader_parameter("lut_tex", lut)
				sm.set_shader_parameter("frames", int(shade["frames"]))
				sm.set_shader_parameter("frame_ms", float(shade["frame_ms"]))
				sm.set_shader_parameter("masked", bool(shade["masked"]))
				sm.set_shader_parameter("self_lit", FLAT_SELF_LIT if _is_flame_flat(file) else 0.0)   # modern shader only
				sprite_materials.append(sm)
				var s := float(shade.get("scale_word", 256)) / 256.0   # code: world size = pixels x word/256
				mats[nm] = [sm, Vector2(float(shade["width"]) * s, float(shade["height"]) * s) / 100.0]
		if mats[nm] == null:
			continue
		var q := QuadMesh.new()
		q.size = mats[nm][1]
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.material_override = mats[nm][0]
		mi.set_meta("file", file)
		mi.set_meta("flat_id", int(f.get("id", -1)))   # a named talker flat's sprite (object_talker.gd)
		if f.has("zone"):
			mi.set_meta("zone", str(f["zone"]))   # an interior's flat (interiors.gd shows it only inside)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if flat_casts_shadow(file) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = q.size.x   # turned in the shader: its flat box mustn't cull it at the screen edge
		var p: Array = f["pos"]
		mi.position = Vector3(p[0], p[1], p[2])   # code: centred on POSI
		add_child(mi)
		flats.append(mi)


## Brightness for a sprite drawn without its own light tables (monsters, for now): the shade level at its centre / 31
## (assumed: the sprite tables darken roughly linearly), times the haze row / 31 by camera depth (a black haze
## approximation). The view depth (m) beyond which figures aren't drawn: the far distance
## with the original fog (as every polygon in the original), 0 = no cut (the modern fog fades them out instead).
func sprite_far_cut() -> float:
	return effective_far() / 100.0 if original_fog else 0.0


## With the original fog nothing shows past the far distance, so what the level's shaders don't draw
## follows here: a sigil's halo (group "far_fade") fades with the haze; blood, sparkles and spells are cut.
func _fade_sprites() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return
	for h: Node in get_tree().get_nodes_in_group("far_fade"):
		_alpha(h as SpriteBase3D, float(h.get_meta("alpha", 1.0)) * far_fade(cam, (h as Node3D).global_position))
	for e: Node in get_tree().get_nodes_in_group("effect") + get_tree().get_nodes_in_group("spell_projectile"):
		var sp: Variant = e if e is SpriteBase3D else e.get("_sprite")
		if sp is SpriteBase3D:
			_alpha(sp, ceilf(far_fade(cam, (e as Node3D).global_position)))


static func _alpha(sp: SpriteBase3D, a: float) -> void:
	if not is_equal_approx(sp.modulate.a, a):
		sp.modulate.a = a


## How much of a thing at `pos_m` the original fog leaves: 1 clear, 0 at and past the far distance (1 = modern fog).
func far_fade(cam: Camera3D, pos_m: Vector3) -> float:
	if not original_fog:
		return 1.0
	var z := -(cam.global_transform.affine_inverse() * pos_m).z * 100.0
	return 0.0 if z >= effective_far() else float(fog_row(z, effective_fog_start(), effective_far())) / 31.0


## The faces without a texture (slivers and undersides of a few models) keep their plain material: it fades out over
## the same distances.
var _plain: Array[BaseMaterial3D] = []


func _plain_face(m: BaseMaterial3D) -> void:
	if m != null and not _plain.has(m):
		_plain.append(m)
		_cut_plain(m)


func _cut_plain(m: BaseMaterial3D) -> void:
	m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER if original_fog else BaseMaterial3D.DISTANCE_FADE_DISABLED
	m.distance_fade_min_distance = effective_far() / 100.0   # min past max: gone from min on
	m.distance_fade_max_distance = effective_fog_start() / 100.0


func sprite_tint(pos_m: Vector3) -> Color:
	if mode == "modern":
		return Color.WHITE   # lit by Godot's lights instead (the sprite is shaded)
	var level := shade_level(light_total(pos_m * 100.0, _live, int(effective_ambient())))
	var f := float(level) / 31.0
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		var z := -(cam.global_transform.affine_inverse() * pos_m).z * 100.0
		f *= float(fog_row(z, effective_fog_start(), effective_far())) / 31.0
	return Color(f, f, f)


func _globals(haze: String) -> void:
	var haze_img := Image.load_from_file(Data.levels_dir().path_join("haze_%s.png" % haze))
	if haze_img == null or haze_img.is_empty():   # missing table: no fog rather than black
		haze_img = Image.create(32, 32, false, Image.FORMAT_RGB8)
		for r in 32:
			for i in 32:
				haze_img.set_pixel(i, r, Color8(i * 255 / 31, i * 255 / 31, i * 255 / 31))
	if haze == Water.UNDER_HAZE and Water.tint.a > 0.0:
		haze_img = tint_haze(haze_img, Water.tint)   # under a map's coloured water (blood) its haze is that colour
	_haze_img = haze_img
	var haze_tex: Texture2D = ImageTexture.create_from_image(haze_img)
	var defs := {"bs_lights": [RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _tex],
		"bs_light_count": [RenderingServer.GLOBAL_VAR_TYPE_INT, 0],
		"bs_ambient": [RenderingServer.GLOBAL_VAR_TYPE_FLOAT, float(ambient)],
		"bs_fog_start": [RenderingServer.GLOBAL_VAR_TYPE_FLOAT, float(fog_start)],
		"bs_far": [RenderingServer.GLOBAL_VAR_TYPE_FLOAT, float(far)],
		"bs_haze": [RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, haze_tex],
		"bs_time_ms": [RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0],
		"bs_glows": [RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _glow_tex],
		"bs_glow_count": [RenderingServer.GLOBAL_VAR_TYPE_INT, 0],
		"bs_original_fog": [RenderingServer.GLOBAL_VAR_TYPE_INT, 1 if original_fog else 0],
		"bs_ground_low": [RenderingServer.GLOBAL_VAR_TYPE_FLOAT, ground_low],
		"bs_ground_band": [RenderingServer.GLOBAL_VAR_TYPE_FLOAT, ground_band]}
	for k: String in defs:
		if _globals_added:
			RenderingServer.global_shader_parameter_set(k, defs[k][1])
		else:
			RenderingServer.global_shader_parameter_add(k, defs[k][0], defs[k][1])
	_globals_added = true
	preload("res://scripts/display.gd").set_smooth(preload("res://scripts/settings.gd").smooth_textures())


func _apply_materials(level_root: Node3D, mats: Dictionary) -> void:
	var made := {}   # StandardMaterial3D -> ShaderMaterial
	var faces := []  # [MeshInstance3D, surface, flame colour] for flame-textured surfaces
	var glow_faces := {}   # texture -> the same, for energy-type surfaces
	var lamp_faces := {}   # texture -> the same, for light-looking textures (LIGHT_TEXTURES)
	var dir := Data.levels_dir().path_join("textures")
	for mi: MeshInstance3D in level_root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var src_mesh: Mesh = mi.mesh
		for k in src_mesh.get_surface_count():
			var src := src_mesh.surface_get_material(k) as BaseMaterial3D
			if src == null or src.albedo_texture == null:
				_plain_face(src)
				continue
			var info: Dictionary = mats.get(String(src.resource_name), {})
			if info.is_empty():
				continue
			if not made.has(src):
				made[src] = _make_material(src, str(info["bsi"]), dir)
				if made[src] != null:
					shader_materials.append(made[src])
			if made[src] != null:
				mi.set_surface_override_material(k, made[src])
				if made[src].has_meta("flame_colour"):
					faces.append([mi, k, made[src].get_meta("flame_colour")])
				if made[src].has_meta("lamp_colour"):
					var lk: String = made[src].get_meta("bsi")
					if not lamp_faces.has(lk):
						lamp_faces[lk] = []
					lamp_faces[lk].append([mi, k, made[src].get_meta("lamp_colour")])
				if made[src].has_meta("glow_colour"):
					var key: String = made[src].get_meta("bsi")
					if not glow_faces.has(key):
						glow_faces[key] = []
					glow_faces[key].append([mi, k, made[src].get_meta("glow_colour")])
	_flame_faces(level_root, faces)
	for key: String in glow_faces:   # a share each, so a big lava floor can't take every light
		var first := flame_sources.size()
		_flame_faces(level_root, glow_faces[key], "glow_face", GLOW_FACE_MERGE,
			MAX_LAVA_LIGHTS if key.begins_with("LAVA") else MAX_GLOW_LIGHTS)
		for i in range(first, flame_sources.size()):
			flame_sources[i]["lava"] = key.begins_with("LAVA")
	for key: String in lamp_faces:
		_flame_faces(level_root, lamp_faces[key], "light_face", LIGHT_FACE_MERGE, MAX_LIGHT_FACE_LIGHTS)


## Light a model added at run time (a world item) like the level's own objects; returns the surfaces lit.
## `mats` maps its glTF material names to textures ({bsi}), `dir` holds their shading data. The materials are
## shared per texture and join shader_materials, so they follow the lighting mode (current and later
## switches). Unlike the level's surfaces they add no light sources of their own (flame / glow / lamp faces).
func light_model(root: Node3D, mats: Dictionary, dir: String) -> int:
	var lit := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for k in mi.mesh.get_surface_count() if mi.mesh else 0:
			var src := mi.mesh.surface_get_material(k) as BaseMaterial3D
			if src == null or src.albedo_texture == null:
				_plain_face(src)
				continue
			var info: Variant = mats.get(String(src.resource_name))
			if not (info is Dictionary):
				continue
			var key := dir.path_join(str(info["bsi"]))
			if not _model_mats.has(key):
				var sm := _make_material(src, str(info["bsi"]), dir)
				_model_mats[key] = sm
				if sm != null:
					_mode_shader(sm)
					shader_materials.append(sm)
			if _model_mats[key] != null:
				mi.set_surface_override_material(k, _model_mats[key])
				lit += 1
	return lit


## Put texture `bsi` (its shading data in the level textures) on surface `k` of `mi`, made like the level's own
## surfaces and following the lighting mode (an item panel's stages, code 0x3E4C7 / 0x3E448). Materials are shared per
## texture. False (nothing changed) when the texture's data is missing (older converted data).
var _swapped := {}


func retexture(mi: MeshInstance3D, k: int, bsi: String) -> bool:
	if mi == null or mi.mesh == null or k >= mi.mesh.get_surface_count():
		return false
	var key := bsi.to_upper()
	if not _swapped.has(key):
		var src := mi.mesh.surface_get_material(k) as BaseMaterial3D
		var sm := _make_material(src if src != null else StandardMaterial3D.new(), key, Data.levels_dir().path_join("textures"))
		if sm != null:
			_mode_shader(sm)
			sm.set_shader_parameter("textured", _textured)
			shader_materials.append(sm)
		_swapped[key] = sm
	if _swapped[key] == null:
		return false
	mi.set_surface_override_material(k, _swapped[key])
	return true


## Colour a run-time item model (light_model done) for `item` (item_tint.gd): each surface whose texture ItemTint
## colours gets a copy of its shared material with the shader's tint set (copies shared per material and colour, and
## following the lighting mode); the others go back to the shared one. Returns how many surfaces were coloured.
var _tinted := {}


## The first-person weapon's copy of a lighting material `sm`, with the shader's in_front on (drawn over anything
## nearer than its blade); one per material, following the lighting mode like the rest.
var _front := {}


func front_material(sm: ShaderMaterial) -> ShaderMaterial:
	if bool(sm.get_meta("in_front", false)):
		return sm
	if not _front.has(sm.get_instance_id()):
		var f := sm.duplicate() as ShaderMaterial
		f.set_meta("in_front", true)
		f.set_shader_parameter("in_front", true)
		_front[sm.get_instance_id()] = f
		shader_materials.append(f)
	return _front[sm.get_instance_id()]


func tint_model(root: Node, item: Variant) -> int:
	if root == null or not (item is Dictionary):
		return 0
	var n := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for k in mi.mesh.get_surface_count() if mi.mesh else 0:
			var cur := mi.get_surface_override_material(k) as ShaderMaterial
			if cur == null:
				continue
			var base: ShaderMaterial = cur.get_meta("tint_base", cur)
			var c: Variant = ItemTint.colour_for(item, str(base.get_meta("bsi", "")))
			if c == null:
				if cur != base:
					mi.set_surface_override_material(k, base)
				continue
			var liquid := int(item.get("type", -1)) == ItemTint.POTION
			var key := "%d|%s|%s" % [base.get_instance_id(), c, liquid]
			if not _tinted.has(key):
				var t := base.duplicate() as ShaderMaterial
				t.set_meta("tint_base", base)
				t.set_shader_parameter("tint", Vector3(c.r, c.g, c.b))
				t.set_shader_parameter("tint_liquid", liquid)
				_tinted[key] = t
				shader_materials.append(t)
			mi.set_surface_override_material(k, _tinted[key])
			n += 1
	return n


## Put a material on the current mode's shader (as set_lighting_mode does for all of them).
func _mode_shader(sm: ShaderMaterial) -> void:
	var modern := mode == "modern"
	sm.shader = sm.get_meta("modern_shader", MODERN_SHADER) if modern else SHADER
	if modern and sm.shader == MODERN_SHADER:
		sm.set_shader_parameter("own_light_scale", OWN_LIGHT_SCALE)


## The original-light material for a level surface `src` textured with `bsi` (shading data in `dir`), or null.
func _make_material(src: BaseMaterial3D, bsi: String, dir: String) -> ShaderMaterial:
	var shade: Variant = Data.read_json(dir.path_join(bsi + ".shade.json"))
	var idx := Data.load_png(dir.path_join(bsi + ".idx.png"))
	var lut := Data.load_png(dir.path_join(bsi + ".lut.png"))
	if src.has_meta("mod_png") and lut != null:
		idx = ModLevel.index_texture(str(src.get_meta("mod_png")), lut)   # 11: a mod's PNG for this texture (R11-19)
	if not (shade is Dictionary) or idx == null or lut == null:
		return null
	var sm := ShaderMaterial.new()
	sm.shader = SHADER
	sm.set_shader_parameter("idx_tex", idx)
	sm.set_shader_parameter("lut_tex", lut)
	sm.set_shader_parameter("frames", 1 if src.has_meta("mod_png") else int(shade["frames"]))
	sm.set_shader_parameter("frame_ms", float(shade["frame_ms"]))
	sm.set_shader_parameter("masked", bool(shade["masked"]))
	sm.set_shader_parameter("textured", true)
	sm.set_shader_parameter("flat_colour", src.albedo_color)   # key 5's placeholder colour
	sm.set_meta("bsi", bsi.to_upper())
	sm.set_shader_parameter("shiny", is_shiny(bsi))
	var glow := _glow_kind(bsi, shade)
	if STARFIELD_TEXTURES.has(bsi.to_upper()):
		sm.set_meta("modern_shader", MODERN_STARFIELD_SHADER)
	elif glow:   # energy-type textures shine, see-through when the original blends them
		sm.set_meta("modern_shader", MODERN_GLOW_SHADER)
		sm.set_shader_parameter("opacity", GLOW_OPACITY if int(shade.get("blend", 0)) != 0 else 1.0)
		sm.set_meta("glow_colour", _texture_colour(bsi, idx, lut))
	var flame := _flame_texture(bsi, idx, lut, shade)
	var lamp := {} if not flame.is_empty() or glow else _light_texture(bsi, idx, lut)
	sm.set_shader_parameter("emissive", not flame.is_empty() or not lamp.is_empty())   # modern shader only
	if not flame.is_empty():
		sm.set_shader_parameter("emission_mask", flame["mask"])
		sm.set_meta("flame_colour", flame["colour"])
	elif not lamp.is_empty():
		sm.set_shader_parameter("emission_mask", lamp["mask"])
		sm.set_meta("lamp_colour", lamp["colour"])
		sm.set_shader_parameter("emission_strength", LAMP_EMISSION)
	return sm


var _textured := true   # the last set_textured (a material made later takes it too)


func set_textured(on: bool) -> void:
	_textured = on
	for sm: ShaderMaterial in shader_materials:
		sm.set_shader_parameter("textured", on)


func _process(delta: float) -> void:
	_clock_ms += delta * 1000.0
	_fade_sprites()
	if mode == "modern":
		_modern_tick(delta)
	else:
		_push()


## In the modern fog, low-lying ground fog so a level's base melts into the haze instead of ending at a visible edge.
## The shader applies it only away from the camera.
const GROUND_BAND := 0.3
var ground_low := 0.0     # units (Godot y x 100)
var ground_band := 0.0


func _measure_ground(level_root: Node3D) -> void:
	var lo := INF
	var hi := -INF
	if level_root:
		for mi: Node in level_root.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			if m.mesh == null:
				continue
			var box: AABB = (m.global_transform if m.is_inside_tree() else _local_to(m, level_root)) * m.get_aabb()
			lo = minf(lo, box.position.y)
			hi = maxf(hi, box.end.y)
	if lo == INF:
		lo = 0.0
		hi = 0.0
	ground_low = lo * 100.0
	ground_band = maxf((hi - lo) * 100.0 * GROUND_BAND, 200.0)


static func _local_to(node: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## A faint blue glow around each live sigil, following its bob (not in the original). Up to MAX_GLOWS points (game
## units) go to the level shader, which adds the tint after the haze.
const MAX_GLOWS := 8
var _glow_img := Image.create(MAX_GLOWS, 1, false, Image.FORMAT_RGBAF)
var _glow_tex := ImageTexture.create_from_image(_glow_img)
var _glows: Array = []


func set_glows(points: Array) -> void:
	_glows = points.slice(0, MAX_GLOWS)
	for i in _glows.size():
		var p: Vector3 = _glows[i]
		_glow_img.set_pixel(i, 0, Color(p.x, p.y, p.z, 1.0))
	_glow_tex.update(_glow_img)
	if _globals_added:
		RenderingServer.global_shader_parameter_set("bs_glow_count", _glows.size())


func glow_points() -> Array:
	return _glows


## Only lights at a flame flicker. The original flickers every light object's radius (kind 7, 0x3DA78); with the
## hard-edged pools that read as all light flickering. A flame is a fire flat (FLAM*, FLMW*) or a fire model (firpit,
## firplac); "at" = within FLAME_NEAR (assumed).
const FLAME_NEAR := 2.5
const FLAME_FLATS := ["flam", "flmw"]
const FLAME_MODELS := ["firpit", "firplac"]


func _flame_points(level_root: Node3D, meta: Dictionary) -> Array:
	var out := []
	for f: Dictionary in meta.get("flats", []):
		var nm := str(f.get("file", "")).to_lower()
		if f.get("pos") is Array and FLAME_FLATS.any(func(p: String) -> bool: return nm.begins_with(p)):
			out.append(Vector3(f["pos"][0], f["pos"][1], f["pos"][2]))
	for o: Dictionary in meta.get("objects", []):
		var model := str(o.get("model", "")).to_lower()
		if FLAME_MODELS.any(func(p: String) -> bool: return model.begins_with(p)) and level_root:
			var n := level_root.find_child(str(o.get("node", "")), true, false) as Node3D
			if n:
				out.append(n.global_position if n.is_inside_tree() else n.position)
	return out


## Light i's radius at time t (ms), with flicker only at flames (and map kit lights with flicker 1).
func light_radius(i: int, t_ms: int) -> int:
	var l: Dictionary = lights[i]
	return flicker_radius(l["r"], l["gx"], l["gz"], t_ms) if l.get("flicker", false) and not steady_flames() else int(l["r"])


## Flame lights hold steady.
static func steady_flames() -> bool:
	return preload("res://scripts/settings.gd").reduced_flashing()


## Write the light list (with flicker, and the player's light at the eye) and the clock to the shaders.
func _push() -> void:
	var t := int(_clock_ms)
	var count := 0
	_live.clear()
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var near: Vector3 = cam.global_position * 100.0 if cam else Vector3.ZERO
	# A remote player's lantern (0x63A39 -> 0x72C1C, BRIT 100, R 256, 60 units up; remote_player.gd), in place of the
	# farthest level lights when the list is full. Single player has none.
	var remote: Array = get_tree().get_nodes_in_group("net_lantern") if is_inside_tree() and not underwater else []
	for l: Dictionary in ([] if underwater else select_lights(zone_lights, near)):   # code (0x3DAD4): none under water
		if count >= MAX_LIGHTS - 1 - remote.size():
			break
		var r: int = flicker_radius(l["r"], l["gx"], l["gz"], t) if l.get("flicker", false) and not steady_flames() else int(l["r"])
		if atmosphere == "dark":
			r = int(r * DARK["radius"])
		_img.set_pixel(count, 0, Color(l["pos"].x, l["pos"].y, l["pos"].z, r))
		_img.set_pixel(count, 1, Color(float(l["brit"]) * 512.0, 0, 0, 0))
		_live.append([l["pos"], float(r), l["brit"]])
		count += 1
	if _player_lit():
		var eye: Vector3 = (player.global_position + Vector3(0, PC.EYE_HEIGHT, 0)) * 100.0
		_img.set_pixel(count, 0, Color(eye.x, eye.y, eye.z, PLAYER_R))
		_img.set_pixel(count, 1, Color(PLAYER_BRIT * 512.0, 0, 0, 0))
		_live.append([eye, float(PLAYER_R), PLAYER_BRIT])
		count += 1
	for n: Node3D in remote:
		if count >= MAX_LIGHTS:
			break
		# A flag's or base's light (0x2417A) carries its own values; a remote lantern the defaults
		var at: Vector3 = (n.global_position + Vector3(0, float(n.get_meta("light_up", REMOTE_UP)), 0)) * 100.0
		var lr := int(n.get_meta("light_r", REMOTE_R))
		var lb := int(n.get_meta("light_brit", REMOTE_BRIT))
		_img.set_pixel(count, 0, Color(at.x, at.y, at.z, lr))
		_img.set_pixel(count, 1, Color(lb * 512.0, 0, 0, 0))
		_live.append([at, float(lr), lb])
		count += 1
	_tex.update(_img)
	light_count = count
	RenderingServer.global_shader_parameter_set("bs_light_count", count)
	RenderingServer.global_shader_parameter_set("bs_time_ms", _clock_ms)


func set_atmosphere(nm: String) -> void:
	atmosphere = nm
	_modern_refresh()
	RenderingServer.global_shader_parameter_set("bs_ambient", effective_ambient())
	RenderingServer.global_shader_parameter_set("bs_fog_start", float(effective_fog_start()))
	RenderingServer.global_shader_parameter_set("bs_far", float(effective_far()))
	for m: BaseMaterial3D in _plain:
		_cut_plain(m)


func effective_ambient() -> float:
	return float(ambient) * (DARK["ambient"] if atmosphere == "dark" else 1.0)


func effective_far() -> int:
	return int(far * _scale() * (DARK["haze"] if atmosphere == "dark" else 1.0))


## The haze starts by 35% of the far distance and builds gently (the shader eases it in), instead of the original's
## clear view until F - 512 and a steep band that reads as a hard line.
const FOG_BAND_START := 0.35


func effective_fog_start() -> int:
	var original := int(fog_start * _scale() * (DARK["haze"] if atmosphere == "dark" else 1.0))
	return original if original_fog else mini(original, int(effective_far() * FOG_BAND_START))


## The original's fog (x 1, clear until F - 512, a steep band, nothing beyond F) or the modern one (
## call: x 2, an early eased haze, nothing cut off).
func set_original_fog(on: bool) -> void:
	original_fog = on
	view_scale = 1 if on else 2
	if _globals_added:
		RenderingServer.global_shader_parameter_set("bs_original_fog", 1 if on else 0)
	set_atmosphere(atmosphere)   # re-sends the distances


func _scale() -> int:
	return 1 if underwater else view_scale


func set_view_scale(k: int) -> void:
	view_scale = clampi(k, 1, 3)
	set_atmosphere(atmosphere)   # re-sends the distances


## An interior's view (code 0x11181, from its door's record): ambient, far distance, haze start and table.
func set_zone(amb: int, far_units: int, fog_units: int, haze: String) -> void:
	set_underwater(false)
	if _base.is_empty():
		_base = {"ambient": ambient, "far": far, "fog_start": fog_start, "haze": _haze_name}
	ambient = amb
	far = far_units
	fog_start = fog_units
	_haze_name = haze
	_globals(haze)
	set_atmosphere(atmosphere)


## Under water (code 0x1109A, by the camera eye; water.gd): haze HAZE.666, far 1024 with the haze from 8, ambient
## 6144, and no level lights or lantern (0x3DAD4, 0x3D2CA). The view above (the level's or the interior's) comes back
## on surfacing. A zone change while under resurfaces first; water_view.gd re-applies the next frame.
const Water := preload("res://scripts/water.gd")
const UNDER_VOL_DENSITY := 0.06     # modern only: per metre, assumed tuned by eye
const UNDER_VOL_EMISSION := 0.35
var underwater := false
var _above := {}


func set_underwater(on: bool) -> void:
	if on == underwater:
		return
	underwater = on
	if on:
		_above = {"ambient": ambient, "far": far, "fog_start": fog_start, "haze": _haze_name}
		ambient = Water.UNDER_AMBIENT
		far = Water.UNDER_FAR
		fog_start = Water.UNDER_FOG
		_haze_name = Water.UNDER_HAZE
	elif not _above.is_empty():
		ambient = int(_above["ambient"])
		far = int(_above["far"])
		fog_start = int(_above["fog_start"])
		_haze_name = str(_above["haze"])
		_above = {}
	_globals(_haze_name)
	set_atmosphere(atmosphere)


## Use only the lights loaded with group `z` ("" = the level's own).
func set_light_zone(z: String) -> void:
	light_zone = z
	zone_lights = lights.filter(func(l: Dictionary) -> bool: return l["zone"] == z)
	_modern_refresh()


## Back to the level's own view.
func restore_zone() -> void:
	set_underwater(false)
	if _base.is_empty():
		return
	ambient = int(_base["ambient"])
	far = int(_base["far"])
	fog_start = int(_base["fog_start"])
	_haze_name = str(_base["haze"])
	_base = {}
	_globals(_haze_name)
	set_atmosphere(atmosphere)


## The haze colour (row 0 of the table): the background beyond the far distance.
## A haze table recoloured as the water surface is (water_surface.gdshader): each entry's grey part stays and its blue
## beyond it is carried by `tint` (normalised to its brightest channel). Alpha 0: the table as it is.
static func tint_haze(img: Image, tint: Color) -> Image:
	if tint.a <= 0.0:
		return img
	var out := img.duplicate() as Image
	var n := maxf(maxf(tint.r, tint.g), maxf(tint.b, 0.001))
	for y in out.get_height():
		for x in out.get_width():
			var c := out.get_pixel(x, y)
			var m := minf(c.r, c.g)
			var e := maxf(c.b - m, 0.0)
			out.set_pixel(x, y, Color(m + e * tint.r / n, m + e * tint.g / n, m + e * tint.b / n))
	return out


func haze_colour() -> Color:
	return _haze_img.get_pixel(31, 0) if _haze_img else Color.BLACK


## Up to 127 level lights, the nearest to `origin` (units) when there are more (assumed: the original picks lights from
## the grid cells near the camera).
static func select_lights(list: Array, origin: Vector3) -> Array:
	if list.size() <= MAX_LIGHTS - 1:
		return list
	var sorted := list.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["pos"].distance_squared_to(origin) < b["pos"].distance_squared_to(origin))
	return sorted.slice(0, MAX_LIGHTS - 1)


# ---------------------------------------------------------------------------------------------------------------
## Modern lighting (not original; Settings.lighting_mode(), F9). The same materials switch to modern_light /
## modern_sprite (lit, the texture's full-bright row as albedo), each level light becomes an OmniLight3D, the
## Environment gives a dim ambient from the level's ambient and Godot's depth fog in the haze colour. The original's
## light loop and haze tables are left alone; switching back restores them.
const MODERN_SHADER := preload("res://shaders/modern_light.gdshader")
const MODERN_SPRITE_SHADER := preload("res://shaders/modern_sprite.gdshader")
const RANGE_MIN := 1.0          # m: range = RADI / 100 (the original's light reach), clamped
const RANGE_MAX := 12.0
## Energy: BRIT x 512 is the original's light at the centre, 16128 (BRIT 31.5) full bright; energy 1 lights a
## surface facing the light to its full-bright colour. So energy = BRIT / 31.5 x ENERGY_SCALE, capped. The
## original's pools saturate over most of their radius (BRIT 100 is full bright out to 0.8 R), so bright lights
## keep energy above 1 and there is no distance falloff beyond Godot's range window (ATTENUATION 0).
const ENERGY_SCALE := 1.0
const ENERGY_MIN := 0.15
const ENERGY_MAX := 4.0
const ATTENUATION := 0.0        # Godot's distance falloff exponent within the range (0 = the window only)
const AMBIENT_SCALE := 0.25     # ambient energy = level ambient / CAP x this ("moodier"; was 0.45)
const AMBIENT_MIN := 0.005     # (was 0.02: it floored L1 at its old value, and the Dark atmosphere above it)
## : "the default bright lights everywhere a little moodier". Deeper darks between the light pools, not a uniformly
## dimmer level: plain white level lights become dimmer, warm lamplight (flames, glows, lava, lamp textures, the
## lantern and the bloom keep their brightness), faces' own light emits less, and a filmic tonemap rolls the highlights
## off so flames and glows still stand out. Guesses tuned by eye.
const LAMP_SCALE := 0.75
const LAMPLIGHT := Color(1.0, 0.92, 0.82)
const OWN_LIGHT_SCALE := 0.6    # modern_light.gdshader own_light_scale (was 1.0)
const TONEMAP := Environment.TONE_MAPPER_FILMIC   # ACES washed the lava and the beam out to white
const TONEMAP_EXPOSURE := 1.0
const TONEMAP_WHITE := 4.0
const SUN_FROM := 0.5           # outdoors (zone "", ambient >= half the cap) a soft sun ...
const SUN_SCALE := 0.9          # ... energy = ambient share x this
const SHADOW_LIGHTS := 10       # only the nearest lights cast shadows (10, was 6)
static var shadow_lights := SHADOW_LIGHTS   # perf runs try fewer
static var omni_dual := false               # perf runs: two-pass (dual paraboloid) point shadows, not six
static var sun_shadow := true               # perf runs: the sun without a shadow
static var ignore_no_shadow := false        # perf runs: the map's shadows 0 lights cast shadows anyway
static var max_shadow_range := INF          # perf runs: lights reaching farther (m) cast no shadow
const SHADOW_EVERY := 0.25      # s between shadow re-picks
const FLICKER_DEPTH := 0.4
const FLAME_WARM := Color(1.0, 0.8, 0.58)   # a fire model's light (no flame flat to take a colour from)
const FADE_BEGIN := 45.0        # m: lights fade out beyond this (cheap culling of far lights)
## Flame textures are light sources in modern mode. A flame texture is an animated wall texture whose name starts with
## one of these (FIRE10 is the alcove flames; no other is animated fire).
const FLAME_TEXTURES := ["FIRE"]
const FLAME_FACE_MERGE := 1.3   # m: flame-textured triangles closer than this share one light
const FLAME_FACE_OUT := 0.5     # m: the light sits this far in front of the face
const FLAME_FACE_RANGE := 3.5
const FLAME_FACE_ENERGY := 1.3
## energy-type textures (the energy column, glows, sigil faces, lava) shine at their full-bright colour in modern mode
## (modern_glow.gdshader, unlit) and light their surroundings softly. Animated textures whose names start with these;
## see-through (GLOW_OPACITY) when the original blends them (BHDR blend table != 0: ENERGY), else solid.
const GLOW_TEXTURES := ["ENERGY", "GLOW", "SIGL", "LAVA", "MGIC"]
const GLOW_OPACITY := 0.7
const GLOW_FACE_MERGE := 3.0    # m: wider than the flames (a column or a lava floor is one big surface)
const GLOW_FACE_RANGE := 9.0   # the energy column lights its whole room
const GLOW_FACE_ENERGY := 0.3   # the beam room much darker (a faint tint only)
const LAVA_FACE_ENERGY := 0.7   # lava lights the walls near it warmly; the room above stays dark
const LAVA_FACE_RANGE := 4.5
const MAX_GLOW_LIGHTS := 12     # per texture, the largest surfaces first
const LAMP_EMISSION := 0.6     # light-looking textures glow gently, under the bloom (flames keep 1.4)
const MAX_LAVA_LIGHTS := 96     # lava lights its whole length (no shadows, so cheap; faded beyond FADE_BEGIN)
const MODERN_GLOW_SHADER := preload("res://shaders/modern_glow.gdshader")
const MODERN_STARFIELD_SHADER := preload("res://shaders/modern_starfield.gdshader")
## Modern default; not original: starfield textures drawn as a distant sky in modern lighting
const STARFIELD_TEXTURES: Array = ["VIEW02"]
## Static textures that look like light sources (lit windows, lamps, glowing grilles, orbs, fires) glow in modern mode
## on their glowing pixels only and light the room in that colour. Name (or name prefix) -> [minimum brightness,
## minimum saturation] of a glowing pixel's full-bright colour (0-1), so the bars, frames and stone around stay
## normally lit. Tune or veto entries here. Vetoed by the: CORR03, GRIL00, VOLC01, TPORT1-4, WIND4, L6WIN.
const LIGHT_TEXTURES := {
	"1HWALL": [0.55, 0.6],   # barred window, red glow behind the bars (L1)
	"HEDZ12": [0.85, 0.6],   # wall strip with a red lamp slot at top and bottom
	"HEDZ14": [0.85, 0.6],   # wall with a red-orange lamp slot (L1)
	"CELL05": [0.85, 0.6],   # amber wall lamp behind bars
	"ALTA01": [0.85, 0.1],   # cyan glowing orb set in stone
	"ALTA04": [0.85, 0.1],   # yellow glowing orb set in stone
	"ALTA02": [0.85, 0.1],   # the play 2 device's other stages (cyan turning yellow) glow like its first and
	"ALTA03": [0.85, 0.1],   # fourth
	"ALTA05": [0.85, 0.1],
	"GRAT00": [0.55, 0.6],   # green light through a barred grate
	"GRAT99": [0.55, 0.6],   # green-lit lattice grille
	"CORR48": [0.55, 0.6],   # red-lit lattice grille
	"WIND2": [0.55, 0.6],    # orange stained-glass window
	"FPIT02": [0.55, 0.6],   # fire pit, glowing
	"FIRPIT": [0.55, 0.6],   # glowing embers
	"SMTH05": [0.55, 0.6],   # forge fire
	"SEWR01": [0.55, 0.6],   # green glowing outlet
}
## Every stained-glass window glows and lights the room in its own colour. Thresholds per glass, checked on each
## texture's full-bright pixels so the black lead and the frame stay below them. WIND1: pale green leaves (its dark
## lower panes stay unlit), WIND2: orange, WIND3: blue-violet figure, WIND4: green. On a modkit map no stained-glass
## window (WIND*) is a light texture, the orange WIND2 included; the map's own light entities light them. The original
## levels keep LIGHT_TEXTURES.
const MODKIT_DARK_TEXTURES := ["WIND"]
const LIGHT_FACE_MERGE := 2.5   # m: about one light per two windows
const LIGHT_FACE_RANGE := 3.5
const LIGHT_FACE_ENERGY := 1.0
const MAX_LIGHT_FACE_LIGHTS := 32   # per texture (L1 has four rooms of barred windows)
const FLAT_SELF_LIT := 1.2      # a flame flat's glow (modern sprite shader)
const SIGIL_LIGHT := {"colour": Color(0.35, 0.55, 1.0), "energy": 0.5, "range": 1.5}   # sigils.gd

var mode := "original"
var modkit := false   # a modkit map (the level JSON's "modkit"): MODKIT_DARK_TEXTURES are never light textures
var env: Environment = null     # the level's Environment (level_viewer.gd); null in some tests
var sprite_materials: Array = []   # the flats' ShaderMaterials
var godot_lights: Array = []    # modern mode's OmniLight3Ds (meta: index / source, zone, flicker, base_energy, seed)
var flame_sources: Array = []   # [{pos (m), colour, zone, source, normal?}] extra flame lights (modern only)
var player_light: OmniLight3D = null
var sun: DirectionalLight3D = null
var _modern_root: Node3D = null
var _env_saved := {}
var _shadow_clock := 0.0
static var _flame_cache := {}    # texture name -> {mask, colour} ({} = not a flame)


static func light_range_m(radius: int) -> float:
	return clampf(float(radius) / 100.0, RANGE_MIN, RANGE_MAX)


static func light_energy(brit: int) -> float:
	return clampf(float(brit) / 31.5 * ENERGY_SCALE, ENERGY_MIN, ENERGY_MAX)


## A plain white level light (not at a flame, no colour of its own): modern mode draws it as dimmer, warm
## lamplight (LAMP_SCALE).
static func is_lamp(l: Dictionary) -> bool:
	return not bool(l.get("flicker", false)) and not bool(l.get("own_colour", false)) \
		and Color(l.get("colour", Color.WHITE)) == Color.WHITE


## A flame light's energy at t (ms): a gentle, smooth flicker, at most FLICKER_DEPTH below base.
static func flicker_energy(base: float, seed_v: int, t_ms: float) -> float:
	var s := float(seed_v % 997)
	# smooth noise: slower surges, a flutter on top, and fast crackle; occasional deeper gusts
	var sd := int(s)
	var n := 0.45 * _noise(t_ms * 0.0045, sd) + 0.35 * _noise(t_ms * 0.012, sd + 101) + 0.2 * _noise(t_ms * 0.024, sd + 211)
	n = (n - 0.5) * 2.6 + 0.5   # stretch: summed smooth noise sits near the middle
	n += 0.35 * maxf(0.0, _noise(t_ms * 0.0011, sd + 307) - 0.65) / 0.35
	return base * (1.0 - FLICKER_DEPTH * clampf(n, 0.0, 1.0))


func modern_ambient() -> float:
	return maxf(effective_ambient() / float(CAP) * AMBIENT_SCALE, AMBIENT_MIN)


## The player's light shows while walking with the lantern on (code 0x3D2E3: player +0x227 flag 0x04; the original
## also drops it under water, 0x16C048 / 0x3D2CA: underwater) and not in the Dark atmosphere (opt-in).
func _player_lit() -> bool:
	return atmosphere != "dark" and not underwater and player != null and is_instance_valid(player) and player.is_physics_processing() \
		and player.get("lantern") != false


func player_light_on() -> bool:
	return player_light != null and player_light.visible


static func _is_flame_flat(file: String) -> bool:
	return FLAME_FLATS.any(func(p: String) -> bool: return file.to_lower().begins_with(p))


## Flame flats: [{pos (m), colour, zone, lit}].
func _flame_flats(meta: Dictionary) -> Array:
	var out := []
	var dir := Data.levels_dir().path_join("flats")
	for f: Dictionary in meta.get("flats", []):
		var file := str(f.get("file", "")).to_upper()
		if not (f.get("pos") is Array) or not _is_flame_flat(file):
			continue
		if not _flame_cache.has("flat:" + file):
			var idx := Data.load_png(dir.path_join(file + ".idx.png"))
			var lut := Data.load_png(dir.path_join(file + ".lut.png"))
			_flame_cache["flat:" + file] = _average_colour(idx.get_image(), lut.get_image(), null) if idx and lut else FLAME_WARM
		out.append({"pos": Vector3(f["pos"][0], f["pos"][1], f["pos"][2]), "colour": _flame_cache["flat:" + file],
			"zone": str(f.get("zone", "")), "lit": false})
	return out


## A flame texture's emission mask (the pixels that change between frames: the moving flame, never the stone
## around it) and its flame's average colour; {} when `bsi` isn't a flame texture. Computed once per texture.
func _flame_texture(bsi: String, idx: Texture2D, lut: Texture2D, shade: Dictionary) -> Dictionary:
	var nm := bsi.to_upper()
	if _flame_cache.has(nm):
		return _flame_cache[nm]
	var res := {}
	var frames := int(shade.get("frames", 1))
	if frames > 1 and FLAME_TEXTURES.any(func(p: String) -> bool: return nm.begins_with(p)):
		var img := idx.get_image()
		if img.is_compressed():
			img.decompress()
		var w := img.get_width()
		var h := img.get_height() / frames
		var mask := Image.create(w, h, false, Image.FORMAT_L8)
		for y in h:
			for x in w:
				var first := img.get_pixel(x, y).r
				var moves := false
				for f in range(1, frames):
					if img.get_pixel(x, y + f * h).r != first:
						moves = true
						break
				mask.set_pixel(x, y, Color.WHITE if moves else Color.BLACK)
		res = {"mask": ImageTexture.create_from_image(mask), "colour": _average_colour(img, lut.get_image(), mask)}
	_flame_cache[nm] = res
	return res


## A light-looking texture's emission mask (its bright, saturated pixels by LIGHT_TEXTURES' rule; the first
## frame's) and the average colour of those pixels; {} when it isn't listed. Computed once per texture.
func _light_texture(bsi: String, idx: Texture2D, lut: Texture2D) -> Dictionary:
	var nm := bsi.to_upper()
	var rule: Variant = light_rule(nm, modkit)
	if rule == null:
		return {}
	var key := "light:%s:%s" % [nm, rule]
	if _flame_cache.has(key):
		return _flame_cache[key]
	var img := idx.get_image()
	if img.is_compressed():
		img.decompress()
	var pal := lut.get_image()
	var shade: Variant = Data.read_json(Data.levels_dir().path_join("textures").path_join(bsi + ".shade.json"))
	var h: int = int(shade["height"]) if shade is Dictionary else img.get_height()
	var mask := Image.create(img.get_width(), h, false, Image.FORMAT_L8)
	for y in h:
		for x in img.get_width():
			var c := pal.get_pixel(int(round(img.get_pixel(x, y).r * 255.0)) / 2, 31)
			mask.set_pixel(x, y, Color.WHITE if light_pixel(c, rule[0], rule[1]) else Color.BLACK)
	var res := {"mask": ImageTexture.create_from_image(mask), "colour": _average_colour(img.get_region(Rect2i(0, 0, img.get_width(), h)), pal, mask)}
	_flame_cache[key] = res
	return res


## A texture's light rule ([brightness, saturation]) from LIGHT_TEXTURES (none for MODKIT_DARK_TEXTURES on a modkit
## map); null when the texture isn't light-looking there.
static func light_rule(nm: String, on_modkit: bool) -> Variant:
	if on_modkit and MODKIT_DARK_TEXTURES.any(func(k: String) -> bool: return nm.to_upper().begins_with(k)):
		return null
	var rule: Variant = null
	for k: String in LIGHT_TEXTURES:
		if nm.to_upper().begins_with(k):
			rule = LIGHT_TEXTURES[k]
	return rule


## A glowing pixel by LIGHT_TEXTURES' rule: brightest channel >= v and saturation >= s.
static func light_pixel(c: Color, v: float, s: float) -> bool:
	var mx := maxf(c.r, maxf(c.g, c.b))
	var mn := minf(c.r, minf(c.g, c.b))
	return mx >= v and (mx - mn) / maxf(mx, 0.000001) >= s


static func _glow_kind(bsi: String, shade: Dictionary) -> bool:
	var nm := bsi.to_upper()
	return int(shade.get("frames", 1)) > 1 and GLOW_TEXTURES.any(func(p: String) -> bool: return nm.begins_with(p))


## A texture's average full-bright colour (all frames), cached.
func _texture_colour(bsi: String, idx: Texture2D, lut: Texture2D) -> Color:
	var key := "colour:" + bsi.to_upper()
	if not _flame_cache.has(key):
		_flame_cache[key] = _average_colour(idx.get_image(), lut.get_image(), null)
	return _flame_cache[key]


## The average full-bright colour of an indexed image (all frames), weighted by brightness so the dark gaps
## don't grey it, over `mask`'s pixels when given; scaled so its brightest channel is 1.
static func _average_colour(img: Image, lut: Image, mask: Variant) -> Color:
	if img.is_compressed():
		img.decompress()
	var sum := Vector3.ZERO
	var mh: int = (mask as Image).get_height() if mask is Image else 0
	for y in img.get_height():
		for x in img.get_width():
			if mask is Image and (mask as Image).get_pixel(x, y % mh).r < 0.5:
				continue
			var i := int(round(img.get_pixel(x, y).r * 255.0))
			if i == 0:
				continue
			var c := lut.get_pixel(i / 2, 31)
			var v := Vector3(c.r, c.g, c.b)
			sum += v * (v.x + v.y + v.z)
	var m := maxf(sum.x, maxf(sum.y, sum.z))
	return Color(sum.x / m, sum.y / m, sum.z / m) if m > 0.0 else FLAME_WARM


## Flame-textured faces: their triangles, merged by distance into clusters, become flame sources in front of them.
func _flame_faces(level_root: Node3D, faces: Array, source := "flame_face", merge := FLAME_FACE_MERGE, cap := 1000000) -> void:
	var clusters := []   # {sum: Vector3 (area-weighted centre), area, normal, colour, zone}
	for entry: Array in faces:
		var mi: MeshInstance3D = entry[0]
		var arrays := mi.mesh.surface_get_arrays(entry[1])
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: Variant = arrays[Mesh.ARRAY_NORMAL]
		var index: Variant = arrays[Mesh.ARRAY_INDEX]
		var xf: Transform3D = mi.global_transform if mi.is_inside_tree() else _local_to(mi, level_root)
		var zone := _zone_of(mi)
		var ids: PackedInt32Array = index if index is PackedInt32Array and not (index as PackedInt32Array).is_empty() \
			else PackedInt32Array(range(verts.size()))
		for t in range(0, ids.size() - 2, 3):
			var a := xf * verts[ids[t]]
			var b := xf * verts[ids[t + 1]]
			var c := xf * verts[ids[t + 2]]
			var area := (b - a).cross(c - a).length() * 0.5
			if area < 0.0001:
				continue
			var n: Vector3
			if norms is PackedVector3Array and (norms as PackedVector3Array).size() == verts.size():
				var nv: PackedVector3Array = norms
				n = (xf.basis * (nv[ids[t]] + nv[ids[t + 1]] + nv[ids[t + 2]])).normalized()
			else:
				n = (c - a).cross(b - a).normalized()   # Godot's front faces wind clockwise
			var centre := (a + b + c) / 3.0
			var home: Variant = null
			for cl: Dictionary in clusters:
				if cl["zone"] == zone and (cl["sum"] / cl["area"]).distance_to(centre) <= merge:
					home = cl
					break
			if home == null:
				clusters.append({"sum": centre * area, "area": area, "normal": n * area, "colour": entry[2], "zone": zone})
			else:
				home["sum"] += centre * area
				home["area"] += area
				home["normal"] += n * area
	clusters.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["area"] > b["area"])
	for cl: Dictionary in clusters.slice(0, cap):   # the biggest first when capped
		var n: Vector3 = cl["normal"] / cl["area"]   # short when the faces point every way (a column): stays in
		flame_sources.append({"pos": cl["sum"] / cl["area"] + n * FLAME_FACE_OUT, "colour": cl["colour"],
			"zone": cl["zone"], "source": source})


## The interior a node belongs to (interiors.gd marks each room's root with meta "zone"), "" for the level.
static func _zone_of(n: Node) -> String:
	while n != null:
		if n.has_meta("zone"):
			return str(n.get_meta("zone"))
		n = n.get_parent()
	return ""


## Switch between "original" and "modern" live (materials, lights and environment).
func set_lighting_mode(m: String) -> void:
	mode = "modern" if m == "modern" else "original"
	var modern := mode == "modern"
	for sm: ShaderMaterial in shader_materials:
		_mode_shader(sm)
	for sm: ShaderMaterial in sprite_materials:
		sm.shader = MODERN_SPRITE_SHADER if modern else SPRITE_SHADER
	_free_godot_lights()
	if modern:
		_build_godot_lights()
	_modern_refresh()
	if not modern and _globals_added:
		_push()


func _free_godot_lights() -> void:
	if _modern_root:
		remove_child(_modern_root)
		_modern_root.free()
	_modern_root = null
	godot_lights.clear()
	player_light = null
	sun = null


func _omni(pos: Vector3, rng: float, energy: float, colour: Color, flicker: bool, zone: String, sd: int) -> OmniLight3D:
	var o := OmniLight3D.new()
	o.position = pos
	o.omni_range = rng
	o.omni_attenuation = ATTENUATION
	o.light_energy = energy
	o.light_color = colour
	o.light_specular = 0.3
	o.shadow_enabled = false
	o.distance_fade_enabled = true
	o.distance_fade_begin = FADE_BEGIN
	o.distance_fade_length = 10.0
	o.set_meta("base_range", rng)
	o.set_meta("base_energy", energy)
	o.set_meta("flicker", flicker)
	o.set_meta("zone", zone)
	o.set_meta("seed", sd)
	o.set_meta("base_colour", colour)
	o.set_meta("base_pos", pos)
	_modern_root.add_child(o)
	godot_lights.append(o)
	return o


func _build_godot_lights() -> void:
	_modern_root = Node3D.new()
	_modern_root.name = "modern_lights"
	add_child(_modern_root)
	for i in lights.size():
		var l: Dictionary = lights[i]
		var lamp := is_lamp(l)
		var o := _omni(l["pos"] / 100.0, light_range_m(l["r"]), light_energy(l["brit"]) * (LAMP_SCALE if lamp else 1.0),
			LAMPLIGHT if lamp else l.get("colour", Color.WHITE), l["flicker"], l["zone"], int(l["gx"]) ^ int(l["gz"]))
		o.set_meta("index", i)
		o.set_meta("no_shadow", bool(l.get("no_shadow", false)))   # a map kit light with shadows 0
	for k in flame_sources.size():
		var f: Dictionary = flame_sources[k]
		var src: String = f["source"]
		var rng: float = GLOW_FACE_RANGE if src == "glow_face" else LIGHT_FACE_RANGE if src == "light_face" else FLAME_FACE_RANGE
		var en: float = GLOW_FACE_ENERGY if src == "glow_face" else LIGHT_FACE_ENERGY if src == "light_face" else FLAME_FACE_ENERGY
		if f.get("lava", false):
			en = LAVA_FACE_ENERGY
			rng = LAVA_FACE_RANGE
		var o := _omni(f["pos"], rng, en, f["colour"], src.begins_with("flame"), f["zone"], k * 131 + 7)
		o.set_meta("source", f["source"])
		o.set_meta("lava", f.get("lava", false))
	player_light = OmniLight3D.new()   # the original's player light (BRIT 40, R 384 at the eye)
	player_light.name = "player_light"
	player_light.omni_range = light_range_m(PLAYER_R)
	player_light.omni_attenuation = 0.5   # a little softer with distance than the level's lights
	player_light.light_energy = light_energy(PLAYER_BRIT)
	player_light.light_specular = 0.0
	_modern_root.add_child(player_light)
	sun = DirectionalLight3D.new()
	sun.name = "sun"
	sun.rotation_degrees = Vector3(-50.0, 35.0, 0.0)
	sun.shadow_enabled = sun_shadow
	sun.directional_shadow_max_distance = 60.0
	_modern_root.add_child(sun)
	_shadow_clock = 0.0


## Re-apply visibility, ranges, the player light, the sun and the Environment after a zone, atmosphere or fog
## change (no-op in the original mode apart from restoring the Environment).
func _modern_refresh() -> void:
	var modern := mode == "modern"
	var dark := atmosphere == "dark"
	for o: OmniLight3D in godot_lights:
		o.visible = str(o.get_meta("zone")) == light_zone and not underwater   # ambient only under water
		o.omni_range = float(o.get_meta("base_range")) * (DARK["radius"] if dark else 1.0)
	if player_light:
		player_light.visible = _player_lit()
	if sun:
		var share := effective_ambient() / float(CAP)
		sun.visible = light_zone == "" and share >= SUN_FROM and not underwater
		sun.light_energy = share * SUN_SCALE
	if env == null:
		return
	if not modern:
		if not _env_saved.is_empty():
			for k: String in _env_saved:
				env.set(k, _env_saved[k])
			_env_saved = {}
		return
	if _env_saved.is_empty():
		for k: String in ["ambient_light_source", "ambient_light_color", "ambient_light_energy", "fog_enabled",
				"fog_mode", "fog_light_color", "fog_density", "fog_sky_affect", "fog_depth_begin", "fog_depth_end",
				"fog_depth_curve", "fog_height", "fog_height_density", "fog_aerial_perspective",
				"glow_enabled", "glow_hdr_threshold", "glow_intensity", "glow_strength", "glow_bloom", "glow_blend_mode",
				"tonemap_mode", "tonemap_exposure", "tonemap_white", "volumetric_fog_enabled", "volumetric_fog_density",
				"volumetric_fog_albedo", "volumetric_fog_emission", "volumetric_fog_emission_energy", "volumetric_fog_length"]:
			_env_saved[k] = env.get(k)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = modern_ambient()
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = haze_colour()
	env.fog_density = 1.0
	env.fog_sky_affect = fog_sky_affect(env)
	env.fog_aerial_perspective = 0.0
	env.fog_depth_begin = effective_fog_start() / 100.0
	env.fog_depth_end = maxf(fog_end_m(), env.fog_depth_begin + 0.1)
	env.fog_depth_curve = 1.0 if original_fog else 2.0   # modern: eased in like the original-mode shader's t^2
	env.fog_height = (ground_low + ground_band * 0.3) / 100.0   # the ground-fog idea, outdoors only
	# Glowing surfaces (drawn above white by the glow shader) bloom softly; nothing else does
	env.glow_enabled = true
	env.glow_hdr_threshold = 1.05
	env.glow_intensity = GLOW_BLOOM
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.tonemap_mode = TONEMAP   # "moodier" (see LAMP_SCALE)
	env.tonemap_exposure = TONEMAP_EXPOSURE
	env.tonemap_white = TONEMAP_WHITE
	# Under water modern mode adds a volumetric fog in the haze colour (ambient only, as the original)
	env.volumetric_fog_enabled = underwater
	if underwater:
		env.volumetric_fog_albedo = haze_colour()
		env.volumetric_fog_emission = haze_colour()
		env.volumetric_fog_emission_energy = UNDER_VOL_EMISSION
		env.volumetric_fog_density = UNDER_VOL_DENSITY
		env.volumetric_fog_length = Water.UNDER_FAR / 100.0
	env.fog_height_density = HEIGHT_FOG if (not original_fog and light_zone == "" and effective_ambient() / float(CAP) >= SUN_FROM) else 0.0


const GLOW_BLOOM := 0.8


## The sky stays as it is (0); a plain background (no sky, or inside an interior) is fogged (1). It is the haze colour
## already, but left unfogged Godot drew it at 1/255 against the haze's 8/255 on L1, so fully hazed far rooms showed as
## grey silhouettes (L1 bones area). Also set by level_sky.gd.
static func fog_sky_affect(e: Environment) -> float:
	return 0.0 if e.background_mode == Environment.BG_SKY else 1.0


## Design calls: flames cast no shadows; other flats (standing figures) do. Only Godot's lights (modern mode)
## draw shadows, so this changes nothing in the original mode.
static func flat_casts_shadow(file: String) -> bool:
	var f := file.to_lower()
	return not (f.begins_with("flam") or f.begins_with("flmw"))


## Textures that keep a sheen in modern mode (metal, bars and grates, polished marble).
const SHINY_TEXTURES := ["METL", "IRON", "BARS", "GRAT", "MARB"]


static func is_shiny(bsi: String) -> bool:
	var n := bsi.to_upper()
	return SHINY_TEXTURES.any(func(p: String) -> bool: return n.begins_with(p))


## flame-like firelight in modern mode. Irregular smooth noise (fast flutter over slower surges) instead of repeating
## waves; the light reddens as it dims; the light itself wobbles a few cm so shadows and highlights dance (all guesses
## tuned by eye).
const FLICKER_WOBBLE := 0.035
const FLICKER_EMBER := Color(1.0, 0.42, 0.16)


static func _hash01(i: int, sd: int) -> float:
	var h := (i * 374761393 + sd * 668265263) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h & 0xffff) / 65535.0


## Smooth value noise in 0..1 at `t` (in cycles).
static func _noise(t: float, sd: int) -> float:
	var i := int(floor(t))
	var f: float = t - floor(t)
	f = f * f * (3.0 - 2.0 * f)
	return lerpf(_hash01(i, sd), _hash01(i + 1, sd), f)


static func flicker_colour(c: Color, level: float) -> Color:
	var k := clampf((1.0 - level) * 1.2, 0.0, 1.0)
	if c.r >= c.b:   # a warm flame reddens towards embers as it dims
		return c.lerp(Color(FLICKER_EMBER.r * c.r, FLICKER_EMBER.g * c.g, FLICKER_EMBER.b * c.b), k)
	return c.lerp(Color(c.r * 0.6, c.g * 0.75, c.b), k)   # a cool flame deepens in its own colour


static func flicker_offset(sd: int, t_ms: float) -> Vector3:
	var t := t_ms * 0.006   # ~6 Hz wander
	return Vector3(_noise(t, sd + 11) - 0.5, (_noise(t, sd + 23) - 0.5) * 0.5, _noise(t, sd + 37) - 0.5) * 2.0 * FLICKER_WOBBLE


## The ground-fog idea as Godot height fog: off. Godot's height fog thickens near the camera too (the
## original-mode ground fog only builds away from it), which read as a grey wash; kept as a knob.
const HEIGHT_FOG := 0.0
## Godot's depth fog reaches the full haze colour at FOG_END_SCALE x the modern far distance: at x 1 it read
## much thicker than the original-mode haze in side-by-side shots (L5 outdoors); x 2 matches them closely.
const FOG_END_SCALE := 2.0


## Where Godot's depth fog reaches the full haze colour (m).
func fog_end_m() -> float:
	return effective_far() / 100.0 * (1.0 if original_fog else FOG_END_SCALE)


## Pick the SHADOW_LIGHTS visible lights nearest `from` (m) to cast shadows. Returns how many lights changed: only
## those are touched, since switching a light's shadow makes Godot re-render its shadow map (all of them were reset
## four times a second).
func update_shadows(from: Vector3, _forward := Vector3.ZERO) -> int:   # _forward: the camera's view direction
	# a glowing surface lights evenly, so its point lights cast no (hard, streaky) shadows
	var vis: Array = godot_lights.filter(func(o: OmniLight3D) -> bool:
		return o.visible and not (o.get_meta("source", "") in ["glow_face", "light_face"]) and (ignore_no_shadow or not bool(o.get_meta("no_shadow", false))) and o.omni_range <= max_shadow_range)
	var score := {}
	for o: OmniLight3D in vis:
		score[o] = shadow_score(float(o.get_meta("base_energy", o.light_energy)), o.omni_range, o.get_meta("base_pos", o.position), from, _forward)
	vis.sort_custom(func(a: OmniLight3D, b: OmniLight3D) -> bool: return score[a] > score[b])
	# shadows popped as the nearest set changed, so a light joining it fades its shadow in and one leaving
	# fades it out (_fade_shadows); "shadow_want" marks the chosen set
	var changed := 0
	for i in vis.size():
		var want := i < shadow_lights
		var o: OmniLight3D = vis[i]
		if bool(o.get_meta("shadow_want", false)) != want:
			o.set_meta("shadow_want", want)
			changed += 1
			if want and not o.shadow_enabled:
				o.shadow_opacity = 0.0
				o.shadow_enabled = true
				o.omni_shadow_mode = OmniLight3D.SHADOW_DUAL_PARABOLOID if omni_dual else OmniLight3D.SHADOW_CUBE
	for o: OmniLight3D in godot_lights:
		if o.get_meta("shadow_want", false) and not vis.has(o):
			o.set_meta("shadow_want", false)
			changed += 1
	return changed


## Pick: how much a light's shadow matters on screen — brightness x reach over distance, with lights in
## front of the camera counting fully and lights behind it a quarter. With no view direction: nearest first.
static func shadow_score(energy: float, rng: float, pos: Vector3, cam: Vector3, fwd: Vector3) -> float:
	var to := pos - cam
	var d2 := to.length_squared()
	if fwd == Vector3.ZERO:
		return 1.0 / (d2 + 1.0)
	var facing := clampf(fwd.dot(to.normalized()) if d2 > 0.0001 else 1.0, -1.0, 1.0)
	var view := 0.25 + 0.75 * clampf(facing * 0.5 + 0.5, 0.0, 1.0)
	return energy * rng * rng / (d2 + 1.0) * view


const SHADOW_FADE := 0.5   # s for a shadow to fade fully in or out


func _fade_shadows(delta: float) -> void:
	var step := delta / SHADOW_FADE
	for o: OmniLight3D in godot_lights:
		if not o.shadow_enabled:
			continue
		if o.get_meta("shadow_want", false):
			o.shadow_opacity = minf(o.shadow_opacity + step, 1.0)
		else:
			o.shadow_opacity = maxf(o.shadow_opacity - step, 0.0)
			if o.shadow_opacity <= 0.0:
				o.shadow_enabled = false


## The flickering lights with their base values, read once (frame rate: five get_meta calls per light every frame);
## rebuilt when the light list changes.
var _flick: Array = []
var _flick_of: Array = []


func _flickering() -> Array:
	if _flick_of != godot_lights or (not godot_lights.is_empty() and not is_instance_valid(godot_lights[0])):
		_flick_of = godot_lights.duplicate()
		_flick = []
		for o: OmniLight3D in godot_lights:
			if o.get_meta("flicker", false):
				_flick.append([o, float(o.get_meta("base_energy")), int(o.get_meta("seed")), o.get_meta("base_colour"), o.get_meta("base_pos")])
	return _flick


func _modern_tick(delta: float) -> void:
	var steady := steady_flames()
	for f: Array in _flickering():
		var o: OmniLight3D = f[0]
		if not o.visible:
			continue
		var base: float = f[1]
		if steady:
			o.light_energy = base   # FLASHING REDUCED, steady flames
			o.light_color = f[3]
			o.position = f[4]
		else:
			var sd: int = f[2]
			o.light_energy = flicker_energy(base, sd, _clock_ms)
			o.light_color = flicker_colour(f[3], o.light_energy / maxf(base, 0.001))
			o.position = (f[4] as Vector3) + flicker_offset(sd, _clock_ms)
	if player_light:
		var on := _player_lit()
		player_light.visible = on
		if on:
			player_light.position = player.global_position + Vector3(0, PC.EYE_HEIGHT, 0)
	_fade_shadows(delta)
	_shadow_clock -= delta
	if _shadow_clock <= 0.0:
		_shadow_clock = SHADOW_EVERY
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		if cam:
			update_shadows(cam.global_position, -cam.global_basis.z)
	RenderingServer.global_shader_parameter_set("bs_time_ms", _clock_ms)
