extends "res://scripts/menu_screen.gd"
## MORE OPTIONS (port screen, not in the original): every port setting (options_list.gd) as a stone pill with its value
## in the red oval, on pages (options_groups.gd; the design notes). Opened from SCREEN SIZE's MORE pill
## (screen_size_dialog.gd), the front end's OPTIONS hub and the original front end's O. Built on the menu kit like
## SCREEN SIZE (an overlay over the live view, no pause, hard cut), in the game's own menu art (options_art.gd).
## - The tabs on the left show a page (lit = the page shown, dim = the others); the screen opens on the page last shown
##   this session.
## - A row click steps its value and applies it at once (a right click steps back); the confirmation goes to the
##   menu message box, one line (the latest replaces the one before) in a free spot (message_area), not on the title.
## - 8 rows show; the mouse wheel, the steel arrows and the keys scroll a row at a time.
## - ALL ORIGINAL / ALL MODERN (under the tabs) set every original-mode switch (player preferences stay); GAME RULES
##   and PRESENTATION also have a page pair that sets only that page's switches. The pill whose state is in force is
##   lit, the other dim (both dim when the switches are mixed).
## - Keys: Left = the tabs, Right = the rows, Up / Down move in the column, Page Up / Down a page of rows, Enter /
##   Space step the row (on a tab: go to the rows), Tab / Shift+Tab the next / previous page, Esc = DONE. The cursor
##   shows only after one of these keys; the mouse hides it.
## - Childguard's PIN is typed here as on the old row: digits, Enter takes it, Backspace removes one, Esc cancels;
##   switching Childguard off with a PIN set, or clearing the PIN, asks for it.
## - DONE (Esc, SCREEN00's DONE hot key) goes back to where the screen was opened from.
## - Each row's tooltip says what the option changes (the tooltip rule: after about a second at rest).

signal closed

const Settings := preload("res://scripts/settings.gd")
const OptionsList := preload("res://scripts/options_list.gd")
const OptionsArt := preload("res://scripts/options_art.gd")

const OptionsGroups := preload("res://scripts/options_groups.gd")

const PANEL := Rect2(20, 12, 600, 456)
const TITLE := "OPTIONS"   # the screen's name (was MORE OPTIONS, then SETTINGS); GAME SETTINGS is its setup-screen form
const TITLE_Y := 20.0
const ROWS := 8
const ROW_X := 225.0
const ROW_Y0 := 46.0
const ROW_PITCH := 42.0
const LABEL_X := 27.0            # the label's left in the pill (SCREEN00: RESOLUTION's letters start 27 px in)
const LABEL_W := 168             # up to the red oval
const VALUE_W := 100             # inside the red oval
const TABS := 8                  # tab slots (7 pages today)
const TAB_X := 34.0
const TAB_W := 183.0             # the pair's pill: SCREEN00's DONE pill, healed and 48 px wider
const TAB_H := 36.0
const TAB_TEXT_W := 150          # a tab's or pair pill's words fit inside its round ends
const ARROW_UP := Rect2(582, 46, 24, 42)
const ARROW_DOWN := Rect2(582, 337, 24, 43)
const ARROW_GAP := 582 - 225 - (287 + 22 * 2 + 22 * 1)   # between the rows' right end and the arrows (OptionsArt.ROW_W)
const ALL_ORIGINAL := Rect2(34, 384, 183, 36)
const ALL_MODERN := Rect2(34, 424, 183, 36)
# the bottom: a grid: ALL ORIGINAL over ALL MODERN, the page pair's ORIGINAL over its MODERN beside them, DONE alone
# at the bottom right
const GROUP_ORIGINAL := Rect2(225, 384, 183, 36)
const GROUP_MODERN := Rect2(225, 424, 183, 36)
const DONE := Rect2(447, 424, 135, 36)
const PAIR_EXTRA := 48           # the pair's pills: DONE's pill 48 px wider
const DIM := Color(0.5, 0.47, 0.44)
const FOCUS := Color(1.45, 1.38, 1.22)   # the keyboard cursor: the pill a little brighter
enum B { ROW0 = 0, UP = 8, DOWN = 9, ORIGINAL = 10, MODERN = 11, DONE = 12, GROUP_ORIGINAL = 13, GROUP_MODERN = 14, TAB0 = 15 }
const TIP_UP := "Scroll the list up."
const TIP_DOWN := "Scroll the list down."
const TIP_ORIGINAL := "Every switch as in the original game."
const TIP_MODERN := "Every switch to the port's modern default."
const TIP_DONE := "Back to SCREEN SIZE."
const HIDDEN := Rect2(-100, -100, 0, 0)

