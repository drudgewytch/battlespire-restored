extends CanvasLayer
## Dispel Magic's list and Teleport's dialog (GAME.EXE; the design notes "Dispel Magic and Teleport"). Numbers are code
## unless marked assumed. Both pause the world (single player) and are laid out at 640x480, scaled to fit like the
## other screens.
## - Dispel Magic (case 14 -> 0x2AD30, list 0x2AC31): the player's active effects plus every spell object in the
##   world within 256 units (projectiles in flight and Delayed Damage traps), by spell name. An empty list does
##   nothing (the cost stays paid). PLST00.BSI holds the list in (172,143)-(406,270); Accept (Enter) or a
##   double-click removes the highlighted entry, Cancel (Esc) leaves. It always succeeds.
## - Port safety (labelled): an anchor that is now inside level geometry fails the same way instead of putting the
##   player in a wall. Esc closes it (assumed). The anchor is kept across a level change, as the code does (the manual
##   says otherwise; open question).

const Spells := preload("res://scripts/spells.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")

const LAYOUT := Vector2(640, 480)
const DISPEL_RANGE := 256                # code (0x2AC31)
const LIST := Rect2(172, 143, 234, 127)  # code: (172,143)-(406,270)
const ROW_H := 16.0                      # assumed: the generic list box's 16 px rows (as the spellbook bar)
const ROWS := 7                          # assumed: as many 16 px rows as fit
const BAR_COLOR := Color(8.0 / 31.0, 8.0 / 31.0, 16.0 / 31.0)   # assumed: the list box's RGB555 0x2110 bar
const TELEPORT_DROP := Rect2(166, 182, 134, 31)     # code: (166,182)-(300,213)
const TELEPORT_RETURN := Rect2(313, 182, 134, 31)   # code: (313,182)-(447,213)
const ANCHOR_MSG := "Anchor dropped."                   # code (0xE8409)
const NO_ANCHOR_MSG := "You have not dropped an anchor."   # code (0xE840D)
const FAILS_MSG := "Teleport spell fails..."            # code (0xE8BD9)

var player: Node = null
var mode := ""                           # "", "dispel" or "teleport"
var entries: Array = []                  # dispel: {"name", "effect": Dictionary} or {"name", "node": Node}
var selected := 0
var top := 0
var _buttons := {}
var _images := {}
var _root := Node2D.new()
var _tex := {}
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _paused_before := false


func _ready() -> void:
	layer = 11
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_root.draw.connect(_draw_dialog)
	add_child(_root)
	var u: Variant = Data.read_json(Data.build_dir.path_join("spells/ui.json"))
	for h: Dictionary in (u.get("dispel_buttons", []) if u is Dictionary else []):
		var r: Array = h["rect"]
		_buttons[str(h["name"])] = Rect2(r[0], r[1], r[2] - r[0], r[3] - r[1])
	_buttons["drop"] = TELEPORT_DROP
	_buttons["return"] = TELEPORT_RETURN
	var im: Variant = Data.read_json(Data.build_dir.path_join("spells/ui/images.json"))
	_images = im if im is Dictionary else {}
	_layout()
	get_viewport().size_changed.connect(_layout)


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_root.scale = Vector2(k, k)
	_root.position = (vp - LAYOUT * k) / 2.0


func button(nm: String) -> Rect2:
	return _buttons.get(nm, Rect2())


func is_open() -> bool:
	return mode != ""


# --- Dispel Magic -----------------------------------------------------------------------------------------

## The effects part of the list: the permanent race bonus is left out (its flags are 0, and 0x2AC65 lists only
## effects with flags).
static func effect_entries(stats: Dictionary) -> Array:
	var out := []
	if stats.has("effects"):
		for e: Dictionary in stats["effects"].list:
			if not bool(e.get("permanent", false)):
				out.append({"name": str(e["name"]), "effect": e})
	return out


## The list (0x2AC31): the player's active effects, then the spell objects within 256 units.
static func dispel_entries(p: Node) -> Array:
	var out := effect_entries(p.stats)
	for n: Node in p.get_tree().get_nodes_in_group("spell_projectile"):
		if not is_instance_valid(n) or n.is_queued_for_deletion() or n.get("gone") != "":
			continue
		if MonsterMath.dist3d((n as Node3D).global_position, (p as Node3D).global_position) <= DISPEL_RANGE:
			out.append({"name": str(Spells.template(int(n.spell.get("id", 0))).get("name", n.spell.get("name", ""))), "node": n})
	return out


## Open the list; false (nothing shown) when it would be empty.
func open_dispel(p: Node) -> bool:
	var l := dispel_entries(p)
	if l.is_empty():
		return false
	player = p
	entries = l
	selected = 0
	top = 0
	_open("dispel")
	return true


## Accept (0x2AE59): remove the highlighted entry. An effect ends with its flags, pools and bonuses rebuilt at
## once; a spell object leaves the world.
func accept() -> void:
	if mode == "teleport":
		return
	if selected >= 0 and selected < entries.size():
		var e: Dictionary = entries[selected]
		if e.has("effect"):
			var fx: RefCounted = player.stats["effects"]
			fx.remove(e["effect"])
			fx.tick(player.stats, int(player.game_ms))
		elif e.has("node") and is_instance_valid(e["node"]):
			var n: Node = e["node"]
			if n.has_method("_end"):
				n._end("dispelled", false)
			else:
				n.queue_free()
	close()


func cancel() -> void:
	close()


# --- Teleport ---------------------------------------------------------------------------------------------

func open_teleport(p: Node) -> void:
	player = p
	_open("teleport")


