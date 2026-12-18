extends SubViewportContainer
## One inventory slot's item model, drawn the way GAME.EXE draws it (0x51030),
## in its own transparent SubViewport and World3D:
## - the slot is a 96 x 64 window; the projection is 200 px per unit of X/Z across and 180 down (code: 0x6EB78(200,
##   180) at 0x4EBDE), so the horizontal field is 2 atan(48/200) and the picture is squashed to 0.9 vertically
## - the camera sits at the origin with no rotation; the model at (0, r/4, 4r) in XnGine axes (y down), r = the model's
##   header radius (code: radius x 0.25 and x 4.0, consts 0xD6885/0xD6889), so every item fills about the same width
## - turn, T = the game clock in ms, 2048 per turn: a1 = T/2 for all; a0 = T/2 for weapons and armour except helmets
##   (and type 30); a2 = T for weapons; world = Rz(a2) Rx(a0) Ry(-a1) as for level objects
## - light: no lights and the ambient forced past the cap (0x5E7DE0 = 31000, float 0x46F23000, at 0x4EBD4;
##   capped to 16128 at 0x6F20D), i.e. every face at full brightness: the models are drawn unshaded.
## - other windows: the class sheet's EQUIPMENT / MAGIC ITEMS preview calls the same routine for (384,128)-(592,240)
##   (0x3B78E, set_window): the same projection and distance, so the model keeps its size in a wider view.
## Port: the window renders at the screen's scale (sharper than the original's 96 x 64 pixels), and T is the
## screen's own clock (the game is paused while the inventory is open).

const Items := preload("res://scripts/items.gd")
const ItemTint := preload("res://scripts/item_tint.gd")
const Settings := preload("res://scripts/settings.gd")
## A stack of one arrow is drawn with the single (flying) arrow's model, not the quiver; port choice, the original
## behind Settings.original_arrow_model. Its file is the weapons export's, centred on load.
const SINGLE_ARROW := "EARROW"
const SLOT := Vector2(96, 64)
const FOCAL := Vector2(200, 180)        # code (0x4EBDE)
const RADII_AHEAD := 4.0                 # code (0xD6889)
const RADII_LOW := 0.25                  # code (0xD6885)
const TYPE_HELMET := 24
const TYPE_TUMBLES := 30                 # code (0x51166): one non-weapon type that tumbles like armour

## A letter's Sigil and its Sigil of Entry load the same model (0x52430), so the slots couldn't tell them apart. The
## Sigil of Entry (records 9001-9026) is marked, in both modes (it tells two items apart, so original mode keeps it):
## its pixels pulse toward white and back, a smooth halo hugs its outline (shaders/entry_glow.gdshader, no blur), and
## the game's own twinkle (TWINKLE, the sparkle of the levels' sigils) plays over it without a rest. It sits ENTRY_BACK
## further back than the code's 4 radii, so the halo isn't cut off where the model meets the slot's edges.
const ENTRY_FIRST := 9001
const ENTRY_LAST := 9026
const GLOW_PULSE_MS := 1600.0
const ENTRY_BACK := 1.42                 # x the code's distance: drawn about 30% smaller, the halo fits the slot
const ENTRY_UP := 0.20                   # radii higher: the sigils hang low in the slot, the halo needs room below
const GLOW_SHADER := preload("res://shaders/entry_glow.gdshader")
const TWINKLE := "TWINKLE"
const TWINKLE_EVERY_MS := 2000           # its 20 frames at 100 ms, looping without a rest
const TWINKLE_SPOTS := [Vector2(0, -6), Vector2(-14, 4), Vector2(12, 2)]   # 640 x 480 pixels from the slot's middle, by turn

static var _index: Dictionary = {}
static var _cache: Dictionary = {}       # model name -> unshaded PackedScene (instanced per slot) or null