static var last_group := ""      # the page shown last, this session
## The same screen, themed as MORE OPTIONS, as a game setup's GAME SETTINGS (multi_front.gd): only these rows, no tabs,
## no ALL ORIGINAL / ALL MODERN, its own title. Empty = MORE OPTIONS.
var only_ids: Array = []
var title := TITLE

var level: Node = null
var top := 0
var pin_mode := ""      # "" / "set" / "clear" / "off" (as the old MORE... row)
var pin_text := ""
var list_ask := false            # LIST GAMES was pressed once: the next press turns it on
const LIST_ASK := "Your IP address goes public. Press again for ON."
var key_wait: Dictionary = {}   # the key row waiting for a key (Esc clears the key)
const KEY_ASK := "Press a key for %s (Esc or Delete: none)."   # Delete / Backspace clear it too
var _entries: Array = []        # the rows of the page shown
var groups: Array = []          # the page ids with rows, in tab order
var group := ""                 # the page shown
var cursor := 0                 # the keyboard cursor's row on the page
var focus_col := "rows"         # "rows" / "tabs"
var kb_focus := false           # the cursor is drawn (a navigation key was used; the mouse hides it)
var _layer := Node2D.new()


func _init() -> void:
	super._init()
	place = Place.OVERLAY
	pause_world = false
	press_fx = true   # the kit's pressed look


func _ready() -> void:
	super._ready()
	layer = 15
	setup("", [])
	var esc: Variant = null
	var s00 := table("SCREEN00")
	if s00.size() > 2:
		esc = (s00[2] as Dictionary).get("key")   # DONE's hot key (Esc)
	for k in ROWS:
		buttons.append({"rect": row_rect(k), "key": null, "flags": 0x23, "tooltip": ""})
	buttons.append({"rect": ARROW_UP, "key": null, "flags": 0x23, "tooltip": TIP_UP})
	buttons.append({"rect": ARROW_DOWN, "key": null, "flags": 0x23, "tooltip": TIP_DOWN})
	buttons.append({"rect": ALL_ORIGINAL, "key": null, "flags": 0x23, "tooltip": TIP_ORIGINAL})
	buttons.append({"rect": ALL_MODERN, "key": null, "flags": 0x23, "tooltip": TIP_MODERN})
	buttons.append({"rect": DONE, "key": esc, "flags": 0x23, "tooltip": TIP_DONE})
	buttons.append({"rect": GROUP_ORIGINAL, "key": null, "flags": 0x23, "tooltip": ""})
	buttons.append({"rect": GROUP_MODERN, "key": null, "flags": 0x23, "tooltip": ""})
	for k in TABS:
		buttons.append({"rect": tab_rect(k), "key": null, "flags": 0x23, "tooltip": ""})
	_layer.draw.connect(_draw_layer)
	root.add_child(_layer)
	root.move_child(_layer, root.get_child_count() - 3)
	pressed.connect(_on_pressed)
	right_pressed.connect(_on_right_pressed)
	other_key.connect(_on_other_key)
	wheel.connect(scroll_by)   # the kit's mouse wheel
	messages.single = true   # the confirmation: one line, the latest replaces the one before


