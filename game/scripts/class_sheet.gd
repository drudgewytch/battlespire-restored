extends Node
## - Attribute stones: one button each; a click at or above the stone's split line raises, at or below the lower
##   line lowers (0x389FD ...: lines 100/107, 149/156, ... 446/453). Wounds: its two arrows (0x37FDE / 0x380B6).
## - Skill scrolls: rows of 16 px (assumed: [0x170C6C], the font height) from y 120 / 216 / 354; the left 16 px of a
##   row lowers, the right 16 px raises, the middle opens the picker (0x38172 / 0x382FC / 0x3848A).
## - A left click is one step and a right click ten ([0x16FFCB] & 2); a held button repeats every 300 ms (0x37FF5).
## - Refusals go to the top message stack (10 s).
## - The picker (PLST00, OKAY / CANCEL table 0xEEC63) appears in one frame over the sheet: 7 rows of 16 px from
##   (172, 143) (0x382E1 list region 172-406 x 143-270), double click or OKAY picks.
## - Done: the DONE checks, then `done(carry)` (CharacterMaker.finalize).
## - SPELLS / EQUIPMENT / MAGIC ITEMS / ADVANTAGES are class_sheet_pages.gd / advantages_screen.gd.

signal done(carry: Dictionary)
signal cancelled

const MenuScreen := preload("res://scripts/menu_screen.gd")
const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")
const CreationShop := preload("res://scripts/creation_shop.gd")
const ClassStore := preload("res://scripts/class_store.gd")
const Character := preload("res://scripts/character.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const ListFit := preload("res://scripts/list_fit.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")

const ATTR_LINES := [[100, 107], [149, 156], [198, 205], [248, 255], [298, 305], [348, 355], [397, 404], [446, 453]]   # code
const ROW_H := 16.0                                   # assumed: [0x170C6C]
const GROUP_Y := [120.0, 216.0, 354.0]                # code (0x38189 / 0x38313 / 0x384A7)
const GROUP_SLOTS := [[0, 3], [3, 3], [6, 6]]
const EDGE := 16.0                                     # code (0x381C6 / 0x381E6)
const REPEAT_MS := 300.0                               # code (0x37FF5)
const PICKER_ROWS := 7
const PICKER_LIST := Rect2(172, 143, 234, 112)        # code (0x382E1): 7 rows of 16
const PICKER_FIT := [7.0, 406.0]                      # modern (list_fit.gd): PLST00's scroll rows span 178-407
const PICKER_UP := Rect2(436, 131, 20, 39)            # code (0x382C8 pushes)
const PICKER_DOWN := Rect2(436, 249, 19, 38)
const NAME_AT := Vector2(40, 16)                      # assumed (S19): inside the name field (input 0x37FD2 at 36, 20)
const NAME_MAX := 23                                  # code (0x37FB7)
const POINTS_AT := Vector2(81, 47)
const WOUNDS_AT := Vector2(239, 47)
const ROW_TEXT_X := 110.0
const TEXT_DARK := Color(0.2, 0.12, 0.05)
const ATTR_VALUE_X := 14.0
const PICK_BAR := Color8(66, 66, 132)                  # code (0x16FDB): the list widget's RGB555 0x2110

var creation: Node = null
var screen: CanvasLayer = null
var picker: CanvasLayer = null
var confirm: CanvasLayer = null                        # SURE00 (Cancel)
var overwrite: CanvasLayer = null                      # EXIST0 (SAVE on a name+level match)
var help: CanvasLayer = null
var pages: Node = null                                 # class_sheet_pages.gd / advantages_screen.gd while open
var cls: Dictionary = {}
var mode := ""
var lists: Dictionary = {}
var play_number := 1
var rng := RandomNumberGenerator.new()
var editing_name := false
var picker_slot := -1
var picker_choices: Array = []
var picker_sel := 0
var picker_top := 0
var _over := Node2D.new()
var _pick_over := Node2D.new()
var _held := -1
var _held_times := 1
var _held_ms := 0.0
var _clock_ms := 0.0
var _last_pick := {"row": -1, "ms": -100000.0}


func _ready() -> void:
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.pressed.connect(func(i: int) -> void: _press(i, 1))
	screen.right_pressed.connect(func(i: int) -> void: _press(i, CharacterMaker.RIGHT_STEPS))
	screen.released.connect(func() -> void: _held = -1)
	screen.other_key.connect(_on_key)
	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)
	screen.root.move_child(_over, screen.root.get_child_count() - 3)
	picker = MenuScreen.new()
	picker.place = MenuScreen.Place.OVERLAY
	add_child(picker)
	picker.layer = 15
	picker.pressed.connect(_on_picker)
	picker.clicked_empty.connect(_on_picker_empty)
	picker.other_key.connect(_on_picker_key)
	picker.wheel.connect(_picker_move)   # the wheel is one arrow click
	_pick_over.draw.connect(_draw_picker)
	picker.root.add_child(_pick_over)
	picker.root.move_child(_pick_over, picker.root.get_child_count() - 3)
	confirm = ConfirmDialog.new()
	confirm.image = "SURE00"
	add_child(confirm)
	confirm.layer = 16
	confirm.answered.connect(_on_sure)
	overwrite = ConfirmDialog.new()
	overwrite.image = "EXIST0"
	add_child(overwrite)
	overwrite.layer = 16
	overwrite.answered.connect(_on_overwrite)
	help = HelpPage.new()
	add_child(help)
	help.layer = 20
	rng.randomize()


