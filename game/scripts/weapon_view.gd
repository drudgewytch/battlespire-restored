extends Node3D
## The first-person weapon. Armed: the weapon type's 3D model (build/weapons/<NAME>.glb), moved by the game's
## view-state records (combat.json "view_states"): t = elapsed x 2048 / duration; X = ampX sin(ph0 + t dph/2048) + 200,
## Y ... - 450, Z ... - 100 (tenths of a unit; phases in 2048ths of a turn); rotation = (amount t/2048 + base) & 2047,
## 0 when amount = 0; mode 1 takes the rotation out to amount/2 and back. Bare-handed: the PUNCH0 sprite, on the
## 640x480 layout at its BSI offset, while a punch plays (assumed: hidden when idle). Casting: the CASTnn hand on the
## same layout (spell_caster.gd).

const MODELS := ["EDAGGER", "ELOSWRD", "ELOSWRD", "EBRDSWRD", "ECLAYMO", "EBATAXE", "EWARAXE", "EMACE",
	"EBOW", "EBOW", "EXBOW", "EJAV", "EJAV", "ESTAFF", "ESPEAR"]   # code: table indexed by weapon type
const Settings := preload("res://scripts/settings.gd")
const Items := preload("res://scripts/items.gd")
const TENTH := 0.001   # tenths of a unit -> metres
# measured: rest anchor height relative to the eye, in the body's (unpitched) frame. In the game's terms the player
# position the offset is added to would sit 0.725 m below the eye (offset 45 + 5 units up).
const ANCHOR_Y := -0.225

var combat: RefCounted = null      # player_combat.gd
var lighting: Node = null          # level_lighting.gd (the player's, found when unset): lights the model
var _model_lit := false
var shown_type := -2
var _model: Node3D = null
var _fist_layer := CanvasLayer.new()
var _fist := Sprite2D.new()
var _punch: Array = []
var _fist_tex := {}
var _cast := Sprite2D.new()
const FULLSCREEN_DROP := 100.0   # assumed: the Command Bar's height (cast hand in the Full Screen View)


func _ready() -> void:
	_fist_layer.layer = 4
	add_child(_fist_layer)
	_fist.centered = false
	_fist.visible = false
	_fist_layer.add_child(_fist)
	_cast.centered = false
	_cast.visible = false
	_fist_layer.add_child(_cast)

	_fist_ext.centered = false
	_fist_ext.position = Vector2(FRAME_W, 0)
	_fist.add_child(_fist_ext)
	var hud: Variant = Data.read_json(Data.build_dir.path_join("hud/hud.json"))
	if hud is Dictionary and not hud.get("PUNCH0", []).is_empty():
		var e: Dictionary = hud["PUNCH0"][0]
		_punch = e["frames"]
		_fist.position = Vector2(e["offset"][0], e["offset"][1])


var _model_was_drawn := false
var _last_drawn: Node3D = null


func _process(_delta: float) -> void:
	_pose_and_reset()


## With physics interpolation on, the model is drawn between the
## transforms it had at the last two physics ticks. It was posed only here, so the ticks still held the rest pose it
## kept while hidden, and the first frame it showed again was that rest pose before the raise's lowered start. It is
## now posed at each physics tick too (after the player, its parent, has set the state), and when it comes into view
## its interpolation is reset, so the first frame drawn is the raise's start.
func _physics_process(_delta: float) -> void:
	_pose_and_reset()


func _pose_and_reset() -> void:
	_pose_now()
	var drawn := _model != null and _model.is_visible_in_tree()
	if drawn and (not _model_was_drawn or _model != _last_drawn):   # a new model too (a weapon switch's swap)
		_model.reset_physics_interpolation()
		if _nock:
			_nock.reset_physics_interpolation()
	_model_was_drawn = drawn
	_last_drawn = _model if drawn else null


