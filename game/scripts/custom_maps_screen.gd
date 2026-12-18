extends "res://scripts/menu_screen.gd"
## A row is chosen by a click, Up / Down or the wheel; TEST (Enter, or a double click) plays it in single play
## (app.test_map); DONE (Esc) goes back. The line under the list says why a map can't start, or its first note. Map
## download: maps downloaded from network games list with "(downloaded)"; with one chosen, DELETE (between TEST and
## DONE) removes its folder. The player's own maps have no DELETE: they are the player's files.

signal closed
signal test_requested(folder: String)

const OptionsArt := preload("res://scripts/options_art.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const ModMaps := preload("res://scripts/mod_maps.gd")

enum B { TEST, DONE, DELETE }
const PANEL := Rect2(80, 70, 480, 340)
const TITLE := "CUSTOM MAPS"
const TITLE_Y := 82.0
const LIST := Rect2(100, 108, 440, 200)
const ROW_H := 20.0
const ROWS := 10
const INFO_Y := 314.0
const TEST := Rect2(105, 362, 135, 36)
const DELETE := Rect2(252, 362, 135, 36)
const DONE := Rect2(400, 362, 135, 36)
const TIP_DELETE := "Delete this downloaded map."
const DOWNLOADED := " (downloaded)"
const TIP_TEST := "Play the chosen map in single play."
const TIP_DONE := "Back to SELECT SCENARIO."
const KINDS := {"N": "campaign style", "D": "deathmatch", "C": "capture the flag"}
const EMPTY := "No custom maps yet. MAKING-MAPS.txt says how to make one."
const TEXT := Color8(230, 222, 205)
const DIM := Color8(150, 142, 128)
const BAD := Color8(235, 110, 90)
const SELECTED := Color(0.9, 0.7, 0.25, 0.25)
const KEY_UP := 72
const KEY_DOWN := 80
const KEY_ENTER := 28

var rows: Array = []      # catalogue rows (map_catalogue.gd mods()) with "check": ModMaps.check_row(r, "single")
var sel := -1
var top := 0
var _layer := Node2D.new()
var _last_click_ms := -1000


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
		esc = (s00[2] as Dictionary).get("key")   # DONE's hot key (Esc), as CREDITS
	buttons.append({"rect": TEST, "key": KEY_ENTER, "flags": 0x23, "tooltip": TIP_TEST})
	buttons.append({"rect": DONE, "key": esc if esc != null else 1, "flags": 0x23, "tooltip": TIP_DONE})
	_layer.draw.connect(_draw_layer)
	root.add_child(_layer)
	root.move_child(_layer, root.get_child_count() - 3)
	pressed.connect(_on_pressed)
	clicked_empty.connect(_on_click)
	wheel.connect(func(step: int) -> void: _scroll(step))
	other_key.connect(_on_key)


## Opens with the maps as they are now; `note` (a --test-map that couldn't start) goes on the message line.
func open_maps(note := "") -> void:
	rows = []
	for r: Dictionary in MapCatalogue.mods():
		var e := r.duplicate()
		e["check"] = ModMaps.check_row(r, "single")
		rows.append(e)
	sel = 0 if not rows.is_empty() else -1
	top = 0
	_delete_button()
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	if note != "":
		message(note)
	_layer.queue_redraw()


func folder_of(k: int) -> String:
	return str(rows[k]["id"]).trim_prefix("mod:") if k >= 0 and k < rows.size() else ""


## A row's line in the list: its title and kind, and "can't start" when its check fails.
func row_text(k: int) -> String:
	var r: Dictionary = rows[k]
	var kind: String = KINDS.get(str(r.get("letter", "N")), "?")
	if MapCatalogue.row_ok(r, NetRules.Type.TEAM) and str(r.get("letter", "")) == "D":
		kind += " and team"   # a deathmatch map with red starts (map_catalogue.gd row_ok)
	var t := "%s%s  (%s)" % [MapCatalogue.label(r), DOWNLOADED if bool(r.get("downloaded", false)) else "", kind]
	return t + ("  - can't start" if not (r["check"]["errors"] as Array).is_empty() else "")


## The line under the list for the chosen row.
func info_text() -> String:
	if rows.is_empty():
		return EMPTY
	if sel < 0:
		return ""
	var c: Dictionary = rows[sel]["check"]
	if not (c["errors"] as Array).is_empty():
		return "Can't start: " + str(c["errors"][0])
	if not (c["warnings"] as Array).is_empty():
		return "Note: " + str(c["warnings"][0])
	return "Ready to test (folder %s)." % folder_of(sel)


func select(k: int) -> void:
	if rows.is_empty():
		return
	sel = clampi(k, 0, rows.size() - 1)
	if sel < top:
		top = sel
	elif sel >= top + ROWS:
		top = sel - ROWS + 1
	_delete_button()
	_layer.queue_redraw()


## DELETE is a button only while a downloaded map is chosen.
func _delete_button() -> void:
	var want := sel >= 0 and sel < rows.size() and bool(rows[sel].get("downloaded", false))
	if want and buttons.size() == 2:
		buttons.append({"rect": DELETE, "key": null, "flags": 0x23, "tooltip": TIP_DELETE})
	elif not want and buttons.size() > 2:
		buttons.resize(2)


## DELETE: the chosen downloaded map's folder goes (only a folder under the downloads' own).
func delete_selected() -> void:
	if sel < 0 or sel >= rows.size() or not bool(rows[sel].get("downloaded", false)):
		return
	var dir := str(rows[sel]["dir"])
	if dir.get_base_dir() != MapCatalogue.downloaded_dir():
		return
	_rm_tree(dir)
	message("Deleted %s." % MapCatalogue.label(rows[sel]))
	rows.remove_at(sel)
	if rows.is_empty():
		sel = -1
		_delete_button()
		_layer.queue_redraw()
	else:
		select(mini(sel, rows.size() - 1))


static func _rm_tree(dir: String) -> void:
	for sub: String in DirAccess.get_directories_at(dir):
		_rm_tree(dir.path_join(sub))
	for f: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


func _scroll(step: int) -> void:
	top = clampi(top + step, 0, maxi(rows.size() - ROWS, 0))
	_layer.queue_redraw()


func row_at(p: Vector2) -> int:
	if not LIST.has_point(p):
		return -1
	var k := top + int((p.y - LIST.position.y) / ROW_H)
	return k if k < rows.size() and k < top + ROWS else -1


func _on_click(p: Vector2) -> void:
	var k := row_at(p)
	if k < 0:
		return
	var now := Time.get_ticks_msec()
	if k == sel and now - _last_click_ms < 400:
		test_selected()   # a double click: TEST
	select(k)
	_last_click_ms = now


func _on_key(e: InputEventKey) -> void:
	var code := Bindings.code_for_event(e)
	if code == KEY_UP:
		select(sel - 1)
	elif code == KEY_DOWN:
		select(sel + 1)


func test_selected() -> void:
	if sel < 0:
		message(EMPTY if rows.is_empty() else "Choose a map first.")
		return
	var c: Dictionary = rows[sel]["check"]
	if not (c["errors"] as Array).is_empty():
		message(str(c["errors"][0]))
		return
	test_requested.emit(folder_of(sel))


func _on_pressed(i: int) -> void:
	if i == B.TEST:
		test_selected()
	elif i == B.DONE:
		close()
		closed.emit()
	elif i == B.DELETE:
		delete_selected()


func _draw_layer() -> void:
	var panel := OptionsArt.texture_of("panel_custom", OptionsArt.panel(Vector2i(PANEL.size)))
	if panel != null:
		_layer.draw_texture(panel, PANEL.position)
	var title := OptionsArt.texture_of("w" + TITLE, OptionsArt.word(TITLE))
	if title != null:
		_layer.draw_texture(title, Vector2(roundf(PANEL.get_center().x - OptionsArt.text_width(TITLE) / 2.0), TITLE_Y))
	var blank := OptionsArt.texture_of("pill_blank", OptionsArt.short_pill(true, 0))
	if blank != null:
		_layer.draw_texture(blank, TEST.position)
	var test_word := OptionsArt.texture_of("wTEST", OptionsArt.word("TEST"))
	if test_word != null:
		_layer.draw_texture(test_word, (TEST.get_center() - Vector2(OptionsArt.text_width("TEST") / 2.0, 9.0)).round())
	if buttons.size() > 2:
		if blank != null:
			_layer.draw_texture(blank, DELETE.position)
		var del_word := OptionsArt.texture_of("wDELETE", OptionsArt.word("DELETE"))
		if del_word != null:
			_layer.draw_texture(del_word, (DELETE.get_center() - Vector2(OptionsArt.text_width("DELETE") / 2.0, 9.0)).round())
	var done := OptionsArt.texture_of("done", OptionsArt.short_pill(false, 0))
	if done != null:
		_layer.draw_texture(done, DONE.position)
	var f1: RefCounted = BsFont.load_font(1)
	if f1 == null:
		return
	for k in range(top, mini(top + ROWS, rows.size())):
		var y := LIST.position.y + (k - top) * ROW_H
		if k == sel:
			_layer.draw_rect(Rect2(LIST.position.x - 4, y - 2, LIST.size.x + 8, ROW_H), SELECTED)
		var bad := not (rows[k]["check"]["errors"] as Array).is_empty()
		f1.draw(_layer, Vector2(LIST.position.x, y + 2), wrap_text(f1, row_text(k), LIST.size.x)[0], DIM if bad else TEXT)
	var info := info_text()
	var lines: Array = wrap_text(f1, info, LIST.size.x)
	for i in lines.size():
		f1.draw(_layer, Vector2(LIST.position.x, INFO_Y + i * 16.0), lines[i], BAD if info.begins_with("Can't") else TEXT)


## `text` broken at spaces into lines no wider than `width` in font `f` (at most two; the second ends in "..."
## when more is left).
static func wrap_text(f: RefCounted, text: String, width: float) -> Array:
	var lines: Array = []
	var cur := ""
	for w: String in text.split(" "):
		var t: String = w if cur == "" else cur + " " + w
		if float(f.measure(t)) <= width or cur == "":
			cur = t
		else:
			lines.append(cur)
			cur = w
	if cur != "":
		lines.append(cur)
	if lines.size() > 2:
		var second: String = lines[1]
		while second.length() > 1 and float(f.measure(second + "...")) > width:
			second = second.left(-1)
		lines = [lines[0], second + "..."]
	return lines


func queue_redraw_text() -> void:
	_layer.queue_redraw()
