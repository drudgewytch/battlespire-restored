extends CanvasLayer
## The original HUD: PANEL.BSI across the bottom of the game's 640x480 layout,
## the health vial ENGY01 (32 frames, full = frame 0) and the spell-point vial ENGY02, at their BSI offsets.
## Vial frame = trunc(32 - 32 x current / max), clamped 0..31 (code). Scaled to the window height,
## centred horizontally (the original is 4:3).

const LAYOUT := Vector2(640, 480)
const DetectCompass := preload("res://scripts/detect_compass.gd")
const AIM_AT := Vector2(532, 8)   # code (0x12EA7): LINE00 on the Command Bar screen

const FLASH_MS := 257.0

var player: Node = null:
	set(v):
		player = v
		if v and v.has_signal("hurt") and not v.hurt.is_connected(_on_hurt):
			v.hurt.connect(_on_hurt)
var _flash := ColorRect.new()
var _flash_left := 0.0
var wounds_shown := -1
var vial_frame := 0
var spell_frame := 0

var _root := Node2D.new()
var _vial := Sprite2D.new()
var _spell := Sprite2D.new()
var _meta: Dictionary = {}
var _tex := {}


func _ready() -> void:
	layer = 5
	process_mode = Node.PROCESS_MODE_ALWAYS   # the gauges follow the spellbook bar while it pauses the game
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_root)
	for c: Node2D in [_corner_l, _corner_r]:
		c.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(c)
	var m: Variant = Data.read_json(_dir().path_join("hud.json"))
	_meta = m if m is Dictionary else {}
	_add_extensions()
	for e: Dictionary in _meta.get("PANEL", []):
		var ps := _sprite(e, 0)
		_root.add_child(ps)
		_panel.append(ps)
	_add_compass()
	_add_full_compass()
	_add_detect_compass()
	for pair in [[_vial, "ENGY01"], [_spell, "ENGY02"]]:
		var s: Sprite2D = pair[0]
		var entries: Array = _meta.get(pair[1], [])
		if not entries.is_empty():
			s.centered = false
			s.position = Vector2(entries[0]["offset"][0], entries[0]["offset"][1])
		_root.add_child(s)
	_add_snek()
	_aim.centered = false
	_aim.visible = false
	_aim.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_aim.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_aim_layer.layer = AIM_LAYER   # over the message panel (layer 6), not behind it
	_aim_layer.add_child(_aim)
	add_child(_aim_layer)
	_flash.color = Color(0.8, 0.0, 0.0, FLASH_ALPHA)   # assumed: tint strength
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.visible = false
	add_child(_flash)
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.visible = false
	_cross.draw.connect(_draw_crosshair)
	add_child(_cross)
	portrait.centered = false
	portrait.position = Vector2(PaperDoll.HUD_FACE.position)   # code (0x567B0): the face area at (0,380)
	_root.add_child(portrait)
	if not _panel.is_empty():
		_root.move_child(portrait, (_panel[0] as Node).get_index())   # code (0x568BC): FRAM00 is drawn over the face
	_tip_node.draw.connect(_draw_tip)
	_tip_layer.layer = TIP_LAYER
	_tip_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_tip_root.add_child(_tip_node)
	_tip_layer.add_child(_tip_root)
	add_child(_tip_layer)
	visibility_changed.connect(func() -> void: _tip_layer.visible = visible)   # a nested layer doesn't follow its parent
	help = HelpPage.new()
	add_child(help)
	_layout()
	get_viewport().size_changed.connect(_layout)


static func frame_for(current: int, maximum: int) -> int:
	if maximum <= 0:
		return 31
	return clampi(int(32.0 - 32.0 * float(current) / float(maximum)), 0, 31)


func flash_active() -> bool:
	return _flash.visible


## A third of the strength and at most one flash a second.
const REDUCED_FLASH_SHARE := 1.0 / 3.0
const REDUCED_FLASH_GAP_MS := 1000
const FLASH_ALPHA := 0.55
var _last_flash_ms := -100000


func _on_hurt(_n: int, _by: Node) -> void:
	var reduced: bool = preload("res://scripts/settings.gd").reduced_flashing()
	var now := Time.get_ticks_msec()
	if reduced and now - _last_flash_ms < REDUCED_FLASH_GAP_MS:
		return
	_last_flash_ms = now
	_flash.color.a = FLASH_ALPHA * (REDUCED_FLASH_SHARE if reduced else 1.0)
	_flash_left = FLASH_MS
	_flash_fresh = true
	_flash.visible = true


