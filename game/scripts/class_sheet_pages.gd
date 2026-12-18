extends Node
## SPELLS, CHOOSE SPELL, EQUIPMENT and MAGIC ITEMS on the class sheet (GAME.EXE 0x38D9B, 0x39457, 0x38EEB, 0x38FD8;
## tables 0xEE858, 0xEE8B4, 0xEE8F9, 0xEE983; pictures CHAR02 / CHAR03 / CHAR05 / CHAR07 through 0x376DC). Exit returns
## to the sheet (and from CHOOSE SPELL to SPELLS).
## - SPELLS: the learned list "<SP> - <name>" (0xD5ADC) in book order, the SP at the sheet's effective skill; ADD opens
##   CHOOSE SPELL, DELETE refunds the selected spell (0x395FA).
## - CHOOSE SPELL: 5 rows "<BP> - <name> [<school letter>]" (0xD5AE4), wrapping; OKAY buys (again for more);
##   CANCEL refunds this visit's spells (0x39809).
## - EQUIPMENT / MAGIC ITEMS: one item per page with the inventory's two label lines and "Cost: n"; SELECT /
##   DESELECT; the red frame BRDR02 when selected (S29); the arrows page through the list.
## - The DESCRIPTION parchment (0x5A9C8: centred on x 484, width 201, from y 287 for spells / 307 for items) is a
##   TEXT.RSC record: CHOOSE SPELL 200 + spell id (0x37EAC); EQUIPMENT 100 + item type (0x37E16); MAGIC ITEMS 300 +
##   potion kind, 401 + the record's index in table 0xEE594, else 200 (0x3B9D5).
## - A potion's line reads "%s of %s (%d)" (0xD26D0: template name, spell name, count).
## - The lists are the list widget 0x16CFE: rows of the font's height (font 3, 16 px) from the region's top-left, as
##   many as fit, the text at x0, the bar x0..x1; a click past the last row takes the last; the arrows move the bar
##   one row and scroll at the ends (0x174A1 / 0x17526). SPELLS (388,121)-(583,289), CHOOSE SPELL (382,109)-(584,200)
##   (0x38EB5 / 0x39586). Long lines run on past the parchment as in the original (k072: no clip).
## - EQUIPMENT / MAGIC ITEMS: the item's model turns in the preview box (0x37DF4 -> 0x3B78E -> 0x51030 with the
##   window (384,128)-(592,240), full-bright, the inventory slot's projection; item_model_view.gd).
## - The mouse wheel is one arrow click on every list and item browser (also in original mode).

signal closed

