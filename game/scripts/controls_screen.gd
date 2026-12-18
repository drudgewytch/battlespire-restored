extends "res://scripts/menu_screen.gd"
## The CONTROLS screen (GAME.EXE 0x1F481 sections 1-2). CONTROLS.BSI has the labels baked in; 13 buttons (0xED3B8,
## tooltips 0xE842D); it pauses (0x16FFB2) and queues help topic 21.
## - Key slots: three columns (x 176-240 / 368-432 / 560-624), rows of 32 px from y 16, only the top 16 px of a
##   row hit (code). Column 3's hit box is y 16-32 in the original, so LANTERN (slot 25) can't be clicked: bug fix,
##   both of its rows hit. Each slot shows its key's name (0xE80C5 / 0xED50E), red
##   when another slot has the same code (0x200AE).
## - A click on a slot shows "Press desired key..." (0xD12C5) and "Hit the key or mouse button..." (0xD130A), then
##   takes the first key or mouse button. Esc and F1-F8 are reserved (0xE8291): their message (0xD134B) and it keeps
##   waiting (no cancel; Esc is reserved, as in the original).
## - Sliders (p = (x - x0) x 100 / w): X / Y sensitivity p x 3/100 + 0.01; double-click p/10 + 8 ticks; TURN RATE
##   p x 256/100 clamped 10-255 into the player's stats (bug fix: the original wraps 256 to 128).
## - DEFAULT: the original preset (keys, sensitivities, reverse, double-click; 0x1F703). Port pill "WASD" beside it:
##   the preset (tooltip marks it non-original). It read as foreign, so it is built from the game's own art at run
##   time: VIEW.BSI's stone pill with its lettering taken out, and W A S D cut from the FORWARDS label, placed right of
##   the gargoyle.
## - Port slot CURSOR TOGGLE (requested modern option, bindings.gd PORT_ACTIONS) in column 3's free last row,
##   beside CURSOR: labelled "TOGGLE" with letters cut from the screen's own labels; rebinds like the others and
##   counts in the duplicate check. DEFAULT unbinds it, WASD binds it.
## - DEFAULT unbinds them, WASD binds X and left Shift.
## - DOUBLE CLICK RATE's bar is empty at its default: 8 ticks is the slider's minimum (fill (v - 8) / 10 x 169).
## - Exit: refused with "You have duplicate definitions." (0xD12EA) while duplicates exist; otherwise saves, rebuilds
##   the InputMap and unpauses (0x1F757). "?" = help topic 21.

signal closed

const HelpPage := preload("res://scripts/help_page.gd")
const Settings := preload("res://scripts/settings.gd")

