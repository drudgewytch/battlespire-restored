extends Node
## The character sheet (GAME.EXE 0x558DC; CSCR00 in normal mode, S35 / S45; help topic 16), opened in play by CHAR.
## SHEET (F9) and the Command Bar portrait (hotspot 0 of 0xED838). Layout and strings are menus.json["sheet"]
## (tools/bsre/menus.py sheet_tables, read from the player's GAME.EXE). Code, unless marked:
## - One 17-button table (0xF0EB4, tooltips 0xE835D) for both modes; the mode flag 0x3FC1EE gates the handlers: AUTOMAP
##   (0x56121 -> 0x57415, the automap over the sheet) and INVENTORY (0x5614D -> 0x4E4C1) in normal mode only; the
##   attribute stones (0x562D0) in advance mode only. The skill - / + columns (0x56F5A / 0x57074, row = (mouse y -
##   0x7E) >> 4 + scroll) have NO mode check, so in normal mode they spend the build points left from creation or the
##   last level end (the pool is +0x20A + 0 at 0x5592E and goes back at close, 0x55AF5), though the sheet's help says
##   skills cannot be changed there. Settings.original_character_sheet keeps the original's.
## - The pictures: 0xD69A3 (normal) / 0xD6998 (advance). Opens with the sparkle fade (a 640 x 480 picture),
##   pauses (0x16FFB2 + 1), closes by a hard cut (0x55ADC: 0x16FFB2 - 1). Esc is the Exit button's hot key
##   (0x564CC -> 0x55ADC); F9 (scan 0x43) closes in normal mode only (0x55DCC-0x55DF6). Opening plays 0xDA from the
##   player and empties the message slots (0x5590B-0x5591B). Port: a table without an Exit button closes on Esc.
## - The skill list is the generic list box 0x16CFE (args 0x55A71-0x55AB7): list (272,128)-(496,272), rows of the
##   font height (16 px, [0x170C6C]), 9 visible; the up / down arrows (522,115)-(543,156) / (522,247)-(543,288)
##   with the hot keys Up / Down (0x16EE8 / 0x16F4D) move the selection, and scroll one row only when it sits on
##   the view's edge (0x174A1 / 0x17526); held, they repeat every 150 ms (0x174D9). A click on the list selects the
##   row under it (0x173FD). The selected row is drawn in font 1 on a bar of RGB555 0x2110 (0x172EE, 0x16FDB), x0 to
##   x1 - 1 (bar_rect: 0x15569's span filler writes w - 1 pixels); the others in the font byte of their string
##   (0x1730C). Dimmed arrows (0x176F8): POINT0 at the up arrow while the list is at the top, POINT1 at the down
##   arrow when the selection or the view is at the end. The list box is its own layer (_list), left out of the
##   help's thumbnail (_strip_list, 0x20BCE).
## - Rows (0x55E04, both modes; Advancement.build_rows): row format 0xD69BF with the name 0xE34E9[id] and the
##   abbreviation 0xE8B15[0xE8B39[id]], cut to 2 trailing spaces at >= 10 and 1 at >= 100 (0x5609F). Font byte
##   (0x560DD): 2 below, 4 above, 3 equal, shown = the effective value +0x72 against the record's +0x7A. The original's
##   +0x7A holds the race bonus (S35: race rows not green), so the port compares against base + race bonus
##   (compare_value()): green = raised by worn items or timed spells, as the help (S36) says.
## - Per frame (0x55B55): the body (0x56C8B at (10, 30)); the name at (256, 34); the stones (0x55BE1) current +0x20
##   vs base +0x40, fonts 2 / 4 / 1, "%d" at (576, 50 + 50 i); WOUNDS 0xD69AE (+0x66 / +0x6A) at (368, 354);
##   SPELLS POINTS 0xD69AE (words +0x60 / +0x62) at (424, 322); ENCUMBRANCE 0xD69B4 (w / 2, 5 if w odd, 2 x Str)
##   at (424, 386), w = the carried weight in half units (0x547C5). These three keep the font the Luck stone left
##   (an original quirk, kept). Then font 1 (0x55D4B).
## - The rows are built at opening only (0x55E04 at 0x55A75): each row's value and font byte are fixed then, so in the
##   original a change made in the inventory opened over the sheet shows only after reopening it. A skill click
##   rewrites its row (0x57115): +0x7A against itself (font 3) while it equals the value stored at opening, else
##   against 0 (font 4). The name, the stones and the three values are drawn from the record every frame (0x55B55), so
##   they are live.
## - A potion's Teleport / Dispel Magic used in the inventory over the sheet closes the inventory (0x4E676) and
##   opens its dialog; the sheet comes back when the dialog closes.
## - While the sheet is up it takes every key (modal), so the port's Ctrl+F9 display toggle does nothing then.
## - CSCR01 (0xD6998); the pool [0x3FBE90] is drawn every frame in font 1 (0x55D4B), itoa'd (0x88D62) and centred on x
##   416 at y 416 by 0x1D5BB (x - width / 2), after SP base = max = current := trunc(INT x +0x19A / 256) (0x55D5E,
##   every redraw, so at opening and after each click: Advancement.recompute_sp with the player, so the worn items' SP
##   scaling is re-applied).
## - The attribute stones (0x562D0, advance only, 0x562E3): the click's y against the button's middle ((top + bottom) /
##   2 > mouse y [0xEC0C0] raises, else lowers, 0x56356); the skill columns 0x56F5A / 0x57074. x10 when [0x16FFCB] & 2
##   (0x562F0 / 0x57199 / 0x5724B): a right click. A held button steps again every 300 ms: the rule (0x37FF5);
##   the sheet's handlers have no timer of their own (assumed, as the brief). Refusals go to the top message stack
##   (0xE8B8D attr_below_skill, 0xD6A29 skill_above_attr, 0xE8975 not_enough).
## - The rows show the record's +0x7A (0x55F03: shown := +0x7A in advance mode), which the port reads as the BASE
##   (ActiveEffects.base_skill: the costs and caps read it); a skill click redraws its row against itself while it
##   equals its opening value, else against 0 (0x57102): the raised colour (font 4) once the base left its opening
##   base. AUTOMAP / INVENTORY do nothing (0x56138 / 0x56164); F9 does not close it (0x55DCC); Esc / Exit closes:
##   0x55ADC writes the pool back to the build points and `closed` lets the level go on (app.advance_from).