func open_options(lv: Node) -> void:
	level = lv
	pin_mode = ""
	pin_text = ""
	list_ask = false
	kb_focus = false
	focus_col = "rows"
	var all := OptionsList.entries()
	groups = page_list(OptionsGroups.pages(all)) if only_ids.is_empty() else []
	buttons[B.ORIGINAL]["rect"] = ALL_ORIGINAL if only_ids.is_empty() else HIDDEN
	buttons[B.MODERN]["rect"] = ALL_MODERN if only_ids.is_empty() else HIDDEN
	for k in TABS:
		var g: Dictionary = OptionsGroups.info(groups[k]) if k < groups.size() else {}
		buttons[B.TAB0 + k]["tooltip"] = str(g.get("tip", ""))
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	if not only_ids.is_empty():
		show_group("")
		return
	var g0: String = last_group if groups.has(last_group) else (groups[0] if not groups.is_empty() else OptionsGroups.DEFAULT)
	show_group(g0, g0 == group)


## The pages shown. The network settings are not on MORE OPTIONS at all; each is on the game setup screen of the modes
## it is for (multi_front.gd's GAME SETTINGS on MULT07). The rows stay in options_list.gd (the setup screen cycles them
## from there), on the hidden "network" page.
static func page_list(all: Array) -> Array:
	return all.filter(func(g: String) -> bool: return g != OptionsGroups.HIDDEN_PAGE)


## Show page `g`: from its top, unless `keep` (the same page again: the scroll stays).
func show_group(g: String, keep := false) -> void:
	group = g
	if only_ids.is_empty():
		last_group = g
		_entries = OptionsGroups.entries_in(g)
		if from_hub:   # the hub has its own SOUND pill
			_entries = _entries.filter(func(e: Dictionary) -> bool: return str(e["id"]) != "sound_levels")
	else:   # GAME SETTINGS: its own rows
		_entries = only_ids.map(func(id: String) -> Dictionary: return OptionsList.find(id)).filter(
			func(e: Dictionary) -> bool: return not e.is_empty())
	var pair := OptionsGroups.has_pair(g)
	var info := OptionsGroups.info(g)
	buttons[B.GROUP_ORIGINAL]["rect"] = GROUP_ORIGINAL if pair else HIDDEN
	buttons[B.GROUP_MODERN]["rect"] = GROUP_MODERN if pair else HIDDEN
	var tips: Array = info.get("pair_tips", ["", ""])
	buttons[B.GROUP_ORIGINAL]["tooltip"] = str(tips[0])
	buttons[B.GROUP_MODERN]["tooltip"] = str(tips[1])
	if not keep:
		cursor = 0
		top = 0
	cursor = clampi(cursor, 0, maxi(_entries.size() - 1, 0))
	for k in ROWS:   # GAME SETTINGS: the pop-up's rows, DONE and arrows (MORE OPTIONS: its fixed places)
		buttons[B.ROW0 + k]["rect"] = row_rect(k) if only_ids.is_empty() or k < _entries.size() else HIDDEN
	buttons[B.DONE]["rect"] = done_rect()
	buttons[B.UP]["rect"] = arrow_rect(true)
	buttons[B.DOWN]["rect"] = arrow_rect(false)
	messages.area = message_area()
	messages.queue_redraw()
	scroll_to(top)


## Where the confirmation line sits, clear of the title, the rows and the pills: the strip the page pair uses (free
## on a page without it), else the free tab slot above ALL ORIGINAL, out to the panel's edges.
func message_area() -> Rect2:
	if not only_ids.is_empty():   # GAME SETTINGS: a strip just under the pop-up
		var pr := panel_rect()
		return Rect2(pr.position.x, pr.end.y + 4.0, pr.size.x, 24.0)
	if not OptionsGroups.has_pair(group):
		return Rect2(GROUP_ORIGINAL.position, Vector2(DONE.end.x - GROUP_ORIGINAL.position.x, GROUP_ORIGINAL.size.y))
	var slot := tab_rect(TABS - 1)
	return Rect2(PANEL.position.x + 2.0, slot.position.y, ROW_X - PANEL.position.x - 4.0, slot.size.y)


