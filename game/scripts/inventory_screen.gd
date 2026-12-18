extends CanvasLayer
## The original inventory screen (CHAR12.BSI, 640x480; code layout: two lists of 4 visible rows with scroll
## arrows, six filter tabs, the armour column at x 282, y 404 + 11i, "Hand to hand damage" at (283, 388), the
## secondary-weapon and arrows slots). The left list is the player's items, the right the open container's.
## The game pauses while it is open (bug fix from the complaints list: timers ran in the original).
## Slots show each item's 3D model turning (item_model_view.gd, code 0x51030), also in the secondary-weapon
## (16,400)-(112,464) and equipped-arrows (128,400)-(224,464) slots (code 0x4F8FA); the item's name stands in
## only when it has no model. A clicked item's label is written under the lists at (325, 450) in font 8 (code
## 0x4F37D, 0x4F2AC) and its slot gets a green frame (0x54D0F); arrows that can't scroll are dimmed with
## POINT0/POINT1.BSI (0x4FB7E). Mouse: the original's drag and drop (press selects, a drag lifts, the release drops)
## and double-click use; modern clicks (the default, `modern_clicks`) add a double-click that takes, equips or moves
## an item and a right click that uses it.

const Bindings := preload("res://scripts/bindings.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const HELP_TOPIC := 17                         # code (0x4E667 auto, 0x54DF4 "?")
const HELP_BUTTON := Rect2(616, 2, 21, 20)     # code: hotspot 21 of 0xEFB5C, (616,2)-(637,22)
var help: CanvasLayer = null
signal closed                          # the character sheet's INVENTORY pill comes back on it
const Backdrop := preload("res://scripts/backdrop.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const ItemModelView := preload("res://scripts/item_model_view.gd")
const Items := preload("res://scripts/items.gd")
const TalkFlags := preload("res://scripts/talk_flags.gd")
const Spells := preload("res://scripts/spells.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const Missile := preload("res://scripts/missile.gd")
const Settings := preload("res://scripts/settings.gd")
const MessageLine := preload("res://scripts/message_line.gd")
const LAYOUT := Vector2(640, 480)
const COL_X := [320.0, 464.0]          # list columns (from the art)
const ROW_Y := [112.0, 192.0, 272.0, 352.0]  # code (hotspots 0xEFB5C): rows 1-4; y 32 is the container slot
const SLOT := Vector2(97, 65)
const TABS := ["Weapons", "Magic", "Misc", "Clothing", "Potions", "Amulets"]
const POTION := 15   # code (0x5030A): the potion item type

var player: Node = null
var container: Array = []              # the open container's items (shared with the world holder), or []
var _has_container := false
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var scroll := [0, 0]
## The filter tabs (hotspots 15-20, handler 0x54CC5): one global mask byte (0xEF8DC, 0x3F at start, never reset or
## saved; the port resets it at a network game's start): a left click toggles the tab's bit, a right click leaves only
## it on (a modern left double-click too, `click_tab`). While bit n is set FILT0n.BSI, the lit tab, is drawn at its BSI
## offset over CHAR12's dim one (0x4F2EA).
const FILTER_ALL := 0x3F
static var filter_mask := FILTER_ALL


## Every tab on again (level_viewer.gd at a network game's start; the original never resets the byte).
static func reset_filters() -> void:
	filter_mask = FILTER_ALL
var _tab_sprites: Array = []
var _root := Node2D.new()
var _labels: Array = []                 # per column, per row: Label
var _armour_labels: Array = []
var _font_labels: Array = []   # _label's text spots, drawn by _draw_overlay in the game's font
var _h2h: Label   # made in _ready (a Label.new() here was never freed: one leak per level)
var _alt: Label
var _arrows: Label
var last_message := ""                  # the last message said here (tests)
var _raised: Dictionary = {}           # message-line CanvasLayer -> its own layer, while this screen is open
var _item_label: Node2D = null         # the two label lines (font 8)
var _views: Array = []                  # per column, per row: ItemModelView
var alt_view: Node = null               # the secondary-weapon slot's model
var arrows_view: Node = null            # the equipped-arrows slot's model
var selected: Variant = null            # the clicked item, whose label shows under the lists
static var _weapon_types: Array = []
const ALT_SLOT := Vector2(16, 400)      # code (0x4F9C8): (16,400)-(112,464)
const ARROWS_SLOT := Vector2(128, 400)  # code (0x4F96A): (128,400)-(224,464)
const LABEL_AT := Vector2(325, 450)     # code (0x4F2AC): two lines under the lists
const LABEL_FONT := 8                   # code (0x4F29A): the yellow 9 px font
const HOTSPOT := Vector2(96, 64)        # a slot's hotspot, x0..x1 / y0..y1 (the frame's lines are on both ends)
const FRAME_COLOR := Color(0, 24.0 / 31.0, 0)   # code (0x4ECBD): RGB555 0x0300
const DIM_UP := [Vector2(430, 102), Vector2(575, 100)]     # code (0x4FB95, 0x4FBF7): POINT0.BSI
const DIM_DOWN := [Vector2(429, 390), Vector2(575, 390)]   # code (0x4FBCE, 0x4FC30): POINT1.BSI
var _overlay := Node2D.new()            # the selection frame and the dimmed arrows, above the slot models
var _dim_sprites: Array = []            # [left up, left down, right up, right down]


const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const KEY_INSET := 4.0                  # code (0x5501A, 0x5503D): "F%d" 4 px in from the slot's bottom right
var confirm: CanvasLayer = null         # OVER00, when an item already on a key is bound again
var _pending_key := -1


## F1-F8 (0x54F12): the clicked item goes on key n (spell_caster.gd bind_item; OVER00 asks first when the item
## is already on a key). Only a carried item (port: the left list; a container's item can't be used by key).
func bind_key(n: int) -> void:
	if not (selected is Dictionary) or player == null or player.caster == null or not player.inventory.carries(selected):
		return
	if player.caster.bind_item(n, selected) == player.caster.CONFIRM:
		_pending_key = n
		confirm.ask()
	else:
		_bound(n, selected)
	_overlay.queue_redraw()


func _on_confirm(yes: bool) -> void:
	if yes and _pending_key >= 0 and selected is Dictionary:
		player.caster.bind_item(_pending_key, selected, true)
		_bound(_pending_key, selected)
	_pending_key = -1
	_overlay.queue_redraw()


## After a bind. The original (0x54F12) says nothing: only the slot's "F%d" label shows it. Modern default (
## Settings.original_hotkey_message, as the spellbook bar's): "<item> set to Fn." on the message line.
const BOUND_MSG := "%s set to %s."      # port (not GAME.EXE text), the spellbook bar's wording; the key as pressed


func _bound(n: int, it: Dictionary) -> void:
	if not Settings.original_hotkey_message():
		player.message.emit(BOUND_MSG % [str(label_for(it)[0]), Bindings.hot_key_name(n)])


## The "F%d" quick-key labels (0x54FD6) for the slots on screen: [[text, top-left], ...], in font 8 at the slot's
## bottom right, inset 4 (x1 - width - 4, y1 - height - 4). The left rows and the secondary-weapon and arrows
## slots (the same routine, 0x4F8FA).
func slot_key_labels() -> Array:
	var out := []
	if player == null or player.caster == null:
		return out
	var f: RefCounted = label_font()
	var slots := []
	var left := left_items()
	for row in 4:
		var i: int = scroll[0] + row
		if i < left.size():
			slots.append([left[i], Vector2(COL_X[0], ROW_Y[row])])
	if player.inventory.alternate != null:
		slots.append([player.inventory.alternate, ALT_SLOT])
	if player.inventory.worn.get(Items.ARROWS) != null:
		slots.append([player.inventory.worn[Items.ARROWS], ARROWS_SLOT])
	for sl: Array in slots:
		for k in player.caster.item_keys.size():
			var it: Variant = player.caster.item_keys[k]
			if it != null and is_same(it, sl[0]):
				var text: String = preload("res://scripts/bindings.gd").hot_key_name(k)   # F1 or 1, as last pressed
				var w: float = f.measure(text) if f else 12.0
				var h: float = f.height if f else 9.0
				out.append([text, sl[1] + HOTSPOT - Vector2(w + KEY_INSET, h + KEY_INSET)])
	return out


## The screen's 22 hotspots (0xEFB5C; build/items/doll/inventory_ui.json): {rect: [x0, y0, x1, y1] inclusive,
## tooltip}. Falls back to the code's rectangles without the export.
static var _ui: Array = []
const HOTSPOT_RECTS := [[320, 32, 416, 96], [320, 112, 416, 176], [320, 192, 416, 256], [320, 272, 416, 336],
	[320, 352, 416, 416], [464, 32, 560, 96], [464, 112, 560, 176], [464, 192, 560, 256], [464, 272, 560, 336],
	[464, 352, 560, 416], [430, 102, 451, 431], [575, 102, 596, 431], [0, 0, 300, 479], [582, 424, 630, 474],
	[247, 406, 314, 476], [272, 8, 328, 26], [329, 8, 384, 26], [385, 8, 440, 26], [441, 8, 496, 26],
	[497, 8, 552, 26], [553, 8, 608, 26], [616, 2, 637, 22]]


static func hotspots() -> Array:
	if _ui.is_empty():
		var d: Variant = Data.read_json(Data.build_dir.path_join("items/doll/inventory_ui.json"))
		_ui = d.get("hotspots", []) if d is Dictionary else []
		if _ui.size() != HOTSPOT_RECTS.size():
			_ui = HOTSPOT_RECTS.map(func(r: Array) -> Dictionary: return {"rect": r, "tooltip": ""})
	return _ui


## Hotspot i as a Rect2 whose has_point() matches the code's inclusive x0..x1 / y0..y1 test.
static func hotspot_rect(i: int) -> Rect2:
	var r: Array = hotspots()[i]["rect"]
	return Rect2(float(r[0]), float(r[1]), float(r[2]) - float(r[0]) + 1.0, float(r[3]) - float(r[1]) + 1.0)


## A 640 x 480 layout point in window pixels (and back).
func to_screen(at: Vector2) -> Vector2:
	return _root.position + at * _root.scale.x


func to_layout(at: Vector2) -> Vector2:
	return (at - _root.position) / _root.scale.x


func slot_view(col: int, row: int) -> Node:
	return _views[col][row] if col < _views.size() and row < _views[col].size() else null


var top_views: Array = []               # the two container slots' models (an opened bag)


func _all_views() -> Array:
	var out := [alt_view, arrows_view, held_view] + top_views
	for col in _views:
		out.append_array(col)
	return out


## Move every slot's clock on (the original's T, ms).
func advance_models(ms: int) -> void:
	for v: Node in _all_views():
		v.advance(ms)


func _process(delta: float) -> void:
	if visible:
		advance_models(int(round(delta * 1000.0)))
		advance_tooltip(delta * 1000.0)


## The two label lines for an item (code 0x4F37D; "%s %s %s", "Damage: %d - %d  Condition: %d%%  Weight: %d.%d",
## "AC: %d  ...", "Number: %d  ..."; words from GAME.EXE's string table).
func label_for(it: Dictionary) -> Array:
	return label_lines(it)


## label_for without a screen (the shop pages).
static func label_lines(it: Dictionary) -> Array:
	var t := int(it.get("type", -1))
	var mat := int(it.get("material", 0))
	var nm := str(it.get("name", ""))
	var cond := int(it.get("condition", 0)) * 100 / maxi(int(it.get("max_condition", 1)), 1)
	var weight := "Weight: " + _weight_text(it)
	if MagicItems.is_magic(it):
		# code (0x4F37D): line 1 with the record's suffix (MagicItems.display_name); line 2 as the base kind's, or "%s
		# %d%% %s" (condition, weight) for clothes and other magic items. " (n)" charges.
		var head := MagicItems.display_name(it) + MagicItems.charges_text(it)
		var base_lines := _plain_label(it, t, mat, nm, cond, weight)
		if (t >= 0 and t <= 14) or t in Items.ARMOUR_SLOTS or t == Items.ARROWS:
			return [head, base_lines[1]]
		return [head, "Condition: %d%%  %s" % [cond, weight]]
	return _plain_label(it, t, mat, nm, cond, weight)


static func _plain_label(it: Dictionary, t: int, mat: int, nm: String, cond: int, weight: String) -> Array:
	var mats: Array = Items.tables().get("materials", [])
	var mat_name: String = str(mats[mat]) if mat >= 0 and mat < mats.size() else ""
	if t >= 0 and t <= 14:
		if _weapon_types.is_empty():
			var c: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
			_weapon_types = preload("res://scripts/combat.gd").weapon_types(c.get("weapon_types", [])) if c is Dictionary else []
		var lo := 0
		var hi := 0
		if t < _weapon_types.size():
			lo = mat + int(_weapon_types[t]["min"]) - 1   # code (0x4F494): material + table min - 1
			hi = mat + int(_weapon_types[t]["max"]) - 1
		return [("%s %s" % [mat_name, nm]).strip_edges(), "Damage: %d - %d  Condition: %d%%  %s" % [lo, hi, cond, weight]]
	if t == Items.ARROWS:
		var head := "%s %s" % [mat_name, nm] if mat == 1 else "%+d %s %s" % [mat - 1, mat_name, nm]   # code (0x4F4C9)
		return [head.strip_edges(), "Number: %d  Condition: %d%%  %s" % [int(it.get("qty", 1)), cond, weight]]
	if t in Items.ARMOUR_SLOTS:
		var ac := Items.armour_value(mat, int(it.get("digit", 0)))
		return [("%s %s" % [mat_name, nm]).strip_edges(), "AC: %d  Condition: %d%%  %s" % [ac, cond, weight]]
	if t == 21:
		# code (0x4F62A): "Spell scroll of %s" (template[id - 10001]'s name) for id >= 10000, else "Scroll"
		var sid := int(it.get("id", -1))
		if sid >= 10000:
			var sp: Dictionary = Spells.template(sid - 10000)
			return ["Spell scroll of %s" % str(sp.get("name", "")), weight]
		return ["Scroll", weight]
	if t == 15:
		# code (0x4F7B3): kinds 40 and 39 have fixed names (pointers 0xE8679 / 0xE867D, read at conversion into the
		# level flow), every other kind "%s of %s (%d)" (the template's name, the spell's, the count; 0xD26D0)
		var kind := int(it.get("potion", 0))
		var qty := int(it.get("qty", 1))
		var fixed: Dictionary = preload("res://scripts/creature_specials.gd").flow().get("potion_names", {})
		if fixed.has(str(kind)):
			return [str(fixed[str(kind)]) % qty, weight]
		var spell := str(Spells.template(kind).get("name", ""))
		if spell != "":
			return ["%s of %s (%d)" % [nm, spell, qty], weight]
	# A port hint before the weight (Settings.original_item_hints: none)
	if t == MagicItems.COFFER and not Settings.original_item_hints():
		return [nm, "%s  %s" % [COFFER_HINT, weight]]
	# code (0x4F602 clothes, 0x4F681 scrolls, 0x4F8B8 the rest): the weight alone; the
	# "%s %d%%  %s" condition form is for magic clothes and items, which the port doesn't make yet
	return [nm, weight]


const COFFER_HINT := "Restores an item put in it"


## "x.y" from half units (code 0x54678): arrows weigh qty/2 + 1 halves, potions weight x count.
static func _weight_text(it: Dictionary) -> String:
	var w := int(it.get("weight_half", 0))
	if int(it.get("type", -1)) == Items.ARROWS:
		w = int(it.get("qty", 1)) / 2 + 1
	elif int(it.get("type", -1)) == 15 and int(it.get("qty", 1)) > 1:
		w *= int(it.get("qty", 1))
	return "%d.%d" % [w / 2, 5 if w % 2 == 1 else 0]


## Which scroll arrows are drawn dimmed: [left up, left down, right up, right down] (code 0x4FB7E: up dim at
## scroll 0, down dim unless more than 4 items lie below the scroll position).
func arrow_dims() -> Array:
	var out := []
	if player == null:
		return out
	var lists := [left_items(), right_items()]
	for col in 2:
		var n: int = lists[col].size()
		out.append(scroll[col] == 0)
		out.append(not (n > 4 and n - 4 > scroll[col]))
	return out


## The green frame round the selected item's slot (code 0x54D0F), or an empty Rect2 when none shows: the
## secondary-weapon and arrows slots first (where the original draws those items), then the visible rows.
func selection_rect() -> Rect2:
	if not (selected is Dictionary) or player == null or player.inventory == null:
		return Rect2()
	if player.inventory.alternate == selected:
		return Rect2(ALT_SLOT, HOTSPOT)
	if player.inventory.worn.get(Items.ARROWS) == selected:
		return Rect2(ARROWS_SLOT, HOTSPOT)
	var lists := [left_items(), right_items()]
	for col in 2:
		var i: int = lists[col].find(selected)
		if i >= scroll[col] and i < scroll[col] + 4:
			return Rect2(Vector2(COL_X[col], ROW_Y[i - scroll[col]]), HOTSPOT)
	return Rect2()


## Top-left of the two label lines (code 0x4F2AC: font 8 at (325, 450) and (325, 451 + font height)).
func label_positions() -> Array:
	var f := label_font()
	return [LABEL_AT, Vector2(LABEL_AT.x, LABEL_AT.y + 1 + (f.height if f else 9))]


const LABEL_TEXT_AT := Vector2(1, 3)   # a text spot's glyph top-left from its Label's corner (the theme font's ascent)


func label_font() -> RefCounted:
	return BsFont.load_font(LABEL_FONT)


func select_item(it: Variant) -> void:
	selected = it
	_item_label.text = "\n".join(label_for(it)) if it is Dictionary else ""
	_item_label.queue_redraw()
	_overlay.queue_redraw()


## The item label: the game's font 8 at the code's positions (a Godot label only if the font isn't exported).
class LabelView extends Node2D:
	var screen: Node = null
	var text := ""

	func _draw() -> void:
		if text == "":
			return
		var lines := text.split("\n")
		var at: Array = screen.label_positions()
		var f: RefCounted = screen.label_font()
		for i in mini(lines.size(), at.size()):
			if f:
				f.draw(self, at[i], lines[i])
			else:
				draw_string(ThemeDB.fallback_font, at[i] + Vector2(0, 9), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
					Color(1, 0.85, 0.4))


func _draw_overlay() -> void:
	if visible:
		var f: RefCounted = label_font()
		if f:
			for l: Label in _font_labels:
				if l.text != "" and l.is_visible_in_tree():
					f.draw(_overlay, l.position + LABEL_TEXT_AT, l.text)
		for l: Array in slot_key_labels():
			if f:
				f.draw(_overlay, l[1], l[0])
	var r := selection_rect() if visible else Rect2()
	if r.size == Vector2.ZERO:
		return
	# code (0x54D0F): one-pixel lines from x0 to x1 and y0 to y1, both ends included
	_overlay.draw_rect(Rect2(r.position, Vector2(r.size.x + 1, 1)), FRAME_COLOR)
	_overlay.draw_rect(Rect2(r.position + Vector2(0, r.size.y), Vector2(r.size.x + 1, 1)), FRAME_COLOR)
	_overlay.draw_rect(Rect2(r.position, Vector2(1, r.size.y + 1)), FRAME_COLOR)
	_overlay.draw_rect(Rect2(r.position + Vector2(r.size.x, 0), Vector2(1, r.size.y + 1)), FRAME_COLOR)


func _make_view(at: Vector2) -> Node:
	var v := ItemModelView.new()
	v.position = at
	_root.add_child(v)
	return v


func _ready() -> void:
	layer = 8
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	Backdrop.add_to(self)   # black bars around the 640x480 screen
	add_child(_root)
	help = HelpPage.new()
	add_child(help)
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var bg := Sprite2D.new()
	bg.centered = false
	bg.texture = Data.load_png(Data.build_dir.path_join("items/CHAR12_0_0.png"))
	_root.add_child(bg)
	body.centered = false
	_root.add_child(body)
	var art: Variant = Data.read_json(Data.build_dir.path_join("items/inventory.json"))
	for i in TABS.size():
		var sp := Sprite2D.new()
		sp.centered = false
		var e: Array = art.get("FILT%02d" % i, []) if art is Dictionary else []
		if not e.is_empty():
			sp.position = Vector2(e[0]["offset"][0], e[0]["offset"][1])   # code (0x4F345): drawn at the BSI's offset
			sp.texture = Data.load_png(Data.build_dir.path_join("items").path_join(str(e[0]["frames"][0])))
		_root.add_child(sp)
		_tab_sprites.append(sp)
	for col in 2:
		var rows := []
		for row in 4:
			var l := _label(Vector2(COL_X[col] + 4, ROW_Y[row] + 4), 11)
			l.size = SLOT - Vector2(8, 8)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD
			rows.append(l)
		_labels.append(rows)
		var vrow := []
		for row in 4:
			vrow.append(_make_view(Vector2(COL_X[col], ROW_Y[row])))
		_views.append(vrow)
	alt_view = _make_view(ALT_SLOT)
	arrows_view = _make_view(ARROWS_SLOT)
	top_views = [_make_view(Vector2(COL_X[0], 32)), _make_view(Vector2(COL_X[1], 32))]   # the container slots
	held_view = _make_view(Vector2(-200, -200))   # code (0x4F0D8): after every slot model, under the label
	for col in 2:
		for row in 4:
			_root.move_child(_labels[col][row], -1)   # fallback names above the model windows
	for i in 6:
		_armour_labels.append(_label(Vector2(286, 402 + 11 * i), 9))
	_h2h = _label(Vector2(285, 386), 9)
	_alt = _label(Vector2(8, 410), 10)
	_arrows = _label(Vector2(130, 410), 10)
	var lv := LabelView.new()
	lv.screen = self
	_item_label = lv
	_root.add_child(lv)
	_root.add_child(_overlay)
	_overlay.draw.connect(_draw_overlay)
	for col in 2:
		for d in 2:
			var sp := Sprite2D.new()
			sp.centered = false
			sp.position = (DIM_UP if d == 0 else DIM_DOWN)[col]
			var png := Data.build_dir.path_join("items/POINT%d_0_0.png" % d)
			sp.texture = Data.load_png(png) if FileAccess.file_exists(png) else null
			sp.visible = false
			_overlay.add_child(sp)
			_dim_sprites.append(sp)
	_tip_node.draw.connect(_draw_tip)
	_root.add_child(_tip_node)
	confirm = ConfirmDialog.new()
	add_child(confirm)
	confirm.answered.connect(_on_confirm)
	_layout()
	get_viewport().size_changed.connect(_layout)


## A text spot: the Label keeps the text (and the tests' view of it) but is drawn in the game's own font by the overlay
## (the theme font at 9-11 px, scaled with the screen, blurred; the bitmap font stays sharp). The theme font draws only
## when the build has no fonts.
func _label(at: Vector2, size: int) -> Label:
	var l := Label.new()
	l.position = at
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	l.add_theme_color_override("font_shadow_color", Color.BLACK)
	if label_font() != null:
		l.self_modulate = Color(1, 1, 1, 0)
		_font_labels.append(l)
	_root.add_child(l)
	return l


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)   # full-screen menu: fitted to the window (port)
	_root.scale = Vector2(k, k)
	_root.position = (vp - LAYOUT * k) / 2.0
	for v: Node in _all_views():
		v.set_render_scale(k)


## Open for `who` with a container's item list, or with null for the floor around the player (the floor view below;
## [] when there is no world). Pauses the game.
func open(who: Node, items: Variant = null, holder: Dictionary = {}) -> void:
	player = who
	_holder = holder
	_has_container = items != null
	container = items if items != null else []
	_floor = items == null and world_items != null and is_instance_valid(world_items) and who is Node3D
	_floor_used = -1
	_proxies = {}
	_pile = -1
	scroll = [0, 0]
	held = null
	_stack = [[], []]
	_saved_scroll = [[], []]
	_button_down = false
	_pressed_item = null
	select_item(null)
	# The maintainer tried an open sound and dropped it ("annoying"): the inventory opens silently, as the original
	visible = true
	_paused_by_me = not get_tree().paused   # opened over the (paused) character sheet, it leaves the pause
	get_tree().paused = true
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)   # a cursor even if mouselook was on
	if who != null and who.get("stats") is Dictionary:
		update_body(who.stats, who.get("inventory"))
	_refresh()
	help.queue_auto(HELP_TOPIC, 1, who)   # code (0x4E667)
	_raise_messages(true)


## With nothing opened the right column is the floor cell at the player (drag_report: [0x3F9E10]'s children within 128
## units of the player, 0x45F99, plus the used world item [0x3F86F4]; never carried items): every loose item lying
## within FLOOR_REACH, and every run-time sack or chest (an item entity in the original) as a container item that a
## double-click opens in the same column (0x50036). The list is rebuilt from the world's holders at each refresh;
## taking from it takes from the holder (_list_of), and a discard lies at the player's feet (this visit's pile) and
## shows in the list. A level's own chests are level objects (kind 6), opened by using them, so they are not listed.
const FLOOR_REACH := 1.28
## Opening the inventory plays the sound heard opening the character sheet and the automap. Both are full 640 x 480
## pictures shown with the sparkle fade, whose twinkle (420, 0x36367) is what they are heard with (the sheet plays the
## page sound 0xDA first, 0x55911; the automap nothing else); (waves 1-2): not the page sound. The original's inventory
## opens silently (full.txt: 0xDA only at the book, the sheet and talk), kept under Settings.original_sound. A
## container's own opening keeps its sound only.
const FLOOR_CONTAINERS := [16, 17, 18, 42]   # Sack, Large Chest, Small Chest, Coffer of Restoration (0x50763)
const FLOOR_HOLDER := "floor_holder"         # a listed container's world holder id (the list's own item, never moved)
var _floor := false
var _floor_used := -1      # the world item used to open the screen: listed even past the reach (0x3F86F4)
var _proxies := {}         # holder id -> its container item in the floor list (kept for the visit)
var _pile := -1            # the holder this visit's discards lie in


## Open on the floor view after using loose world item `used_id` (0x4D0C6: a non-container item sets the floor cell).
func open_floor(who: Node, used_id: int) -> void:
	open(who, null)
	_floor_used = used_id
	_refresh()


## A run-time sack or chest used from the world opens inside the floor view, so closing it (the top slot) shows the
## floor list with any other sack beside it (the original opens it as the right list on its own). False (nothing
## opened) when the floor list has no entry for it (an emptied sack): the caller opens it on its own.
func open_floor_on(who: Node, holder_id: int) -> bool:
	if world_items == null or not is_instance_valid(world_items) \
			or (world_items.holders.get(holder_id, {}).get("items", []) as Array).is_empty():
		return false
	open_floor(who, holder_id)
	var bag: Variant = _proxies.get(holder_id)
	if bag is Dictionary:
		open_bag(bag, 1)
	return true


func _floor_list() -> Array:
	var out := []
	if not _floor or world_items == null or not is_instance_valid(world_items) or not (player is Node3D):
		return out
	var at: Vector3 = (player as Node3D).global_position
	var ids: Array = world_items.holders.keys()
	ids.sort()
	for id: int in ids:
		var h: Dictionary = world_items.holders[id]
		if (h["items"] as Array).is_empty():
			continue
		if id >= world_items.RUN_TIME_IDS and str(h.get("zone", "")) != str(world_items.zone):
			continue
		if id != _floor_used and (h["pos"] as Vector3).distance_to(at) > FLOOR_REACH:
			continue
		if h.get("loose", false):
			out.append_array(h["items"])
		elif id >= world_items.RUN_TIME_IDS and int(h.get("type", -1)) in FLOOR_CONTAINERS:
			var bag: Variant = _proxies.get(id)
			if bag == null:
				bag = Items.make(int(h["type"]), 0, 0)
				bag["flags"] = int(bag.get("flags", 0)) | 1
				bag[FLOOR_HOLDER] = id
				_proxies[id] = bag
			bag["contents"] = h["items"]   # the holder's own list: what is taken from the bag leaves the world
			out.append(bag)
	return out


## The player's message line(s) above this screen while it is open, back to their own layer after.
func _raise_messages(on: bool) -> void:
	if on and player != null and player.has_signal("message"):
		for con: Dictionary in player.message.get_connections():
			var t: Object = (con["callable"] as Callable).get_object()
			if t is CanvasLayer and not _raised.has(t):
				_raised[t] = (t as CanvasLayer).layer
				(t as CanvasLayer).layer = layer + 2
	elif not on:
		for t: Object in _raised:
			if is_instance_valid(t):
				(t as CanvasLayer).layer = _raised[t]
		_raised.clear()


var _holder: Dictionary = {}   # world_items' holder of the open container (its type: a coffer is 42)
var _paused_by_me := false


func close() -> void:
	visible = false
	held = null   # code (0x4E676): a held item stays where it was
	if held_view:
		held_view.show_item(null)
	_button_down = false
	hide_tooltip()
	# code (0x4E7AD-0x4E7E1): closing with a bow ready and no arrows worn swaps the bow out to the alternate slot (126
	# AUTO ARROWS wears the carried arrows instead, and the bow stays)
	if player != null and player.get("inventory") != null and player.inventory.weapon != null \
			and Missile.is_bow(int(player.inventory.weapon["type"])) and not player.inventory.worn.has(Items.ARROWS) \
			and not Missile.auto_wear(player, player.inventory):
		Missile.swap_out_bow(player, player.inventory)
	if confirm:
		confirm.visible = false   # a pending OVER00 question goes with the screen
	_pending_key = -1
	if help:
		help.close_now()
	for v: Node in _all_views():
		v.set_active(false)
	if _paused_by_me:
		get_tree().paused = false
	_paused_by_me = false
	preload("res://scripts/mouse_mode.gd").set_mode(_mouse_before)
	_raise_messages(false)
	closed.emit()


func _exit_tree() -> void:
	ItemModelView.clear_cache()
	if visible:
		get_tree().paused = false   # safety net: never leave the game paused


## The left column: the pack (or a bag opened in it) without the held item; at the pack's root the worn items, the
## ready weapon and the alternate are left out (0x4ED43, 0x4ED74: they are on the doll and the bottom slots).
func left_items() -> Array:
	if player == null or player.inventory == null:
		return []
	var inv: RefCounted = player.inventory
	var root: bool = _stack[0].is_empty()
	var list := col_list(0).filter(func(it: Dictionary) -> bool:
		return not is_same(it, held) and not (root and (inv.is_worn(it) or is_same(it, inv.alternate))))
	return _filtered(list) if root else _bag_items(list)


## An opened carried container's items: all of them (not original: a mace in a carried coffer stayed hidden with the
## Magic tab off). Settings.original_bag_tabs: the tabs filter there too (0x548DE).
func _bag_items(list: Array) -> Array:
	if Settings.original_bag_tabs():
		return _filtered(list)
	return sorted_items(list) if Settings.item_sort() else list


## The right column: the container's items (or a bag opened there), without the held item; filtered only when they
## are carried (0x54BC9 shows every item the player doesn't own, 0x548DE).
func right_items() -> Array:
	var list := col_list(1).filter(func(it: Dictionary) -> bool: return not is_same(it, held))
	return _bag_items(list) if is_carried(col_bag(1)) else list


func _filtered(list: Array) -> Array:
	var shown := list if filter_mask == FILTER_ALL else list.filter(func(it: Dictionary) -> bool:
		var b := filter_bit(it)
		return b == 0 or (b & filter_mask) != 0)
	return sorted_items(shown) if Settings.item_sort() else shown


## Containers first, then the filter tabs' order (weapons, magic, misc, clothing, potions, amulets), then by name; a
## stable sort of a copy (the stored order, saves and the original's lists, stay).
static func sorted_items(list: Array) -> Array:
	var keyed := []
	for i in list.size():
		var it: Dictionary = list[i]
		var b := filter_bit(it)
		keyed.append([-1 if b == 0 else b, str(it.get("name", "")).to_lower(), i, it])
	keyed.sort_custom(func(a: Array, c: Array) -> bool:
		if a[0] != c[0]:
			return a[0] < c[0]
		if a[1] != c[1]:
			return a[1] < c[1]
		return a[2] < c[2])
	return keyed.map(func(k: Array) -> Dictionary: return k[3])


## The tab bit an item of the player's is listed under (code 0x54BC9), or 0 for a container (always listed): potions
## (15) 0x10 Potions, Sigil Amulets (31) 0x20 Amulets, any other item with a magic record 0x02 Magic, weapons (0-14)
## and arrows (22) 0x01 Weapons, clothes (19) 0x08 Clothing, everything else, armour included, 0x04 Misc.
static func filter_bit(it: Dictionary) -> int:
	var t := int(it.get("type", -1))
	if int(it.get("flags", 0)) & 1:
		return 0
	if t == POTION:
		return 0x10
	if t == 31:
		return 0x20
	if MagicItems.is_magic(it) or t == -1:   # -1: the port's inert placeholders (a magic-looking stand-in)
		return 0x02
	if (t >= 0 and t <= 14) or t == Items.ARROWS:
		return 0x01
	if t == Items.CLOTHES:
		return 0x08
	return 0x04


## The tab name an item is listed under ("" for a container).
static func _category(it: Dictionary) -> String:
	var b := filter_bit(it)
	for i in TABS.size():
		if b == 1 << i:
			return TABS[i]
	return ""


## Which tabs are drawn lit (FILT0n over CHAR12), left to right.
func lit_tabs() -> Array:
	var out := []
	for i in TABS.size():
		out.append((filter_mask & (1 << i)) != 0)
	return out


## A tab click (0x54CC5): left toggles, right leaves only this tab on. Modern clicks (not original): a left
## double-click (`dbl`) leaves only this tab on, or all six when only this one was on before the double-click's first
## click.
func click_tab(i: int, right := false, dbl := false) -> void:
	if dbl and modern_clicks():
		filter_mask = FILTER_ALL if _tab_mask_before == (1 << i) else (1 << i)
	else:
		_tab_mask_before = filter_mask
		filter_mask = (1 << i) if right else filter_mask ^ (1 << i)
	scroll[0] = 0   # port: the list may have shrunk under the scroll position
	_refresh()


## Use or equip the left list's item at `index` (a programmatic helper: the screen's own input never uses an item on a
## click; a double-click uses, a drop on the portrait equips).
func use_left(index: int) -> void:
	var list := left_items()
	if index < 0 or index >= list.size():
		return
	var it: Dictionary = list[index]
	# code (0x501B4): books and plain scrolls are read, spell scrolls learned, potions drunk (player.gd use_item)
	if player.has_method("use_item"):
		var r: Dictionary = player.use_item(it)
		if r.get("used", false):
			if r.get("message", "") != "" or not player.inventory.carries(it):
				_say(str(r.get("message", "")))
			return
	var msg: String = player.inventory.equip(it)
	if msg == "" and Items.is_weapon(it) and player.combat:
		player.combat.ready_weapon(int(it["type"]))
	_say(msg)


## Put the left item into the right column (a programmatic drop on the right column's empty row).
func put_left(index: int) -> void:
	var list := left_items()
	if index < 0 or index >= list.size():
		return
	_move(list[index], 1, null)


## Take the right list's item at `index` into the pack (weight limit message on refusal).
func take(index: int) -> void:
	var list := right_items()
	if index < 0 or index >= list.size():
		return
	_move(list[index], 0, null)


func armour_text(location: int) -> String:
	return str(player.inventory.armour_at(location)) if player and player.inventory else ""


func _say(msg: String) -> void:
	last_message = msg
	if msg != "" and player != null and player.has_signal("message"):
		player.message.emit(msg)
	_refresh()


# --- input: press selects, a held drag over 8 px lifts the item, release drops it ----------
const DRAG_START := 8.0                 # code (0x4FE50): [0x16C1BC] > 8, max(|dx|,|dy|) + min(|dx|,|dy|)/4
const EQUIP_AREA := Rect2(0, 0, 300, 390)   # code (0x4E7EB): a drop strictly inside equips
const HELD_BOX := Vector2(96, 64)       # code (0x4F0D8): the held model's box, centred on the mouse
const COMBINE_MSG := "You combine that item with what you already have."   # code (0xD40BD)
const HEAVY_MSG := "You cannot carry any more stuff."                       # code (0xD2807)
var held: Variant = null                # the dragged item ([0x16C1C0]); it stays in its list, every list skips it
var held_view: Node = null              # its turning model at the cursor
var world_items: Node = null            # level_viewer's world_items.gd (a discard with no container open)
var mouse_at := Vector2(-100, -100)     # the cursor, layout units
var _button_down := false
var _press_at := Vector2.ZERO           # [0x16C1A0 / 0x16C1A4]
var _pressed_item: Variant = null       # the item under the last press (a drag starts only from one)
var _press_hotspot := -1                # a click-type hotspot (bars, Exit, tabs, help) fires on release over itself
var _last_click_ms := -100000
var _last_click_at := Vector2(-100, -100)
var _last_click_right := false          # modern clicks: the first click was the right button (no double-click)
var _press_dbl := false                 # the last press was a double-click's second press
var _tab_mask_before := FILTER_ALL      # the tabs before a double-click's first click (modern clicks)
var _stack := [[], []]                  # per column: the bags opened in it (0x3F871C), innermost last
var _saved_scroll := [[], []]           # the scroll position under each opened bag (0x3F8724)


## The hotspot under a layout point, strictly inside (the dispatcher's x0 < x < x1, y0 < y < y1), or -1.
static func hotspot_at(at: Vector2) -> int:
	var hs := hotspots()
	for i in hs.size():
		var r: Array = hs[i]["rect"]
		if at.x > float(r[0]) and at.x < float(r[2]) and at.y > float(r[1]) and at.y < float(r[3]):
			return i
	return -1


## The click-type hotspot (flag 0x20: scroll bars, Exit, the filter tabs, help) under a layout point, -1 for none.
const CLICK_HOTSPOTS := [10, 11, 13, 15, 16, 17, 18, 19, 20, 21]


static func click_hotspot_at(at: Vector2) -> int:
	var hs := hotspots()
	for i: int in CLICK_HOTSPOTS:
		if i < hs.size():
			var r: Array = hs[i]["rect"]
			if at.x > float(r[0]) and at.x < float(r[2]) and at.y > float(r[1]) and at.y < float(r[3]):
				return i
	return -1


static func _inside(r: Rect2, at: Vector2) -> bool:
	return at.x > r.position.x and at.x < r.end.x and at.y > r.position.y and at.y < r.end.y


## The list a column shows: an opened bag's contents, else the pack (left) or the container / floor pile (right).
func col_list(col: int) -> Array:
	if not _stack[col].is_empty():
		var bag: Dictionary = _stack[col].back()
		if not (bag.get("contents") is Array):
			bag["contents"] = []
		return bag["contents"]
	if col == 0:
		return player.inventory.items if player != null and player.inventory != null else []
	return container


## The bag open in a column's top slot, or null.
func col_bag(col: int) -> Variant:
	return null if _stack[col].is_empty() else _stack[col].back()


## Is the item carried: in the pack or in a bag in it, at any depth (0x548DE)?
func is_carried(it: Variant) -> bool:
	if not (it is Dictionary) or player == null or player.inventory == null:
		return false
	return _holds(player.inventory.items, it)


static func _holds(list: Array, it: Dictionary) -> bool:
	for x: Variant in list:
		if is_same(x, it):
			return true
		if x is Dictionary and (x as Dictionary).get("contents") is Array and _holds(x["contents"], it):
			return true
	return false


## The list that holds an item (the pack, a bag's contents at any depth, the container), or null.
func _list_of(it: Dictionary) -> Variant:
	var roots: Array = [player.inventory.items]
	if _floor and world_items != null and is_instance_valid(world_items):
		for id: int in world_items.holders:   # the floor view: an item comes out of its world holder
			roots.append(world_items.holders[id]["items"])
	roots.append(container)
	for root: Array in roots:
		var l: Variant = _find_list(root, it)
		if l != null:
			return l
	for col in 2:
		for bag: Dictionary in _stack[col]:
			var l: Variant = _find_list(bag.get("contents", []), it)
			if l != null:
				return l
	return null


static func _find_list(list: Array, it: Dictionary) -> Variant:
	for x: Variant in list:
		if is_same(x, it):
			return list
		if x is Dictionary and (x as Dictionary).get("contents") is Array:
			var l: Variant = _find_list(x["contents"], it)
			if l != null:
				return l
	return null


static func _erase_same(list: Array, it: Dictionary) -> void:
	for i in list.size():
		if is_same(list[i], it):
			list.remove_at(i)
			return


## The item a layout point shows: a list slot's item, the open bag in a top slot, the secondary-weapon or arrows slot,
## or the topmost worn item under the cursor on the doll (0x50F9F -> 0x4FA17 -> 0x56CFA). Null for none.
func item_at(at: Vector2) -> Variant:
	var h := hotspot_at(at)
	if h == 0 or h == 5:
		return col_bag(0 if h == 0 else 1)
	if (h >= 1 and h <= 4) or (h >= 6 and h <= 9):
		var col := 0 if h < 5 else 1
		var shown: Array = left_items() if col == 0 else right_items()
		var i: int = scroll[col] + (h - 1 if col == 0 else h - 6)
		return shown[i] if i < shown.size() else null
	if h == 12:
		if _inside(Rect2(ALT_SLOT, HOTSPOT), at):
			return player.inventory.alternate
		if _inside(Rect2(ARROWS_SLOT, HOTSPOT), at):
			return player.inventory.worn.get(Items.ARROWS)
		var nm := PaperDoll.layer_at(doll, Vector2i(at) - PaperDoll.BLIT_INVENTORY)
		if nm != "":
			for it: Dictionary in PaperDoll.worn_items(player.inventory):
				if (str(player.stats.get("sex", "M")).left(1) + PaperDoll.stem_of(it)).to_upper() == nm:
					return it
	return null


## A press at a layout point (now_ms for tests; -1 = the clock). A slot or portrait item is selected (label, green
## frame); the press point is kept even over an empty slot (0x4FFAA). A second press within the CONTROLS double-click
## ticks and 4 px is a double-click (0x21623; the first click's time is not renewed by it). The original counts either
## button; with modern clicks only two left presses make one, a right press never does.
func press(at: Vector2, now_ms := -1, right := false) -> void:
	var now := Time.get_ticks_msec() if now_ms < 0 else now_ms
	mouse_at = at
	if held != null:
		return   # another button while dragging: the drop comes with the release
	_button_down = true
	hide_tooltip()
	var ticks := int(Settings.controls().get("double_click_ticks", 8))
	var dbl := now >= _last_click_ms and float(now - _last_click_ms) <= ticks * TICK_MS and absf(at.x - _last_click_at.x) < 4.0 \
		and absf(at.y - _last_click_at.y) < 4.0
	if modern_clicks() and (right or _last_click_right):
		dbl = false
	if not dbl:
		_last_click_ms = now
		_last_click_at = at
		_last_click_right = right
	_press_dbl = dbl
	var h := hotspot_at(at)
	_press_hotspot = click_hotspot_at(at)
	if h in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12]:
		var it: Variant = item_at(at)
		_press_at = at
		_pressed_item = it
		if it is Dictionary:
			select_item(it)
		if dbl:
			double_click_at(at)