## The flash counts its 257 ms from its first drawn frame, at most FLASH_STEP_MS a frame, so a long frame right after
## the blow (a sound or blood effect loading, a slow machine) can't end it before it was ever drawn.
const FLASH_STEP_MS := 50.0
var _flash_fresh := false


func _process(delta: float) -> void:
	if _flash_left > 0.0:
		if _flash_fresh:
			_flash_fresh = false   # the frame it went up in: drawn whole
		else:
			_flash_left -= minf(delta * 1000.0, FLASH_STEP_MS)
		_flash.visible = _flash_left > 0.0
	if player == null or player.stats.is_empty():
		return
	var g := gauges_shown()
	_apply_mode()
	for n: CanvasItem in [_vial, _spell]:
		n.visible = g
	_compass.visible = g and not fullscreen
	_full_compass.visible = g and fullscreen
	detect_compass.visible = _compass.visible and not _compass_meta.is_empty()
	full_detect_compass.visible = _full_compass.visible and _full_compass.texture != null
	detect_compass.player = player
	full_detect_compass.player = player
	_tip_tick(delta)
	var st: Dictionary = player.stats
	wounds_shown = int(st["wounds"])
	vial_frame = frame_for(wounds_shown, int(st["wounds_max"]))
	spell_frame = frame_for(int(st.get("spell_points", 0)), int(st.get("spell_points_max", 0)))
	_vial.texture = _frame("ENGY01", vial_frame)
	_spell.texture = _frame("ENGY02", spell_frame)
	_update_compass()
	_update_aim()
	_update_snek()
	update_portrait(st)
	_update_air_bar()
	_update_crosshair()


## In the port's HUD strip these are layout positions.
const FULL_VIALS := [Vector2(10, 393), Vector2(55, 393)]
const FULL_AIM := Vector2(148, 445)
var fullscreen := false
## In a window wider than 4:3 the original's corners are the window's corners, so the Full Screen View's vials and
## bullseye hang off the bottom-left corner and the globe off the bottom-right (in the centred 640 x 480 strip they sat
## mid-screen, the SP vial under the portrait). Layout units, the HUD's scale.
var _corner_l := Node2D.new()
var _corner_r := Node2D.new()
var _vial_index := [-1, -1]
var _mode_applied := -1
var _panel: Array = []
var _full_compass := Sprite2D.new()
var _full_compass_tex: Array = []
var _vial_home := [Vector2.ZERO, Vector2.ZERO]


func _apply_mode() -> void:
	var fs: bool = bool(player.stats.get("fullscreen", false))
	if int(fs) == _mode_applied:
		return
	_mode_applied = int(fs)
	fullscreen = fs
	if _vial_home[0] == Vector2.ZERO:
		_vial_home = [_vial.position, _spell.position]
		_vial_index = [_vial.get_index(), _spell.get_index()]
	for n: CanvasItem in _panel + _ext:
		n.visible = not fs
	portrait.visible = not fs
	for i in 2:
		var v: Sprite2D = [_vial, _spell][i]
		var to: Node2D = _corner_l if fs else _root
		if v.get_parent() != to:
			v.reparent(to, false)
			if not fs:
				_root.move_child(v, _vial_index[i])   # back under the tooltip, as before
	_vial.position = FULL_VIALS[0] if fs else _vial_home[0]
	_spell.position = FULL_VIALS[1] if fs else _vial_home[1]
	for n: CanvasItem in [_vial, _spell]:
		n.reset_physics_interpolation()   # a jump in one frame, not a slide (project physics interpolation)
	_layout()


func _add_full_compass() -> void:
	var m: Variant = Data.read_json(Data.build_dir.path_join("menus/ui/images.json"))
	var e: Array = m.get("COMP01", []) if m is Dictionary else []
	_full_compass.visible = false
	if e.is_empty():
		return
	_full_compass.centered = false
	_full_compass.position = Vector2(e[0]["offset"][0], e[0]["offset"][1])
	_corner_r.add_child(_full_compass)
	for f: Variant in e[0]["frames"]:
		_full_compass_tex.append(Data.load_png(Data.build_dir.path_join("menus/ui").path_join(str(f))))