signal closed

const MenuScreen := preload("res://scripts/menu_screen.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const Advancement := preload("res://scripts/advancement.gd")
const ActiveEffects := preload("res://scripts/active_effects.gd")
const Character := preload("res://scripts/character.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")
const PaperDoll := preload("res://scripts/paper_doll.gd")
const Bindings := preload("res://scripts/bindings.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const Settings := preload("res://scripts/settings.gd")
const MouseMode := preload("res://scripts/mouse_mode.gd")

const ROW_H := 16                     # code: [0x170C6C], font 1's height
const LIST_FLAGS := 0x11              # code (0x16E66 / 0x16ECB / 0x16F30): the list box's hotspot flags
const MAX_PER_STR := 2                # code (0x55CF1): Str + Str

var player: Node = null
var level: Node = null                # the level viewer (the AUTOMAP pill opens its automap)
var mode := "normal"
var session := {}                     # Advancement.session(): {pool, attr_open, rows}
var rows: Array = []
var scroll := 0
var selected := 0
var suspended := ""                   # "automap" / "inventory" while that screen is up over the sheet
var screen: CanvasLayer = null
var help: CanvasLayer = null
var _over := Node2D.new()
var _body := Sprite2D.new()
var _dims: Array = []
var _held := -1                       # an arrow button held down (repeat)
var _held_ms := 0.0
var _bi := {}                         # button name -> index (the 17 of the table, then list / up / down)
var _shown: Array = []                # per row [value, font byte], as built at opening (0x55E04) or a click
var _step_btn := -1                   # a step button held down (the stones, the skill columns): repeats
var _step_times := 1
var _step_ms := 0.0
const STEP_REPEAT_MS := 300.0         # the rule (code 0x37FF5); see the header
const OPEN_SOUND := 0xDA              # code (0x55911): the page sound (book_screen's), the player as the source
const ESC_SCAN := 0x01
static var meta_override: Variant = null   # tests: stands in for menus.json["sheet"] (null: the export)
var mouse_held_override: Variant = null    # tests: true / false stands in for the mouse buttons (null: Input)
var _list := Node2D.new()             # the list box's layer (0x16CFE): the rows, the bar, POINT0 / POINT1
var _table_size := 0                  # the buttons of the exported table (before the list's own three)


static func meta() -> Dictionary:
	if meta_override is Dictionary:
		return meta_override
	return Bindings.menus().get("sheet", {})


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # the sheet pauses the world: its held-arrow repeat must still run
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	screen.pause_world = true          # code (0x16FFB2)
	add_child(screen)
	screen.pressed.connect(_press)
	screen.right_pressed.connect(func(i: int) -> void: _press(i, CharacterMaker.RIGHT_STEPS))   # [0x16FFCB] & 2
	screen.other_key.connect(_on_key)
	screen.released.connect(_on_release)
	screen.wheel.connect(_on_wheel)
	_body.centered = false
	screen.root.add_child(_body)
	screen.root.move_child(_body, 1)   # over the picture, under the values, the messages and the tooltip
	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)
	screen.root.move_child(_over, 2)
	_list.draw.connect(_draw_list)
	screen.root.add_child(_list)
	screen.root.move_child(_list, 3)
	for d in 2:
		var sp := Sprite2D.new()
		sp.centered = false
		sp.visible = false
		_list.add_child(sp)
		_dims.append(sp)
	help = HelpPage.new()
	add_child(help)                    # after the screen: it takes input first
	help.layer = 20
	help.capture_filter = _strip_list


func is_open() -> bool:
	return screen != null and screen.is_open


## The table (menus.json) plus the list box's own hotspots: the list, the up arrow, the down arrow.
func _buttons() -> Array:
	var m := meta()
	var out: Array = (m.get("tables", {}).get(mode, m.get("tables", {}).get("normal", {})).get("buttons", []) as Array).duplicate()
	_table_size = out.size()
	_bi = (m.get("buttons", {}) as Dictionary).duplicate()
	var lb: Dictionary = m.get("list", {})
	var keys: Array = lb.get("keys", [0x1C, 0x48, 0x50])
	var tips: Array = lb.get("tooltips", [])
	var rects := [lb.get("rect", [272, 128, 496, 272]), lb.get("up", [522, 115, 543, 156]), lb.get("down", [522, 247, 543, 288])]
	for k in 3:
		_bi[["list", "up", "down"][k]] = out.size()
		# the list's Enter key (0x1C) goes through 0x173FD's close path, not decoded for the sheet: not bound (port)
		out.append({"rect": rects[k], "flags": [LIST_FLAGS, 0], "key": null if k == 0 else keys[k],
			"tooltip": str(tips[k]["text"]) if k < tips.size() else ""})
	return out


func button_rect(nm: String) -> Rect2:
	var i := int(_bi.get(nm, -1))
	return screen.buttons[i]["rect"] if i >= 0 and i < screen.buttons.size() else Rect2()


## 0x558DC. Both modes first play the page sound 0xDA with the player as the source (0x5590B-0x55916) and empty the 16
## message slots (0x5591B -> 0x1D57F): the play message line and the sheet's own top messages.
func open(who: Node, m := "normal", s := {}) -> void:
	if is_open() or who == null:
		return
	player = who
	mode = m
	Sound.play(OPEN_SOUND, who as Node3D)
	screen.messages.clear()
	var ml: Variant = level.get("messages") if level != null and is_instance_valid(level) else null
	if ml is Object and is_instance_valid(ml) and (ml as Object).has_method("clear"):
		(ml as Object).call("clear")
	var st: Dictionary = who.get("stats")
	session = s if not s.is_empty() else Advancement.session(st)
	rows = session["rows"]
	if mode == "advance":
		session["player"] = who                  # each attribute step re-applies the worn SP scaling
		Advancement.recompute_sp(st, who)        # code (0x55D5E): the first redraw
	_build_shown(st)
	scroll = 0
	selected = int(meta().get("list", {}).get("first_selected", 0))   # code (0x16E1B)
	suspended = ""
	_held = -1
	screen.setup(str(meta().get("pictures", {}).get(mode, "CSCR00")), _buttons())
	_update_body()
	screen.set_process_input(true)
	screen.open(true)
	MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)
	var h: Array = meta().get("help", [16, 1])
	help.queue_auto(int(h[0]), int(h[1]), who)   # code (0x55ACD: 0x20C5D(16, 1))
	_redraw()