## The mouse moved (layout point). With the button held and a selected item pressed, more than 8 px from the press
## point over a slot or the portrait, the drag starts (0x4FE3C).
func motion(at: Vector2) -> void:
	mouse_at = at
	_hover(at)
	if held != null:
		_place_held_view()
		return
	if not _button_down or not (_pressed_item is Dictionary) or not is_same(_pressed_item, selected):
		return
	var d := (at - _press_at).abs()
	if maxf(d.x, d.y) + minf(d.x, d.y) / 4.0 <= DRAG_START:
		return
	if not (hotspot_at(at) in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12]):
		return
	start_drag(selected)


## Lift an item (0x4FE69-0x4FFA5): a potion or an arrow stack may merge into a matching carried one instead (no drag);
## arrows from outside the pack go into it at once; the alternate flag goes; a worn item comes off (bare hands for a
## weapon) and the doll loses it at once.
func start_drag(it: Dictionary) -> void:
	if it.has(FLOOR_HOLDER):
		return   # a world sack or chest in the floor list stays where it lies
	var t := int(it.get("type", -1))
	if t == Items.ARROWS and _arrows_too_heavy(it):
		pass   # UESP glitch fix: lifted like any other item; where it's dropped checks the weight (_arrows_too_heavy)
	elif t == POTION or t == Items.ARROWS:
		var into: Variant = _merge_target(it)
		if into != null:
			_combine(it, into)
			selected = null
			select_item(null)
			_say(COMBINE_MSG)
			return
		if t == Items.ARROWS and not _holds_direct(player.inventory.items, it):
			var from: Variant = _list_of(it)
			if from != null:
				_erase_same(from, it)
			player.inventory.items.append(it)   # code (0x4FF0A): into the pack now, no weight check
	for col in 2:   # an open bag that is lifted closes first (code: slot 5's lift shows the floor again)
		for k in _stack[col].size():
			if is_same(_stack[col][k], it):
				while _stack[col].size() > k:
					_stack[col].pop_back()
					scroll[col] = int(_saved_scroll[col].pop_back())
				break
	var was_ready: bool = is_same(player.inventory.weapon, it)
	player.inventory.unequip(it)
	if was_ready and player.has_method("sync_weapon"):
		player.sync_weapon()   # code (0x4FF88): player +0x260 = 0, bare hands
	held = it
	held_view.show_item(it)
	held_view.set_active(true)
	_place_held_view()
	_refresh()