## Layout positions of the gauges now (tests).
func gauge_positions() -> Dictionary:
	return {"wounds": _vial.position, "spell": _spell.position,
		"compass": _full_compass.position if fullscreen else _compass.position, "panel": not _panel.is_empty() and _panel[0].visible}


## Where the gauges are drawn in the window now (tests): name -> screen rect.
func gauge_screen_rects() -> Dictionary:
	var out := {}
	for pair: Array in [["wounds", _vial], ["spell", _spell], ["compass", _full_compass if fullscreen else _compass], ["portrait", portrait]]:
		var s: Sprite2D = pair[1]
		var sz := s.texture.get_size() if s.texture != null else Vector2.ZERO
		out[pair[0]] = Rect2(s.get_global_transform() * Vector2.ZERO, sz * s.get_global_transform().get_scale())
	return out


## Whole-number pixel scale for the HUD art: one step per 480 rows (720p x1, 1080p x2, 1440p x3, 2160p x4), capped so
## the 640x480 layout fits the width. The panel keeps the share of the screen's height it had at 640x480, and whole
## steps keep the pixel art crisp.
static func scale_for(vp: Vector2) -> int:
	var forced: int = preload("res://scripts/settings.gd").hud_size()
	if forced > 0:
		return clampi(forced, 1, max_size(vp))
	return maxi(1, int(minf(vp.x / 640.0, vp.y / 480.0)))   # one whole step per 480 rows: the original's share


## The largest forced HUD SIZE for a window. Everything drawn at the HUD's scale lies in the 640-wide strip's bottom
## rows (the Command Bar, the options, spellbook and chat bars: 100 rows each) or hangs off the window's corners
## (LINE00, SNEK00, the Full Screen View's vials and globe), so the cap is the width and the bar's height at most half
## the window, not the whole 640 x 480 layout (that cap made every size X1 in a 1600 x 900 window, and X3 = X4 at
## 1440p). MORE OPTIONS offers only these.
const BAR_ROWS := 100.0
static func max_size(vp: Vector2) -> int:
	return clampi(mini(int(vp.x / LAYOUT.x), int(vp.y / (2.0 * BAR_ROWS))), 1, 4)


## A small "+" at the centre of the 3D view (the SCREEN SIZE view's centre) while mouselook is on: not with the free
## pointer (the "+" cursor mode, cursor movement), a screen up, or a dead player. Its arms and line width follow the
## HUD's scale.
var _cross := Control.new()
const CROSS_ARM := 6.0           # layout pixels from the centre
const CROSS_COLOUR := Color(1.0, 1.0, 1.0, 0.85)
const CROSS_EDGE := Color(0.0, 0.0, 0.0, 0.6)


func crosshair_shown() -> bool:
	return _cross.visible


## The crosshair's centre on the screen.
func crosshair_at() -> Vector2:
	return _cross.position


func _update_crosshair() -> void:
	var on: bool = preload("res://scripts/settings.gd").crosshair() and visible and not get_tree().paused \
		and preload("res://scripts/mouse_mode.gd").get_mode() == Input.MOUSE_MODE_CAPTURED and not bool(player.get("dead"))
	if on:
		var vp := get_viewport().get_visible_rect().size
		var lv: Node = get_parent()
		var c: Vector2 = (lv.view_rect(vp) as Rect2).get_center() if lv != null and lv.has_method("view_rect") else vp / 2.0
		if c != _cross.position:
			_cross.position = c
			_cross.queue_redraw()
	if on != _cross.visible:
		_cross.visible = on
		_cross.queue_redraw()


func _draw_crosshair() -> void:
	var k := float(scale_for(get_viewport().get_visible_rect().size))
	var arm := roundf(CROSS_ARM * k)
	var w := maxf(2.0, k)
	var h := Rect2(-arm, -w / 2.0, 2.0 * arm, w)
	var v := Rect2(-w / 2.0, -arm, w, 2.0 * arm)
	for r: Rect2 in [h, v]:
		_cross.draw_rect(r.grow(1.0), CROSS_EDGE)
	for r: Rect2 in [h, v]:
		_cross.draw_rect(r, CROSS_COLOUR)