func _process(delta: float) -> void:
	var ms := delta * 1000.0
	_clock_ms += ms
	advance(ms)


## Hold-repeat: a held step button acts again every 300 ms.
func advance(ms: float) -> void:
	if _held < 0:
		return
	if _blocked():   # a dialog or page over the held button ate its release
		_held = -1
		return
	_held_ms += ms
	while _held_ms >= REPEAT_MS and _held >= 0:
		_held_ms -= REPEAT_MS
		_step(_held, _held_times, screen.last_click)


func table() -> Array:
	return CharacterMaker.tables().get("tables", {}).get("SHEET", {}).get("buttons", [])


func role_of(i: int) -> String:
	var t := table()
	return str(t[i]["role"]) if i >= 0 and i < t.size() else ""


func role_index(role: String) -> int:
	var t := table()
	for i in t.size():
		if t[i]["role"] == role:
			return i
	return -1


func open(c: Dictionary, m: String) -> void:
	cls = c
	mode = m
	if creation != null:
		play_number = int(creation.get("play_number"))
	lists = CreationShop.build_lists(rng)   # 0x3B62A, at sheet entry
	if m == "existing":
		CreationShop.merge_bought(cls, lists)
	var old: Texture2D = null
	if creation != null and creation.screen.is_open:
		old = SparkleFade.capture(get_viewport())
		creation.screen.close()
	if creation != null and creation.get("help") != null:
		creation.help.close_now()   # a creation page still queued doesn't pop up over the sheet
	screen.setup(CharacterMaker.tables().get("pictures", {}).get("SHEET", "CHAR00"), table())
	screen.open(false)
	if old != null:
		screen.start_fade(old)
	_over.queue_redraw()
	var h: Array = CharacterMaker.tables().get("help", {}).get("SHEET", [])
	if not h.is_empty():
		help.queue_auto(int(h[0][0]), int(h[0][1]), null)   # port: the sheet's help, the first time


func close() -> void:
	screen.close()
	picker.close()


# --- input ---------------------------------------------------------------------------------------------------

func _blocked() -> bool:
	return help.is_open() or confirm.visible or overwrite.visible or picker.is_open or pages != null


func _press(i: int, times: int) -> void:
	_held = -1
	if _blocked():
		return
	var role := role_of(i)
	if editing_name and role == "cancel":   # Esc (the Cancel hot key) ends the name edit first
		editing_name = false
		_over.queue_redraw()
		return
	match role:
		"help":
			var h: Array = CharacterMaker.tables().get("help", {}).get("SHEET", [])
			if not h.is_empty():
				help.show_topic(int(h[0][0]), int(h[0][1]), null)
		"name":
			editing_name = true
			_over.queue_redraw()
		"save":
			save()
		"done":
			finish()
		"cancel":
			confirm.ask()
		"spells", "equipment", "magic", "advantages":
			open_page(role)
		_:
			if _step(i, times, screen.last_click):
				_held = i
				_held_times = times
				_held_ms = 0.0


