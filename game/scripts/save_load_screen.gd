extends "res://scripts/menu_screen.gd"
## The SAVE and LOAD screens (GAME.EXE 0x31A62, handlers 0x31539 / 0x3163E / 0x316BB, per-frame 0x31776 section 1 and
## the ledger) and the front end's load screen (0x31C46: LOAD00, handlers 0x32868 / 0x322F3 / 0x32355, per-frame
## 0x325B9). Code unless marked.
## - In game: LOADSAVE.BSI with SAVE.BSI or LOAD.BSI drawn over it, 13 hotspots (table 0xEDA93; tooltips 0xE8719 save /
##   0xE86E5 load): the ten slots, the name field (a dummy rect), the SAVE / LOAD pill (Enter) and Cancel (Esc).
## - The selected slot's frame is BRDR01 (21 frames, 42 ms each: the cyan pulse) at the slot rect - (4, 4). A click
##   selects a slot and the frame slides there from the old one over 400 ms (0x2093A, linear); a double click
##   (event bit 0x10) jumps. The arrows move the selection (up / down by a row), Tab and Backspace too (port: kept
##   within the ten slots; the original's Tab past slot 10 and Backspace before slot 1 read past its tables).
## - Save: a double click on a slot, or the SAVE pill while not typing, opens the name editor (0x31714): "Enter name of
##   save game." on top and the slot's name left-aligned at (141, 397) with a "_" caret (shown 7 of every 14 ticks
##   since the last key, 0x16756), 23 characters at most. Otherwise the selected slot's name is centred on x 320.
## - Load: a double click on a saved slot loads it, the LOAD pill (Enter) loads the selected slot (an empty one: the
##   load finds nothing and the screen just closes, 0x3163E -> 0x303FE returns 0). A save this version can't read is
##   refused with the 0xD5DB2 message and play goes on (port: the original's error was fatal, after the teardown).
## - Front end: LOAD00, twelve hotspots (table 0xEDC52), each slot's name under its thumbnail at (48 + 112 i,
##   256 / 368); LOAD takes only a saved slot (0x322F3), then the front end shows LOADING (load_requested).

signal finished(result: String)        # "saved", "loaded", "cancelled"
signal load_requested(slot: Variant)   # the front end's LOAD (it shows LOADING, then loads); 0-9 or the autosave

const SaveGame := preload("res://scripts/save_game.gd")
const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const Settings := preload("res://scripts/settings.gd")
## Port: the autosave and the quick save load from this screen with A and Q; saving over a used slot asks first unless
## SAVE CONFIRM is ORIGINAL (the original never asks).
const AUTO_TIP := "A: load the autosave."
const QUICK_TIP := "Q: load the quick save."
const OVERWRITE_ASK := "Overwrite this save?"

const POP_IN_MS := 450.0
const SLIDE_MS := 400.0           # code (0x2093A): the frame's slide, 400.0 at 0xD5660
const FRAME_AT := Vector2(-4, -4) # code (0x3181A): BRDR01 at the slot's x - 4, y - 4
const NAME_FONT := 1              # code (0x31738): font 1 for the editor
const SLOTS := 10

var mode := "save"                # "save" / "load" / "front"
var thumbnail: Image = null       # the options bar's, taken as it opened (0x2EA55)
var level: Node = null            # level_viewer.gd (save_state for the slot)
var app: Node = null              # app.gd (load_game)
var entries: Array = []           # SaveGame.entries()
var selected := 0                 # [0x3F0CB0]
var editing := false              # [0x16BF68] != 0: the name editor is open
var edit_text := ""
var double_click := false         # the click being handled is a double click (event bit 0x10)
var _from := 0                    # [0x3F0CAE]: the slot the frame slides from
var _slide_ms := SLIDE_MS
var _frame_ms := 0.0
var _after_fade_ms := -1.0        # time since the fade ended (-1: not yet)
var _caret_ms := 0.0              # since the last key: the caret shows 7 of every 14 ticks (0x16756)
var _blank := false
var _thumbs: Array = []           # Sprite2D per slot
var _frame := Sprite2D.new()
var _pill: Sprite2D = null
var _names := Node2D.new()
var play_messages: CanvasLayer = null   # the level's message_line.gd while open in game
var _play_layer := 0
var _overwrite_ok := false        # ARE YOU SURE said yes for this save
var sure: CanvasLayer = null      # the ARE YOU SURE dialog (SURE00) while it asks
static var _data: Variant = null