## 0x55E04's row values: the effective +0x72 against +0x7A (0x55E70 / 0x55E94), from the record as it is now.
func _build_shown(st: Dictionary) -> void:
	_shown = []
	for r: Dictionary in rows:
		var id := int(r["skill"])
		if mode == "advance":   # code (0x55F03): +0x7A against itself; the port's +0x7A here is the base
			var b := ActiveEffects.base_skill(st, id)
			_shown.append([b, font_for(b, b)])
			continue
		var v := int(st.get("skills", {}).get(id, 0))
		_shown.append([v, font_for(v, compare_value(st, id))])


## 0x55ADC: the pool back to the build points (both modes), then a hard cut.
func close() -> void:
	if not is_open():
		return
	if screen.fade != null and screen.fade.running:
		screen.fade.advance(SparkleFade.STEPS * SparkleFade.TICK_MS)   # closed during the fade: still a cut
	help.close_now()
	if player != null and is_instance_valid(player):
		Advancement.close(session, player.get("stats"))
	suspended = ""
	_held = -1
	_step_btn = -1
	screen.set_process_input(true)
	screen.close()
	closed.emit()


func _blocked() -> bool:
	return suspended != "" or help.is_open()


func _on_release() -> void:
	_held = -1
	_step_btn = -1


func _press(i: int, times := 1) -> void:
	if _blocked():
		return
	_held = -1
	_step_btn = -1
	var b := func(nm: String) -> int: return int(_bi.get(nm, -1))
	if i == b.call("automap"):
		if mode == "normal":   # code (0x56138)
			_open_automap()
	elif i == b.call("inventory"):
		if mode == "normal":   # code (0x56164)
			_open_inventory()
	elif i == b.call("exit"):
		close()
	elif i == b.call("help"):
		var h: Array = meta().get("help", [16, 1])
		help.show_topic(int(h[0]), int(h[1]), player)   # code (0x56F4B: 0x20D33(16, 1))
	elif i == b.call("skill_down") or i == b.call("skill_up"):
		if mode != "normal" or Settings.original_character_sheet():   # the original: no mode check (0x56F5A)
			_step(i, times)
			_hold_step(i, times)
	elif i == b.call("list"):
		click_list(screen.last_click.y)
	elif i == b.call("up") or i == b.call("down"):
		_arrow(i)
		_held = i
		_held_ms = 0.0
	elif _attr_of(i) >= 0:
		if mode == "advance":   # code (0x562E3): the stones work in advance mode only
			_step(i, times)
			_hold_step(i, times)