## Arrows from outside the pack went into it with no weight check, both when lifted (0x4FF0A, merged or moved in) and
## when dropped on the arrows slot, so any number of stacks could be carried past the limit. Modern: arrows not yet
## carried must fit as a pick-up does (Inventory.fits); too heavy, a lift just holds them and the arrows slot refuses
## with the message.
func _arrows_too_heavy(it: Dictionary) -> bool:
	return not Settings.original_arrow_weight() and not is_carried(it) and not player.inventory.fits(it)


## Is `dest` the contents of a bag inside `bag` (at any depth)?
static func _nested_in(bag: Dictionary, dest: Array) -> bool:
	for x: Variant in bag.get("contents", []):
		if x is Dictionary and (x as Dictionary).get("contents") is Array:
			if is_same(x["contents"], dest) or _nested_in(x, dest):
				return true
	return false


static func _holds_direct(list: Array, it: Dictionary) -> bool:
	return list.any(func(x: Variant) -> bool: return is_same(x, it))


## The carried stack an item merges into: a potion of the same kind (0x54E77, first match), an arrow stack of the same
## material (0x53EDD, last match); never itself.
func _merge_target(it: Dictionary) -> Variant:
	var found: Variant = null
	for x: Dictionary in _all_carried(player.inventory.items):
		if is_same(x, it) or int(x.get("type", -1)) != int(it["type"]):
			continue
		if int(it["type"]) == POTION and int(x.get("potion", 0)) == int(it.get("potion", 0)) and not MagicItems.is_magic(x):
			return x
		if int(it["type"]) == Items.ARROWS and int(x.get("material", 0)) == int(it.get("material", 0)) \
				and not MagicItems.is_magic(x) and not MagicItems.is_magic(it):
			found = x
	return found