## The compass (HUD frame 0x2E659): COMP00.BSI (73 x 74, 36 frames) at its offset (525,387), frame =
## (heading & 2047) x 10 / 568 mod 36 (code). The small-panel COMP01 belongs with Tab's Full Screen View (M6).
const COMPASS_FRAMES := 36
var compass_frame := -1
var compass_loads := 0           # frames loaded (for tests)
var _compass_tex: Array = []
var _compass := Sprite2D.new()
var _compass_meta: Array = []


## The original's heading (2048 a turn) for a Godot yaw. Guess on the sense: XnGine is left-handed (y down), so turning
## right raises the heading, while a Godot yaw grows turning left; yaw 0 (facing -z, XnGine +z) is heading 0.
func gauges_shown() -> bool:
	var bar: Variant = player.get("spellbook_bar") if player != null else null
	return bar == null or not is_instance_valid(bar) or not bar.visible


static func heading_of(yaw: float) -> int:
	return posmod(int(roundf(-yaw * 2048.0 / TAU)), 2048)


static func compass_frame_for(heading: int) -> int:
	return (heading & 2047) * 10 / 568 % COMPASS_FRAMES


func _update_compass() -> void:
	if _compass_tex.is_empty() or player == null:
		return
	var f := compass_frame_for(heading_of(float(player.get("yaw"))))
	if f != compass_frame or (fullscreen and _full_compass.texture == null):
		compass_frame = f
		_compass.texture = _compass_tex[clampi(f, 0, _compass_tex.size() - 1)]
		if not _full_compass_tex.is_empty():
			_full_compass.texture = _full_compass_tex[clampi(f, 0, _full_compass_tex.size() - 1)]


func _add_compass() -> void:
	var m: Variant = Data.read_json(Data.build_dir.path_join("spells/ui/images.json"))
	_compass_meta = m.get("COMP00", []) if m is Dictionary else []
	if _compass_meta.is_empty():
		return
	_compass.centered = false
	_compass.position = Vector2(_compass_meta[0]["offset"][0], _compass_meta[0]["offset"][1])
	_root.add_child(_compass)
	for f: Variant in _compass_meta[0]["frames"]:   # all 36 at once: turning never loads from disk
		_compass_tex.append(Data.load_png(Data.build_dir.path_join("spells/ui").path_join(str(f))))
		compass_loads += 1


## The compass's Detect pointer and information bar (detect_compass.gd), on COMP00 (73 x 74, the bar in the panel's 19
## rows below it) and on the Full Screen View's COMP01 (88 x 88 at the bottom edge, the bar above it).
var detect_compass := DetectCompass.new()
var full_detect_compass := DetectCompass.new()


func _add_detect_compass() -> void:
	var c0 := _compass.position
	detect_compass.centre = c0 + Vector2(36.5, 37.0)
	detect_compass.radius = 33.0
	detect_compass.bar_top = c0.y + 76.0
	detect_compass.visible = false
	_root.add_child(detect_compass)
	var c1 := _full_compass.position
	full_detect_compass.centre = c1 + Vector2(44.0, 44.0)
	full_detect_compass.radius = 38.0
	full_detect_compass.bar_top = c1.y - DetectCompass.BAR_H - 2.0
	full_detect_compass.visible = false
	_corner_r.add_child(full_detect_compass)


## The Command Bar's buttons (hotspots 0xED838, read from GAME.EXE into build/spells/ui.json): name -> Rect2. Built so
## far: the spellbook (handler 0x2E78E) and the compass (0x2E8BC). The rest wait for their screens.
var _buttons := {}


## LINE00 (0x12EA7): drawn while the bow's aim test (missile.gd aim_target, 0x4A90E) finds a creature in the line of
## fire, at (532,8) of the 640 x 480 screen (the Full Screen View's (148,445) waits ). The port's HUD is a strip at the
## bottom, so the icon is placed against the window's top edge.
var _aim := Sprite2D.new()
var _aim_layer := CanvasLayer.new()
const AIM_LAYER := 7   # above the messages (6), under every menu screen


func aim_icon_shown() -> bool:
	return _aim.visible and _aim.texture != null


func _update_aim() -> void:
	var c: Variant = player.get("combat") if player != null else null
	var on := false
	if c != null and c.missile != null and c.missile.is_bow(c.weapon_type) and not get_tree().paused:
		on = c.missile.aim_target() != null
	if on and _aim.texture == null:
		_aim.texture = _frame("LINE00", 0)
	_aim.visible = on and visible   # its own layer: hidden with the HUD