## The attribute stone index (0..7) of button i, or -1.
func _attr_of(i: int) -> int:
	for k in 8:
		if i == int(_bi.get("attr%d" % k, -2)):
			return k
	return -1


## One press of a step button (a stone or a skill column), `times` single steps, at screen.last_click.
func _step(i: int, times: int) -> void:
	var k := _attr_of(i)
	if k >= 0:
		_step_attribute(k, times)
	else:
		_step_skill(i == int(_bi.get("skill_up", -1)), times)


func _hold_step(i: int, times: int) -> void:
	_step_btn = i
	_step_times = times
	_step_ms = 0.0


## A held step button acts again every 300 ms (the rule) until the release, or until neither mouse button is down
## (a release the screen did not see, e.g. outside the window), as advance_hold does for the arrows.
func advance_step_hold(ms: float) -> void:
	if _step_btn < 0 or not is_open():
		return
	if _blocked() or not _mouse_held():
		_step_btn = -1
		return
	_step_ms += ms
	while _step_ms >= STEP_REPEAT_MS and _step_btn >= 0:
		_step_ms -= STEP_REPEAT_MS
		_step(_step_btn, _step_times)


func _mouse_held() -> bool:
	if mouse_held_override != null:
		return bool(mouse_held_override)
	return Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)


## 0x562D0: up when the click is above the stone's middle ((top + bottom) / 2 > mouse y, 0x56356).
func _step_attribute(k: int, times: int) -> void:
	var t: Array = meta().get("tables", {}).get(mode, {}).get("buttons", [])
	var bi := int(_bi.get("attr%d" % k, -1))
	var r: Array = t[bi]["rect"] if bi >= 0 and bi < t.size() else [0, 0, 0, 0]
	var up_ := (int(r[1]) + int(r[3])) / 2 > int(screen.last_click.y)
	var said := Advancement.step_attribute(session, _stats(), Character.ATTRIBUTES[k], up_, times)
	if said != "":
		screen.message(message_text(said, -1))
	Advancement.recompute_sp(_stats(), player)   # code (0x55D5E): the redraw after the click
	_redraw()


## Modern addition, kept in original mode, as on every arrowed list: the wheel is one click of the list's up / down
## arrow.
func _on_wheel(step: int) -> void:
	if _blocked() or not is_open():
		return
	if step < 0:
		up()
	else:
		down()


func _arrow(i: int) -> void:
	if i == int(_bi.get("up", -1)):
		up()
	else:
		down()


func _on_key(e: InputEventKey) -> void:
	if _blocked():
		return
	var close_scan := int(meta().get("keys", {}).get("close", 0x43))
	var code := Bindings.code_for_event(e)
	if mode == "normal" and not e.ctrl_pressed and code == close_scan:
		close()   # code (0x55DD5): F9, normal mode only
	elif code == ESC_SCAN and not _has_exit():
		close()   # port: a table without an Exit button (an older export) must not trap the player


