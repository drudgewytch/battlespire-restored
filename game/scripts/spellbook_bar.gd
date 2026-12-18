extends CanvasLayer
## The spellbook bar (SPMENU.BSI, GAME.EXE 0x2988B open / 0x29C3F close / 0x29C92 draw; the design notes "The magic
## bar"). Numbers are code unless marked assumed. It covers the Command Bar (640 x 100 at (0,380) of the 640x480
## layout, drawn with the HUD's scale and place) and pauses the world, as the inventory does.
## - Opening: F12 (action 11) or B (the WASD preset's key, S39), or the Command Bar's spellbook button.
##   An empty book says "You dont have any spells." and stays shut. The highlight starts on row 0, and help topic
##   19 opens by itself the first time (once per character).
## - The list: four rows of 16 px in (20,396)-(197,468), "cost - name" in font 3; the highlighted row in font 1
##   on a bar of RGB555 0x2110. Up/Down or the arrows (repeating every 150 ms while held) move the highlight.
## - The icons cycle the spell's icon, delivery and element; the Det. field its impact (spells.gd cycle_*). The
##   changes are made to the book's copy, so the keys (which hold ids) cast the edited spell.
## - F1-F8 bind the highlighted spell (spell_caster.gd bind_key; OVER00 asks before overwriting).
## - Cast, Enter or a double-click on a row readies the highlighted spell and closes the bar; Exit, Esc, F12 or B close
##   it. Tooltips show after about 1 s at rest, in the message line's boxed style.

signal closed