static func data() -> Dictionary:
	if _data == null:
		var d: Variant = Data.read_json(Data.build_dir.path_join("menus/saveload.json"))
		_data = d if d is Dictionary else {}
	return _data


static func string(key: String) -> String:
	return str(data().get("strings", {}).get(key, {}).get("text", ""))


func _init() -> void:
	super._init()
	layer = 15                    # over the options bar
	pause_world = true            # code (0x31A7D): inc 0x16FFB2


func _ready() -> void:
	super._ready()
	for i in SLOTS:
		var s := Sprite2D.new()
		s.centered = false
		_thumbs.append(s)
		_under_top(s)
	_frame.centered = false
	_under_top(_frame)
	_pill = Sprite2D.new()
	_pill.centered = false
	_under_top(_pill)
	_names.draw.connect(_draw_names)
	_under_top(_names)
	pressed.connect(_on_pressed)
	other_key.connect(_on_key)


func _under_top(n: Node) -> void:
	root.add_child(n)
	root.move_child(n, root.get_child_count() - 3)   # under the messages and the tooltip (as add_art)


## Open in `m` ("save", "load", "front"); `thumb` is the options bar's picture for a save.
func open_mode(m: String, thumb: Image = null) -> void:
	if is_open:
		return
	mode = m
	thumbnail = thumb
	var t: Dictionary = data().get("tables", {}).get(m, {})
	setup("LOAD00" if m == "front" else "LOADSAVE", t.get("buttons", []))
	_pill.texture = null if m == "front" else texture("SAVE" if m == "save" else "LOAD")
	_pill.position = offset_of("SAVE" if m == "save" else "LOAD")
	editing = false
	edit_text = ""
	_blank = false
	_from = selected
	_slide_ms = SLIDE_MS
	_frame_ms = 0.0
	_after_fade_ms = -1.0
	messages._lines.clear()
	messages.queue_redraw()
	play_messages = level.get("messages") if level != null and m != "front" else null
	if play_messages != null:
		_play_layer = play_messages.layer
		play_messages.layer = layer + 1   # over the screen, as the original draws its message area last
	refresh()
	_show_pictures(false)
	open(true)
	if m != "save":   # the reserved slots, when there is one to load
		for pair: Array in [[SaveGame.AUTO, AUTO_TIP], [SaveGame.QUICK, QUICK_TIP]]:
			if FileAccess.file_exists(SaveGame.slot_dir(pair[0]).path_join(SaveGame.FILE)):
				message(str(pair[1]))


## code (0x31104): the ten names and thumbnails, read as the screen opens.
func refresh() -> void:
	entries = SaveGame.entries()
	for i in SLOTS:
		var e: Dictionary = entries[i]
		var img: Image = e["thumbnail"]
		if img == null:
			img = Image.create(SaveGame.THUMB.x, SaveGame.THUMB.y, false, Image.FORMAT_RGB8)
			img.fill(Color.BLACK)
		(_thumbs[i] as Sprite2D).texture = ImageTexture.create_from_image(img)
		(_thumbs[i] as Sprite2D).position = slot_rect(i).position
	_names.queue_redraw()


func slot_rect(i: int) -> Rect2:
	return buttons[i]["rect"] if i >= 0 and i < buttons.size() else Rect2()


func pictures_shown() -> bool:
	return _names.visible


func _show_pictures(on: bool) -> void:
	for s: Sprite2D in _thumbs:
		s.visible = on
	_frame.visible = on
	_names.visible = on


## The pill and Cancel by index (the front end's table has no name field).
func _pill_index() -> int:
	return 10 if mode == "front" else 11


func _cancel_index() -> int:
	return 11 if mode == "front" else 12