## The exported table has an Exit button (Esc is its hot key, 0x564CC).
func _has_exit() -> bool:
	var i := int(_bi.get("exit", -1))
	return i >= 0 and i < _table_size


func _process(delta: float) -> void:
	if suspended == "dialog" and not _dialog_open():
		_resume()
	advance_hold(delta * 1000.0)
	advance_step_hold(delta * 1000.0)


## A held arrow (mouse button or its key) steps again every repeat_ms (code 0x174D9: 150 ms).
func advance_hold(ms: float) -> void:
	if _held < 0 or not is_open():
		return
	var key := KEY_UP if _held == int(_bi["up"]) else KEY_DOWN
	if _blocked() or not (Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or Input.is_key_pressed(key)):
		_held = -1
		return
	_held_ms += ms
	var rep := float(meta()["list"]["repeat_ms"])
	while _held_ms >= rep:
		_held_ms -= rep
		_arrow(_held)


# --- the list (0x16CFE) ---------------------------------------------------------------------------------------

func visible_rows() -> int:
	var r: Array = meta().get("list", {}).get("rect", [272, 128, 496, 272])
	return (int(r[3]) - int(r[1])) / ROW_H   # code (0x170B6): 144 / 16 = 9


## 0x174A1.
func up() -> void:
	if selected == scroll and scroll != 0:
		selected -= 1
		scroll -= 1
	elif selected != 0:
		selected -= 1
	_redraw()


## 0x17526.
func down() -> void:
	if selected >= rows.size() - 1:
		return
	if visible_rows() - 1 > selected - scroll:
		selected += 1
	elif scroll != rows.size() - 1:
		scroll += 1
		selected += 1
	_redraw()


## 0x173FD: the row under a click (layout y), clamped to the last row.
func click_list(y: float) -> void:
	var y0 := float(meta().get("list", {}).get("rect", [272, 128])[1])
	selected = mini(int((y - y0) / ROW_H) + scroll, rows.size() - 1)
	_redraw()


## Which arrows are drawn dimmed: [up, down] (0x176F8).
func dims() -> Array:
	var n := rows.size()
	return [scroll == 0, visible_rows() >= n or scroll == n - 1 or selected == n - 1]


# --- the skill - / + columns (0x56F5A / 0x57074; advance mode, and normal mode in the original) ---------------------

func _step_skill(up_: bool, times := 1) -> void:
	var y0 := int(meta().get("rows", {}).get("y0", 126))
	var row := ((int(screen.last_click.y) - y0) >> 4) + scroll
	if row < 0 or row >= rows.size():
		return
	var st: Dictionary = player.get("stats")
	var said := Advancement.step_skill(session, st, row, up_, times)
	if said != "":
		screen.message(message_text(said, int(rows[row]["skill"])))
	if mode == "advance":
		# code (0x57102): +0x7A against itself while it equals the opening value, else against 0 (the raised
		# colour); the port's +0x7A here is the base, its opening value the opening base
		var b := ActiveEffects.base_skill(st, int(rows[row]["skill"]))
		var raised := int(meta().get("colours", {}).get("advance_raised", 4))
		_shown[row] = [b, font_for(b, b) if b == int(rows[row]["open_base"]) else raised]
		Advancement.recompute_sp(st, player)   # code (0x55D5E): the redraw after the click
		_redraw()
		return
	# code (0x57102-0x5716F): the row is rewritten with +0x7A (here base + race bonus), against itself while it equals
	# the value stored at opening, else against 0
	var v7a := compare_value(st, int(rows[row]["skill"]))
	_shown[row] = [v7a, font_for(v7a, v7a if v7a == int(rows[row]["open_value"]) else 0)]
	_redraw()


func message_text(key: String, id: int) -> String:
	var st: Dictionary = meta().get("strings", {})
	if key == "skill_above_attr":
		var names: Array = st.get("attr_names", {}).get("names", [])
		var gov: Array = Character.skill_tables().get("governing", [])
		var g := int(gov[id]) if id < gov.size() else 0
		return str(st.get(key, {}).get("format", "%s")) % [str(names[g]) if g < names.size() else ""]
	return str(st.get(key, {}).get("text", ""))


# --- the AUTOMAP and INVENTORY pills (normal mode) ------------------------------------------------------------

