extends "res://scripts/menu_screen.gd"
## The automap (GAME.EXE 0x57415 open, 0x577B7 per frame, 0x574E0 close section 2; capture S37). Opened by the AUTOMAP
## action (F11), the Command Bar's automap button and the sheet's AUTOMAP pill (0x56141) through
## LevelViewer.open_automap.
## - MAP030 (the parchment, 640 x 480) as the dialog picture, so it comes in with the sparkle fade; it pauses
##   (0x16FFB2) and closes by a hard cut. Re-entry is guarded (0x3FCEA1).
## - The map: every map pixel whose 16 px cell is explored and whose byte is non-zero (transparent in the export)
##   replaces the parchment, at 1:1 (0x577B7). The original redraws every frame; the world is paused while the
##   automap is up, so the mask can't change and the port composes the picture once at opening (refresh()).
## - The marker (0x5751F): its centre clamped to x 5..635, y 5..475, a "+" with arms of 3 px left and right and
##   4 px up and down, green 0x03C1 while bit 3 of the BIOS tick (18.2 Hz) is clear, else red 0x7C00 (own player).
## - The facing line: 0x576D8 draws 16 px along the yaw by writing one byte into each 16-bit pixel (and draws
##   nothing when both steps are negative), so it is almost invisible in the original (S37 shows none). Port
##   (rule, modern presentation by default): a full 16 px line in the marker colour; hidden in the
##   original mode (Settings.automap_facing_line()).
## - One hotspot: Exit (590,427)-(634,473), Esc its hot key, with the exported tooltip (0xE82B9). F11 (scan 0x57)
##   also closes (0x57A68). No "?", no zoom, no scroll.

signal closed

const Automap := preload("res://scripts/automap.gd")
const Settings := preload("res://scripts/settings.gd")
const BIOS_TICK_MS := 54.9254
const GREEN := Color8(0, 247, 8)     # 0x03C1 as RGB555 (0, 30, 1)
const RED := Color8(255, 0, 0)       # 0x7C00
const WHITE := Color8(255, 255, 255) # 0x7FFF: another player of the own colour (0x57A28)
const NET_GREEN := Color8(0, 255, 0) # 0x03E0: another player of the other colour (0x57A50)
const ARM_X := 3                     # code (0x5751F): +-1..3 px along the row
const ARM_Y := 4                     # code: +-1..4 rows
const CLAMP_MIN := Vector2i(5, 5)       # code (0x57536-0x57569): x 5..0x27B, y 5..0x1DB
const CLAMP_MAX := Vector2i(635, 475)
const LINE_PX := 16                  # code (0x5769B): the length passed to 0x1B975
const F11_SCAN := 0x57

var player: Node = null
## The other players the map shows, [figure (Node3D), its blink colour]; network games only.
var others: Array = []
var clock_ms := 0.0                  # the BIOS tick clock (ms), global like the original's 0x46C counter
var rec := {}
var key := ""
var _base: Image = null
var _map_sprite := Sprite2D.new()
var _marker := Node2D.new()
static var _png_cache := {}


func _init() -> void:
	super._init()
	place = Place.FULL
	pause_world = true   # code (0x57415 increments 0x16FFB2)


const HelpPage := preload("res://scripts/help_page.gd")
const HELP_TOPIC := 18   # HELP18, the automap's page
var help: CanvasLayer = null

func _ready() -> void:
	super._ready()
	layer = 17
	_map_sprite.centered = false
	root.add_child(_map_sprite)
	root.move_child(_map_sprite, 1)   # over the parchment, under the messages and the tooltip
	_marker.draw.connect(_draw_marker)
	root.add_child(_marker)
	root.move_child(_marker, 2)
	var ex: Dictionary = Automap.meta().get("exit", {})
	var r: Array = ex.get("rect", [590, 427, 634, 473])
	buttons = [{"rect": Rect2(r[0], r[1], r[2] - r[0], r[3] - r[1]), "key": ex.get("key", 1),
		"flags": int((ex.get("flags", [0x23]) as Array)[0]), "tooltip": str(ex.get("tooltip", ""))}]
	pressed.connect(func(_i: int) -> void: close_map())
	help = HelpPage.new()   # port: HELP18's auto pop-up (every screen's help pops up the first time)
	add_child(help)
	help.layer = 20
	other_key.connect(_on_key)