enum B { REVERSE, SENS_X, SENS_Y, COL1, COL2, COL3, DCLICK, DEFAULT, TURN, VIEW, CURSOR, EXIT, HELP, WASD, TOGGLE, HOLSTER, SPRINT, SCORES }
const COL_X := [176.0, 368.0, 560.0]
const SLOT_W := 64.0
const ROW_TOP := 16.0
const ROW_H := 32.0
const HIT_H := 16.0
const HELP_TOPIC := 21
const VIEW_AT := Vector2(451, 311)     # code: the highlight's place
const CURSOR_AT := Vector2(548, 311)
## Port pill: the WASD preset, right of DEFAULT (256,416)-(366,453) and its gargoyle; VIEW.BSI's 75 x 26.
const WASD_PILL := Rect2(418, 422, 74, 25)
const WASD_TIP := "Modern keys: WASD to move, mouse to look."
## Port: from the front end's OPTIONS hub there is no character, and TURN RATE and VIEW / CURSOR are the character's.
const NO_CHARACTER := "Turn rate and view or cursor mode are set for each character, in play."
## Port slot: CURSOR TOGGLE, column 3's last row (inclusive rect like the others).
const PORT_SLOT := 26
const TOGGLE_SLOT := Rect2(560, 368, 64, 16)
const TOGGLE_TIP := "Modern: tap to turn the + cursor on and off."
## HOLSTER and SPRINT, all_codes slots 26 + their port index (3 and 4); rows 12 and 13 of column 1, the key box
## left of the gargoyle (inclusive rects like the others).
const HOLSTER_SLOT_I := 29
const SPRINT_SLOT_I := 30
const HOLSTER_SLOT := Rect2(140, 400, 64, 16)
const SPRINT_SLOT := Rect2(140, 432, 64, 16)
const HOLSTER_TIP := "Modern: put your weapon or spell away, or draw it. You move faster."
const SPRINT_TIP := "Modern: hold to sprint. Your weapon goes away. No fighting or casting."
## SCORES (held: the scoreboard), column 3's row under TOGGLE, all_codes slot 26 + 5.
const SCORES_SLOT_I := 31
const SCORES_SLOT := Rect2(560, 400, 64, 16)
const SCORES_TIP := "Modern: hold to see the scores in a network game."
## The port slots' unbind, said when one waits for its key.
const CLEAR_HINT := "Delete or Backspace: no key."
## The port slots drawn on the screen (all_codes index -> rect). The quick keys (27, 28) are set on MORE OPTIONS.
const PORT_RECTS := {PORT_SLOT: TOGGLE_SLOT, HOLSTER_SLOT_I: HOLSTER_SLOT, SPRINT_SLOT_I: SPRINT_SLOT, SCORES_SLOT_I: SCORES_SLOT}
## The port's own slots can be left without a key: Delete or Backspace while one waits. The original's slots keep the
## original's rule (every action has a key, Esc reserved).
const PORT_CLEAR := "Delete or Backspace: no key."
const CLEAR_KEYS := [KEY_DELETE, KEY_BACKSPACE]
## Letters cut from the screen's own labels (CONTROLS.BSI): [x0, x1, label row top]; rows are 32 px from y 16.
const GLYPHS := {"W": [289, 303, 16], "A": [303, 314, 16], "S": [338, 348, 16], "D": [327, 338, 16],
	"T": [256, 267, 176], "O": [266, 277, 240], "G": [58, 69, 304], "L": [256, 265, 80], "E": [266, 276, 80],
	"H": [28, 38, 80], "R": [257, 267, 112], "P": [28, 38, 272], "I": [17, 22, 16], "N": [23, 33, 16], "C": [17, 27, 80]}
const LABEL_H := 18
const SLOT_BOX := Color8(8, 16, 8)   # the baked key boxes (y 16-32 of a row), sampled from CONTROLS.BSI
const FILL := Color8(235, 0, 0)   # capture S39: plain bright red
const HIGHLIGHT := Color(1, 1, 1, 0.25)
const TEXT_RED := Color8(220, 40, 40)

var player: Node = null
var _told_no_character := false   # once per drag: the TURN RATE bar with no character
var ctrl := {}                 # the working copy (keys, sens_x, sens_y, mouse_reverse, double_click_ticks)
var waiting := -1              # the slot waiting for a key
var help: CanvasLayer = null
var _lamp: Sprite2D = null
var _view: Sprite2D = null
var _cursor: Sprite2D = null
var _layer := Node2D.new()
var _slot_box := Color(0, 0, 0, 0)


func _init() -> void:
	super._init()   # layer, PROCESS_MODE_ALWAYS, hidden
	place = Place.FULL
	pause_world = true   # code (0x1F481 increments 0x16FFB2)


func _ready() -> void:
	super._ready()
	layer = 17
	setup("CONTROLS", table("CONTROLS"))
	if buttons.size() > B.COL3:
		buttons[B.COL3]["rect"] = Rect2(560, 16, 64, 48)   # bug fix: both of column 3's rows (LANTERN)
	buttons.append({"rect": WASD_PILL, "key": null, "flags": 0x23, "tooltip": WASD_TIP})
	buttons.append({"rect": TOGGLE_SLOT, "key": null, "flags": 0x23, "tooltip": TOGGLE_TIP})
	buttons.append({"rect": HOLSTER_SLOT, "key": null, "flags": 0x23, "tooltip": HOLSTER_TIP})
	buttons.append({"rect": SPRINT_SLOT, "key": null, "flags": 0x23, "tooltip": SPRINT_TIP})
	buttons.append({"rect": SCORES_SLOT, "key": null, "flags": 0x23, "tooltip": SCORES_TIP})
	_build_port_art()
	_lamp = add_art("MREV00")
	_view = add_art("VIEW")
	_view.position = VIEW_AT
	_cursor = add_art("CURSOR")
	_cursor.position = CURSOR_AT
	_layer.draw.connect(_draw_layer)
	root.add_child(_layer)
	root.move_child(_layer, root.get_child_count() - 3)
	help = HelpPage.new()
	add_child(help)
	help.layer = 18
	pressed.connect(_on_pressed)
	dragged.connect(_on_dragged)