func row_rect(k: int) -> Rect2:
	return Rect2(row_x(), row_y0() + ROW_PITCH * k, OptionsArt.ROW_W, OptionsArt.ROW_H)


## GAME SETTINGS is a pop-up over the setup screen: its panel (SCREEN00's own dialog border, as SCREEN SIZE) is sized
## to its rows, title and DONE and centred on the screen; the setup screen behind it is dimmed (only the pop-up reads
## as active). The arrows show only when the rows don't all fit.
const POP_MIN_ROWS := 8       # the tallest mode's rows (co-op, with SAVED CHARS): every mode's pop-up the same size
const POP_Y := 44.0           # the pop-up's top on every mode: over MULT07's NAME YOUR GAME title (y 57-72)
const POP_MARGIN := 28.0      # the rows' clear margin inside the border (not up against it)
const POP_DIM := Color(0, 0, 0, 0.6)   # the setup screen behind the pop-up, dimmed (only the pop-up reads active)
const POP_TOP := 34.0          # title band (MORE OPTIONS: rows start 34 below the panel's top)
const POP_BOTTOM := 8.0 + 36.0 + 12.0   # gap, the DONE pill, margin
const POP_MESSAGE := 4.0 + 24.0   # the message strip under the pop-up (message_area)


func pop_arrows() -> bool:
	return _entries.size() > ROWS


func panel_rect() -> Rect2:
	if only_ids.is_empty():
		return PANEL
	var n := mini(maxi(_entries.size(), POP_MIN_ROWS), ROWS)   # the same size on every mode: it covers MULT07's middle
	var w := OptionsArt.ROW_W + 2.0 * POP_MARGIN + ((ARROW_GAP + ARROW_UP.size.x) if pop_arrows() else 0.0)
	var h := POP_TOP + ROW_PITCH * (n - 1) + OptionsArt.ROW_H + POP_BOTTOM
	var y := minf(POP_Y, LAYOUT.y - POP_MESSAGE - h)   # tall enough to need it: up, so the message strip stays on screen
	return Rect2(roundf(LAYOUT.x / 2.0 - w / 2.0), y, w, h)


func row_y0() -> float:
	return ROW_Y0 if only_ids.is_empty() else panel_rect().position.y + POP_TOP


## The rows' left edge: right of the tab column on MORE OPTIONS; on GAME SETTINGS inside the pop-up's margin.
func row_x() -> float:
	return ROW_X if only_ids.is_empty() else panel_rect().position.x + POP_MARGIN


## DONE: right of the page pair on MORE OPTIONS; centred on the panel on GAME SETTINGS.
func done_rect() -> Rect2:
	if only_ids.is_empty():
		return DONE
	var pr := panel_rect()
	return Rect2(roundf(pr.get_center().x - DONE.size.x / 2.0), pr.end.y - 12.0 - DONE.size.y, DONE.size.x, DONE.size.y)


func arrow_rect(up: bool) -> Rect2:
	var r := ARROW_UP if up else ARROW_DOWN
	if only_ids.is_empty():
		return r
	if not pop_arrows():
		return HIDDEN
	var y := row_y0() if up else row_y0() + ROW_PITCH * (ROWS - 1) + OptionsArt.ROW_H - r.size.y
	return Rect2(row_x() + OptionsArt.ROW_W + ARROW_GAP, y, r.size.x, r.size.y)


## Tab slot k: on the rows' pitch, centred on row k.
func tab_rect(k: int) -> Rect2:
	return Rect2(TAB_X, ROW_Y0 + (OptionsArt.ROW_H - TAB_H) / 2.0 + ROW_PITCH * k, TAB_W, TAB_H)


## Option `id`'s place on its page, that page shown; -1 when absent. (scroll_to(index_of(id)) brings a row into view.)
func index_of(id: String) -> int:
	var e := OptionsList.find(id)
	if e.is_empty():
		return -1
	var g := OptionsGroups.group_of(e)
	if g != group or _entries.is_empty():
		show_group(g)
	for i in _entries.size():
		if _entries[i]["id"] == id:
			return i
	return -1