var radius_m := 0.0
var window := SLOT                       # the view's size in 640 x 480 pixels
var _cam := Camera3D.new()
var model_name := ""
var _t_ms := 0
var _type := -1
var _vp := SubViewport.new()
var _squash := Node3D.new()
var _pivot := Node3D.new()
var _model: Node3D = null
var entry_glow := false                  # the shown item is a Sigil of Entry drawn with its glow
var _glow: ShaderMaterial = null
var _render_k := 1.0                     # the picture's pixels per window pixel (set_render_scale)
var _twinkle := TextureRect.new()        # over the picture, drawn at the game's pixel size
static var _twinkle_frames: Array = []   # Texture2D per frame, and the timing
static var _twinkle_ms := 100.0


static func index() -> Dictionary:
	if _index.is_empty():
		var j: Variant = Data.read_json(Data.build_dir.path_join("items/models/index.json"))
		_index = j if j is Dictionary else {"models": {}, "by_type": [], "sigils": []}
	return _index


## XnGine angles (a0, a1, a2) in 2048ths of a turn for an item type at clock t (code 0x5117C-0x511D6).
static func angles_for(type: int, t_ms: int) -> Vector3i:
	var weapon := type >= 0 and type <= 14
	var armour := type >= 24 and type <= 29
	var half := (t_ms >> 1) & 0x7FF
	var a0 := half if (weapon or armour or type == TYPE_TUMBLES) and type != TYPE_HELMET else 0
	return Vector3i(a0, half, (t_ms & 0x7FF) if weapon else 0)


## The model name for an item (its template's world model; a sigil amulet's own letter, code 0x52430), or "".
static func model_name_for(item: Variant) -> String:
	if not (item is Dictionary):
		return ""
	var t := int(item.get("type", -1))
	var idx := index()
	if t == 31 and int(item.get("id", 0)) >= 9001 and int(item.get("id", 0)) <= 9052:
		var k := int(item["id"]) - 9001
		if k > 25:
			k -= 26
		var sig: Array = idx.get("sigils", [])
		if k < sig.size() and sig[k] != null:
			return str(sig[k])
	if t == Items.ARROWS and int(item.get("qty", 1)) == 1 and not Settings.original_arrow_model() \
			and FileAccess.file_exists(model_path(SINGLE_ARROW)):
		return SINGLE_ARROW
	var by_type: Array = idx.get("by_type", [])
	if t < 0 or t >= by_type.size() or by_type[t] == null:
		return ""
	return str(by_type[t])


## Absolute path of the item's model file, or "" when it has none.
static func model_for(item: Variant) -> String:
	var n := model_name_for(item)
	if n == "":
		return ""
	return model_path(n)


## Absolute path of item model `n`'s file (build/items/models; the single arrow's is the weapons export's).
static func model_path(n: String) -> String:
	if n == SINGLE_ARROW:
		return Data.build_dir.path_join("weapons/EARROW.glb")
	var m: Dictionary = index().get("models", {}).get(n, {})
	return Data.build_dir.path_join("items/models").path_join(str(m.get("file", n + ".glb")))


## A model's {radius_m, floor_m}: the converter's index; for the single arrow, measured from its (centred) mesh.
static var _measured := {}


static func model_info(n: String) -> Dictionary:
	if n != SINGLE_ARROW:
		return index().get("models", {}).get(n, {})
	if not _measured.has(n):
		var node := load_model(n)
		var box := _bounds(node) if node != null else AABB()
		_measured[n] = {"radius_m": box.size.length() / 2.0, "floor_m": box.size.y / 2.0} if node != null else {}
		if node != null:
			node.free()
	return _measured[n]


## {glTF material name: {"bsi"}} for model `n` (lighting and tints), and the folder of its textures.
static func model_materials(n: String) -> Dictionary:
	if n == SINGLE_ARROW:
		return load("res://scripts/weapon_view.gd").weapon_materials(model_path(n))
	return index().get("materials", {})


static func textures_dir(n: String) -> String:
	return Data.build_dir.path_join("weapons/textures" if n == SINGLE_ARROW else "items/models/textures")