const CharacterMaker := preload("res://scripts/character_maker.gd")
const CreationShop := preload("res://scripts/creation_shop.gd")
const MenuScreen := preload("res://scripts/menu_screen.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const Spells := preload("res://scripts/spells.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const ListFit := preload("res://scripts/list_fit.gd")
const InventoryScreen := preload("res://scripts/inventory_screen.gd")
const ItemModelView := preload("res://scripts/item_model_view.gd")

const PAGES := {"spells": "SPELLS", "choose": "CHOOSESPELL", "equipment": "EQUIPMENT", "magic": "MAGIC"}
const LEARNED_RECT := Rect2(388, 121, 195, 168)    # code (0x38EB5: (388,121)-(583,289))
const LEARNED_ROW := 16.0                           # code (0x14DC2): font 3's height
const LEARNED_ROWS := 10                            # code (0x170B6): 168 / 16
const LEARNED_UP := Rect2(599, 108, 22, 42)         # code (0x38EB5 pushes: (599,108)-(620,149))
const LEARNED_DOWN := Rect2(599, 259, 22, 42)       # code ((599,259)-(620,300))
const CHOOSE_RECT := Rect2(382, 109, 202, 91)       # code (0x39586: (382,109)-(584,200))
const CHOOSE_ROWS := 5                              # code: 91 / 16
const CHOOSE_ROW := 16.0                            # code: font 3's height
const CHOOSE_UP := Rect2(599, 108, 22, 42)          # code (0x39586 pushes: (599,108)-(620,149), the diamond's top)
const CHOOSE_DOWN := Rect2(599, 150, 22, 41)        # code ((599,149)-(620,190); the up half takes row 149)
const LEARNED_FIT := [7.0, 582.0]                  # modern (list_fit.gd): CHAR02's scroll rows span 394-583
const CHOOSE_FIT := [9.0, 577.0]                   # modern: CHAR03's scroll rows span 390-578
const PREVIEW := Rect2(384, 128, 208, 112)          # code (0x37DDB-0x37DF4): 0x3B78E's window (384,128)-(592,240)
const ITEM_TEXT_AT := Vector2(399, 129)
const YELLOW := Color(0.95, 0.85, 0.2)
const BAR := Color8(66, 66, 132)
const RIGHT_HALF := Rect2(320, 0, 320, 480)

var sheet: Node = null
var page := ""
var learned_sel := 0
var learned_top := 0
var choose_sel := 0
var choose_top := 0
var choices: Array = []
var item := 0                                       # the item shown on EQUIPMENT / MAGIC ITEMS
var _over := Node2D.new()
var _frame: Sprite2D = null
var lit_select: Sprite2D = null                     # SLCT00: the lit SELECT pill over the greyed art, while it isn't selected
var lit_deselect: Sprite2D = null
var preview: Node = null                            # item_model_view.gd in the preview box (EQUIPMENT / MAGIC ITEMS)
var _clock_ms := 0.0


func screen() -> CanvasLayer:
	return sheet.screen


func cls() -> Dictionary:
	return sheet.cls


func _ready() -> void:
	screen().pressed.connect(_on_pressed)
	screen().clicked_empty.connect(_on_empty)
	_over.draw.connect(_draw_over)
	screen().root.add_child(_over)
	screen().root.move_child(_over, screen().root.get_child_count() - 3)
	_frame = Sprite2D.new()
	_frame.centered = false
	_frame.texture = MenuScreen.texture("BRDR02")
	_frame.position = MenuScreen.offset_of("BRDR02")
	_frame.visible = false
	screen().root.add_child(_frame)
	screen().root.move_child(_frame, screen().root.get_child_count() - 3)
	lit_select = _overlay("SLCT00")
	lit_deselect = _overlay("DLCT00")
	screen().wheel.connect(_on_wheel)
	preview = ItemModelView.new()
	preview.set_window(PREVIEW.size)
	preview.position = PREVIEW.position
	screen().root.add_child(preview)
	screen().root.move_child(preview, screen().root.get_child_count() - 3)   # over the text (0x37DF4 draws last)



func _overlay(nm: String) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.centered = false
	sp.texture = MenuScreen.texture(nm)
	sp.position = MenuScreen.offset_of(nm)
	sp.visible = false
	screen().root.add_child(sp)
	screen().root.move_child(sp, screen().root.get_child_count() - 3)
	return sp


func _exit_tree() -> void:
	for sp: Variant in [lit_select, lit_deselect, preview]:
		if is_instance_valid(sp):
			(sp as Node).queue_free()
	ItemModelView.clear_cache()
	if screen().pressed.is_connected(_on_pressed):
		screen().pressed.disconnect(_on_pressed)
		screen().clicked_empty.disconnect(_on_empty)
		screen().wheel.disconnect(_on_wheel)
	if is_instance_valid(_over):
		_over.queue_free()
	if is_instance_valid(_frame):
		_frame.queue_free()


## The right-half rect in window pixels.
func fade_rect() -> Rect2:
	var lr: Rect2 = screen().layout_rect()
	var k: float = lr.size.x / 640.0
	return Rect2(lr.position + RIGHT_HALF.position * k, RIGHT_HALF.size * k)


func _show(nm: String) -> void:
	var t: Dictionary = CharacterMaker.tables()
	var old: Texture2D = SparkleFade.capture(get_viewport())
	screen().setup(t.get("pictures", {}).get(PAGES.get(nm, nm), ""), t.get("tables", {}).get(PAGES.get(nm, nm), {}).get("buttons", []))
	if screen().fade == null:
		screen().fade = SparkleFade.new()
		screen().add_child(screen().fade)
	screen().fade.start(old, fade_rect())
	_refresh()


func open(which: String) -> void:
	page = which
	item = 0
	_show(which)
	var h: Array = CharacterMaker.tables().get("help", {}).get(PAGES.get(which, which), [])
	if not h.is_empty():
		sheet.help.queue_auto(int(h[0][0]), int(h[0][1]), null)   # port: the page's help, the first time


func back_to_sheet() -> void:
	var t: Dictionary = CharacterMaker.tables()
	var old: Texture2D = SparkleFade.capture(get_viewport())
	screen().setup(t.get("pictures", {}).get("SHEET", "CHAR00"), t.get("tables", {}).get("SHEET", {}).get("buttons", []))
	if screen().fade != null:
		screen().fade.start(old, fade_rect())
	closed.emit()


func _role_index(role: String) -> int:
	var b: Array = CharacterMaker.tables().get("tables", {}).get(PAGES[page], {}).get("buttons", [])
	for i in b.size():
		if str(b[i]["role"]) == role:
			return i
	return -1


func _role(i: int) -> String:
	var b: Array = CharacterMaker.tables().get("tables", {}).get(PAGES[page], {}).get("buttons", [])
	return str(b[i]["role"]) if i >= 0 and i < b.size() else ""


func _on_pressed(i: int) -> void:
	if sheet.help.is_open():
		return
	var role := _role(i)
	if role == "help":
		var h: Array = CharacterMaker.tables().get("help", {}).get(PAGES[page], [])
		if not h.is_empty():
			sheet.help.show_topic(int(h[0][0]), int(h[0][1]), null)
		return
	match page:
		"spells":
			match role:
				"add":
					CreationShop.start_choose(cls())
					choices = CreationShop.spell_choices(cls())
					choose_sel = 0
					choose_top = 0
					page = "choose"
					_show("choose")
				"delete":
					var l: Array = cls()["spells"]
					if learned_sel < l.size():
						CreationShop.delete_spell(cls(), int(l[learned_sel]["id"]))
						learned_sel = clampi(learned_sel, 0, maxi((cls()["spells"] as Array).size() - 1, 0))
						learned_top = clampi(learned_top, 0, mini(learned_sel, maxi((cls()["spells"] as Array).size() - LEARNED_ROWS, 0)))
				"exit":
					back_to_sheet()
					return
		"choose":
			match role:
				"okay":
					if choose_sel < choices.size():
						var r := CreationShop.add_spell(cls(), int(choices[choose_sel]))
						if r != "":
							sheet._say(r, -1)
						choices = CreationShop.spell_choices(cls())
						choose_sel = 0
						choose_top = 0
				"cancel":
					CreationShop.cancel_added(cls())
					page = "spells"
					_show("spells")
				"exit":
					page = "spells"
					_show("spells")
		"equipment", "magic":
			var l: Array = sheet.lists[page]
			match role:
				"select", "deselect":
					var r := CreationShop.select(cls(), sheet.lists, page, item, role == "select")
					if r != "":
						sheet._say(r, -1)
				"prev":
					item = posmod(item - 1, maxi(l.size(), 1))
				"next":
					item = posmod(item + 1, maxi(l.size(), 1))
				"exit":
					back_to_sheet()
					return
	_refresh()


func scroll_choose(d: int) -> void:
	if choices.is_empty():
		return
	choose_sel = posmod(choose_sel + d, choices.size())
	if choose_sel < choose_top:
		choose_top = choose_sel
	elif choose_sel >= choose_top + CHOOSE_ROWS:
		choose_top = choose_sel - CHOOSE_ROWS + 1
	_refresh()


## The SPELLS list's arrows (0x174A1 / 0x17526): the bar moves a row; at the visible ends the list scrolls with it.
func scroll_learned(d: int) -> void:
	var n := (cls()["spells"] as Array).size()
	if n == 0:
		return
	learned_sel = clampi(learned_sel + d, 0, n - 1)
	if learned_sel < learned_top:
		learned_top = learned_sel
	elif learned_sel >= learned_top + LEARNED_ROWS:
		learned_top = learned_sel - LEARNED_ROWS + 1
	_refresh()


static func _in(r: Rect2, p: Vector2) -> bool:   # a hotspot, both ends included (0x16E25)
	return p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y


func _on_empty(p: Vector2) -> void:
	match page:
		"spells":
			var n := (cls()["spells"] as Array).size()
			if _in(LEARNED_RECT, p):
				if n > 0:   # code (0x1747D): a click past the last row takes the last
					var row := mini(int((p.y - LEARNED_RECT.position.y) / LEARNED_ROW), LEARNED_ROWS - 1)   # 0x171C5 keeps it in view
					learned_sel = mini(learned_top + row, n - 1)
			elif LEARNED_UP.has_point(p):
				scroll_learned(-1)
			elif LEARNED_DOWN.has_point(p):
				scroll_learned(1)
		"choose":
			if _in(CHOOSE_RECT, p):
				if not choices.is_empty():
					var row := mini(int((p.y - CHOOSE_RECT.position.y) / CHOOSE_ROW), CHOOSE_ROWS - 1)
					choose_sel = mini(choose_top + row, choices.size() - 1)
			elif CHOOSE_UP.has_point(p):
				scroll_choose(-1)
			elif CHOOSE_DOWN.has_point(p):
				scroll_choose(1)
	_refresh()


## Modern addition, kept in original mode: the wheel is one click of the up / down arrows.
func _on_wheel(step: int) -> void:
	if sheet.help.is_open():
		return
	match page:
		"spells":
			scroll_learned(step)
		"choose":
			scroll_choose(step)
		"equipment", "magic":
			var n: int = maxi((sheet.lists[page] as Array).size(), 1)
			item = posmod(item + step, n)   # down = "next", the down arrow (0xEE8F9 roles prev / next)
			_refresh()


## The visible rows' bar rects on SPELLS / CHOOSE SPELL (code 0x17036: from y0, 16 px apart, x0..x1 inclusive).
func row_rects() -> Array:
	var out := []
	var r := LEARNED_RECT if page == "spells" else CHOOSE_RECT
	var n := (cls()["spells"] as Array).size() - learned_top if page == "spells" else choices.size() - choose_top
	if page != "spells" and page != "choose":
		return out
	for row in mini(LEARNED_ROWS if page == "spells" else CHOOSE_ROWS, n):
		out.append(Rect2(r.position.x, r.position.y + row * LEARNED_ROW, r.size.x + 1, LEARNED_ROW))
	return out


func _process(delta: float) -> void:
	_clock_ms += delta * 1000.0
	if preview != null and preview.visible:
		preview.set_time_ms(int(_clock_ms))


func _refresh() -> void:
	var shop := page == "equipment" or page == "magic"
	var sel := shop and item < (sheet.lists[page] as Array).size() and bool(sheet.lists[page][item].get("selected", false))
	if preview != null:
		var it: Variant = sheet.lists[page][item] if shop and item < (sheet.lists[page] as Array).size() else null
		if not preview.show_item(it):
			preview.visible = false
		preview.set_render_scale(1.0 / screen().root.scale.x if screen().root.scale.x > 0.0 else 1.0)
		preview.set_active(preview.visible)
	_frame.visible = sel
	lit_select.visible = shop and not sel
	lit_deselect.visible = shop and sel
	_over.queue_redraw()
	sheet._over.queue_redraw()


# --- the lines -------------------------------------------------------------------------------------------------

func learned_lines() -> Array:
	var out := []
	for s: Dictionary in cls()["spells"]:
		out.append(CharacterMaker.string("sp_spell") % [CreationShop.learned_sp(cls(), int(s["id"])), str(s.get("name", Spells.template(int(s["id"])).get("name", "")))])
	return out


func choose_line(k: int) -> String:
	var id := int(choices[k])
	var t := Spells.template(id)
	var letters := str(Spells.tables().get("school_letters", ""))
	var sc := int(t.get("school", 0))
	return CharacterMaker.string("bp_spell") % [CreationShop.spell_bp(id), str(t["name"]), letters.unicode_at(sc) if sc < letters.length() else 63]


const POTION_FMT := "%s of %s (%d)"   # code (0xD26D0)
const DESC_CENTER_X := 484.0          # code (0x37E3D / 0x37E8D)
const DESC_WIDTH := 201.0             # code (0x37E33)
const DESC_Y_ITEM := 307.0            # code (0x37E38)
const DESC_Y_SPELL := 287.0           # code (0x37E88)
const DESC_DARK := Color(0.16, 0.1, 0.04)
static var _rsc: Variant = null


static func rsc_text(n: int) -> String:
	if _rsc == null:
		_rsc = Data.read_json(Data.build_dir.path_join("text/rsc.json"))
	var r: Variant = _rsc.get(str(n)) if _rsc is Dictionary else null
	return str(r[0]) if r is Array and not (r as Array).is_empty() else ""


## The description record (0x37E04 / 0x3B9D5).
func description_record() -> int:
	match page:
		"choose":
			return 200 + int(choices[choose_sel]) if choose_sel < choices.size() else -1
		"equipment":
			var l: Array = sheet.lists["equipment"]
			return 100 + int(l[item]["type"]) if item < l.size() else -1
		"magic":
			var l: Array = sheet.lists["magic"]
			if item >= l.size():
				return -1
			var it: Dictionary = l[item]
			if int(it["type"]) == 15:
				return 300 + int(it.get("potion", 0))
			var ids: Array = CharacterMaker.tables().get("magic_ids", [])
			if it.get("magic") is Dictionary:
				for k in ids.size():
					if int(ids[k]) == int(it["magic"]["id"]):
						return 401 + k
			return 200
	return -1


func item_lines() -> Array:
	var l: Array = sheet.lists.get(page, [])
	if item >= l.size():
		return []
	var it: Dictionary = l[item]
	var lines: Array = InventoryScreen.label_lines(it)
	if int(it["type"]) == 15:
		lines[0] = POTION_FMT % [str(it["name"]), str(Spells.template(int(it.get("potion", 0))).get("name", "")), int(it.get("qty", 1))]
	return lines + ["Cost: %d" % CreationShop.cost_of(page, it)]   # code (0x37D39): the label at 0xE8ABD in the format "%s: %d" (0xD6226)


## Fonts: lists font 3 (dark), the selected row font 1 (white); item lines font 8 (yellow); descriptions font 10.
func _draw_over() -> void:
	var f1: RefCounted = BsFont.load_font(3)
	var fw: RefCounted = BsFont.load_font(1)
	var f8: RefCounted = BsFont.load_font(8)
	var f6: RefCounted = BsFont.load_font(10)
	if f1 == null or fw == null:
		return
	match page:
		"spells":
			var lines := learned_lines()
			var rows := row_rects()
			for row in rows.size():
				var k := learned_top + row
				var r: Rect2 = rows[row]
				if k == learned_sel:
					_over.draw_rect(r, BAR)
				ListFit.draw_row(_over, fw if k == learned_sel else f1, str(lines[k]), r.position, r.position.x + LEARNED_FIT[0], LEARNED_FIT[1])
		"choose":
			var rows := row_rects()
			for row in rows.size():
				var k := choose_top + row
				var r: Rect2 = rows[row]
				if k == choose_sel:
					_over.draw_rect(r, BAR)
				ListFit.draw_row(_over, fw if k == choose_sel else f1, choose_line(k), r.position, r.position.x + CHOOSE_FIT[0], CHOOSE_FIT[1])
		"equipment", "magic":
			var y := ITEM_TEXT_AT.y
			for l: String in item_lines():
				if f8 != null:
					f8.draw(_over, Vector2(ITEM_TEXT_AT.x, y), l)
					y += f8.height
	if f6 != null and page != "spells":
		var desc := rsc_text(description_record())
		var y2 := DESC_Y_SPELL if page == "choose" else DESC_Y_ITEM
		for l: String in _wrap(f6, desc, DESC_WIDTH):
			f6.draw(_over, Vector2(DESC_CENTER_X - f6.measure(l) / 2.0, y2), l)
			y2 += f6.height + 1


static func _wrap(f: RefCounted, text: String, width: float) -> Array:
	var lines := []
	var line := ""
	for word: String in text.split(" ", false):
		var t := word if line == "" else line + " " + word
		if f.measure(t) > width and line != "":
			lines.append(line)
			line = word
		else:
			line = t
	if line != "":
		lines.append(line)
	return lines