const Bindings := preload("res://scripts/bindings.gd")
const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const Settings := preload("res://scripts/settings.gd")
const Hud := preload("res://scripts/hud.gd")
const Spells := preload("res://scripts/spells.gd")
const SpellCaster := preload("res://scripts/spell_caster.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const ListFit := preload("res://scripts/list_fit.gd")

const LAYOUT := Vector2(640, 480)
const TOP := 380.0                       # code: the bar's place on the 640x480 screen
const SLIDE_MS := 500.0                  # code (0x1D6C4)
const SLIDE_TICK_MS := 16.0              # code (0x1D6F0)
const SLIDE_STEP := 3.0                  # code: the image height (100) / 30
const BAR_H := 100.0                     # SPMENU's height
const ROWS := 4
const ROW_H := 16.0
const LIST := Rect2(20, 396, 177, 72)    # code (list box 0x16CFE): (20,396)-(197,468)
const LIST_FIT := [8.0, 197.0]           # modern (list_fit.gd): SPMENU's scroll rows span 27-202
const SCROLL_UP := Rect2(218, 381, 20, 25)     # code: (218,381)-(238,406)
const SCROLL_DOWN := Rect2(218, 460, 20, 19)   # code: (218,460)-(238,479)
const SLIDER := Rect2(222, 409, 11, 49)        # code: the slider track (222,409)-(233,458)
const REPEAT_MS := 150.0                 # code: arrow repeat
const BAR_COLOR := Color(8.0 / 31.0, 8.0 / 31.0, 16.0 / 31.0)   # code: RGB555 0x2110
const THUMB_COLOR := Color(0.6, 0.6, 0.62)   # assumed: the slider thumb's grey (S41)
const LIST_FONT := 3                     # code
const SELECTED_FONT := 1                 # code
const VALUE_FONT := 1                    # assumed: the values are white in S41
const ICON_AT := {"icon": Vector2(252, 391), "delivery": Vector2(307, 391), "element": Vector2(363, 391)}   # code
const TEXT_AT := {"cost": Vector2(318, 450), "duration": Vector2(375, 450), "magnitude": Vector2(463, 450),
	"det": Vector2(452, 420), "hotkey": Vector2(498, 395)}   # code (0x29C92)
const HELP_TOPIC := 19                   # code (0x2B4EE); also read from GAME.EXE into ui.json
const NO_SPELLS_MSG := "You dont have any spells."   # code (0xE83FD)
const HOTKEY_MSG := "No need to click here, simply press F1 through F8 for key."   # code (0xE8971)
const ROW_FORMAT := "%d - %s"            # code (0xD5ADC)
## Vampiric Drain can take Wounds or one attribute (spells.gd drain_attribute). The spell has no duration, so its Dur.
## box (the bottom line's, N/A in the original) shows the choice, and a click there steps it (a right click back): Life
## (wounds; "Wounds" is wider than the box), then the attributes by the game's own abbreviations (stat_labels.gd).
const DRAIN_BOX := Rect2(372, 446, 50, 26)   # port: the Dur. box, inside the info hotspot
const DRAIN_WOUNDS := "Life"
const DRAIN_TIP := "Click here to drain wounds or an attribute."
const StatLabels := preload("res://scripts/stat_labels.gd")

var player: Node = null
var messages: CanvasLayer = null         # the level's message line (message_line.gd), for the modern bind note
var selected := 0
var top := 0
var confirm: CanvasLayer = null
var help: CanvasLayer = null
var _open := false
var _slide := 0.0                        # 0 hidden .. 1 fully up (done)
var _slide_ms := SLIDE_MS                # time into the current slide
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _hotspots := {}                      # name -> Rect2 (x0, y0, x1 - x0, y1 - y0), from build/spells/ui.json
var _ui := {}
var _images := {}                        # build/spells/ui/images.json
var _sprites := {}                       # build/spells/sprites.json (SYMBnn)
var _tex := {}
var _pending := []                       # [n, id] while OVER00 asks
var _held := 0                           # -1 / +1 while an arrow is held
var _held_ms := 0.0
var _root := Node2D.new()
var _hover_name := ""
var _hover_ms := 0.0
var _hover_at := Vector2.ZERO
const TOOLTIP_MS := 1000.0
const TOOLTIP_OFFSET := Vector2(0, 18)   # assumed: under the cursor, kept on the screen (capture: right-clamped)
const MessageLine := preload("res://scripts/message_line.gd")


func _ready() -> void:
	layer = 9
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_root.draw.connect(_draw_bar)
	add_child(_root)
	var u: Variant = Data.read_json(Data.build_dir.path_join("spells/ui.json"))
	_ui = u if u is Dictionary else {}
	for h: Dictionary in _ui.get("spmenu_hotspots", []):
		var r: Array = h["rect"]
		_hotspots[str(h["name"])] = Rect2(r[0], r[1], r[2] - r[0], r[3] - r[1])
	_hotspots["scroll_up"] = SCROLL_UP
	_hotspots["scroll_down"] = SCROLL_DOWN
	_hotspots["list"] = LIST
	var im: Variant = Data.read_json(Data.build_dir.path_join("spells/ui/images.json"))
	_images = im if im is Dictionary else {}
	var sp: Variant = Data.read_json(Data.build_dir.path_join("spells/sprites.json"))
	_sprites = sp if sp is Dictionary else {}
	confirm = ConfirmDialog.new()
	add_child(confirm)
	confirm.answered.connect(_on_confirm)
	help = HelpPage.new()
	add_child(help)
	_layout()
	get_viewport().size_changed.connect(_layout)


# --- state ------------------------------------------------------------------------------------------------

## Pixels the bar sits below its place (0 = up, 100 = gone), ms into a slide (0x1D6C4): a step of height / 30 = 3 px
## per 16 ms tick while under 500 ms, then it snaps to the end.
static func slide_offset(ms: float, opening: bool) -> float:
	if ms >= SLIDE_MS:
		return 0.0 if opening else BAR_H
	var step := SLIDE_STEP * floorf(ms / SLIDE_TICK_MS)
	return BAR_H - 1.0 - step if opening else step


## The three tiles' pictures for a spell (0x29C92): SYMB[icon +0x22] at (252,391), DLVR[delivery +0x4E] at
## (307,391), ELMT[element +0x4D] at (363,391). The code indexes the icon table unchecked; the port wraps the
## hidden icons (200+) mod 27.
func tile_names(s: Dictionary) -> Array:
	return ["SYMB%02d" % (int(s.get("icon", 0)) % Spells.ICON_COUNT), "DLVR%02d" % int(s.get("delivery", 0)),
		"ELMT%02d" % int(s.get("element", 0))]


func is_open() -> bool:
	return _open


func open(who: Node) -> bool:
	if _open:
		return true
	player = who
	if who == null or who.caster == null or who.caster.book.is_empty():
		if who != null:
			who.message.emit(NO_SPELLS_MSG)
		return false
	_open = true
	_slide = 0.0
	_slide_ms = 0.0
	selected = 0
	top = 0
	visible = true
	get_tree().paused = true
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	help.queue_auto(HELP_TOPIC, 1, who)   # code (0x29CC6): once per character, if auto help is on (the default)
	_root.queue_redraw()
	return true


func close() -> void:
	if not _open:
		return
	_open = false
	_slide_ms = 0.0
	_held = 0
	confirm.visible = false
	help.close_now()
	get_tree().paused = false
	preload("res://scripts/mouse_mode.gd").set_mode(_mouse_before)
	closed.emit()


func toggle(who: Node) -> void:
	if _open:
		close()
	else:
		open(who)


func highlight_rect(text: String, row := 0) -> Rect2:
	var f: RefCounted = BsFont.load_font(SELECTED_FONT)
	var w := maxf(LIST.size.x + 1.0, float(f.measure(text)) if f and not ListFit.modern() else 0.0)   # modern: rows fit
	return Rect2(LIST.position.x, LIST.position.y + row * ROW_H, w, ROW_H)


func contents_shown() -> bool:
	return _open and _slide >= 1.0


## The cursor at a layout point: a tooltip (0xE83AD; delivery and element rewritten as "Currently set to ...",
## 0xE83D1 / 0xE83E5) shows after it has rested on one hotspot for TOOLTIP_MS.
func hover(at: Vector2) -> void:
	var nm := "drain" if _drain_hit(at) else ""
	for n: String in ["icon", "delivery", "element", "hotkey", "det", "cast", "exit", "info", "help"]:
		if nm == "" and _hit(n, at):
			nm = n
			break
	if nm != _hover_name:
		_hover_name = nm
		_hover_ms = 0.0
	_hover_at = at


func tooltip_text() -> String:
	if not contents_shown() or _hover_name == "" or _hover_ms < TOOLTIP_MS:
		return ""
	var s := selected_spell()
	if _hover_name == "drain":
		return DRAIN_TIP
	if _hover_name == "delivery" and not s.is_empty():
		return str(_ui.get("delivery_tooltips", [])[int(s["delivery"])]) if _ui.has("delivery_tooltips") else ""
	if _hover_name == "element" and not s.is_empty():
		return str(_ui.get("element_tooltips", [])[int(s["element"])]) if _ui.has("element_tooltips") else ""
	for h: Dictionary in _ui.get("spmenu_hotspots", []):
		if str(h["name"]) == _hover_name:
			return str(h.get("tooltip", ""))
	return ""


func spells() -> Array:
	return player.caster.book_list() if player != null and player.caster != null else []


func selected_spell() -> Dictionary:
	var l := spells()
	return l[selected] if selected >= 0 and selected < l.size() else {}


func hotspot(nm: String) -> Rect2:
	return _hotspots.get(nm, Rect2())


func row_texts() -> Array:
	var out := []
	var l := spells()
	for i in range(top, mini(top + ROWS, l.size())):
		# code (0x2A306-0x2A33D): in a network game the book's Dispel Sigil entry shows the rip_row format (multi.json)
		# with its name instead of the cost
		var rip := NetRules.text("rip_row") if SpellCaster.network_game and int(l[i].get("id", -1)) == Spells.DISPEL_SIGIL else ""
		out.append(rip % str(l[i]["name"]) if rip != "" else ROW_FORMAT % [Spells.cost_for(l[i], player.stats), str(l[i]["name"])])
	return out


func hotkey_text() -> String:
	var s := selected_spell()
	return player.caster.key_label(int(s["id"])) if not s.is_empty() else ""


func det_text() -> String:
	var s := selected_spell()
	var names: Array = _ui.get("det_names", ["Any", "Organic", "Organic Drop"])
	return str(names[int(s.get("impact", 0)) % names.size()]) if not s.is_empty() else ""


## [cost, duration, magnitude] as the bottom line shows them.
func info_texts() -> Array:
	var s := selected_spell()
	var info: Array = player.caster.info_line(s) if not s.is_empty() else ["", "", ""]
	if not s.is_empty() and Spells.drain_choice_open(s):
		info[1] = drain_text(s)
	return info


## The Dur. box's word for Vampiric Drain's choice: Life (wounds) or the attribute's abbreviation.
static func drain_text(s: Dictionary) -> String:
	var i := Spells.DRAIN_CHOICES.find(str(s.get("drain", "")))
	return str(StatLabels.abbrevs()[i - 1]) if i > 0 else DRAIN_WOUNDS


## A point in the Dur. box while the highlighted spell offers the drain choice.
func _drain_hit(at: Vector2) -> bool:
	var s := selected_spell()
	return not s.is_empty() and Spells.drain_choice_open(s) and DRAIN_BOX.has_point(at)


func move(by: int) -> void:
	var n := spells().size()
	if n == 0:
		return
	selected = clampi(selected + by, 0, n - 1)
	if selected < top:
		top = selected
	elif selected >= top + ROWS:
		top = selected - ROWS + 1
	_root.queue_redraw()


# --- actions ----------------------------------------------------------------------------------------------

## A click at a 640x480 layout point (double = a double-click).
func click(at: Vector2, double := false) -> void:
	if not _open:
		return
	var s := selected_spell()
	if _drain_hit(at):
		Spells.cycle_drain(s)
	elif _hit("icon", at):
		Spells.cycle_icon(s)
	elif _hit("delivery", at):
		Spells.cycle_delivery(s)
	elif _hit("element", at):
		Spells.cycle_element(s)
	elif _hit("hotkey", at):
		player.message.emit(HOTKEY_MSG)
	elif _hit("det", at):
		Spells.cycle_impact(s)
	elif _hit("cast", at):
		cast()
		return
	elif _hit("exit", at):
		close()
		return
	elif _hit("help", at):
		help.show_topic(HELP_TOPIC, 1, player)
	elif _hit("scroll_up", at):
		move(-1)
		_held = -1
		_held_ms = 0.0
	elif _hit("scroll_down", at):
		move(1)
		_held = 1
		_held_ms = 0.0
	elif _hit("list", at):
		var i := top + int((at.y - LIST.position.y) / ROW_H)
		if i >= 0 and i < spells().size() and i < top + ROWS:
			selected = i
			if double:
				cast()   # assumed: the list's event flags for a double-click
				return
	_root.queue_redraw()


## A right click on the icon, delivery, element or Det. field steps it back one.
func right_click(at: Vector2) -> bool:
	if not _open:
		return false
	var s := selected_spell()
	var done := true
	if _drain_hit(at):
		Spells.cycle_drain(s, -1)
	elif _hit("icon", at):
		Spells.cycle_icon(s, -1)
	elif _hit("delivery", at):
		Spells.cycle_delivery(s, -1)
	elif _hit("element", at):
		Spells.cycle_element(s, -1)
	elif _hit("det", at):
		Spells.cycle_impact(s, -1)
	else:
		done = false
	_root.queue_redraw()
	return done


## A key while the bar is open.
func key(k: Key) -> void:
	if not _open:
		return
	if Bindings.hot_key_for(k) >= 0:   # F1-F8 (and 1-8 with HOT KEYS modern)
		bind(Bindings.hot_key_for(k))
	elif k in [KEY_ENTER, KEY_KP_ENTER]:
		cast()
	elif k == KEY_UP:
		move(-1)
	elif k == KEY_DOWN:
		move(1)
	elif k == KEY_ESCAPE or Bindings.key_bound("spellbook", k):   # Esc or the SPELLBOOK key
		close()
	_root.queue_redraw()


## F1-F8 (0x29FF5): bind the highlighted spell to key n, asking OVER00 first when the key holds something else.
func bind(n: int) -> void:
	var s := selected_spell()
	if s.is_empty():
		return
	var id := int(s["id"])
	if player.caster.bind_key(n, id) == player.caster.CONFIRM:
		_pending = [n, id]
		confirm.ask()
	else:
		_bound(n, id)


func _on_confirm(yes: bool) -> void:
	if yes and _pending.size() == 2 and player != null:
		player.caster.bind_key(int(_pending[0]), int(_pending[1]), true)
		_bound(int(_pending[0]), int(_pending[1]))
	_pending = []
	_root.queue_redraw()


## After a bind. The original (0x29FF5) says nothing: only the HotKey field changes, and the HotKey pill's hint stays
## up for its 10 s. Modern default (Settings.original_hotkey_message): the hint goes and "<spell> set to Fn." takes its
## place.
const BOUND_MSG := "%s set to %s."      # port (not GAME.EXE text); the key as pressed: F1 or 1


func _bound(n: int, id: int) -> void:
	if Settings.original_hotkey_message() or player == null or not player.caster.book.has(id):
		return
	if messages != null and is_instance_valid(messages):
		messages.remove(HOTKEY_MSG)
	player.message.emit(BOUND_MSG % [str(player.caster.book[id]["name"]), Bindings.hot_key_name(n)])


## Cast (0x2A4D6 -> 0x27AEB): close the bar, then ready and pay the highlighted spell. A spell already ready is given
## back first (assumed: the original's handling of a second ready isn't decoded).
func cast() -> void:
	var s := selected_spell()
	close()
	if s.is_empty():
		return
	player.caster.cancel()
	player.caster.ready_spell(int(s["id"]))


func _hit(nm: String, at: Vector2) -> bool:
	var r: Rect2 = _hotspots.get(nm, Rect2())
	if r.size == Vector2.ZERO:
		return false
	# the code's rectangles include both ends
	return at.x >= r.position.x and at.x <= r.end.x and at.y >= r.position.y and at.y <= r.end.y


# --- frame, input, drawing --------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _slide_ms < SLIDE_MS:
		_slide_ms += delta * 1000.0
		if _slide_ms >= SLIDE_MS:
			_slide = 1.0 if _open else 0.0
		_layout()
		if _slide_ms >= SLIDE_MS and not _open:
			visible = false
	if _hover_name != "":
		_hover_ms += delta * 1000.0
	if _held != 0:
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_held = 0
		else:
			_held_ms += delta * 1000.0
			while _held_ms >= REPEAT_MS:
				_held_ms -= REPEAT_MS
				move(_held)
	if _open:
		_root.queue_redraw()


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := float(Hud.scale_for(vp))
	_root.scale = Vector2(k, k)
	_root.position = Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), vp.y - LAYOUT.y * k + slide_offset(_slide_ms, _open) * k)


