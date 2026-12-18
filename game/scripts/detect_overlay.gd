extends CanvasLayer
## Detect Enemy (flag 8; GAME.EXE 0x2AF62, every frame while the world runs): every actor in the active list except the
## player that is in front of the camera (depth >= 30 units) has its name drawn at its projected screen x. The names
## stack down from y 0, one line each; a name is clamped to x 0, or right-aligned at 639. There is no compass needle:
## the manual's "points to anything being magically detected" is not in the code. Laid out on the 640x480 screen and
## scaled like the message line. (modern default): each name floats just above its head instead, centred on it and kept
## on the screen; Settings.original_detect_names (no row) keeps the original's column.

## The active list (0x118768, count 0x16C07C) holds only the actors within the level's activation radius of the player
## (0x451D8; LEVELS.TXT, 1000 to 2500 units), so only those are detected, by the names and by the compass
## (detect_compass.gd).

const MonsterMath := preload("res://scripts/monster_math.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const Spells := preload("res://scripts/spells.gd")
const Settings := preload("res://scripts/settings.gd")
const ABOVE_HEAD := 2.0               # layout pixels between the head and the name
const FALLBACK_HEIGHT := 0.9         # metres, a figure with no sprite to measure
const LAYOUT := Vector2(640, 480)
const MIN_DEPTH := 0.30              # code: 30 units in front of the camera
const FONT := 1                      # assumed

static var range_units := RANGE      # the level's activation radius (level_viewer.gd _spawn_monsters)
const RANGE := 1500                  # code: the default

var player: Node = null
var _view := Control.new()


func _ready() -> void:
	layer = 6
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_view.draw.connect(_draw_names)
	add_child(_view)


func _process(_delta: float) -> void:
	_view.queue_redraw()


static func in_range(p: Node, a: Node) -> bool:
	return MonsterMath.dist3d((p as Node3D).global_position, (a as Node3D).global_position) <= range_units


## Another player who is invisible or cloaked, to a viewer (its effect flags) without Detect Invisibility: not detected.
static func hidden_player(a: Node, viewer: int) -> bool:
	if not a.is_in_group("net_remote") or viewer & Spells.F_DETECT_INVISIBILITY:
		return false
	var st: Dictionary = a.get("stats")
	return int(st.get("flags", 0)) & Spells.F_INVISIBILITY != 0 or int(st.get("cloak", 0)) != 0


## [[name, Vector2 top-left on the 640x480 layout], ...] for this frame; empty without Detect Enemy.
func entries() -> Array:
	var out := []
	if player == null or not is_instance_valid(player) or not int(player.stats.get("flags", 0)) & Spells.F_DETECT_ENEMY:
		return out
	var cam: Camera3D = player.get("cam")
	if cam == null:
		return out
	var vp := _view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	var x0 := (vp.x - LAYOUT.x * k) / 2.0
	var f: RefCounted = BsFont.load_font(FONT)
	var h := float(f.height) if f else 16.0
	var y := 0.0
	var original := Settings.original_detect_names()
	for a: Node in player.get_tree().get_nodes_in_group("actors"):
		if a == player or a.get("dead") == true or not (a is Node3D) or not (a as Node3D).visible or not in_range(player, a) \
				or hidden_player(a, int(player.stats.get("flags", 0))):
			continue
		var at: Vector3 = (a as Node3D).global_position
		var depth := -(cam.global_transform.affine_inverse() * at).z
		if depth < MIN_DEPTH:
			continue
		var nm := _name_of(a)
		var w := float(f.measure(nm)) if f else nm.length() * 8.0
		if not original:
			var top := head_of(a as Node3D)
			if -(cam.global_transform.affine_inverse() * top).z < MIN_DEPTH:
				continue
			var sp := cam.unproject_position(top)
			var hx := clampf((sp.x - x0) / k - w / 2.0, 0.0, LAYOUT.x - 1.0 - w)
			var hy := clampf(sp.y / k - h - ABOVE_HEAD, 0.0, LAYOUT.y - h)
			out.append([nm, Vector2(hx, hy)])
			continue
		var x := (cam.unproject_position(at).x - x0) / k
		if x + w > LAYOUT.x - 1.0:
			x = LAYOUT.x - 1.0 - w   # right-aligned at 639
		x = maxf(x, 0.0)
		out.append([nm, Vector2(x, y)])
		y += h
	return out


## The top of `a`'s drawn figure (its sprite's box), else FALLBACK_HEIGHT over its origin.
static func head_of(a: Node3D) -> Vector3:
	var s: Variant = a.get("sprite")
	if s is Sprite3D and (s as Sprite3D).texture != null:
		var box: AABB = (s as Sprite3D).global_transform * (s as Sprite3D).get_aabb()
		return Vector3(a.global_position.x, box.end.y, a.global_position.z)
	return a.global_position + Vector3(0, FALLBACK_HEIGHT, 0)


static func _name_of(a: Node) -> String:
	var c: Variant = a.get("creature")
	if c is Dictionary and c.has("name"):
		return str(c["name"])
	if a.get("player_name") != null:
		return str(a.get("player_name"))   # another player (remote_player.gd)
	var st: Variant = a.get("stats")
	return str(st.get("name", "")) if st is Dictionary else ""


func _draw_names() -> void:
	var list := entries()
	if list.is_empty():
		return
	var vp := _view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_view.draw_set_transform(Vector2((vp.x - LAYOUT.x * k) / 2.0, 0), 0.0, Vector2(k, k))
	var f: RefCounted = BsFont.load_font(FONT)
	for e: Array in list:
		if f:
			f.draw(_view, e[1], e[0])
		else:
			_view.draw_string(ThemeDB.fallback_font, e[1] + Vector2(0, 13), e[0])