func _pose_now() -> void:
	if combat == null:
		return
	basis = body_basis()
	if combat.weapon_type != shown_type:
		_show_type(combat.weapon_type)
	_light_model()
	_tint_model()
	if _nock and not (combat.missile != null and combat.missile.is_bow(combat.weapon_type)):
		_nock.visible = false   # the nocked arrow never outlives the bow (bare hands, cast hand)
	_layout_fist()
	if _show_cast():
		_fist.visible = false
		if _model:
			_model.visible = false
		if _nock:
			_nock.visible = false   # the nocked arrow stayed in front of the cast hand
		return
	if _model:
		_model.visible = true
	if combat.weapon_type < 0:
		_fist.visible = combat.punching and not _punch.is_empty()
		if _fist.visible:
			_fist.texture = _fist_texture(_punch[combat.punch_frame()])
			_fist_ext.texture = extension_for(combat.punch_frame())
		return
	_fist.visible = false
	if _model == null:
		return
	if combat.missile != null and combat.missile.is_bow(combat.weapon_type):
		_pose_bow()
		return
	if _nock:
		_nock.visible = false
	var views: Array = combat.tables.get("view_states", [])
	var st: int = combat.state
	if st >= views.size():
		return
	var pose: Array
	if st == 0 and not combat.busy() and not Settings.original_combat_feel():
		# (waves 1-2): the standing idle record's y term (1 x sin over 110 ms) read as a quick bounce; the
		# original floors it (0x1B9FE) to a tenth-unit step, under a pixel at its 640 x 480. Modern: held still.
		pose = pose_for(views[0], 0.0)
		if combat.settle_left > 0.0 and views.size() > 1:
			# walking stopped: from where the walk bob was, eased back to rest (player_combat.gd SETTLE_MS)
			var from := pose_for(views[1], combat.settle_from)
			var k: float = 1.0 - combat.settle_left / combat.SETTLE_MS
			k = k * k * (3.0 - 2.0 * k)
			pose = [(from[0] as Vector3).lerp(pose[0], k), (from[1] as Vector3).lerp(pose[1], k)]
	else:
		pose = pose_for(views[st], combat.state_elapsed(), st == 0)
	_model.position = pose[0]
	_model.rotation = pose[1]
	basis = view_basis()


## The body frame (the camera's look pitch undone). FIELD OF VIEW: with a wider or narrower view than the original's,
## the camera-space x and y are scaled by the ratio of the half-height tangents, so the weapon projects to the same
## place and size on screen as in the original's view (level_viewer.gd sets "fov_original").
func body_basis() -> Basis:
	var cam := get_parent() as Camera3D
	if cam == null:
		return Basis.IDENTITY
	var orig := float(cam.get_meta("fov_original", cam.fov))
	var s := tan(deg_to_rad(cam.fov) / 2.0) / tan(deg_to_rad(orig) / 2.0)
	return Basis.from_scale(Vector3(s, s, 1.0)) * cam.basis.inverse()


## The melee weapon's frame. The original's look up and down moves the picture, not the eye (a pitch change moves the
## view the same 66-72 px at every depth), so its weapon, posed in the body frame, only slides up and down the screen
## with the pitch, its shape unchanged. The port had held it level in the world (body_basis) under the turned camera,
## so looking down showed the blade from above, big and skewed. Here the body frame is sheared, not turned: y + depth x
## tan(pitch), which moves every point by the same f tan(pitch) on screen, as the original's view does. The pitch is
## taken no further than the original's 45 degree clamp (0x4206E), so looking further down than the original allows
## keeps the weapon where the original's furthest look puts it. The whole frame is also scaled by VIEW_DEPTH toward the
## eye: the picture is the same (a perspective view doesn't change under a scale about the eye), but the blade is drawn
## within missile.gd's MELEE_WALL_REACH, in front of any wall that doesn't draw it back, so it no longer cuts into
## walls.
const VIEW_DEPTH := 0.5
const PITCH_MAX := PI / 4.0


func view_basis() -> Basis:
	var cam := get_parent() as Camera3D
	if cam == null:
		return Basis.IDENTITY
	var orig := float(cam.get_meta("fov_original", cam.fov))
	var s := tan(deg_to_rad(cam.fov) / 2.0) / tan(deg_to_rad(orig) / 2.0)
	var t := tan(clampf(cam.rotation.x, -PITCH_MAX, PITCH_MAX))
	var shear := Basis(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, t, 1))
	return Basis.from_scale(Vector3(s, s, 1.0) * VIEW_DEPTH) * Basis(Vector3.BACK, -cam.rotation.z) * shear