## The visible row (0..7) showing option `id`, -1 when it's scrolled away or on another page.
func row_of(id: String) -> int:
	for i in _entries.size():
		if _entries[i]["id"] == id:
			var k := i - top
			return k if k >= 0 and k < ROWS else -1
	return -1


func scroll_to(t: int) -> void:
	top = clampi(t, 0, maxi(_entries.size() - ROWS, 0))
	for k in ROWS:
		var i := top + k
		buttons[k]["tooltip"] = str(_entries[i]["tip"]) if i < _entries.size() else ""
	hide_tooltip()
	_layer.queue_redraw()


func scroll_by(steps: int) -> void:
	scroll_to(top + steps)


## The keyboard cursor to row `i` of the page, the list scrolled to keep it in view.
func move_cursor(i: int) -> void:
	cursor = clampi(i, 0, maxi(_entries.size() - 1, 0))
	if cursor < top:
		scroll_to(cursor)
	elif cursor >= top + ROWS:
		scroll_to(cursor - ROWS + 1)
	_layer.queue_redraw()


## The next / previous page (`step` +1 / -1), wrapping.
func step_group(step: int) -> void:
	if groups.is_empty():
		return
	show_group(groups[posmod(groups.find(group) + step, groups.size())])


func pair_lit() -> String:
	var m := OptionsList.mode_of_all()
	return m if m != "mixed" else ""


## "original" / "modern" for the lit pill of the page pair, "" when mixed or the page has none.
func group_pair_lit() -> String:
	if not OptionsGroups.has_pair(group):
		return ""
	var m := OptionsGroups.mode_of_group(group)
	return m if m != "mixed" else ""


func button_at(p: Vector2) -> int:
	var i := super.button_at(p)
	if i >= 0 and i < ROWS and top + i >= _entries.size():
		return -1
	if i >= B.TAB0 and i - B.TAB0 >= groups.size():
		return -1
	if (i == B.GROUP_ORIGINAL or i == B.GROUP_MODERN) and not OptionsGroups.has_pair(group):
		return -1
	return i


## The mouse hides the keyboard cursor once it moves (the kit's 4 px rule).
func mouse_at(p: Vector2) -> void:
	if absf(p.x - _mouse.x) >= TOOLTIP_MOVE or absf(p.y - _mouse.y) >= TOOLTIP_MOVE:
		if kb_focus:
			kb_focus = false
			_layer.queue_redraw()
	super.mouse_at(p)


func _on_pressed(i: int) -> void:
	if i == B.DONE and not key_wait.is_empty():
		set_quick_key(key_wait, 0)   # Esc while a key row waits = no key
		_layer.queue_redraw()
		return
	if i == B.DONE:
		if pin_mode != "":
			pin_mode = ""   # Esc cancels a PIN entry first
			pin_text = ""
		else:
			done()
			return
	elif i == B.UP:
		scroll_to(top - 1)
	elif i == B.DOWN:
		scroll_to(top + 1)
	elif i == B.ORIGINAL or i == B.MODERN:
		var mode := "original" if i == B.ORIGINAL else "modern"
		OptionsList.set_all(mode)
		_apply()
		message("All switches: %s" % mode.capitalize())
	elif i == B.GROUP_ORIGINAL or i == B.GROUP_MODERN:
		var mode := "original" if i == B.GROUP_ORIGINAL else "modern"
		OptionsGroups.set_group(group, mode)
		_apply()
		message("%s: %s" % [str(OptionsGroups.info(group).get("name", "")), mode.capitalize()])
	elif i >= B.TAB0 and i - B.TAB0 < groups.size():
		focus_col = "tabs"
		show_group(groups[i - B.TAB0])
	elif i >= 0 and i < ROWS and top + i < _entries.size():
		focus_col = "rows"
		cursor = top + i
		_press_row(_entries[top + i])
	_layer.queue_redraw()