static func _all_carried(list: Array) -> Array:
	var out := []
	for x: Variant in list:
		if x is Dictionary:
			out.append(x)
			if (x as Dictionary).get("contents") is Array:
				out.append_array(_all_carried(x["contents"]))
	return out


func _combine(it: Dictionary, into: Dictionary) -> void:
	into["qty"] = int(into.get("qty", 1)) + int(it.get("qty", 1))
	var from: Variant = _list_of(it)
	if from != null:
		_erase_same(from, it)
	player.inventory.unequip(it)


## The button came up at a layout point: a held item is dropped; a click-type hotspot fires if pressed over itself.
## Modern clicks: a right click (press and release over the same item, no drag) uses the item.
func release(at: Vector2, right := false) -> void:
	mouse_at = at
	_button_down = false
	var pressed: Variant = _pressed_item
	_pressed_item = null
	if held != null:
		drop(at)
		return
	if right and modern_clicks() and pressed is Dictionary and is_same(item_at(at), pressed) \
			and not (hotspot_at(at) in [0, 5]) and int(pressed.get("flags", 0)) & 1 == 0:
		use_item_at(pressed)
		return
	var h := click_hotspot_at(at)
	if h >= 0 and h == _press_hotspot:
		_click_hotspot(h, at)
	_press_hotspot = -1