## SNEK00 (0x12E47): drawn while sneak mode is on (+0x226 & 0x40) and [0x16FFBB] (0x12E50; assumed: play running, read
## as "not paused" as for LINE00), at (580,8) of the 640 x 480 screen, or (100,445) in the Full Screen View ([0x16BF58]
## & 1; drawer 0x14E1C at 0x12E80 / 0x12EA2), just before LINE00 (0x12EA7): right of the aim icon's (532,8) on the
## Command Bar screen, left of its (148,445) in the Full Screen View. The art is HUD art (build/hud, hud.json); the
## name and positions are read from the code into menus.json "sheet" "snek". Like LINE00, the Command Bar position is
## placed against the window's top edge.
var _snek := Sprite2D.new()
var _snek_meta: Dictionary = {}


func snek_icon_shown() -> bool:
	return _snek.visible and _snek.texture != null


## The icon's position on the 640 x 480 screen in the current HUD mode (tests).
func snek_at() -> Vector2:
	var key := "at_full_view" if fullscreen else "at"
	var a: Array = _snek_meta.get(key, [0, 0])
	return Vector2(a[0], a[1])


func _add_snek() -> void:
	_snek.centered = false
	_snek.visible = false
	_snek.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_snek)
	var m: Variant = Data.read_json(Data.build_dir.path_join("menus/menus.json"))
	var e: Variant = m.get("sheet", {}).get("snek", {}) if m is Dictionary else {}
	if not (e is Dictionary) or (e as Dictionary).is_empty():
		return
	_snek_meta = e
	_snek.texture = _frame(str(e.get("name", "SNEK00")), 0)


func _update_snek() -> void:
	_snek.visible = _snek.texture != null and bool(player.stats.get("sneak", false)) and not get_tree().paused


## The Command Bar's window rect (the PANEL strip with the port's stone lips); empty in the Full Screen View, where
## no panel is drawn. The sneak vignette (sneak_view.gd) stops at its top edge.
func panel_rect() -> Rect2:
	if fullscreen or _panel.is_empty():
		return Rect2()
	var k := _root.scale.x
	var top := float((_meta["PANEL"][0]["offset"] as Array)[1])   # 380 (the panel's BSI offset)
	var w := LAYOUT.x + (2.0 * EXT_W if not _ext.is_empty() else 0.0)
	var x0 := -EXT_W if not _ext.is_empty() else 0.0
	return Rect2(_root.position + Vector2(x0, top) * k, Vector2(w, LAYOUT.y - top) * k)


func buttons() -> Dictionary:
	if _buttons.is_empty():
		var u: Variant = Data.read_json(Data.build_dir.path_join("spells/ui.json"))
		for h: Dictionary in (u.get("command_bar_hotspots", []) if u is Dictionary else []):
			var r: Array = h["rect"]
			_buttons[str(h["name"])] = Rect2(r[0], r[1], r[2] - r[0], r[3] - r[1])
	return _buttons


## A click at a 640x480 layout point. True when a button took it. Inactive in the Full Screen View.
func click(at: Vector2) -> bool:
	if player == null or fullscreen:
		return false
	for nm: String in buttons():
		var r: Rect2 = _buttons[nm]
		if at.x < r.position.x or at.x > r.end.x or at.y < r.position.y or at.y > r.end.y:
			continue
		match nm:
			"sheet", "automap":
				# the character sheet (hotspot 0, the portrait) / the automap, through the level
				var lv := player.get_parent()
				var fn := "open_sheet" if nm == "sheet" else "open_automap"
				if lv != null and lv.has_method(fn) and not player.window_open():
					lv.call(fn)
				return true
			"inventory":
				var inv: Variant = player.get("inventory_screen")
				if inv != null and not player.window_open():
					inv.open(player)
				return true
			"options":
				var bar: Variant = player.get("options_bar")
				if bar != null and not bar.is_open:
					bar.open_bar()
				return true
			"help":
				help.show_topic(HELP_TOPIC, HELP_PAGES, player)   # code (0x2EA45): the play screen's 5 pages
				return true
			"spellbook":
				if player.get("spellbook_bar") != null and not player.window_open():
					player.spellbook_bar.open(player)
				return true
			"compass":
				# code (0x2E8BC -> 0x551C5): the eight hot keys through the message queue
				var inv: Variant = player.get("inventory_screen")
				var namer := func(it: Dictionary) -> String:
					return str(inv.label_for(it)[0]) if inv != null else str(it.get("name", ""))
				for line: String in player.caster.key_lines(namer):
					player.message.emit(line)
				return true
	return false