## Turning LIST GAMES on says first what it shows, and takes a second press. True = wait for that.
func _list_warning(e: Dictionary) -> bool:
	var asked := list_ask
	list_ask = false
	if str(e.get("id", "")) != "list_games" or Settings.list_games() or asked:
		return false
	list_ask = true
	message(LIST_ASK)
	return true


func _press_row(e: Dictionary) -> void:
	if _list_warning(e):
		return
	match str(e.get("kind", "cycle")):
		"childguard":
			if Settings.childguard() and Settings.childguard_pin_set():
				_ask_pin("off")
			else:
				Settings.set_childguard(not Settings.childguard())
				_tell_childguard()
		"pin":
			_ask_pin("clear" if Settings.childguard_pin_set() else "set")
		"key":
			key_wait = e
			message(KEY_ASK % str(e["label"]).capitalize())
		"action":
			if e["id"] == "sound_levels":
				open_sound_levels()
			else:
				open_tool("setup" if e["id"] == "map_making" else "pack")
		_:
			OptionsList.set_value(e, OptionsList.next_value(e))
			_apply()
			message("%s: %s" % [str(e["label"]).capitalize(), OptionsList.value_name(e).capitalize()])


## Display options take effect at once in the level underneath.
func _apply() -> void:
	preload("res://scripts/display.gd").apply_all(get_tree())   # window-wide display rows
	if level != null and level.has_method("apply_display_settings"):
		level.apply_display_settings()


func _ask_pin(mode: String) -> void:
	pin_mode = mode
	pin_text = ""
	message("Type the PIN, then Enter." if mode != "set" else "Type a new PIN of 4 to 8 digits, then Enter.")


func _tell_childguard() -> void:
	message("Childguard: %s (names change at the next level)" % ("On" if Settings.childguard() else "Off"))


func _on_right_pressed(i: int) -> void:
	if i >= 0 and i < ROWS and top + i < _entries.size():
		var e: Dictionary = _entries[top + i]
		if str(e.get("kind", "cycle")) == "key":
			set_quick_key(e, 0)
			_layer.queue_redraw()
		elif str(e.get("kind", "cycle")) == "cycle" and not (e["values"] as Array).is_empty():
			if _list_warning(e):
				return
			OptionsList.set_value(e, OptionsList.prev_value(e))
			_apply()
			message("%s: %s" % [str(e["label"]).capitalize(), OptionsList.value_name(e).capitalize()])
			_layer.queue_redraw()


## A key for a key row (SAVE KEY / LOAD KEY): the CONTROLS screen's rules (Esc and F1-F8 reserved, no key used twice),
## 0 = none.
func set_quick_key(e: Dictionary, code: int) -> String:
	key_wait = {}
	var c := Settings.controls()
	var pk: Array = c.get("port_keys", []).duplicate()
	var idx := int(e["index"])
	if code != 0:
		if code in Bindings.RESERVED:
			message(Bindings.message("reserved_key"))
			return "reserved"
		var others := Bindings.all_codes(c)
		others.remove_at((c["keys"] as Array).size() + idx)
		if others.has(code):
			message(Bindings.message("reserved_key"))   # the original's line (0xE8429 / 0xD134B)
			return "taken"
	while pk.size() <= idx:
		pk.append(0)
	pk[idx] = code
	c["port_keys"] = pk
	Settings.set_controls(c)
	Bindings.register_input_map(c["keys"], pk)
	message("%s: %s" % [str(e["label"]).capitalize(), OptionsList.value_name(e).capitalize()])
	return ""