## One press on a step button at layout point p; true when it is a repeating one.
func _step(i: int, times: int, p: Vector2) -> bool:
	var role := role_of(i)
	var res := ""
	if role == "wounds_up" or role == "wounds_down":
		res = CharacterMaker.step_wounds(cls, role == "wounds_up", times)
	elif role.begins_with("attr_"):
		var k := Character.ATTRIBUTES.find(role.substr(5))
		var lines: Array = ATTR_LINES[k]
		if p.y <= float(lines[0]):
			res = CharacterMaker.step_attribute(cls, role.substr(5), true, times)
		elif p.y >= float(lines[1]):
			res = CharacterMaker.step_attribute(cls, role.substr(5), false, times)
		else:
			return false
	elif role == "primary" or role == "major" or role == "minor":
		var g := ["primary", "major", "minor"].find(role)
		var r: Rect2 = screen.buttons[i]["rect"]
		var slot := mini(int((p.y - GROUP_Y[g]) / ROW_H), int(GROUP_SLOTS[g][1]) - 1) + int(GROUP_SLOTS[g][0])
		if p.x < r.position.x + EDGE:
			res = CharacterMaker.step_skill(cls, slot, false, times)
		elif p.x > r.end.x - EDGE:
			res = CharacterMaker.step_skill(cls, slot, true, times)
		else:
			open_picker(slot)
			return false
		_say(res, slot)
		_over.queue_redraw()
		return true
	else:
		return false
	_say(res, -1)
	_over.queue_redraw()
	return true


func _say(key: String, slot: int) -> void:
	if key != "" and CharacterMaker.tables().get("strings", {}).has(key):
		screen.message(CharacterMaker.message(key, cls, slot))


func _on_key(e: InputEventKey) -> void:
	if _blocked():
		return
	if editing_name:
		if e.keycode == KEY_ENTER or e.keycode == KEY_KP_ENTER or e.keycode == KEY_ESCAPE:
			editing_name = false
		elif e.keycode == KEY_BACKSPACE:
			cls["class_name"] = str(cls.get("class_name", "")).left(-1)
		elif e.unicode >= 0x20 and e.unicode < 0x7F and str(cls.get("class_name", "")).length() < NAME_MAX:
			cls["class_name"] = str(cls.get("class_name", "")) + char(e.unicode)
		_over.queue_redraw()
	elif e.keycode == KEY_ESCAPE:
		confirm.ask()


# --- the picker ----------------------------------------------------------------------------------------------

func open_picker(slot: int) -> void:
	picker_slot = slot
	picker_choices = CharacterMaker.picker_choices(cls)
	picker_sel = 0
	picker_top = 0
	picker.setup(CharacterMaker.tables().get("pictures", {}).get("PICKER", "PLST00"),
		CharacterMaker.tables().get("tables", {}).get("PICKER", {}).get("buttons", []))
	picker.open(false)
	_pick_over.queue_redraw()


func picker_okay() -> void:
	if picker_sel >= 0 and picker_sel < picker_choices.size():
		CharacterMaker.pick(cls, picker_slot, int(picker_choices[picker_sel]))
	picker.close()
	_over.queue_redraw()


func _on_picker(i: int) -> void:
	if i == 0:
		picker_okay()
	else:
		picker.close()


func _picker_move(d: int) -> void:
	picker_sel = clampi(picker_sel + d, 0, maxi(picker_choices.size() - 1, 0))
	if picker_sel < picker_top:
		picker_top = picker_sel
	elif picker_sel >= picker_top + PICKER_ROWS:
		picker_top = picker_sel - PICKER_ROWS + 1
	_pick_over.queue_redraw()


func _on_picker_empty(p: Vector2) -> void:
	if PICKER_UP.has_point(p):
		_picker_move(-1)
	elif PICKER_DOWN.has_point(p):
		_picker_move(1)
	elif PICKER_LIST.has_point(p):
		var row := picker_top + int((p.y - PICKER_LIST.position.y) / ROW_H)
		if row < picker_choices.size():
			var dbl: bool = _last_pick["row"] == row and _clock_ms - float(_last_pick["ms"]) <= 8 * 54.925
			_last_pick = {"row": row, "ms": _clock_ms}
			picker_sel = row
			_pick_over.queue_redraw()
			if dbl:
				picker_okay()