func to_layout(screen: Vector2) -> Vector2:
	return (screen - _root.position) / _root.scale.x


func _input(e: InputEvent) -> void:
	if not _open:
		return
	if e is InputEventKey and e.pressed:
		var kc := (e as InputEventKey).keycode
		if e.echo and not (kc in [KEY_UP, KEY_DOWN]):
			return
		get_viewport().set_input_as_handled()
		key(kc)
	elif e is InputEventMouseMotion:
		hover(to_layout((e as InputEventMouseMotion).position))
	elif e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			if to_layout(mb.position).y >= TOP:   # over the bar, the wheel is one scroll-arrow click
				get_viewport().set_input_as_handled()
				move(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and to_layout(mb.position).y >= TOP:
			if right_click(to_layout(mb.position)):
				get_viewport().set_input_as_handled()
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if not mb.pressed:
			_held = 0
			return
		var at := to_layout(mb.position)
		if at.y >= TOP:
			get_viewport().set_input_as_handled()
			click(at, mb.double_click)


func _image(nm: String, k: int) -> Dictionary:
	var e: Array = _images.get(nm, [])
	return e[k] if k < e.size() else {}


func _texture(dir: String, file: String) -> Texture2D:
	var id := dir + "/" + file
	if not _tex.has(id):
		_tex[id] = Data.load_png(Data.build_dir.path_join(dir).path_join(file))
	return _tex[id]


func _blit(dir: String, e: Dictionary, at: Vector2) -> void:
	if e.is_empty():
		return
	var t := _texture(dir, str(e["frames"][0]))
	if t != null:
		_root.draw_texture(t, at)


func _draw_bar() -> void:
	# the stone (image 10), the panels (1-9), the masked scroll strip (0), each at its BSI offset
	for k in [10, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0]:
		var e := _image("SPMENU", k)
		if not e.is_empty():
			_blit("spells/ui", e, Vector2(e["offset"][0], e["offset"][1]))
	if player == null or not contents_shown():
		return
	var l := spells()
	var fl: RefCounted = BsFont.load_font(LIST_FONT)
	var fs: RefCounted = BsFont.load_font(SELECTED_FONT)
	var fv: RefCounted = BsFont.load_font(VALUE_FONT)
	var rows := row_texts()
	for r in rows.size():
		var y := LIST.position.y + r * ROW_H
		if top + r == selected:
			_root.draw_rect(highlight_rect(rows[r], r), BAR_COLOR)
		var f: RefCounted = fs if top + r == selected else fl
		if f:
			ListFit.draw_row(_root, f, rows[r], Vector2(LIST.position.x, y), LIST.position.x + LIST_FIT[0], LIST_FIT[1])
	# the slider thumb (assumed: proportional to the rows shown)
	var n := maxi(l.size(), 1)
	var h := SLIDER.size.y * minf(1.0, float(ROWS) / n)
	var y0 := SLIDER.position.y + (SLIDER.size.y - h) * (float(top) / maxf(n - ROWS, 1) if n > ROWS else 0.0)
	_root.draw_rect(Rect2(SLIDER.position.x, y0, SLIDER.size.x + 1, h), THUMB_COLOR)
	var s := selected_spell()
	if s.is_empty():
		return
	# the three icons: SYMB[icon], DLVR[delivery], ELMT[element] at the code's points plus each image's offset
	# (assumed)
	var names := tile_names(s)
	var icons := [["spells", _sprites.get(names[0], []), ICON_AT["icon"]],
		["spells/ui", _images.get(names[1], []), ICON_AT["delivery"]],
		["spells/ui", _images.get(names[2], []), ICON_AT["element"]]]
	for ic: Array in icons:
		var ent: Array = ic[1]
		if not ent.is_empty():
			_blit(ic[0], ent[0], ic[2] + Vector2(ent[0]["offset"][0], ent[0]["offset"][1]))
	if fv:
		var info := info_texts()
		fv.draw(_root, TEXT_AT["cost"], info[0])
		fv.draw(_root, TEXT_AT["duration"], info[1])
		fv.draw(_root, TEXT_AT["magnitude"], info[2])
		fv.draw(_root, TEXT_AT["det"], det_text())
		fv.draw(_root, TEXT_AT["hotkey"], hotkey_text())
	var tip := tooltip_text()
	if tip != "":
		var f1: RefCounted = BsFont.load_font(1)
		var tw := float(f1.measure(tip)) if f1 else 0.0
		var at := _hover_at + TOOLTIP_OFFSET
		at.x = clampf(at.x, 4.0, LAYOUT.x - 8.0 - tw)
		at.y = minf(at.y, LAYOUT.y - 18.0)
		MessageLine.draw_boxed(_root, at, tip)