func _on_other_key(e: InputEventKey) -> void:
	if not key_wait.is_empty():
		set_quick_key(key_wait, 0 if Bindings.is_clear_key(e) else Bindings.code_for_event(e))
		_layer.queue_redraw()
		return
	var k := e.keycode if e.keycode != KEY_NONE else e.physical_keycode
	if pin_mode == "":
		_nav_key(k, e.shift_pressed)
		return
	if k >= KEY_0 and k <= KEY_9:
		if pin_text.length() < Settings.PIN_MAX:
			pin_text += str(k - KEY_0)
	elif k >= KEY_KP_0 and k <= KEY_KP_9:
		if pin_text.length() < Settings.PIN_MAX:
			pin_text += str(k - KEY_KP_0)
	elif k == KEY_BACKSPACE:
		pin_text = pin_text.left(-1)
	elif k == KEY_ENTER or k == KEY_KP_ENTER:
		_submit_pin()
	_layer.queue_redraw()


## The two columns (tabs, rows), Enter / Space, Tab / Shift+Tab.
func _nav_key(k: int, shift: bool) -> void:
	if not k in [KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN, KEY_LEFT, KEY_RIGHT, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_TAB]:
		return
	kb_focus = true
	hide_tooltip()
	match k:
		KEY_TAB:
			step_group(-1 if shift else 1)
		KEY_LEFT:
			if not groups.is_empty():   # GAME SETTINGS has no tabs
				focus_col = "tabs"
		KEY_RIGHT:
			focus_col = "rows"
			if cursor < top or cursor >= top + ROWS:
				cursor = top
		KEY_UP, KEY_DOWN:
			var d := -1 if k == KEY_UP else 1
			if focus_col == "tabs":
				var at := groups.find(group) + d
				if at >= 0 and at < groups.size():
					show_group(groups[at])
			else:
				move_cursor(cursor + d)
		KEY_PAGEUP, KEY_PAGEDOWN:
			focus_col = "rows"
			move_cursor(cursor + (ROWS if k == KEY_PAGEDOWN else -ROWS))
		_:   # Enter, Space
			if focus_col == "tabs":
				focus_col = "rows"
			elif cursor < _entries.size() and shift:   # Shift+Enter steps a value back, as a right click
				move_cursor(cursor)
				_on_right_pressed(cursor - top)
			elif cursor < _entries.size():
				move_cursor(cursor)
				press_look(cursor - top)
				_on_pressed(cursor - top)
	_layer.queue_redraw()


func _submit_pin() -> void:
	var mode := pin_mode
	pin_mode = ""
	match mode:
		"set":
			message("PIN set." if Settings.set_childguard_pin(pin_text) else "A PIN is 4 to 8 digits.")
		"clear":
			message("PIN cleared." if Settings.set_childguard_pin("", pin_text) else "Wrong PIN.")
		"off":
			if Settings.set_childguard(false, pin_text):
				_tell_childguard()
			else:
				message("Wrong PIN.")
	pin_text = ""


## the SOUND screen, in play too (the options bar has only the SOUND and MUSIC sliders).
var from_hub := false
var sound_levels: CanvasLayer = null


func open_sound_levels() -> void:
	if sound_levels == null:
		sound_levels = load("res://scripts/sound_screen.gd").new()
		add_child(sound_levels)
		sound_levels.layer = layer + 1
		sound_levels.buttons[sound_levels.B.DONE]["tooltip"] = "Back to OPTIONS."
	sound_levels.open_sound()


## MAP MAKING / SHARE A MAP open the map tools over this screen; their DONE comes back here.
var map_tools: CanvasLayer = null


func open_tool(m: String) -> void:
	if map_tools == null:
		map_tools = load("res://scripts/map_tools_screen.gd").new()
		add_child(map_tools)
		map_tools.layer = layer + 1
	map_tools.open_tool(m)


func done() -> void:
	pin_mode = ""
	close()
	closed.emit()


func _tex(key: String, img: Image) -> Texture2D:
	return OptionsArt.texture_of(key, img)


func _draw_word(at: Vector2, text: String, dim := false) -> void:
	var t := _tex("w" + text.to_upper(), OptionsArt.word(text))
	if t != null:
		_layer.draw_texture(t, at.round(), DIM if dim else Color.WHITE)