## 0x56141: the automap over the sheet; closing it comes back here. No map for the file: nothing (0x57ECF).
func _open_automap() -> void:
	if level == null or not is_instance_valid(level) or not level.has_method("open_automap"):
		return
	_suspend("automap")
	if not level.open_automap():
		_resume()
		return
	var am: Object = level.get("automap_screen")
	if am != null and not am.is_connected("closed", _resume):
		am.connect("closed", _resume, CONNECT_ONE_SHOT)


## 0x5616F: the inventory (0x4E4C1) over the sheet; closing it comes back here.
func _open_inventory() -> void:
	var inv: Variant = player.get("inventory_screen") if player != null and is_instance_valid(player) else null
	if not (inv is Object) or not is_instance_valid(inv) or not (inv as Object).has_signal("closed") \
			or not (inv as Object).has_method("open"):
		return   # no inventory screen (not a local player): the pill does nothing
	_suspend("inventory")
	screen.visible = false   # the inventory is a lower layer
	if not (inv as Object).is_connected("closed", _on_inventory_closed):
		(inv as Object).connect("closed", _on_inventory_closed, CONNECT_ONE_SHOT)
	inv.open(player)


## The inventory closed. A potion's dialog (0x4E676) opens right after the close, so look once the call is done:
## with a dialog up, the sheet waits for it (_process), else it comes back now.
func _on_inventory_closed() -> void:
	_after_inventory.call_deferred()


func _after_inventory() -> void:
	if suspended != "inventory":
		return
	if _dialog_open():
		suspended = "dialog"
		return
	_resume()


func _dialog_open() -> bool:
	var sd: Variant = player.get("spell_dialogs") if player != null and is_instance_valid(player) else null
	return sd is Object and is_instance_valid(sd) and (sd as Object).has_method("is_open") and bool(sd.is_open())


func _suspend(kind: String) -> void:
	suspended = kind
	_held = -1
	screen.hide_tooltip()
	screen.set_process_input(false)


func _resume() -> void:
	if suspended == "" or not is_open():
		return
	suspended = ""
	screen.visible = true
	screen.set_process_input(true)
	if not get_tree().paused:
		get_tree().paused = true   # still the sheet's pause
	MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)
	if mode == "normal" and not Settings.original_character_sheet():
		_build_shown(_stats())
	_update_body()
	_redraw()


# --- values ---------------------------------------------------------------------------------------------------

func _stats() -> Dictionary:
	return player.get("stats") if player != null and is_instance_valid(player) else {}


## The race bonus on a skill: the permanent effect entries (0x3BA58).
static func race_bonus(stats: Dictionary, id: int) -> int:
	var fx: Variant = stats.get("effects")
	if fx == null:
		return 0
	var b := 0
	for e: Dictionary in fx.list:
		if bool(e.get("permanent", false)):
			var sk: Dictionary = e.get("skills", {})
			b += int(sk.get(id, sk.get(str(id), 0)))
	return b


## What a row's value is compared with (0x560DD against +0x7A): the base with the race bonus, i.e. the value without
## worn items and timed spells.
static func compare_value(stats: Dictionary, id: int) -> int:
	return ActiveEffects.base_skill(stats, id) + race_bonus(stats, id)


static func is_green(stats: Dictionary, id: int) -> bool:
	return int(stats.get("skills", {}).get(id, 0)) > compare_value(stats, id)


## 0x560DD: the font byte for shown vs compare.
static func font_for(shown: int, compare: int) -> int:
	var c: Dictionary = meta().get("colours", {}).get("skill", {})
	if shown < compare:
		return int(c.get("below", 2))
	return int(c.get("above", 4)) if shown > compare else int(c.get("equal", 3))


## A row's text (0x56057; the font byte left out).
static func row_string(id: int, v: int) -> String:
	var st: Dictionary = CharacterMaker.tables().get("strings", {})
	var names: Array = st.get("skill_names", {}).get("texts", Character.SKILLS)
	var abbr: Array = st.get("attr_abbrev", {}).get("texts", [])
	var gov: Array = Character.skill_tables().get("governing", [])
	var g := int(gov[id]) if id < gov.size() else 0
	var fmt := str(meta().get("strings", {}).get("row", {}).get("text", "%s [%s]: %d"))
	var s := fmt % [str(names[id]) if id < names.size() else "", str(abbr[g]) if g < abbr.size() else "", v]
	if v >= 100:   # code (0x5609F): the buffer is cut 2 / 1 characters short
		return s.left(-2)
	return s.left(-1) if v >= 10 else s