func open_controls(who: Node) -> void:
	if is_open:
		return
	player = who
	_told_no_character = false
	ctrl = Settings.controls()
	waiting = -1
	if player != null and player.get("stats") is Dictionary:
		player.stats["turn_rate"] = maxi(int(player.stats.get("turn_rate", Settings.TURN_RATE_DEFAULT)), 10)   # 0x1F494
		if not player.stats.has("movement_mode"):
			player.stats["movement_mode"] = Settings.MOVEMENT_MODE_DEFAULT
	open()
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	help.queue_auto(HELP_TOPIC, 1, player)   # code (0x1F518)
	refresh()


func refresh() -> void:
	if _lamp:
		_lamp.visible = bool(ctrl.get("mouse_reverse", false))
	var cursor_mode: bool = _stats().get("movement_mode", "view") == "cursor"
	if _view:
		_view.visible = not cursor_mode
	if _cursor:
		_cursor.visible = cursor_mode
	_layer.queue_redraw()


func _stats() -> Dictionary:
	return player.stats if player != null and player.get("stats") is Dictionary else {}


## The key slot under a layout point, -1 for none (only the top 16 px of a row hit).
func slot_at(p: Vector2) -> int:
	for i: int in [HOLSTER_SLOT_I, SPRINT_SLOT_I, SCORES_SLOT_I]:
		var r: Rect2 = PORT_RECTS[i]
		if p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y:
			return i
	for col in 3:
		var x0: float = COL_X[col]
		if p.x < x0 or p.x > x0 + SLOT_W:
			continue
		var dy := p.y - ROW_TOP
		if col == 2 and p.y >= TOGGLE_SLOT.position.y and p.y <= TOGGLE_SLOT.end.y:
			return PORT_SLOT
		if dy < 0.0 or fmod(dy, ROW_H) >= HIT_H:
			return -1
		var row := int(dy / ROW_H)
		var i := col * 12 + row
		if row >= 12 or i >= Bindings.ACTIONS.size():
			return -1
		return i
	return -1


func slot_rect(i: int) -> Rect2:
	if PORT_RECTS.has(i):
		return PORT_RECTS[i]
	var col := 0 if i < 12 else (1 if i < 24 else 2)
	return Rect2(COL_X[col], ROW_TOP + ROW_H * (i - 12 * col), SLOT_W, HIT_H)


func slot_red(i: int) -> bool:
	return Bindings.duplicates(Bindings.all_codes(ctrl)).has(i)


## A letter of the screen's labels as an image with only its gold / brown pixels (the stone around it clear).
static func glyph(src: Image, ch: String) -> Image:
	var g: Array = GLYPHS[ch]
	var img := src.get_region(Rect2i(int(g[0]), int(g[2]), int(g[1]) - int(g[0]), LABEL_H))
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			if not _lettering(img.get_pixel(x, y)):
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	return img


static func _lettering(c: Color) -> bool:
	return c.a > 0.0 and c.r - c.b > 0.18 and c.r > 0.27


## A word in the labels' lettering (letters 1 px apart, as on the screen).
static func word(src: Image, text: String) -> Image:
	var parts: Array = []
	var w := 0
	for ch in text:
		var gi := glyph(src, ch)
		parts.append(gi)
		w += gi.get_width() + 1
	var out := Image.create(maxi(w - 1, 1), LABEL_H, false, Image.FORMAT_RGBA8)
	var x := 0
	for gi: Image in parts:
		out.blend_rect(gi, Rect2i(Vector2i.ZERO, gi.get_size()), Vector2i(x, 0))
		x += gi.get_width() + 1
	return out


## VIEW.BSI's pill with its lettering taken out: each column's lettering (and its dark edge) is filled by blending
## the stone just above and below it.
static func blank_pill(pill: Image) -> Image:
	var img := pill.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	var box := Rect2i()
	for y in h:
		for x in w:
			if _lettering(img.get_pixel(x, y)):
				box = Rect2i(x, y, 1, 1) if not box.has_area() else box.expand(Vector2i(x, y)).expand(Vector2i(x + 1, y + 1))
	box = box.grow(2).intersection(Rect2i(0, 0, w, h))
	for x in range(box.position.x, box.end.x):
		var top := box.position.y - 1
		var bot := box.end.y
		var c0 := img.get_pixel(x, clampi(top, 0, h - 1))
		var c1 := img.get_pixel(x, clampi(bot, 0, h - 1))
		for y in range(box.position.y, box.end.y):
			if img.get_pixel(x, y).a == 0.0:
				continue
			var t := float(y - top) / float(maxi(bot - top, 1))
			var c := c0.lerp(c1, t) if c0.a > 0.0 and c1.a > 0.0 else (c0 if c0.a > 0.0 else c1)
			c.a = 1.0
			img.set_pixel(x, y, c)
	return img