## A fresh node of model `n` (null when its file is missing). The single arrow (its origin at the nock) goes in a
## holder that puts its centre at the origin, as the item models are made.
static func load_model(n: String) -> Node3D:
	var path := model_path(n)
	var node: Node3D = Data.load_glb(path) if n != "" and FileAccess.file_exists(path) else null
	if node == null or n != SINGLE_ARROW:
		return node
	var holder := Node3D.new()
	holder.name = n
	holder.add_child(node)
	node.position = -_bounds(node).get_center()
	return holder


static func _bounds(root: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var meshes: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.append(root)
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY   # the mesh's transform in root's space
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b: AABB = xf * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


static func _template(n: String) -> PackedScene:
	if _cache.has(n):
		return _cache[n]
	var node: Node3D = load_model(n)
	var ps: PackedScene = null
	if node != null:
		_unshade(node)
		_own(node, node)
		ps = PackedScene.new()
		if ps.pack(node) != OK:
			ps = null
		node.free()
	_cache[n] = ps
	return ps


## Drop the loaded models (the inventory screen calls this when it leaves the tree).
static func clear_cache() -> void:
	_cache.clear()


static func _own(n: Node, root: Node) -> void:
	for c in n.get_children():
		c.owner = root
		_own(c, root)


static func _unshade(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		for s in mi.mesh.get_surface_count() if mi.mesh else 0:
			var mat := mi.get_active_material(s)
			if mat is BaseMaterial3D:
				var m2 := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
				m2.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				m2.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
				mi.set_surface_override_material(s, m2)
	for c in n.get_children():
		_unshade(c)


## The twinkle joins the tree only once an item sparkles, so a view freed before that frees it here (a node outside the
## tree isn't freed with its owner).
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_twinkle) and _twinkle.get_parent() == null:
		_twinkle.free()


func _init() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = SLOT
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.size = Vector2i(SLOT)
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_cam.keep_aspect = Camera3D.KEEP_WIDTH
	_cam.fov = rad_to_deg(2.0 * atan(SLOT.x / 2.0 / FOCAL.x))
	_cam.near = 0.01
	_vp.add_child(_cam)
	_squash.scale = Vector3(1, FOCAL.y / FOCAL.x, 1)   # code: 180 px down per unit vs 200 across
	_vp.add_child(_squash)
	_squash.add_child(_pivot)
	visible = false


## A window other than the inventory's 96 x 64 slot (code 0x51030 centres the view in whatever window it gets).
func set_window(w: Vector2) -> void:
	window = w
	_cam.fov = rad_to_deg(2.0 * atan(w.x / 2.0 / FOCAL.x))
	set_render_scale(1.0 / scale.x if scale.x > 0.0 else 1.0)


## Render sharper than the window's pixels when the screen is scaled up (port): the viewport gets `k` x the pixels.
func set_render_scale(k: float) -> void:
	k = maxf(1.0, ceilf(k))
	_render_k = k
	if _glow != null:
		_glow.set_shader_parameter("game_px", k)
	stretch_shrink = 1
	size = window * k
	scale = Vector2.ONE / k


## Show `item`'s model; false (and hidden) when there is no item or no model.
func show_item(item: Variant) -> bool:
	var n := model_name_for(item)
	if n != model_name:
		if _model != null:
			_model.queue_free()
			_model = null
		model_name = n
		var tpl := _template(n) if n != "" else null
		if tpl != null:
			_model = tpl.instantiate() as Node3D
			_pivot.add_child(_model)
			radius_m = float(model_info(n).get("radius_m", 0.1))
			_pivot.position = Vector3(0, -radius_m * RADII_LOW, -radius_m * RADII_AHEAD)   # Godot: y up, -z ahead
	_type = int(item.get("type", -1)) if item is Dictionary else -1
	if _model != null:
		ItemTint.apply(_model, item, model_materials(model_name))   # coloured by material / kind
	entry_glow = _model != null and is_entry_sigil(item)
	if _model != null:
		_set_glow(entry_glow)
	visible = _model != null
	_apply()
	return visible


static func is_entry_sigil(item: Variant) -> bool:
	return item is Dictionary and int(item.get("type", -1)) == 31 \
		and int(item.get("id", 0)) >= ENTRY_FIRST and int(item.get("id", 0)) <= ENTRY_LAST


## Put the glow on the shown model, or take it off (the same model also shows the plain Sigil).
func _set_glow(on: bool) -> void:
	_pivot.position.z = -radius_m * RADII_AHEAD * (ENTRY_BACK if on else 1.0)
	_pivot.position.y = -radius_m * RADII_LOW + (radius_m * ENTRY_UP if on else 0.0)
	if on and _glow == null:
		_glow = ShaderMaterial.new()
		_glow.shader = GLOW_SHADER
	if _glow != null:
		_glow.set_shader_parameter("game_px", _render_k)
	material = _glow if on else null
	if on and _twinkle.get_parent() == null:
		_twinkle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_twinkle.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_twinkle.stretch_mode = TextureRect.STRETCH_SCALE
		add_child(_twinkle)
	_twinkle.visible = false
	_apply()


## The twinkle's frames (build/effects, effects.json TWINKLE), loaded once.
static func twinkle_frames() -> Array:
	if _twinkle_frames.is_empty():
		var fx: Variant = Data.read_json(Data.build_dir.path_join("effects/effects.json"))
		if fx is Dictionary and fx.has(TWINKLE) and (fx[TWINKLE] as Array).size() > 0:
			var e: Dictionary = fx[TWINKLE][0]
			_twinkle_ms = float(e.get("timing", 100))
			for f: String in e.get("frames", []):
				var t: Variant = Data.load_png(Data.build_dir.path_join("effects").path_join(f))
				if t is Texture2D:
					_twinkle_frames.append(t)
	return _twinkle_frames


## The twinkle frame shown at `t_ms` (-1 none): one sparkle every TWINKLE_EVERY_MS.
static func twinkle_frame_at(t_ms: int, frames: int) -> int:
	var f := int(float(posmod(t_ms, TWINKLE_EVERY_MS)) / _twinkle_ms)
	return f if f < frames else -1


func _show_twinkle() -> void:
	var frames := twinkle_frames()
	var f := twinkle_frame_at(_t_ms, frames.size()) if entry_glow else -1
	_twinkle.visible = f >= 0
	if f < 0:
		return
	var tex: Texture2D = frames[f]
	var spot: Vector2 = TWINKLE_SPOTS[int(_t_ms / TWINKLE_EVERY_MS) % TWINKLE_SPOTS.size()]
	_twinkle.texture = tex
	_twinkle.size = tex.get_size() * _render_k
	_twinkle.position = (window / 2.0 + spot) * _render_k - _twinkle.size / 2.0


func set_time_ms(t: int) -> void:
	_t_ms = t
	_apply()


func advance(ms: int) -> void:
	set_time_ms(_t_ms + ms)


## Render only while the inventory is open and this slot shows something.
func set_active(on: bool) -> void:
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on and visible else SubViewport.UPDATE_DISABLED


func model_node() -> Node3D:
	return _model


func _apply() -> void:
	if _model == null:
		return
	if entry_glow and _glow != null:
		_glow.set_shader_parameter("pulse", 0.5 + 0.5 * sin(TAU * float(_t_ms) / GLOW_PULSE_MS))
	if entry_glow or _twinkle.visible:
		_show_twinkle()
	var a := angles_for(_type, _t_ms)
	var k := TAU / 2048.0
	# XnGine Rz(a2) Rx(a0) Ry(-a1) seen in Godot axes (x, -y, -z): Rz(-a2) Rx(a0) Ry(a1)
	_model.basis = Basis(Vector3(0, 0, 1), -a.z * k) * Basis(Vector3(1, 0, 0), a.x * k) * Basis(Vector3(0, 1, 0), a.y * k)