## The drop (0x4E7EB, 0x50763): inside (0,0)-(300,390) equips; a list slot or the portrait strip below y 390 is a slot
## drop; anywhere else it is cancelled. Afterwards nothing is held and nothing selected (no label).
func drop(at: Vector2) -> void:
	var it: Dictionary = held
	held_view.show_item(null)
	held_view.set_active(false)
	var hh := hotspot_at(at)
	var on_doll := _inside(EQUIP_AREA, at) or (hh >= 0 and hh <= 4)
	if on_doll and not is_carried(it) and _net() != null and _net().started and not _net().is_host() \
			and not player.inventory.can_use(it):
		_say(player.inventory.refusal(it))   # refused before asking, as the drop itself would
		held = null
		select_item(null)
		_refresh()
		return
	if (on_doll or hh == 12) and _net_ask(it):
		held = null   # a client's world item comes on the host's grant, into the pack
		if on_doll:
			# A drop on the doll (the portrait or a worn slot) equips it once granted, as it does from a sack or chest
			# in single player (it used to stay in the pack)
			_net().equip_on_grant[int(it.get("uid", -1))] = -1 if _inside(EQUIP_AREA, at) else hh
		select_item(null)
		_refresh()
		return
	# the targets are read with the item still lifted, as the player sees the rows (one row off otherwise)
	if _inside(EQUIP_AREA, at):
		drop_on_portrait(it)
	else:
		var h := hotspot_at(at)
		if h >= 0 and h <= 9:
			drop_on_slot(it, h)
		elif h == 12:
			drop_on_strip(it, at)
	held = null
	select_item(null)
	_refresh()