func _draw_centred(cx: float, y: float, text: String, dim := false) -> void:
	_draw_word(Vector2(cx - OptionsArt.text_width(text) / 2.0, y), text, dim)


func _draw_layer() -> void:
	var panel_r := panel_rect()
	if not only_ids.is_empty():
		_layer.draw_rect(Rect2(Vector2.ZERO, LAYOUT), POP_DIM)
	var panel := _tex("panel%s" % panel_r.size, OptionsArt.panel(Vector2i(panel_r.size)))
	if panel != null:
		_layer.draw_texture(panel, panel_r.position)
	_draw_centred(panel_r.get_center().x, panel_r.position.y + TITLE_Y - PANEL.position.y, title)
	var pair := _tex("pair", OptionsArt.short_pill(true, PAIR_EXTRA))
	var text_dy := (TAB_H - OptionsArt.LABEL_H) / 2.0
	for k in mini(groups.size(), TABS):   # the tabs: the page shown lit, the others dim
		var r := tab_rect(k)
		var shown: bool = groups[k] == group
		var tint := (FOCUS if kb_focus and focus_col == "tabs" else Color.WHITE) if shown else DIM
		if pair != null:
			_layer.draw_texture(pair, r.position, tint)
		_draw_centred(r.get_center().x, r.position.y + text_dy, str(OptionsGroups.info(groups[k])["label"]), not shown)
	var row := _tex("row", OptionsArt.row_pill())
	var oval_x := float(OptionsArt.oval_centre_x())
	var text_y := (OptionsArt.ROW_H - OptionsArt.LABEL_H) / 2.0
	for k in ROWS:
		var i := top + k
		if i >= _entries.size():
			break
		var e: Dictionary = _entries[i]
		var r := row_rect(k)
		if row != null:
			_layer.draw_texture(row, r.position, FOCUS if kb_focus and focus_col == "rows" and i == cursor else Color.WHITE)
		_draw_word(r.position + Vector2(LABEL_X, text_y), str(e["label"]))
		var v := OptionsList.value_name(e)
		if e.get("kind") == "pin" and pin_mode != "":
			v = "*".repeat(pin_text.length()) + "_"
		elif e.get("kind") == "childguard" and pin_mode == "off":
			v = "*".repeat(pin_text.length()) + "_"
		_draw_centred(r.position.x + oval_x, r.position.y + text_y, v)
	var up := _tex("up", OptionsArt.arrow(true))
	var dn := _tex("down", OptionsArt.arrow(false))
	if up != null and arrow_rect(true) != HIDDEN:
		_layer.draw_texture(up, arrow_rect(true).position, Color.WHITE if top > 0 else DIM)
	if dn != null and arrow_rect(false) != HIDDEN:
		_layer.draw_texture(dn, arrow_rect(false).position, Color.WHITE if top + ROWS < _entries.size() else DIM)
	var pills := [[ALL_ORIGINAL, "ALL ORIGINAL", "original", pair_lit()], [ALL_MODERN, "ALL MODERN", "modern", pair_lit()]] \
		if only_ids.is_empty() else []
	var info := OptionsGroups.info(group)
	if info.has("pair"):
		var lit_g := group_pair_lit()
		pills.append([GROUP_ORIGINAL, str(info["pair"][0]), "original", lit_g])
		pills.append([GROUP_MODERN, str(info["pair"][1]), "modern", lit_g])
	for p: Array in pills:
		var pr: Rect2 = p[0]
		var dim: bool = p[3] != p[2]
		if pair != null:
			_layer.draw_texture(pair, pr.position, DIM if dim else Color.WHITE)
		_draw_centred(pr.get_center().x, pr.position.y + (pr.size.y - OptionsArt.LABEL_H) / 2.0, p[1], dim)
	var done_pill := _tex("done", OptionsArt.short_pill(false, 0))
	if done_pill != null:
		_layer.draw_texture(done_pill, done_rect().position)