func row_value(i: int) -> int:
	return int(_shown[i][0])   # as built at opening (normal mode: the effective +0x72) or rewritten by a click


func row_text(i: int) -> String:
	return row_string(int(rows[i]["skill"]), row_value(i))


func row_font(i: int) -> int:
	if i == selected:
		return int(meta().get("colours", {}).get("skill", {}).get("selected", 1))   # code (0x172EE)
	return int(_shown[i][1])


## The pool in advance mode (0x55DB9: itoa of [0x3FBE90]); "" in normal mode (not drawn).
func pool_text() -> String:
	return str(int(session.get("pool", 0))) if mode == "advance" else ""


func name_text() -> String:
	return str(_stats().get("name", ""))


func stone_text(k: int) -> String:
	return str(int(_stats().get("attributes", {}).get(Character.ATTRIBUTES[k], 0)))


## 0x55BE1: current +0x20 vs base +0x40.
func stone_font(k: int) -> int:
	var key: String = Character.ATTRIBUTES[k]
	var cur := int(_stats().get("attributes", {}).get(key, 0))
	var base := ActiveEffects.base_attribute(_stats(), key)
	var c: Dictionary = meta().get("colours", {}).get("attribute", {})
	if cur < base:
		return int(c.get("below", 2))
	return int(c.get("above", 4)) if cur > base else int(c.get("equal", 1))


func value_text(which: String) -> String:
	var st := _stats()
	var s: Dictionary = meta().get("strings", {})
	match which:
		"wounds":
			return str(s.get("points", {}).get("text", "%d/%d")) % [int(st.get("wounds", 0)), int(st.get("wounds_max", 0))]
		"spell_points":
			return str(s.get("points", {}).get("text", "%d/%d")) % [int(st.get("spell_points", 0)), int(st.get("spell_points_max", 0))]
		"encumbrance":
			var inv: Variant = player.get("inventory") if player != null else null
			var w: int = inv.weight_half() if inv != null else 0   # code (0x547C5): half units
			var mx := MAX_PER_STR * int(st.get("attributes", {}).get("str", 0))
			return str(s.get("encumbrance", {}).get("text", "%d.%d / %d")) % [w / 2, 5 if w % 2 != 0 else 0, mx]
	return ""


# --- drawing --------------------------------------------------------------------------------------------------

func _redraw() -> void:
	_over.queue_redraw()
	_list.queue_redraw()


## The selection bar of visible row k: 0x172A8 calls 0x15569(x0, y, x1 - x0 + 1, font height), whose high-colour
## span filler (0x155B8, 0x155F7-0x15604) writes w - 1 pixels: x0 .. x1 - 1 (S35 / S45: x 272..495).
func bar_rect(k: int) -> Rect2:
	var lr: Array = meta().get("list", {}).get("rect", [272, 128, 496, 272])
	return Rect2(float(lr[0]), float(lr[1]) + k * ROW_H, float(lr[2]) - float(lr[0]), ROW_H)


## The list box's layer (0x16CFE): the rows, the bar and the dimmed arrows.
func _draw_list() -> void:
	if not is_open() or player == null:
		return
	var lb: Dictionary = meta().get("list", {})
	var lr: Array = lb.get("rect", [272, 128, 496, 272])
	var bar := int(lb.get("bar_rgb555", 0x2110))
	var bar_c := Color8(roundi(((bar >> 10) & 31) * 255.0 / 31.0), roundi(((bar >> 5) & 31) * 255.0 / 31.0),
		roundi((bar & 31) * 255.0 / 31.0))
	for k in mini(visible_rows(), rows.size() - scroll):
		var i := scroll + k
		var y := float(lr[1]) + k * ROW_H
		if i == selected:
			_list.draw_rect(bar_rect(k), bar_c)
		var f: RefCounted = BsFont.load_font(row_font(i))
		if f != null:
			f.draw(_list, Vector2(float(lr[0]), y), row_text(i))
	# the dimmed arrows
	var dm := dims()
	var names: Array = lb.get("dim", ["POINT0", "POINT1"])
	for d in 2:
		var sp: Sprite2D = _dims[d]
		if sp.texture == null:
			var png := Data.build_dir.path_join("items/%s_0_0.png" % str(names[d]))
			sp.texture = Data.load_png(png) if FileAccess.file_exists(png) else null
		var a: Array = lb.get("up" if d == 0 else "down", [522, 115, 543, 156])
		sp.position = Vector2(a[0], a[1])
		sp.visible = bool(dm[d]) and sp.texture != null