## Equip by a drop on the portrait (0x50EAE -> 0x52A00): the class rule, the weight if not carried, then equip's own
## refusals. A weapon becomes the ready weapon (0x48DF3). Never "uses" the item (a magic sword whose spell would refuse
## still goes on).
func drop_on_portrait(it: Dictionary) -> void:
	var inv: RefCounted = player.inventory
	if not inv.can_use(it):
		_say(inv.refusal(it))
		return
	var carried := is_carried(it)
	if not carried and not inv.fits(it):
		_say(HEAVY_MSG)
		return
	if int(it.get("type", -1)) == Items.ARROWS and not _holds_direct(inv.items, it):
		var into: Variant = _merge_target(it)   # code (0x54030): merged into a pack stack of the material, else moved in
		if into != null:
			_combine(it, into)
			it = into
		else:
			_into_pack(it)
		carried = true
	var from: Variant = null if _holds_direct(inv.items, it) else _list_of(it)
	var msg: String = inv.equip(it)
	if msg != "":
		_say(msg)
		return
	if from != null:   # from a bag or the container: into the pack, at its end (0x52A00)
		_erase_same(from, it)
		inv.items.append(it)
	if Items.is_weapon(it) and player.get("combat") != null:
		player.combat.ready_weapon(int(it["type"]))   # code (0x48DF3): ready weapon
	_after_change()


func _into_pack(it: Dictionary) -> void:
	var from: Variant = _list_of(it)
	if from != null:
		_erase_same(from, it)
	player.inventory.items.append(it)


## A drop on a list slot (0x50763, idx 0-9).
func drop_on_slot(it: Dictionary, h: int) -> void:
	var col := 0 if h < 5 else 1
	if h == 0 or h == 5:
		var bag: Variant = col_bag(col)
		if bag != null:
			if is_same(bag, it) or is_same(_list_of(it), (bag as Dictionary).get("contents")):
				return   # code (0x50763): the target is the item's own parent
			_move(it, col, bag)
			return
		if col == 0:
			if int(it.get("flags", 0)) & 1:   # an empty left top slot opens a dropped container (moved into the pack)
				if not is_carried(it) and not player.inventory.fits(it):
					_say(HEAVY_MSG)
					return
				_into_pack(it)
				open_bag(it, 0)
			return
		_move(it, 1, null)   # the right top slot with nothing open: the right column's container (the floor)
		return
	var shown: Array = left_items() if col == 0 else right_items()
	var i: int = scroll[col] + (h - 1 if col == 0 else h - 6)
	var target: Variant = shown[i] if i < shown.size() else null
	if target is Dictionary and (int(target.get("flags", 0)) & 1):
		if is_same(target, it) or (it.get("contents") is Array and _holds(it["contents"], target)):
			return   # code: a container into itself or into its own contents
		_move(it, col, target)
		return
	_move(it, col, null, target)


## Move an item into a column (into `bag` when given, else the column's list before `before`, else at its end): the
## weight check only into a carried place; then the silent merges and the coffer (0x506CF).
func _move(it: Dictionary, col: int, bag: Variant = null, before: Variant = null) -> void:
	if it.has(FLOOR_HOLDER):
		return   # a sack or chest lying in the world is opened from the floor list, not carried off
	var dest: Array
	var dest_carried: bool
	if bag != null:
		if not ((bag as Dictionary).get("contents") is Array):
			bag["contents"] = []
		dest = bag["contents"]
		dest_carried = is_carried(bag)
	else:
		dest = col_list(col)
		dest_carried = col == 0 or is_carried(col_bag(1))
	if it.get("contents") is Array and (is_same(dest, it["contents"]) or _nested_in(it, dest)):
		return   # code (0x50763): a container never goes into itself or its own contents
	if dest_carried and not is_carried(it) and not player.inventory.fits(it):
		_say(HEAVY_MSG)
		return
	if dest_carried and _net_ask(it):
		return   # asked; the host's grant brings it
	if col == 1 and bag == null and _stack[1].is_empty() and not _has_container:
		_discard(it)
		return
	var from: Variant = _list_of(it)
	if from != null:
		_erase_same(from, it)
	player.inventory.unequip(it)
	if before is Dictionary and _holds_direct(dest, before):
		var k := -1
		for j in dest.size():
			if is_same(dest[j], before):
				k = j
		dest.insert(k if k > 0 else mini(1, dest.size()), it)   # code (0x2211D): before it; on the first item, after it
	else:
		dest.append(it)
	if dest_carried:
		var into: Variant = _merge_target(it)
		if into != null and _holds_direct(dest, into):
			_combine(it, into)   # silent (0x54030 / 0x54E77 after a drop)
	# code (0x50B3C -> 0x506CF): the item's new parent is a Coffer of Restoration (an opened one, one in a row, or the
	# world holder opened as the right column); the port only checked the last
	var parent: Variant = bag if bag != null else col_bag(col)
	var said: Array = []
	if parent is Dictionary:
		said = MagicItems.coffer_drop(parent, it)
		if not said.is_empty() and _holds_direct(_holder.get("items", []), parent):
			_holder["type"] = MagicItems.CHEST   # the world coffer's holder follows its item
		if not said.is_empty() and parent.has(FLOOR_HOLDER) and world_items.holders.has(int(parent[FLOOR_HOLDER])):
			world_items.holders[int(parent[FLOOR_HOLDER])]["type"] = MagicItems.CHEST
	elif col == 1 and _stack[1].is_empty():
		said = MagicItems.coffer_drop(_holder, it)
	for line: String in said:
		player.message.emit(line)
	_after_change()


## Discard with nothing open on the right: onto the floor at the player's feet (0x2BA21); the column then lists that
## pile for the rest of the visit.
func _discard(it: Dictionary) -> void:
	var from: Variant = _list_of(it)
	if from != null:
		_erase_same(from, it)
	player.inventory.unequip(it)
	if _floor and world_items != null and is_instance_valid(world_items):   # onto the floor the column shows
		if not (_pile >= 0 and world_items.put_item(it, _pile)):
			_pile = world_items.drop_item((player as Node3D).global_position, it)
		_after_change()
		return
	if world_items != null and is_instance_valid(world_items) and player is Node3D:
		var id: int = world_items.drop_item((player as Node3D).global_position, it)
		_holder = world_items.holders.get(id, {})
		container = _holder.get("items", [it])
	else:
		container.append(it)
	_has_container = true
	_after_change()