var wasd_art: Sprite2D = null
var toggle_label: Sprite2D = null
var holster_label: Sprite2D = null
var sprint_label: Sprite2D = null
var scores_label: Sprite2D = null


func _build_port_art() -> void:
	var bg: Texture2D = texture("CONTROLS")
	var pill: Texture2D = texture("VIEW")
	if bg == null or pill == null:
		return
	var src := bg.get_image()
	src.convert(Image.FORMAT_RGBA8)
	var p := blank_pill(pill.get_image())
	var wd := word(src, "WASD")
	p.blend_rect(wd, Rect2i(Vector2i.ZERO, wd.get_size()), Vector2i((p.get_width() - wd.get_width()) / 2, (p.get_height() - LABEL_H) / 2 + 1))
	wasd_art = Sprite2D.new()
	wasd_art.centered = false
	wasd_art.texture = ImageTexture.create_from_image(p)
	wasd_art.position = WASD_PILL.position
	root.add_child(wasd_art)
	root.move_child(wasd_art, root.get_child_count() - 3)
	var lb := word(src, "TOGGLE")
	toggle_label = Sprite2D.new()
	toggle_label.centered = false
	toggle_label.texture = ImageTexture.create_from_image(lb)
	toggle_label.position = Vector2(449, TOGGLE_SLOT.position.y)
	root.add_child(toggle_label)
	root.move_child(toggle_label, root.get_child_count() - 3)
	holster_label = _label(src, "HOLSTER", Vector2(17, HOLSTER_SLOT.position.y))
	sprint_label = _label(src, "SPRINT", Vector2(17, SPRINT_SLOT.position.y))
	scores_label = _label(src, "SCORES", Vector2(449, SCORES_SLOT.position.y))
	_slot_box = SLOT_BOX


func _label(src: Image, text: String, at: Vector2) -> Sprite2D:
	var s := Sprite2D.new()
	s.centered = false
	s.texture = ImageTexture.create_from_image(word(src, text))
	s.position = at
	root.add_child(s)
	root.move_child(s, root.get_child_count() - 3)
	return s


func _on_pressed(i: int) -> void:
	match i:
		B.REVERSE:
			ctrl["mouse_reverse"] = not bool(ctrl.get("mouse_reverse", false))
		B.COL1, B.COL2, B.COL3, B.TOGGLE, B.HOLSTER, B.SPRINT, B.SCORES:
			var s := slot_at(last_click)
			if s >= 0:
				waiting = s
				message(Bindings.message("rebind_status"))
				message(Bindings.message("rebind_prompt"))
				if s >= PORT_SLOT:
					message(CLEAR_HINT)
		B.DEFAULT:
			var quick := Bindings.keep_quick_keys(Bindings.PORT_ORIGINAL, ctrl.get("port_keys", []))
			var d := Bindings.default_controls()
			for k: String in d:
				ctrl[k] = d[k]
			ctrl["port_keys"] = quick   # the quick keys are set on MORE OPTIONS and stay
		B.WASD:
			ctrl["keys"] = Bindings.preset("wasd")
			ctrl["port_keys"] = Bindings.keep_quick_keys(Bindings.port_preset("wasd"), ctrl.get("port_keys", []))
		B.VIEW, B.CURSOR when player == null:
			message(NO_CHARACTER)   # the front end's OPTIONS hub: no character to set it for
		B.VIEW:
			if player != null:
				player.stats["movement_mode"] = "view"
		B.CURSOR:
			if player != null:
				player.stats["movement_mode"] = "cursor"
		B.EXIT:
			exit()
		B.HELP:
			help.show_topic(HELP_TOPIC, 1, player)
	refresh()


func _on_dragged(i: int, x: float) -> void:
	var r: Rect2 = buttons[i]["rect"]
	var p := Bindings.slider_p(x, r.position.x, r.end.x)
	match i:
		B.SENS_X:
			ctrl["sens_x"] = Bindings.sens_for_slider(p, Settings.original_mouse_steps())   # MOUSE STEPS
		B.SENS_Y:
			ctrl["sens_y"] = Bindings.sens_for_slider(p, Settings.original_mouse_steps())
		B.DCLICK:
			ctrl["double_click_ticks"] = Bindings.dclick_from(p)
		B.TURN:
			if player != null:
				player.stats["turn_rate"] = Bindings.turn_rate_from(p)
			elif not _told_no_character:
				_told_no_character = true
				message(NO_CHARACTER)
	refresh()