func advance(ms: float) -> void:
	super.advance(ms)
	if not is_open:
		return
	if _after_fade_ms < 0.0 and (fade == null or not fade.running):
		_after_fade_ms = 0.0
	elif _after_fade_ms >= 0.0:
		_after_fade_ms += ms
	if _after_fade_ms >= POP_IN_MS and not pictures_shown():
		_show_pictures(true)
	_frame_ms += ms
	var was := field_text()
	_caret_ms += ms
	if field_text() != was:
		_names.queue_redraw()
	_slide_ms = minf(_slide_ms + ms, SLIDE_MS)
	_place_frame()


## BRDR01's frame now (its 21 frames, 42 ms each: one pulse every 882 ms).
func frame_index() -> int:
	var e := entry("BRDR01")
	var n: int = (e.get("frames", [""]) as Array).size()
	var ms := float(e.get("timing", 42))
	return int(_frame_ms / maxf(ms, 1.0)) % maxi(n, 1)


## Where BRDR01 is drawn: sliding from the old slot to the selected one (0x2093A: from + delta x elapsed / 400).
func frame_position() -> Vector2:
	var a := slot_rect(_from).position
	var b := slot_rect(selected).position
	var f := clampf(_slide_ms / SLIDE_MS, 0.0, 1.0)
	return (a + (b - a) * f).round() + FRAME_AT


func _place_frame() -> void:
	_frame.texture = texture("BRDR01", frame_index())
	_frame.position = frame_position()


## Select slot i (0x31539 / 0x32868): the frame slides from the old slot, or jumps on a double click.
func select(i: int, jump := false) -> void:
	_from = selected
	selected = clampi(i, 0, SLOTS - 1)
	_slide_ms = SLIDE_MS if jump else 0.0
	_place_frame()
	_names.queue_redraw()


## The name field as drawn: "" while blanked; the name and caret while typing; else the selected slot's name.
func field_text() -> String:
	if _blank:
		return ""
	if editing:
		return edit_text + ("_" if fmod(_caret_ms, 14.0 * TICK_MS) < 7.0 * TICK_MS else "")
	return str(entries[selected]["name"]) if selected < entries.size() else ""


## Where the field's text starts (the editor's origin, or centred on x 320).
func field_origin() -> Vector2:
	var n: Dictionary = data().get("name", {})
	var o: Array = n.get("origin", [141, 397])
	if editing:
		return Vector2(o[0], o[1])
	var c: Array = n.get("centre", [320, 397])
	var f1: RefCounted = BsFont.load_font(NAME_FONT)
	var w: float = f1.measure(field_text()) if f1 else field_text().length() * 8.0
	return Vector2(roundf(float(c[0]) - w / 2.0), float(c[1]))


func _draw_names() -> void:
	var f1: RefCounted = BsFont.load_font(NAME_FONT)
	if f1 == null:
		return
	if mode == "front":
		var fn: Dictionary = data().get("name", {}).get("front_names", {"x0": 48, "step": 112, "rows": [256, 368]})
		for i in mini(SLOTS, entries.size()):
			f1.draw(_names, Vector2(int(fn["x0"]) + int(fn["step"]) * (i % 5), int(fn["rows"][i / 5])), str(entries[i]["name"]))
		return
	if field_text() != "":
		f1.draw(_names, field_origin(), field_text())


## The name editor (0x31714): the slot's stored name to edit, and the message.
func open_editor() -> void:
	editing = true
	_caret_ms = 0.0
	edit_text = str(entries[selected]["name"]).left(SaveGame.NAME_MAX)
	message(string("enter_name"))
	_names.queue_redraw()


func _on_pressed(i: int) -> void:
	var dbl := double_click
	double_click = false
	if not is_open or _blank:
		return
	if i < SLOTS:
		if editing:
			return   # code (0x31550): slot clicks are ignored while typing
		select(i, dbl)
		if dbl:
			if mode == "save":
				open_editor()
			elif bool(entries[selected]["exists"]):
				_load(selected)
		return
	if i == _pill_index():
		match mode:
			"save":
				if editing:
					_save()
				else:
					open_editor()
			"load":
				_load(selected)
			"front":
				if bool(entries[selected]["exists"]):
					_load(selected)
	elif i == _cancel_index():
		finish("cancelled")