## Drops on the portrait below y 390 (0x50763 with idx 12): the secondary-weapon slot takes a weapon (class and weight
## checks) as the one alternate; the arrows slot equips arrows directly (no class or weight check); anything else goes
## to the end of the left column. Modern: arrows not carried must fit (_arrows_too_heavy).
func drop_on_strip(it: Dictionary, at: Vector2) -> void:
	var inv: RefCounted = player.inventory
	if _inside(Rect2(ALT_SLOT, HOTSPOT), at) and Items.is_weapon(it):
		if not inv.can_use(it):
			_say(inv.refusal(it))
			return
		if not is_carried(it) and not inv.fits(it):
			_say(HEAVY_MSG)
			return
		if not _holds_direct(inv.items, it):
			_into_pack(it)
		inv.alternate = it   # code (0x55374 -> 0x5534D): every other alternate flag cleared
		_after_change()
		return
	if _inside(Rect2(ARROWS_SLOT, HOTSPOT), at) and int(it.get("type", -1)) == Items.ARROWS:
		if _arrows_too_heavy(it):
			_say(HEAVY_MSG)
			return
		if not _holds_direct(inv.items, it):
			_into_pack(it)
		inv.equip(it)
		_after_change()
		return
	_move(it, 0, col_bag(0))


## Open a container in a column's top slot (0x50036): its contents become the column's list, the scroll is kept.
func open_bag(bag: Dictionary, col: int) -> void:
	if not (bag.get("contents") is Array):
		bag["contents"] = []
	_stack[col].append(bag)
	_saved_scroll[col].append(scroll[col])
	scroll[col] = 0
	_refresh()


## Close the column's open container: back to its parent with the saved scroll (0x5009B).
func close_bag(col: int) -> void:
	if _stack[col].is_empty():
		return
	_stack[col].pop_back()
	scroll[col] = int(_saved_scroll[col].pop_back())
	_refresh()


## A double-click (0x50036): the top slot closes its column's container; a container opens in its column; anything
## else is used (0x501B4: potions drunk, scrolls learned or read, a magic item's spell readied); other items do nothing.
## Modern clicks (`quick_move`) take, equip or move the item instead.
func double_click_at(at: Vector2) -> void:
	var h := hotspot_at(at)
	if h == 0 or h == 5:
		close_bag(0 if h == 0 else 1)
		return
	var it: Variant = item_at(at)
	if not (it is Dictionary):
		return
	if int(it.get("flags", 0)) & 1:
		open_bag(it, 0 if h <= 4 or h == 12 else 1)
		return
	if quick_move(it, h):
		return
	use_item_at(it)


## Use an item where it lies (0x501B4): the original's double-click, a modern right click. A client's world item
## comes on the host's grant first.
func use_item_at(it: Dictionary) -> void:
	if not is_carried(it) and _net() != null and _net().started and not _net().is_host():
		# A client's world item comes on the host's grant first. and is then used at once (net_shared.gd
		# use_on_grant), as a right click uses it where it lies in single player; one with no use stays where it lies
		# (it used to come into the pack unused)
		if not has_use(it):
			return
		if _net_ask(it):
			_net().use_on_grant[int(it.get("uid", -1))] = true
			return
	if player.has_method("use_item"):
		# an item in a bag or the right column is used where it is: lent to the pack's list for the use, so a used-up
		# item goes (code: count - 1, or deleted at 1, wherever it lies), then put back in its place
		var from: Variant = _list_of(it)
		var lent: bool = from != null and not is_same(from, player.inventory.items)
		var k := -1
		if lent:
			for j in (from as Array).size():
				if is_same(from[j], it):
					k = j
			(from as Array).remove_at(k)
			player.inventory.items.append(it)
		var r: Dictionary = player.use_item(it)
		if lent:
			var back := false
			for j in player.inventory.items.size():
				if is_same(player.inventory.items[j], it):
					player.inventory.items.remove_at(j)
					back = true
					break
			if back:
				(from as Array).insert(mini(k, (from as Array).size()), it)
		if r.get("used", false):
			if not is_carried(it) and _list_of(it) == null:
				select_item(null)
			_say(str(r.get("message", "")))
			_after_change()


## Modern inventory clicks (not original; Settings.original_quick_move, "ITEM CLICKS", turns them off). The original's
## mouse: either button selects and drags, a double-click of either button uses (0x50036 / 0x501B4), equipping is only
## a drop on the portrait.
static func modern_clicks() -> bool:
	return not Settings.original_quick_move()


## Quick move, the modern double-click. A right-column item (a chest, a sack, a floor pile or a bag opened there) goes
## into the left column's list (the pack, or the bag open there). A pack item that can be worn or wielded is equipped
## (as a drop on the portrait); a weapon while one is in hand becomes the alternate instead (as a drop on that slot,
## the old alternate stays in the pack); a worn one on the portrait or its slots comes off into the pack. Any other pack item
## with a use is used; one with no use goes into the open container on the right (nothing happens with nothing open,
## no discard to the floor). Moves go through _move, so a drop's rules hold: the weight check into a carried place, the
## potion and arrow merges, a container never into itself, the coffer. True if the double-click was taken here.
func quick_move(it: Dictionary, h: int) -> bool:
	if not modern_clicks():
		return false
	var right_open: bool = _has_container or not _stack[1].is_empty()
	if h >= 6 and h <= 9:
		if not right_open and not _floor:
			return false
		_move(it, 0, null)
	elif h == 12:
		if not player.inventory.is_worn(it) and not is_same(player.inventory.alternate, it):
			return false
		var was_ready: bool = is_same(player.inventory.weapon, it)
		player.inventory.unequip(it)
		if was_ready and player.has_method("sync_weapon"):
			player.sync_weapon()   # bare hands, as when a drag lifts it (0x4FF88)
		_after_change()
	elif h >= 1 and h <= 4:
		if Items.is_weapon(it) and player.inventory.weapon != null:
			drop_on_strip(it, ALT_SLOT + HOTSPOT / 2.0)   # a second weapon goes to the alternate slot
		elif wearable(it):
			drop_on_portrait(it)
		elif has_use(it) or not right_open:
			return false
		else:
			_move(it, 1, col_bag(1))
	else:
		return false
	select_item(null)   # as after a drop: nothing selected
	_refresh()
	return true


## Can the item go on the body (equip's kinds, 0x52A00): weapons, armour, clothes and arrows.
static func wearable(it: Dictionary) -> bool:
	var t := int(it.get("type", -1))
	return Items.is_weapon(it) or t in Items.ARMOUR_SLOTS or t == Items.CLOTHES or t == Items.ARROWS


## Does a double-click do anything with the item in the original (0x501B4)? Books and scrolls (21, 32), potions with a
## kind, magic items with a use spell; weapons, armour and plain items do nothing.
static func has_use(it: Dictionary) -> bool:
	var t := int(it.get("type", -1))
	if t == 21 or t == 32:
		return true
	if t == POTION:
		return int(it.get("potion", 0)) != 0
	return MagicItems.is_magic(it) and int(it["magic"].get("spells", [-1, -1])[1]) >= 0


## After anything moved or was put on: the ready weapon follows the inventory, the doll and lists redraw.
func _after_change() -> void:
	if player.has_method("sync_weapon"):
		player.sync_weapon()
	var ns := _net()
	if ns != null:
		ns.sync_world()   # picks (the host's), drops and moves go to the others
	_refresh()


## net_shared.gd in a network game, else null.
func _net() -> Node:
	return get_tree().get_first_node_in_group("net_shared") if is_inside_tree() else null


## A client asks the host for a world item it wants carried; true when asked (the caller stops there).
func _net_ask(it: Dictionary) -> bool:
	var ns := _net()
	if ns == null or not ns.started or ns.is_host() or is_carried(it):
		return false
	if not player.inventory.fits(it):
		_say(HEAVY_MSG)
		return true
	return ns.request_pick(it)


func _place_held_view() -> void:
	if held_view != null:
		held_view.position = mouse_at - HELD_BOX / 2.0   # always centred on the cursor


## Click-type hotspots (fired on release): the scroll bars (upper half up one row, lower half down, 0x4FC5A / 0x4FD3F),
## Exit, the filter tabs, help.
func _click_hotspot(h: int, at: Vector2, right := false) -> void:
	match h:
		10, 11:
			scroll_bar(h - 10, at.y)
		13:
			close()
		21:
			help.show_topic(HELP_TOPIC, 1, player)   # code (hotspot 21 of 0xEFB5C, 0x54DF4)
		_:
			if h >= 15 and h <= 20:
				click_tab(h - 15, right)


## A scroll bar click (0x4FC5A left, 0x4FD3F right): y < 240 up one row, y > 240 down one (while more than 4 rows remain).
func scroll_bar(col: int, y: float) -> void:
	var n: int = (left_items() if col == 0 else right_items()).size()
	if y < 240.0 and scroll[col] > 0:
		scroll[col] -= 1
	elif y > 240.0 and n - 4 > scroll[col]:
		scroll[col] += 1
	_refresh()