## The play screen's help (topic 11, HELP11-15; auto 0x12F87, "?" 0x2EA45).
const HelpPage := preload("res://scripts/help_page.gd")
const UiStack := preload("res://scripts/ui_stack.gd")
const MessageLine := preload("res://scripts/message_line.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const HELP_TOPIC := 11
const HELP_PAGES := 5
const TIP_MS := 18 * 54.925   # the menu tooltip rule (0x125BD)
## A Command Bar tooltip came up behind the open spellbook bar. Tooltips draw on a layer above every screen
## (menu_screen.gd's too), and the bar's hotspots give none while a screen or bar covers it.
const TIP_LAYER := 40
var help: CanvasLayer = null
var tooltip := ""
var _tip_node := Node2D.new()
var _tip_layer := CanvasLayer.new()
var _tip_root := Node2D.new()
var _tip_at := Vector2.ZERO
var _tip_still := 0.0
var _tip_btn := ""
var _tip_shown := ""


func button_name_at(at: Vector2) -> String:
	for nm: String in buttons():
		var r: Rect2 = _buttons[nm]
		if at.x >= r.position.x and at.x <= r.end.x and at.y >= r.position.y and at.y <= r.end.y:
			return nm
	return ""


func tooltip_for(nm: String) -> String:
	var u: Variant = Data.read_json(Data.build_dir.path_join("spells/ui.json"))
	for h: Dictionary in (u.get("command_bar_hotspots", []) if u is Dictionary else []):
		if str(h["name"]) == nm:
			return str(h.get("tooltip", ""))
	return ""


## The pointer at a layout point (free cursor): the Command Bar's tooltips (exported, 0xE8331).
func hover(at: Vector2) -> void:
	var b := "" if fullscreen else button_name_at(at)
	if b != _tip_btn:
		_tip_btn = b
		if b != _tip_shown:
			_tip_shown = ""
	if absf(at.x - _tip_at.x) >= 4.0 or absf(at.y - _tip_at.y) >= 4.0:
		_tip_at = at
		_tip_still = 0.0
		if tooltip != "":
			tooltip = ""
			_tip_node.queue_redraw()


## A screen, bar or help page is over the Command Bar: its hotspots are hidden (no clicks, no tooltips).
func covered() -> bool:
	if player == null or not visible or (help != null and help.visible) or UiStack.any_up():
		return true
	if player.has_method("window_open") and player.window_open():
		return true
	var bar: Variant = player.get("options_bar")
	if bar != null and is_instance_valid(bar) and bar.is_open:
		return true
	return get_tree().paused


func _tip_tick(delta: float) -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or covered():
		_tip_btn = ""
		if tooltip != "":
			tooltip = ""
			_tip_node.queue_redraw()
		return
	if _tip_btn == "" or tooltip != "" or _tip_shown == _tip_btn:
		return
	_tip_still += delta * 1000.0
	if _tip_still > TIP_MS:
		tooltip = tooltip_for(_tip_btn)
		_tip_shown = _tip_btn
		_tip_node.queue_redraw()


func _draw_tip() -> void:
	if tooltip == "" or not visible:
		return
	var f1: RefCounted = BsFont.load_font(1)
	var tw := float(f1.measure(tooltip)) if f1 else tooltip.length() * 8.0
	var s: float = tip_text_scale(tw)   # TEXT SIZE
	var at := _tip_at + Vector2(10, -24 * s)   # assumed: above the pointer on the bar (kept on the screen)
	at.x = clampf(at.x, 4.0, maxf(4.0, LAYOUT.x - 8.0 - tw * s))
	_tip_node.draw_set_transform(at, 0.0, Vector2(s, s))
	MessageLine.draw_boxed(_tip_node, Vector2.ZERO, tooltip)
	_tip_node.draw_set_transform(Vector2.ZERO)


## TEXT SIZE's share for the Command Bar's tooltip, kept inside the 640-wide layout.
static func tip_text_scale(tw: float) -> float:
	return clampf(preload("res://scripts/settings.gd").text_scale(), 1.0, maxf(1.0, (LAYOUT.x - 12.0) / maxf(tw, 1.0)))


## With the cursor free (not mouselook), a left click on the Command Bar presses its buttons. Taken in _input, so the
## click is handled before player input sees it as SELECT. The left button here is the pointer's UI click, as on every
## menu, not the SELECT action. Screens that are up (inventory, bar, options) keep their clicks.
func _input(e: InputEvent) -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or covered():
		return
	if e is InputEventMouseMotion:
		hover(((e as InputEventMouseMotion).position - _root.position) / _root.scale.x)
		return
	if e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var at := ((e as InputEventMouseButton).position - _root.position) / _root.scale.x
		if at.y >= 380.0 and click(at):
			get_viewport().set_input_as_handled()


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := float(scale_for(vp))
	_root.scale = Vector2(k, k)
	_root.position = Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), vp.y - LAYOUT.y * k)
	_tip_root.scale = _root.scale
	_tip_root.position = _root.position
	_aim.scale = Vector2(k, k)
	# the original's distance from the right edge, from the window's right edge (the corner on widescreen)
	_aim.position = Vector2(vp.x - (LAYOUT.x - AIM_AT.x) * k, AIM_AT.y * k)
	_corner_l.scale = Vector2(k, k)
	_corner_l.position = Vector2(0.0, vp.y - LAYOUT.y * k)
	_corner_r.scale = Vector2(k, k)
	_corner_r.position = Vector2(vp.x - LAYOUT.x * k, vp.y - LAYOUT.y * k)
	if fullscreen:   # code (0x12EA7): LINE00 at (148,445) in the Full Screen View, with the vials
		_aim.position = _corner_l.position + FULL_AIM * k
	_snek.scale = Vector2(k, k)
	var sa := snek_at()   # SNEK00 sits beside LINE00: in the Full Screen View it hangs off the same corner
	_snek.position = _corner_l.position + sa * k if fullscreen else Vector2(vp.x - (LAYOUT.x - sa.x) * k, sa.y * k)   # beside LINE00