## Exit (0x1F757): false (and the message) while duplicates exist.
func exit() -> bool:
	if not Bindings.can_exit(Bindings.all_codes(ctrl)):
		message(Bindings.message("duplicates"))
		return false
	Settings.set_controls(ctrl)
	Bindings.register_input_map(ctrl["keys"], ctrl.get("port_keys", []))
	waiting = -1
	help.close_now()
	close()
	closed.emit()
	return true


## Waiting for a key: the first key or mouse button is taken (reserved ones are refused and it keeps waiting).
func _take(e: InputEvent) -> bool:
	if waiting < 0:
		return false
	var port := waiting >= PORT_SLOT
	if port and (ctrl.get("port_keys", []) as Array).size() < Bindings.PORT_ACTIONS.size():
		ctrl["port_keys"] = Bindings.pad_port_keys(ctrl.get("port_keys", []), ctrl["keys"])
	if port and e is InputEventKey:
		var k := e as InputEventKey
		if (k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode) in CLEAR_KEYS:   # no key here
			ctrl["port_keys"][waiting - PORT_SLOT] = 0
			waiting = -1
			refresh()
			return true
	var code := Bindings.code_for_event(e)
	if code == 0:
		return true
	var why := Bindings.assign(ctrl["port_keys"], waiting - PORT_SLOT, code) if port else Bindings.assign(ctrl["keys"], waiting, code)
	if why != "":
		message(Bindings.message(why))
		return true
	waiting = -1
	refresh()
	return true


func _input(e: InputEvent) -> void:
	if is_open and waiting >= 0 and not help.visible:
		var press: bool = (e is InputEventKey and e.pressed and not e.echo) or (e is InputEventMouseButton and e.pressed)
		if press:
			get_viewport().set_input_as_handled()
			_take(e)
			return
		if e is InputEventKey or e is InputEventMouseButton:
			get_viewport().set_input_as_handled()
			return
	super._input(e)


func _draw_layer() -> void:
	var keys: Array = Bindings.all_codes(ctrl)
	var font: RefCounted = BsFont.load_font(1)
	if _slot_box.a > 0.0:
		for i: int in PORT_RECTS:
			_layer.draw_rect(Rect2((PORT_RECTS[i] as Rect2).position, Vector2(SLOT_W, 17)), _slot_box)   # the port slots' boxes
	for i in keys.size():
		if i >= PORT_SLOT and not PORT_RECTS.has(i):
			continue   # the quick keys live on MORE OPTIONS
		var r := slot_rect(i)
		if i == waiting:
			_layer.draw_rect(Rect2(r.position, Vector2(SLOT_W, ROW_H - 4)), HIGHLIGHT)
		var nm := Bindings.key_name(int(keys[i])) if int(keys[i]) != 0 else ""
		if font:
			var w := float(font.measure(nm))
			font.draw(_layer, r.position + Vector2(roundf((SLOT_W - w) / 2.0), 2), nm, TEXT_RED if slot_red(i) else Color.WHITE)
	# slider fills (code: sens (s - 0.01) / 2.99 x 155; double-click (v - 8) / 10 x 169; turn (v - 10) / 246 x 169)
	var orig_steps := Settings.original_mouse_steps()   # MOUSE STEPS (modern: the fine curve's position)
	var fills := [[B.SENS_X, Bindings.sens_fill(float(ctrl.get("sens_x", 1.0)), orig_steps) * 155.0],
		[B.SENS_Y, Bindings.sens_fill(float(ctrl.get("sens_y", 1.0)), orig_steps) * 155.0],
		[B.DCLICK, (float(ctrl.get("double_click_ticks", 8)) - 8.0) / 10.0 * 169.0],
		[B.TURN, (float(_stats().get("turn_rate", 128)) - 10.0) / 246.0 * 169.0]]
	for f: Array in fills:
		if int(f[0]) < buttons.size():
			var br: Rect2 = buttons[int(f[0])]["rect"]
			_layer.draw_rect(Rect2(br.position, Vector2(clampf(float(f[1]), 0.0, br.size.x), br.size.y)), FILL)