static func png(nm: String) -> Image:
	if not _png_cache.has(nm):
		var img := Image.load_from_file(Data.build_dir.path_join("automap").path_join(nm + ".png"))
		if img != null and not img.is_empty():
			img.convert(Image.FORMAT_RGBA8)
		_png_cache[nm] = img
	return _png_cache[nm]


## The player's current map (0x57ECF) and mask key.
static func current(who: Node) -> Dictionary:
	var lv := who.get_parent() if who != null else null
	if lv == null or not ("level_name" in lv):
		return {}
	var file := str(lv.level_name).to_lower() + ".bs6"
	var ints: Variant = lv.get("interiors")
	var zone: String = str(ints.zone) if ints != null and is_instance_valid(ints) else ""
	var y := Automap.y_units((who as Node3D).global_position)
	var r := Automap.map_for(file, zone, y)
	if r.is_empty():
		return {}
	return {"rec": r, "key": Automap.mask_key(file, zone, y)}


## Open for `who`: false, and nothing shown, where the file has no map (0x57ECF leaves [0x3FCB34] = 0).
func open_map(who: Node) -> bool:
	if is_open:
		return false   # code: re-entry guarded (0x3FCEA1)
	var cur := current(who)
	if cur.is_empty() or png("MAP030") == null:
		return false
	player = who
	rec = cur["rec"]
	key = cur["key"]
	clock_ms = float(Time.get_ticks_msec())
	refresh()
	art.texture = ImageTexture.create_from_image(png("MAP030"))
	art.position = Vector2.ZERO
	picture = "MAP030"
	var old: Texture2D = SparkleFade.capture(get_viewport()) if is_inside_tree() else null
	open(false)   # the parchment isn't in menus/ui: the 640 x 480 fade is started here
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	if is_inside_tree():
		if fade == null:
			fade = SparkleFade.new()
			add_child(fade)
		fade.start(old, layout_rect())
	if help != null:
		help.queue_auto(HELP_TOPIC, 1, who)
	return true