## The panel ends in a short stone lip on each side that fades out with an ordered dither, instead of stopping abruptly
## (it doesn't fill the screen). The stone continues the panel's own, in its palette (game/art/hud_extension.png).
const EXT_W := 48.0
var _ext: Array = []
var _lip: Image = null
const BAYER := [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]


## The right-hand lip (its left edge touches the panel); the left one is its mirror.
func lip_image() -> Image:
	if _lip != null:
		return _lip
	var path := "res://art/hud_extension.png"
	var src: Image = null
	if ResourceLoader.exists(path):
		src = (load(path) as Texture2D).get_image()
	else:
		src = Image.load_from_file(ProjectSettings.globalize_path(path))
	if src == null:
		return null
	src.convert(Image.FORMAT_RGBA8)
	var w := int(EXT_W)
	_lip = Image.create(w, src.get_height(), false, Image.FORMAT_RGBA8)
	for y in src.get_height():
		for x in w:
			# solid for the inner half (dither holes there let the world brighten it), then dithered out
			var keep := clampf(2.0 - 2.0 * float(x) / float(w - 1), 0.0, 1.0)
			var threshold: float = (BAYER[(y % 4) * 4 + (x % 4)] + 0.5) / 16.0
			var c := src.get_pixel(x, y)
			c.a = 1.0 if keep > threshold else 0.0
			_lip.set_pixel(x, y, c)
	return _lip


func _add_extensions() -> void:
	var img := lip_image()
	if img == null:
		return
	var tex := ImageTexture.create_from_image(img)
	for side in [-1, 1]:
		var s := Sprite2D.new()
		s.texture = tex
		s.centered = false
		s.flip_h = side < 0
		s.position = Vector2(-EXT_W if side < 0 else LAYOUT.x, LAYOUT.y - 100.0)
		_root.add_child(s)
		_ext.append(s)


## The screen x range (left, right) the panel and its lips cover at viewport size `vp` (for tests).
func extension_reach(vp: Vector2) -> Vector2:
	var k := float(scale_for(vp))
	var x0 := roundf((vp.x - LAYOUT.x * k) / 2.0)
	if _ext.is_empty():
		return Vector2(x0, x0 + LAYOUT.x * k)
	return Vector2(x0 - EXT_W * k, x0 + (LAYOUT.x + EXT_W) * k)


func _sprite(e: Dictionary, frame: int) -> Sprite2D:
	var s := Sprite2D.new()
	s.centered = false
	s.position = Vector2(e["offset"][0], e["offset"][1])
	s.texture = _load(e["frames"][frame])
	return s