func _on_picker_key(e: InputEventKey) -> void:
	match e.keycode:
		KEY_UP:
			_picker_move(-1)
		KEY_DOWN:
			_picker_move(1)
		KEY_ENTER, KEY_KP_ENTER:
			picker_okay()
		KEY_ESCAPE:
			picker.close()


# --- SAVE, Done, Cancel --------------------------------------------------------------------------------------

func save(confirmed := false) -> void:
	var r := ClassStore.save(cls, play_number, confirmed, lists)
	screen.message(r["messages"][0])
	if r["result"] == "exists":
		overwrite.ask()
		return
	screen.message(r["messages"][1])


func _on_overwrite(yes: bool) -> void:
	if yes:
		var r := ClassStore.save(cls, play_number, true, lists)
		screen.message(r["messages"][1])


func finish() -> void:
	var r := CharacterMaker.done_check(cls)
	if r != "":
		_say(r, -1)
		return
	var carry := CharacterMaker.finalize(cls, lists, play_number)
	close()
	done.emit(carry)


func _on_sure(yes: bool) -> void:
	if yes:
		close()
		cancelled.emit()


# --- pages ----------------------------------------------------------------------------------------------------------

func open_page(which: String) -> void:
	var script_path := "res://scripts/advantages_screen.gd" if which == "advantages" else "res://scripts/class_sheet_pages.gd"
	if not ResourceLoader.exists(script_path):
		return
	pages = load(script_path).new()
	pages.sheet = self
	add_child(pages)
	pages.closed.connect(func() -> void:
		pages.queue_free()
		pages = null
		_over.queue_redraw())
	move_child(help, get_child_count() - 1)   # help after the page's screen: it takes input first
	pages.open(which)


# --- drawing -------------------------------------------------------------------------------------------------

func skill_row(slot: int) -> String:
	var id := int(cls["picks"][slot])
	if id < 0:
		return ""
	var st: Dictionary = CharacterMaker.tables().get("strings", {})
	var names: Array = st.get("skill_names", {}).get("texts", Character.SKILLS)
	var abbr: Array = st.get("attr_abbrev", {}).get("texts", [])
	var gov := CharacterMaker._governing(id)
	return CharacterMaker.string("skill_row") % [str(names[id]), str(abbr[gov]) if gov < abbr.size() else "",
		int(cls["skills"][id])]


func _draw_over() -> void:
	var f2: RefCounted = BsFont.load_font(1)
	var f1: RefCounted = BsFont.load_font(3)
	if f2 == null or f1 == null:
		return
	f2.draw(_over, NAME_AT, str(cls.get("class_name", "")) + ("_" if editing_name else ""))
	f2.draw(_over, POINTS_AT, str(int(cls.get("points", 0))))
	f2.draw(_over, WOUNDS_AT, str(int(cls.get("wounds", 0))))
	var t := table()
	for k in 8:
		var b: Dictionary = t[6 + k]
		var r: Array = b["rect"]
		var v := str(int(cls["attributes"][Character.ATTRIBUTES[k]]))
		f2.draw(_over, Vector2(ATTR_VALUE_X, float(r[1]) + 20.0), v)
	for g in 3:
		for s in int(GROUP_SLOTS[g][1]):
			var slot: int = int(GROUP_SLOTS[g][0]) + s
			var line := skill_row(slot)
			if line != "":
				f1.draw(_over, Vector2(ROW_TEXT_X, GROUP_Y[g] + s * ROW_H), line)


func _draw_picker() -> void:
	var f1: RefCounted = BsFont.load_font(3)
	var fw: RefCounted = BsFont.load_font(1)
	if f1 == null or fw == null:
		return
	var names: Array = CharacterMaker.tables().get("strings", {}).get("skill_names", {}).get("texts", Character.SKILLS)
	for row in PICKER_ROWS:
		var k := picker_top + row
		if k >= picker_choices.size():
			break
		var at := PICKER_LIST.position + Vector2(2, row * ROW_H)
		if k == picker_sel:
			_pick_over.draw_rect(Rect2(PICKER_LIST.position.x - 2, at.y, PICKER_LIST.size.x, ROW_H), PICK_BAR)
		ListFit.draw_row(_pick_over, fw if k == picker_sel else f1, str(names[int(picker_choices[k])]), at, PICKER_LIST.position.x + PICKER_FIT[0], PICKER_FIT[1])