## The parchment with the explored map over it (0x577B7's loop).
func refresh() -> void:
	var bg := png("MAP030")
	if bg == null:
		return
	_base = bg.duplicate()
	var map := png(str(rec.get("bsi", "")))
	var masks: Variant = player.stats.get("automap") if player != null else null
	if map != null and masks is Dictionary and (masks as Dictionary).has(key):
		var m: PackedByteArray = masks[key]
		var la := PackedByteArray()
		la.resize(m.size() * 2)
		for i in m.size():
			la[2 * i + 1] = 255 if m[i] != 0 else 0   # alpha = explored
		var cellmask := Image.create_from_data(Automap.GRID.x, Automap.GRID.y, false, Image.FORMAT_LA8, la)
		cellmask.resize(640, 480, Image.INTERPOLATE_NEAREST)
		cellmask.convert(Image.FORMAT_RGBA8)
		_base.blend_rect_mask(map, cellmask, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	_map_sprite.texture = ImageTexture.create_from_image(_base)
	_marker.queue_redraw()


func close_map() -> void:
	if not is_open:
		return
	if fade != null and fade.running:
		fade.advance(SparkleFade.STEPS * SparkleFade.TICK_MS)   # closed during the fade: still a hard cut
	if help != null:
		help.close_now()
	close()   # a hard cut; unpauses (0x574E0)
	closed.emit()


func _on_key(e: InputEventKey) -> void:
	if e.physical_keycode == KEY_F11 or e.keycode == KEY_F11:   # code (0x57A68): scan 0x57
		close_map()


func _process(delta: float) -> void:
	super._process(delta)
	if is_open:
		var was := int(clock_ms / BIOS_TICK_MS) & 8
		clock_ms += delta * 1000.0
		if int(clock_ms / BIOS_TICK_MS) & 8 != was:
			_marker.queue_redraw()


## Green while bit 3 of the tick count is clear, red while set (0x5751F); `alt` in place of red for another player.
static func marker_colour(ms: float, alt := RED) -> Color:
	return alt if int(ms / BIOS_TICK_MS) & 8 else GREEN


## The cross at a world position (0x5751F): clamped, 3 px arms left and right, 4 up and down.
func cross_points(pos: Vector3) -> Array:
	var u := Automap.units(pos)
	var p := Automap.to_map(rec, u.x, u.y).clamp(CLAMP_MIN, CLAMP_MAX)
	var pts: Array = [p]
	for d in range(1, ARM_X + 1):
		pts.append(p + Vector2i(d, 0))
		pts.append(p - Vector2i(d, 0))
	for d in range(1, ARM_Y + 1):
		pts.append(p + Vector2i(0, d))
		pts.append(p - Vector2i(0, d))
	return pts


## 0x5795E runs every frame: Detect Enemy ending while the map is open hides the other team again.
var shows: Callable = Callable()


func _still_shown(f: Node) -> bool:
	return not shows.is_valid() or bool(shows.call(f))


## The other players' crosses with their colours, [[points, alt colour], ...].
func other_points() -> Array:
	var out := []
	if rec.is_empty():
		return out
	for o: Array in others:
		var f: Variant = o[0]
		if is_instance_valid(f) and f is Node3D and not bool((f as Node).get("dead")) and _still_shown(f):
			out.append([cross_points((f as Node3D).global_position), o[1]])
	return out


## The marker's pixels at the player's place, and (when shown) the facing line's.
func marker_points() -> Array:
	if player == null or rec.is_empty():
		return []
	var u := Automap.units((player as Node3D).global_position)
	var p := Automap.to_map(rec, u.x, u.y)
	p = p.clamp(CLAMP_MIN, CLAMP_MAX)
	var pts: Array = [p]
	for d in range(1, ARM_X + 1):
		pts.append(p + Vector2i(d, 0))
		pts.append(p - Vector2i(d, 0))
	for d in range(1, ARM_Y + 1):
		pts.append(p + Vector2i(0, d))
		pts.append(p - Vector2i(0, d))
	if Settings.automap_facing_line():
		var yaw := float(player.get("yaw")) if player.get("yaw") != null else 0.0
		var dir := Vector2(-sin(yaw), -cos(yaw))   # north (level +z) is up
		for k in range(1, LINE_PX + 1):
			var q := Vector2i((Vector2(p) + dir * k).round())
			if not pts.has(q):
				pts.append(q)
	return pts


func _draw_marker() -> void:
	for o: Array in other_points():
		var oc := marker_colour(clock_ms, o[1])
		for q: Vector2i in o[0]:
			_marker.draw_rect(Rect2(q, Vector2.ONE), oc)
	var col := marker_colour(clock_ms)
	for q: Vector2i in marker_points():
		_marker.draw_rect(Rect2(q, Vector2.ONE), col)


## The whole 640 x 480 picture as drawn now (tests, comparison shots).
func frame_image() -> Image:
	if _base == null:
		return null
	var img := _base.duplicate()
	for o: Array in other_points():
		var oc := marker_colour(clock_ms, o[1])
		for q: Vector2i in o[0]:
			if q.x >= 0 and q.y >= 0 and q.x < 640 and q.y < 480:
				img.set_pixelv(q, oc)
	var col := marker_colour(clock_ms)
	for q: Vector2i in marker_points():
		if q.x >= 0 and q.y >= 0 and q.x < 640 and q.y < 480:
			img.set_pixelv(q, col)
	return img