func _unhandled_input(e: InputEvent) -> void:
	if not visible:
		return
	if e is InputEventKey and e.pressed and ((e as InputEventKey).keycode == KEY_ESCAPE or Bindings.key_bound("inventory", (e as InputEventKey).keycode)):
		close()
		get_viewport().set_input_as_handled()
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var kc := (e as InputEventKey).keycode
		var hk := Bindings.hot_key_index(e as InputEventKey)   # F1-F8 (and 1-8 with HOT KEYS modern)
		if hk >= 0:
			get_viewport().set_input_as_handled()   # code (0x422E9): never a cast while the inventory is open
			bind_key(hk)
			return
		var step: int = {KEY_UP: -1, KEY_DOWN: 1, KEY_PAGEUP: -4, KEY_PAGEDOWN: 4}.get(kc, 0)
		if step != 0:   # code (0x4E720-0x4E795): the left list only
			get_viewport().set_input_as_handled()
			scroll_keys(step)
			return
	if e is InputEventMouseMotion:
		motion(to_layout((e as InputEventMouseMotion).position))
		return
	if not (e is InputEventMouseButton):
		return
	var mb := e as InputEventMouseButton
	var at := to_layout(mb.position)
	get_viewport().set_input_as_handled()
	if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		if mb.pressed:   # port: the wheel scrolls the list under the cursor
			var col := 0 if at.x < COL_X[1] else 1
			var n: int = (left_items() if col == 0 else right_items()).size()
			scroll[col] = clampi(scroll[col] + (1 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1), 0, maxi(n - 4, 0))
			_refresh()
		return
	if not (mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]):
		return
	if mb.pressed:
		press(at, -1, mb.button_index == MOUSE_BUTTON_RIGHT)
	else:
		var h := click_hotspot_at(at)
		if held == null and h >= 15 and h <= 20 and h == _press_hotspot:
			_button_down = false
			_press_hotspot = -1
			click_tab(h - 15, mb.button_index == MOUSE_BUTTON_RIGHT, _press_dbl)   # code (0x54CC5): the right button solos
			return
		release(at, mb.button_index == MOUSE_BUTTON_RIGHT)


## Up/Down one row, PgUp/PgDn four, on the left list (0x4FCC6).
func scroll_keys(step: int) -> void:
	var n: int = left_items().size()
	scroll[0] = clampi(scroll[0] + step, 0, maxi(n - 4, 0))
	_refresh()


# --- tooltips (drag_report section 6; the menus' timer 0x12570): after the cursor rests more than 18 BIOS ticks
# within 4 px with no button down. The slot and portrait handlers run on idle frames and reset the timer (0x122CA), so
# those hotspots (0-9, 12) never show theirs; the armour column's shows only where it sticks out of the portrait.
const TICK_MS := 54.925
const TOOLTIP_TICKS := 18
const NO_TOOLTIP := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12]
var tooltip := ""
var tooltip_at := Vector2.ZERO
var _tip_node := Node2D.new()
var _still_ms := 0.0
var _anchor := Vector2(-100, -100)
var _tip_hover := -1
var _last_tip := -1


func hide_tooltip() -> void:
	if tooltip != "":
		tooltip = ""
		_tip_node.queue_redraw()
	_still_ms = 0.0


func _hover(at: Vector2) -> void:
	if absf(at.x - _anchor.x) >= 4.0 or absf(at.y - _anchor.y) >= 4.0:
		_anchor = at
		hide_tooltip()


func advance_tooltip(ms: float) -> void:
	var h := hotspot_at(mouse_at)
	if h != _tip_hover:
		_tip_hover = h
		_still_ms = 0.0
		if h != _last_tip:
			_last_tip = -1
	if tooltip != "" or _button_down or held != null or h < 0 or h in NO_TOOLTIP or h == _last_tip:
		if tooltip == "":
			_still_ms = 0.0
		return
	var text := str(hotspots()[h].get("tooltip", ""))
	if text == "":
		return
	_still_ms += ms
	if _still_ms > TOOLTIP_TICKS * TICK_MS:
		tooltip = text
		tooltip_at = mouse_at
		_last_tip = h
		_tip_node.queue_redraw()


## The tooltip box (0x126B5): width text + 8, height 20, at (x, y + 14), pushed in to x + w <= 630 and y = 450 near the
## bottom; a shadow at (+8, +8), the grey box with its light and dark edges, font 3 at (+6, +6) then font 1 at (+4, +4).
func tooltip_rect() -> Rect2:
	var f1: RefCounted = BsFont.load_font(1)
	var w := (float(f1.measure(tooltip)) if f1 else tooltip.length() * 8.0) + 8.0
	var x := tooltip_at.x
	var y := tooltip_at.y + 14.0
	if x + w > 631.0:
		x = 630.0 - w
	if y + 20.0 > 471.0:
		y = 450.0
	return Rect2(x, y, w, 20)


func _draw_tip() -> void:
	if tooltip == "" or not visible:
		return
	var r := tooltip_rect()
	_tip_node.draw_rect(Rect2(r.position + Vector2(8, 8), r.size), Color(0, 0, 0, 0.4))
	_tip_node.draw_rect(r, MessageLine.BOX)
	_tip_node.draw_rect(Rect2(r.position, Vector2(r.size.x, 1)), MessageLine.BOX_LIGHT)
	_tip_node.draw_rect(Rect2(r.position, Vector2(1, r.size.y)), MessageLine.BOX_LIGHT)
	_tip_node.draw_rect(Rect2(r.position + Vector2(0, r.size.y - 1), Vector2(r.size.x, 1)), MessageLine.BOX_DARK)
	_tip_node.draw_rect(Rect2(r.position + Vector2(r.size.x - 1, 0), Vector2(1, r.size.y)), MessageLine.BOX_DARK)
	var f1: RefCounted = BsFont.load_font(1)
	var f3: RefCounted = BsFont.load_font(3)
	if f1 and f3:
		f3.draw(_tip_node, r.position + Vector2(6, 6), tooltip)
		f1.draw(_tip_node, r.position + Vector2(4, 4), tooltip)


func _refresh() -> void:
	if player == null or player.inventory == null:
		return
	if _floor:
		container = _floor_list()
	if player.has_method("worn_refresh"):
		player.worn_refresh()   # the game is paused here: what came off or went on counts at once
	if player.get("stats") is Dictionary:
		update_body(player.stats, player.inventory)
	var lists := [left_items(), right_items()]
	for col in 2:
		for row in 4:
			var i: int = scroll[col] + row
			var l: Label = _labels[col][row]
			var v: Node = _views[col][row]
			l.text = ""
			if i < lists[col].size():
				var it: Dictionary = lists[col][i]
				if not v.show_item(it):
					l.text = label_for(it)[0]   # no model: the name stands in
			else:
				v.show_item(null)
			v.set_active(visible)
	for i in 6:
		_armour_labels[i].text = armour_text(i)
	var h2h: int = int(player.stats.get("skills", {}).get(16, 0)) / 7
	_h2h.text = "%d-%d" % [h2h + 2, h2h + 4]   # code: Hand to hand damage = H2H/7 + 2 to + 4
	var alt: Variant = player.inventory.alternate
	_alt.text = str(alt["name"]) if alt != null and not alt_view.show_item(alt) else ""
	if alt == null:
		alt_view.show_item(null)
	var arrows: Variant = player.inventory.worn.get(Items.ARROWS)
	_arrows.text = str(arrows["name"]) if arrows != null and not arrows_view.show_item(arrows) else ""
	if arrows == null:
		arrows_view.show_item(null)
	alt_view.set_active(visible)
	arrows_view.set_active(visible)
	_overlay.queue_redraw()   # the text spots (_label) are drawn there
	for col in 2:
		var bag: Variant = col_bag(col)
		if bag == null and col == 1 and int(_holder.get("type", -1)) >= 0:
			bag = {"type": int(_holder["type"])}   # code (0x4EC6B): a container opened from the world shows in slot 5
		top_views[col].show_item(bag)
		top_views[col].set_active(visible and bag != null)
	held_view.set_active(visible and held != null)
	# code (0x4E7A4): while anything is held, a ready bow with no worn arrows is put away (the alternate comes up)
	if held != null and player.inventory.weapon != null and Missile.is_bow(int(player.inventory.weapon["type"])) \
			and not player.inventory.worn.has(Items.ARROWS):
		Missile.swap_out_bow(player, player.inventory)
	var lit := lit_tabs()
	for i in _tab_sprites.size():
		_tab_sprites[i].visible = lit[i]
	var dims := arrow_dims()
	for i in _dim_sprites.size():
		_dim_sprites[i].visible = i < dims.size() and dims[i]
	_overlay.queue_redraw()


# --- the dressed portrait (paper_doll.gd): the composite blitted at (10,10) (0x4EB6E), under the slot models; rebuilt
# when the face, the worn items or Childguard change, so a drop changes the art in the same frame (0x56CD6 / 0x56C8B)
const Portrait := preload("res://scripts/portrait.gd")
const PaperDoll := preload("res://scripts/paper_doll.gd")
var body := Sprite2D.new()
var doll: Dictionary = {}               # the current composite (PaperDoll.compose)
var _body_sig: Array = []


func update_body(st: Dictionary, inv: RefCounted = null) -> void:
	if not st.has("face"):
		return
	var sig := PaperDoll.signature(st, inv)
	if sig == _body_sig:
		return
	_body_sig = sig
	doll = PaperDoll.for_character(st, inv)
	var img: Image = doll.get("image")
	body.position = Vector2(PaperDoll.BLIT_INVENTORY)
	body.texture = ImageTexture.create_from_image(img) if img != null else null