## The help's thumbnail (0x56F4B "?" -> 0x20D33): the snapshot 0x20BCE copies the back buffer before the list box
## (0x16CFE) draws its rows, the bar and POINT0 / POINT1, so the original's thumbnail has no list layer. The port's
## capture is the frame already shown (help_page._capture_layout), so the list layer is taken out of it here: its
## rects (the list and the two arrows) are painted back from the sheet's picture, which is all that lies under them.
## `img` is the 640 x 480 layout at `k` image pixels per layout unit.
func _strip_list(img: Image, k: float) -> void:
	var pic: Texture2D = screen.art.texture if screen != null else null
	if img == null or pic == null or not is_open():
		return
	var src := pic.get_image()
	if src == null:
		return
	if src.is_compressed():
		src.decompress()
	src.convert(img.get_format())
	var lb: Dictionary = meta().get("list", {})
	var off: Vector2 = screen.art.position
	for key: String in ["rect", "up", "down"]:
		var a: Array = lb.get(key, {"rect": [272, 128, 496, 272], "up": [522, 115, 543, 156], "down": [522, 247, 543, 288]}[key])
		var r := Rect2i(int(a[0]) - int(off.x), int(a[1]) - int(off.y), int(a[2]) - int(a[0]) + 1, int(a[3]) - int(a[1]) + 1) \
			.intersection(Rect2i(Vector2i.ZERO, src.get_size()))
		if r.size.x <= 0 or r.size.y <= 0:
			continue
		var part := src.get_region(r)
		var to := Rect2i(Vector2i(((Vector2(r.position) + off) * k).round()), Vector2i((Vector2(r.size) * k).round()))
		if to.size.x <= 0 or to.size.y <= 0:
			continue
		if to.size != r.size:
			part.resize(to.size.x, to.size.y, Image.INTERPOLATE_NEAREST)
		img.blit_rect(part, Rect2i(Vector2i.ZERO, part.get_size()), to.position)

## The kneeling body (0x56C8B at (10, 30)): the dressed composite of paper_doll.gd (0x564EF: the body, bd901 for a
## female character with Childguard on (0x56554), the face parts, the hair unless a helmet is worn, every worn item
## with a doll stem in stem order), its parts at their BSI offsets, drawn with its origin at that point; S35 and S45
## both match the bare body to the pixel. The original keeps one cached composite (dropped when an item is put on or
## taken off, 0x56CD6); the sheet rebuilds it at opening and when it comes back from the inventory over it.
var doll := {}


func _update_body() -> void:
	var st := _stats()
	_body.texture = null
	doll = {}
	if not st.has("face"):
		return
	var inv: Variant = player.get("inventory") if player != null and is_instance_valid(player) else null
	doll = PaperDoll.for_character(st, inv if inv is RefCounted else null)
	var img: Image = doll.get("image")
	_body.texture = ImageTexture.create_from_image(img) if img != null else null
	var at: Array = meta().get("values", {}).get("body", [PaperDoll.BLIT_SHEET.x, PaperDoll.BLIT_SHEET.y])
	_body.position = Vector2(at[0], at[1])


func _draw_over() -> void:
	if not is_open() or player == null:
		return
	var m := meta()
	var f1: RefCounted = BsFont.load_font(1)
	if f1 == null:
		return
	var v: Dictionary = m.get("values", {})
	var at: Array = v.get("name", [256, 34])
	f1.draw(_over, Vector2(at[0], at[1]), name_text())
	# the stones
	var av: Dictionary = v.get("attributes", {"x": 576, "y0": 50, "dy": 50})
	for k in 8:
		var f: RefCounted = BsFont.load_font(stone_font(k))
		if f != null:
			f.draw(_over, Vector2(float(av["x"]), float(av["y0"]) + k * float(av["dy"])), stone_text(k))
	# the pool (advance mode): font 1, centred on x by 0x1D5BB
	var pt := pool_text()
	if pt != "":
		var pa: Dictionary = m.get("pool", {"x": 416, "y": 416})
		f1.draw(_over, Vector2(float(pa["x"]) - int(f1.measure(pt)) / 2, float(pa["y"])), pt)
	# SPELLS POINTS, WOUNDS, ENCUMBRANCE: in the font the Luck stone left (quirk)
	var fv: RefCounted = BsFont.load_font(stone_font(7))
	if fv != null:
		for which: String in ["wounds", "spell_points", "encumbrance"]:
			var p: Array = v.get(which, {}).get("at", [0, 0])
			fv.draw(_over, Vector2(p[0], p[1]), value_text(which))