## Button 1: the anchor goes where the player stands.
static func drop_anchor(p: Node) -> String:
	# code (0x2B2E7): +0x29E records [0x16C1AC], being inside an interior (read as "on a moving object")
	p.stats["teleport_anchor"] = {"pos": (p as Node3D).global_position, "in_interior": bool(p.in_interior())}
	return ANCHOR_MSG


## Button 2: {"message", "close"}.
static func return_to_anchor(p: Node) -> Dictionary:
	var a: Variant = p.stats.get("teleport_anchor")
	if not (a is Dictionary):
		return {"message": NO_ANCHOR_MSG, "close": false}
	if bool(a.get("in_interior", a.get("on_mover", false))):   # (a save from says "on_mover")
		return {"message": FAILS_MSG, "close": false}   # kept quirk: the dialog stays open
	var at: Vector3 = a["pos"]
	if _blocked(p, at):
		return {"message": FAILS_MSG, "close": false}   # port safety: never into geometry
	BloodEffect.teleport_fx(p, at)
	p.teleport_to(at)
	return {"message": "", "close": true}


## Port safety: no floor within 50 cm under `at`, or the body's shape, lifted 5 cm off the floor, overlaps level
## geometry there.
static func _blocked(p: Node, at: Vector3) -> bool:
	var space := (p as Node3D).get_world_3d().direct_space_state
	var down := PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.1, 0), at - Vector3(0, 0.5, 0), 1, [(p as CollisionObject3D).get_rid()])
	if space.intersect_ray(down).is_empty():
		return true
	for cs: Node in p.get_children():
		if cs is CollisionShape3D and (cs as CollisionShape3D).shape != null:
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = (cs as CollisionShape3D).shape
			q.transform = Transform3D(Basis(), at + (cs as CollisionShape3D).position + Vector3(0, 0.05, 0))
			q.collision_mask = 1   # the level (walker.gd WORLD_LAYER)
			q.exclude = [(p as CollisionObject3D).get_rid()]
			return not (p as Node3D).get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()
	return false


# --- shared -----------------------------------------------------------------------------------------------

func _open(m: String) -> void:
	mode = m
	visible = true
	_paused_before = get_tree().paused
	get_tree().paused = true
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	_root.queue_redraw()


func close() -> void:
	if mode == "":
		return
	mode = ""
	visible = false
	get_tree().paused = _paused_before   # as found (a screen under it keeps its pause)
	preload("res://scripts/mouse_mode.gd").set_mode(_mouse_before)
	entries = []


func _say(msg: String) -> void:
	if msg != "" and player != null:
		player.message.emit(msg)


## A click at a 640x480 layout point.
func click(at: Vector2, double := false) -> void:
	if mode == "teleport":
		if _hit("drop", at):
			_say(drop_anchor(player))
			close()
		elif _hit("return", at):
			var r := return_to_anchor(player)
			_say(str(r["message"]))
			if r["close"]:
				close()
		return
	if mode != "dispel":
		return
	if _hit("accept", at):
		accept()
	elif _hit("cancel", at):
		cancel()
	elif LIST.has_point(at):
		var i := top + int((at.y - LIST.position.y) / ROW_H)
		if i < entries.size() and i < top + ROWS:
			selected = i
			if double:
				accept()
				return
	_root.queue_redraw()


func _hit(nm: String, at: Vector2) -> bool:
	var r: Rect2 = _buttons.get(nm, Rect2())
	return r.size != Vector2.ZERO and at.x >= r.position.x and at.x <= r.end.x and at.y >= r.position.y and at.y <= r.end.y


func _move(by: int) -> void:
	if entries.is_empty():
		return
	selected = clampi(selected + by, 0, entries.size() - 1)
	if selected < top:
		top = selected
	elif selected >= top + ROWS:
		top = selected - ROWS + 1
	_root.queue_redraw()


func _input(e: InputEvent) -> void:
	if mode == "":
		return
	if e is InputEventKey and e.pressed:
		get_viewport().set_input_as_handled()
		match (e as InputEventKey).keycode:
			KEY_ESCAPE:
				cancel()
			KEY_ENTER, KEY_KP_ENTER:
				accept()
			KEY_UP:
				_move(-1)
			KEY_DOWN:
				_move(1)
	elif e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		var mb := e as InputEventMouseButton
		click((mb.position - _root.position) / _root.scale.x, mb.double_click)


func _image(nm: String) -> Dictionary:
	var e: Array = _images.get(nm, [])
	return e[0] if not e.is_empty() else {}


func _draw_dialog() -> void:
	var e := _image("PLST00" if mode == "dispel" else "TELEPORT")
	if not e.is_empty():
		var f := str(e["frames"][0])
		if not _tex.has(f):
			_tex[f] = Data.load_png(Data.build_dir.path_join("spells/ui").path_join(f))
		if _tex[f] != null:
			_root.draw_texture(_tex[f], Vector2(e["offset"][0], e["offset"][1]))
	if mode != "dispel":
		return
	var fl: RefCounted = BsFont.load_font(3)
	var fs: RefCounted = BsFont.load_font(1)
	for r in range(top, mini(top + ROWS, entries.size())):
		var y := LIST.position.y + (r - top) * ROW_H
		if r == selected:
			_root.draw_rect(Rect2(LIST.position.x, y, LIST.size.x + 1, ROW_H), BAR_COLOR)
		var font: RefCounted = fs if r == selected else fl
		if font:
			font.draw(_root, Vector2(LIST.position.x + 2, y), str(entries[r]["name"]))