func _on_key(e: InputEventKey) -> void:
	if not is_open or _blank:
		return
	if editing:
		_caret_ms = 0.0   # code (0x167CB): a key restarts the blink
		if e.keycode == KEY_BACKSPACE:
			edit_text = edit_text.left(maxi(edit_text.length() - 1, 0))
		elif e.unicode >= 32 and e.unicode < 127 and edit_text.length() < SaveGame.NAME_MAX:
			edit_text += char(e.unicode)
		_names.queue_redraw()
		return
	if mode != "save" and e.keycode in [KEY_A, KEY_Q]:   # the autosave / the quick save
		var slot: String = SaveGame.AUTO if e.keycode == KEY_A else SaveGame.QUICK
		if FileAccess.file_exists(SaveGame.slot_dir(slot).path_join(SaveGame.FILE)):
			_load(slot)
		return
	match e.keycode:
		KEY_RIGHT, KEY_TAB:
			if selected < SLOTS - 1:
				select(selected + 1)
		KEY_LEFT, KEY_BACKSPACE:
			if selected > 0:
				select(selected - 1)
		KEY_UP:
			if selected > 4:
				select(selected - 5)
		KEY_DOWN:
			if selected < 5:
				select(selected + 5)


## SAVE (0x3163E -> 0x314DE, 0x30307): the field empties for a frame, the slot is written, then the hard cut back.
func _save() -> void:
	if not _overwrite_ok and not Settings.original_save_confirm() and bool(entries[selected].get("exists", false)):
		_ask_overwrite()   # SAVE CONFIRM (the original never asks)
		return
	_overwrite_ok = false
	_blank = true
	_names.queue_redraw()
	if is_inside_tree():
		await get_tree().process_frame
	if level != null and level.get("net_coop") != null and level.net_coop.is_host():
		level.coop_party = await level.net_coop.gather_party()   # every player's record
	var why := SaveGame.write(selected, edit_text, thumbnail, level) if level != null else "write_error"
	if level != null and "coop_party" in level:
		level.coop_party = {}
	if why != "":
		_blank = false
		editing = false
		message(string("network") if why == "network" else string("write_error"))
		_names.queue_redraw()
		return
	finish("saved")


## ARE YOU SURE (SURE00, the original's own question picture) with "Overwrite this save?" in the message area; yes
## saves, no goes back to the name field.
func _ask_overwrite() -> void:
	if sure == null:
		sure = ConfirmDialog.new()
		sure.image = "SURE00"
		add_child(sure)   # the last child: it takes the keys and clicks before the screen (modal)
		sure.answered.connect(_on_overwrite)
	message(OVERWRITE_ASK)
	sure.ask()


func _on_overwrite(yes: bool) -> void:
	if play_messages != null and is_instance_valid(play_messages):
		play_messages.remove(OVERWRITE_ASK)
	if yes:
		_overwrite_ok = true
		_save()


func _load(slot: Variant) -> void:
	if mode == "front":
		load_requested.emit(slot)
		return
	var r: Dictionary = SaveGame.read(slot)
	if not r["ok"] and r["message"] == "bad_format":
		message(string("bad_format"))   # port: refused before anything is torn down (the original's was fatal)
		return
	if not r["ok"]:
		finish("cancelled")   # code: an empty slot loads nothing and the screen closes
		return
	finish("loaded")
	if app != null:
		app.load_game(slot)


## The screen's lines: the play message area in game (0x1D211), else the menu's.
func message(text: String) -> void:
	if play_messages != null and is_instance_valid(play_messages):
		play_messages.show_message(text)
	else:
		super.message(text)


func top_messages() -> Array:
	if play_messages != null and is_instance_valid(play_messages):
		return play_messages.messages()
	return messages.messages()


## Back by a hard cut (0x314DE): the pause ends with the screen.
func finish(result: String) -> void:
	editing = false
	_blank = false
	if play_messages != null and is_instance_valid(play_messages):
		play_messages.layer = _play_layer
	play_messages = null
	close()
	finished.emit(result)


func _input(e: InputEvent) -> void:
	if is_open and e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
		double_click = (e as InputEventMouseButton).double_click
	super._input(e)