## Position (metres, body space at the eye: x right, y up, -z forward) and rotation (radians, Godot
## YXZ Euler) for a view-state record at `elapsed` ms.
## `whole`: each sine term floored to whole tenths, as the original's 0x1B9FE (amp x sin >> 28) does (original mode's
## standing idle: its 1 x sin is a 0 / -1 step).
static func pose_for(r: Dictionary, elapsed: float, whole := false) -> Array:
	var t := clampf(elapsed * 2048.0 / maxf(float(r["duration"]), 1.0), 0.0, 2048.0)
	var axis := func(v: Array, centre: float) -> float:
		var d := float(v[0]) * sin((float(v[1]) + t * float(v[2]) / 2048.0) * TAU / 2048.0)
		return (floorf(d + 0.0001) if whole else d) + centre
	# Game (x, y down, z forward) -> Godot (x, -y, -z); the rest offset (200, -450, -100) lands at
	# (0.2, ANCHOR_Y, 0.1): 20 cm right, 10 cm behind the eye, so only the blade shows.
	var pos := Vector3(axis.call(r["x"], 200.0) * TENTH,
		-(axis.call(r["y"], -450.0) + 450.0) * TENTH + ANCHOR_Y,
		-axis.call(r["z"], -100.0) * TENTH)
	var rot := Vector3.ZERO
	var signs := Vector3(1.0, -1.0, -1.0)   # r0 pitch (+ = tip up), r1 yaw (+ = right), r2 roll
	for k in 3:
		var base := float(r["rot"][k][0])
		var amount := float(r["rot"][k][1])
		if amount == 0.0:
			continue
		var tt := t
		if int(r["mode"]) == 1:
			tt = t if t < 1024.0 else 2048.0 - t
		var a := fposmod(amount * tt / 2048.0 + base, 2048.0)
		rot[k] = signs[k] * a * TAU / 2048.0
	return [pos, rot]


func _show_type(type: int) -> void:
	shown_type = type
	var bo: Array = combat.tables.get("bow_offset", []) if combat != null else []
	if bo.size() == 3:
		_bow_offset = Vector3(float(bo[0]), float(bo[1]), float(bo[2]))
	if _model:
		_model.queue_free()
		_model = null
	if type < 0 or type >= MODELS.size():
		return
	_model = Data.load_glb(Data.build_dir.path_join("weapons").path_join(MODELS[type] + ".glb"))
	_model_lit = false
	if _model:
		add_child(_model)
		_light_model()


## The lighting comes from the player once the level has set it.
func _light_model() -> void:
	if _model == null or _model_lit:
		return
	if lighting != null and not is_instance_valid(lighting):
		lighting = null
	if lighting == null:
		var p := get_parent().get_parent() if get_parent() else null
		lighting = p.get("lighting") if p != null else null
	if lighting == null or not lighting.has_method("light_model"):
		return
	_model_lit = true
	lighting.light_model(_model, weapon_materials(Data.build_dir.path_join("weapons").path_join(MODELS[shown_type] + ".glb")),
		Data.build_dir.path_join("weapons/textures"))
	in_front(_model, lighting)


## The weapon in hand coloured by its material (item_tint.gd; the metal is its grey textures), again whenever the item
## in hand changes. The weapon item is the player's inventory's.
var _tint_key := ""


func weapon_item() -> Variant:
	var p: Variant = combat.get("p") if combat != null else null
	var inv: Variant = p.get("inventory") if p is Node else null
	return inv.weapon if inv != null else null


func _tint_model() -> void:
	if _model == null or not _model_lit or lighting == null or not lighting.has_method("tint_model"):
		return
	var it: Variant = weapon_item()
	var key := "%d|%s|%s" % [_model.get_instance_id(), it.get("uid", "") if it is Dictionary else "", it.get("material", "") if it is Dictionary else ""]
	if key == _tint_key:
		return
	_tint_key = key
	lighting.tint_model(_model, it if it is Dictionary else {})