func _frame(nm: String, frame: int) -> Texture2D:
	var entries: Array = _meta.get(nm, [])
	if entries.is_empty():
		return null
	var frames: Array = entries[0]["frames"]
	return _load(frames[clampi(frame, 0, frames.size() - 1)])


func _load(file: String) -> Texture2D:
	if not _tex.has(file):
		_tex[file] = Data.load_png(_dir().path_join(file))
	return _tex[file]


func _dir() -> String:
	return Data.build_dir.path_join("hud")


# --- the portrait: the Command Bar's face is a crop of the dressed doll (paper_doll.gd; code 0x567B0-0x56901): the
# composite's (eyes - (70, 35), 149 x 100) rect, transparent pixels black, at (0,380), with FRAM00 over it. It wears
# what the doll wears (a helmet shows; weapons never reach that rect).
const Portrait := preload("res://scripts/portrait.gd")
const PaperDoll := preload("res://scripts/paper_doll.gd")
var portrait := Sprite2D.new()
var _portrait_frame: Sprite2D = null
var _portrait_sig: Array = []


## Recompose when the face, the worn items or Childguard changed (a stats record without a face keeps the art's
## empty frame).
func update_portrait(st: Dictionary) -> void:
	if not st.has("face"):
		if _portrait_sig != ["none"]:
			_portrait_sig = ["none"]
			var black := Image.create(int(Portrait.HUD_RECT.size.x), int(Portrait.HUD_RECT.size.y), false, Image.FORMAT_RGBA8)
			black.fill(Color.BLACK)
			portrait.texture = ImageTexture.create_from_image(black)
		return
	var inv: RefCounted = player.get("inventory") if player != null else null
	var sig := PaperDoll.signature(st, inv)
	if sig == _portrait_sig:
		return
	_portrait_sig = sig
	var doll := PaperDoll.for_character(st, inv)
	if doll.get("image") == null:
		var black := Image.create(149, 100, false, Image.FORMAT_RGBA8)
		black.fill(Color.BLACK)
		portrait.position = Vector2(PaperDoll.HUD_FACE.position)
		portrait.texture = ImageTexture.create_from_image(black)
		return
	portrait.position = Vector2(PaperDoll.HUD_FACE.position)
	portrait.texture = ImageTexture.create_from_image(PaperDoll.hud_face(doll))
	if _portrait_frame == null:
		_portrait_frame = Sprite2D.new()
		_portrait_frame.centered = false
		var fr: Variant = Data.read_json(Data.build_dir.path_join("items/doll/frame.json"))
		var e: Array = fr.get("FRAM00", []) if fr is Dictionary else []
		if not e.is_empty():
			_portrait_frame.position = Vector2(e[0]["offset"][0], e[0]["offset"][1]) - portrait.position
			_portrait_frame.texture = Data.load_png(Data.build_dir.path_join("items/doll").path_join(str(e[0]["frames"][0])))
		portrait.add_child(_portrait_frame)


## The air bar (code 0x1E5E8, drawn straight into the frame: 7 px at x 610-616, bottom row 219, height n half-seconds
## while 0 < n <= 500; red under 5 s, else green; water.gd). On the right-hand corner layer, so in a window wider than
## 4:3 it keeps to the window's right edge as the original's sits at the frame's.
const Water := preload("res://scripts/water.gd")
var _air := ColorRect.new()


func _update_air_bar() -> void:
	if _air.get_parent() == null:
		_air.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_corner_r.add_child(_air)
	var b := air_bar_layout()
	_air.visible = b["visible"]
	if b["visible"]:
		_air.position = (b["rect"] as Rect2).position
		_air.size = (b["rect"] as Rect2).size
		_air.color = b["colour"]


## {visible, rect (layout px), colour} for the player's air now.
func air_bar_layout() -> Dictionary:
	var n := int(player.get("air_left")) if player != null and player.get("air_left") != null else -1
	var b := Water.bar(n)
	var h := int(b["height"])
	return {"visible": b["visible"] and not bool(player.get("dead")),
		"rect": Rect2(Water.BAR_X, Water.BAR_BOTTOM + 1 - h, Water.BAR_W, h),
		"colour": Water.BAR_RED if b["red"] else Water.BAR_GREEN}