## {glTF material name: {"bsi": texture}} for a weapon model, from the GLB's own JSON (each material's base colour
## image is textures/<BSI>_<frame>.png; the shading data sits beside it).
static func weapon_materials(path: String) -> Dictionary:
	var out := {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 20:
		return out
	f.seek(12)
	var n := f.get_32()
	f.seek(20)
	var j: Variant = JSON.parse_string(f.get_buffer(n).get_string_from_utf8())
	if not (j is Dictionary):
		return out
	var images: Array = j.get("images", [])
	var textures: Array = j.get("textures", [])
	for m: Dictionary in j.get("materials", []):
		var t: Variant = m.get("pbrMetallicRoughness", {}).get("baseColorTexture", {}).get("index")
		if t == null or int(t) >= textures.size():
			continue
		var src := int(textures[int(t)].get("source", -1))
		if src < 0 or src >= images.size():
			continue
		var stem := str(images[src].get("uri", "")).get_file().get_basename()
		var cut := stem.rfind("_")
		out[str(m.get("name", ""))] = {"bsi": stem.substr(0, cut) if cut > 0 else stem}
	return out


func _layout_fist() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := vp.y / 480.0
	_fist_layer.scale = Vector2(k, k)
	_fist_layer.offset = fist_offset(vp)


func _fist_texture(file: String) -> Texture2D:
	if not _fist_tex.has(file):
		_fist_tex[file] = Data.load_png(Data.build_dir.path_join("hud").path_join(file))
	return _fist_tex[file]


## The CASTnn hand (spell_caster.gd decides the frame) on the fist's 640x480 layout at its BSI offset. While it shows,
## the weapon and fist are hidden (assumed: the original's draw order isn't decoded).
func _show_cast() -> bool:
	var c: RefCounted = combat.p.get("caster") if combat != null and combat.p != null else null
	if c == null or not c.hand_visible():
		_cast.visible = false
		return false
	var e: Dictionary = c.cast_anim(c.hand_element)
	var frames: Array = e.get("frames", [])
	if frames.is_empty():
		_cast.visible = false
		return false
	_cast.position = Vector2(e["offset"][0], e["offset"][1])
	if combat.p.get("stats") is Dictionary and bool(combat.p.stats.get("fullscreen", false)):
		_cast.position.y += FULLSCREEN_DROP   # the hand reaches the bottom edge with no Command Bar
	_cast.texture = _cast_texture(frames[mini(c.hand_frame(), frames.size() - 1)])
	_cast.visible = true
	return true


func bow_shown() -> bool:
	return _model != null and _model.visible and combat != null and combat.missile.is_bow(combat.weapon_type)


func nocked_shown() -> bool:
	return bow_shown() and _nock != null and _nock.visible


## The bow (0x49F7E): no view-state record; drawn at the fixed offset (0xEF828, tenths of a unit, the same frame as the
## melee rest offset) with the angles (-pitch, A, 0): it turns with the view's pitch and swings round the heading axis
## by A (the port's yaw = -A, as for the heading). The nocked earrow.3d is drawn with it while the arrow is on
## (0x49CC7). Hidden through the ready delay (0x49AA0).
var _nock: Node3D = null
var _bow_offset := Vector3(100, -600, -100)


func _pose_bow() -> void:
	var cam := get_parent() as Node3D
	basis = body_basis()   # body frame (heading only), as the position is turned by the heading only
	var hidden: bool = combat.ready_delay_ms > 0.0
	_model.visible = not hidden
	var pos := Vector3(_bow_offset.x * TENTH, -(_bow_offset.y + 450.0) * TENTH + ANCHOR_Y, -_bow_offset.z * TENTH)
	var a: float = combat.missile.angle
	var rot := Vector3(cam.rotation.x if cam else 0.0, -a * TAU / 2048.0, 0.0)
	# the bow has no view states; put away and drawn again it tips down and back up with the switch's lower and
	# raise (combat.gd switch_phase 3 / 2), as the melee weapons do
	var down := 0.0
	if Settings.original_combat_feel():
		pass   # the original's bow has no view state: it stays as it is through a switch's lower
	elif combat.switch_phase == 3:
		down = clampf(combat.state_elapsed() / 1000.0, 0.0, 1.0)
	elif combat.switch_phase == 2:
		down = 1.0 - clampf(combat.state_elapsed() / 1000.0, 0.0, 1.0)
	rot.x -= down * PI / 2.0
	pos.y -= down * 0.3
	_model.position = pos
	_model.rotation = rot
	if _nock == null:
		_nock = Data.load_glb(Data.build_dir.path_join("weapons/EARROW.glb"))
		_nock_lit = false
		if _nock:
			add_child(_nock)
	_light_tint_nock()
	if _nock:
		_nock.visible = not hidden and not combat.missile.arrow_gone and combat.missile.has_arrows()   # none left, none drawn
		_nock.position = pos
		_nock.rotation = rot


## The nocked arrow is lit as the bow is (an object of the scene) and its metal takes the worn arrows' colour
## (item_tint.gd), again whenever other arrows are worn.
var _nock_lit := false
var _nock_tint_key := ""


func _light_tint_nock() -> void:
	if _nock == null or lighting == null or not lighting.has_method("light_model"):
		return
	if not _nock_lit:
		_nock_lit = true
		_nock_tint_key = ""
		lighting.light_model(_nock, weapon_materials(Data.build_dir.path_join("weapons/EARROW.glb")),
			Data.build_dir.path_join("weapons/textures"))
		in_front(_nock, lighting)
	var p: Variant = combat.get("p") if combat != null else null
	var inv: Variant = p.get("inventory") if p is Node else null
	var it: Variant = inv.worn.get(Items.ARROWS) if inv != null else null
	var key := "%s|%s" % [it.get("uid", "") if it is Dictionary else "", it.get("material", "") if it is Dictionary else ""]
	if key == _nock_tint_key or not lighting.has_method("tint_model"):
		return
	_nock_tint_key = key
	lighting.tint_model(_nock, it if it is Dictionary else {})


func cast_shown() -> bool:
	return _cast.visible and _cast.texture != null


func _cast_texture(file: String) -> Texture2D:
	if not _fist_tex.has(file):
		_fist_tex[file] = Data.load_png(Data.build_dir.path_join("spells").path_join(file))
	return _fist_tex[file]

## The fist sits in the centred 4:3 frame, where the sword is, rather than the window's right edge (which made the
## punch look very wide). The original frame stops at the 640 edge, so each frame continues its arm 128 px further
## (game/art/punch, continued from the frame itself, in its palette), so it doesn't end in a hard cut on wide screens.
var _fist_ext := Sprite2D.new()
var _ext_tex := {}
const FRAME_W := 211.0


static func fist_offset(vp: Vector2) -> Vector2:
	var k := vp.y / 480.0
	return Vector2(roundf((vp.x - 640.0 * k) / 2.0), 0)


func extension_for(frame: int) -> Texture2D:
	if not _ext_tex.has(frame):
		var path := "res://art/punch/PUNCH0_ext_%d.png" % frame
		var tex: Texture2D = null
		if ResourceLoader.exists(path):
			tex = load(path)
		else:
			var img := Image.load_from_file(ProjectSettings.globalize_path(path))
			if img != null:
				tex = ImageTexture.create_from_image(img)
		_ext_tex[frame] = tex
	return _ext_tex[frame]


## The weapon in hand draws over anything closer than its blade (the lighting shaders' in_front), and casts no shadow
## (its squeezed depth would put the shadow at the light).
static func in_front(root: Node3D, lit: Object) -> void:
	# the lighting materials' own in_front, on copies only the weapon wears (level_lighting.gd front_material): an
	# instance uniform would put per-object parameters on every level mesh drawn with these shaders, and Godot errors
	# each frame for a surface with no material ("material_get_instance_shader_parameters: material is null")
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for k in mi.mesh.get_surface_count() if mi.mesh else 0:
			var sm := mi.get_surface_override_material(k) as ShaderMaterial
			if sm != null and lit != null and lit.has_method("front_material"):
				mi.set_surface_override_material(k, lit.front_material(sm))
