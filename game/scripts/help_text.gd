extends RefCounted
## The help pages' modern text (port: help on by default, its words matching the controls and settings of the modern
## game). HELPnn.BSI has the original's text painted in, with the original's keys and the 1997 screens. In modern help
## (Settings.help_pages_original false: not every switch original) the scrolls listed in BLOCKS are re-lettered: the
## painted text inside the block's box is healed out from the parchment around it, and the port's text is lettered in,
## word-wrapped to the box, in the art's own letters (help_keys.gd's FONT0006 fitted to the art's rows) and colours
## (blue keywords, black text, red headings). Scrolls not listed keep the painted text. Every BLOCKS text below is port
## text, in the port's own words: the comment above each says what it adds to or changes from the original's page. The
## boxes lie inside the scroll's parchment (tests: help_text_fit_tests), and each text must fit its box with the art's
## line pitch, so nothing reaches the torn edges (the original's own HELP10 and HELP22 run out of room: modern finishes
## their sentences).
##
## Markup: *blue*, ^red^, \n a new line, a blank line between paragraphs.
## {action} the bound key, blue ("E" quoted when one letter, as the art writes "A"); {%action} "Left-click" for a
## mouse button, else "Press" + the key; {-action} the same in lower case ("left-click", "press E"); {keys} the four
## movement keys ("arrow keys", "WASD keys"). [?cond]...[/?] shown only when cond holds: an action name (bound),
## opt:name (Settings.name() true), and either with ! in front for the reverse. Not nested.

const HelpKeys := preload("res://scripts/help_keys.gd")
const Bindings := preload("res://scripts/bindings.gd")
const Settings := preload("res://scripts/settings.gd")

const BLUE := Color8(0, 0, 131)
const BLACK := Color8(16, 16, 8)
const RED := Color8(106, 0, 0)
const PITCH := 14          # the art's line pitch (HELP11: caps tops 21, 35, 49)
const GLYPH_ROWS := 10     # a line's rows from its caps top (descenders included)
const WORD_GAP := 4        # blank columns between words (the art's)

## [page, box (caps top of the first line = box.y; every letter within the box), text, valign ("top"/"middle"),
## optional: rects where every text pixel is healed even in the edge's shade (an original line run into the edge)].
## All of it is port wording, written for the port (the original's meaning and tone, not its sentences).
const BLOCKS := [
	# HELP10 (New Class): the original's left scroll stops mid-sentence. Port words, the four steps whole.
	[10, Rect2i(17, 29, 119, 384), "1. Pick your *Primary*, *Major*, and *Minor* skills. [Click a scroll, choose a skill from the list, then confirm it.]\n\n2. Set your *Wounds* and *Attribute* scores. [Use the metallic arrows by each score. A left-click changes it by one, a right-click by ten.]\n\n3. Choose spells, equipment, magic items, and advantages and disadvantages for your character.\n\n4. Name your new class at the top left, then click \"*Save*.\"", "top", [Rect2i(18, 17, 72, 11)]],
	# HELP11 (play view 1): the "+" cursor with the player's keys and CURSOR TOGGLE (port).
	[11, Rect2i(59, 18, 521, 74), "Hold {cursor} for the \"+\" cursor[?cursor_toggle], or tap {cursor_toggle} to switch it on and off[/?]. With it you can touch, take, use, or examine things in the world precisely. You can't move or look around while it is up.\nPress \"*Esc*\" for the *Options Bar*.\n\nThe *Command Bar* [under the view]: rest the cursor on any part of it for its label and help.", "top"],
	# HELP11: the bound FULL SCREEN key.
	[11, Rect2i(504, 150, 124, 180), "The compass on the right shows which way you face and move. Press {fullscreen} to switch between *Command Bar View* and *Full Screen View*.\n\nClick the compass to see your hotkeys.", "middle"],
	# HELP12 (play view 2): the player's movement keys and mouse buttons. Port additions: HOLSTER, SPRINT.
	[12, Rect2i(20, 55, 120, 334), "In the *View-Based* scheme, the {keys} move you and the mouse turns your view.\n\n{%select} to talk to a creature, cast a readied spell, or touch, take, use, or examine whatever is in the center of the view.\n\n{%swing_weapon} and move the mouse to swing a drawn weapon. [{%switch_weapon} to draw one. {%inventory} to equip one.][?holster] {%holster} to put it away or draw it again.[/?]", "middle"],
	[12, Rect2i(504, 56, 120, 334), "Press {forwards} to step forward and {backwards} to step back.\n\nPress {left} and {right} to side-step.[?sprint] Hold {sprint} to sprint.[/?]\n\nMove the *mouse* to look around.\n\nPress {char_sheet} to see your character's attributes and skills.\n\nPress {inventory} to equip armor and weapons and look through your pack. [Put on armor and ready a weapon straight away, if you have them, or regret it.]", "middle"],
	# HELP13 (play view 3): the player's keys. Port: OPTIONS on the bar, number-row spell keys (HOT KEYS), modern
	# JUMP CHARGE (no cancel), QUICK SAVE / QUICK LOAD when set.
	[13, Rect2i(22, 58, 118, 330), "Press {automap} for the automap. It shows where you are.\n\nPress {spellbook} for your spellbook, where you set spell hotkeys. [If you have spells, do this first. Hotkeys make quick casting easy.]\n\nPress *Esc* for the Options Bar [Load, Save, Controls, Options, Sound, and Music].[?quick_save] Press {quick_save} to quick save.[/?][?quick_load] Press {quick_load} to quick load.[/?]\n\nHold {jump} to aim a jump with the Jump cursor, and let go to leap.[?opt:original_jump_charge] Keep holding until the cursor goes to call the jump off.[/?]", "middle"],
	[13, Rect2i(504, 59, 121, 330), "To ready a spell, pick it in your spellbook [{spellbook}] or press its hotkey [F1-F8[?!opt:original_hot_keys] or 1-8[/?]].\n\nTo duck, press {special_moves} and pull the *mouse* back.\n\nTo ram, press {special_moves} and push the *mouse* *forward*.", "middle"],
	# HELP14 (play view 4): looting with the player's keys and CURSOR TOGGLE (port).
	[14, Rect2i(17, 22, 122, 163), "*Gathering Loot*: a fallen opponent may leave a sack. To search it, either:\n\n*1.* look down at it [with the *mouse* in View-Based mode, or the {look_up} and {look_down} keys in Cursor-Based mode] and {-select},", "top"],
	[14, Rect2i(504, 56, 121, 227), "or *2.* hold {cursor}[?cursor_toggle] or tap {cursor_toggle}[/?], put the cursor on the sack, and {-select}. What's inside shows in the *Inventory Screen*. This works on anything close by: open a chest, pick up a weapon from the floor, or lift a rug to look for a trap door.", "middle"],
	# HELP17 (inventory): ITEM CLICKS (port, modern: double-click equips or takes, right-click uses); the bound
	# LANTERN and SWITCH WEAPON keys.
	[17, Rect2i(18, 150, 124, 247), "To *equip* an item, drag it onto the character portrait[?!opt:original_quick_move] or double-click it[/?].\nTo *unequip* it, drag it to the Pack Item slots [left column].\nTo *discard* it, drag it to the Found Item slots.\nTo *use* a potion or a spell-casting item, [?!opt:original_quick_move]right-click it.[/?][?opt:original_quick_move]double-click it.[/?]\nItems that raise skills or attributes work while equipped.\nA bow or crossbow needs arrows equipped in the slot at the lower left.", "middle", [Rect2i(18, 136, 128, 13)]],
	[17, Rect2i(206, 386, 238, 38), "Press {lantern} to light or put out your *lantern*.\n*Secondary Weapon Slot*: in play, press {switch_weapon} to swap your *Primary Weapon* and *Secondary Weapon*.", "top"],
	# HELP19 (spellbook): the number-row spell keys (HOT KEYS, port).
	[19, Rect2i(18, 57, 122, 332), "This is the *Spellbook*. Rest the cursor on any part for its label and help.\n*Left Scroll*: your spells and their spell point costs. The *blue* bar marks the selected spell. Move it with the arrow keys or the mouse.\n*Assign a Hotkey*: press F1-F8[?!opt:original_hot_keys] or 1-8[/?]. [The key shows on the right. In play, a hotkey readies its spell at once.]\n*Icon button*: pick an icon to show while the spell is active. [Optional]\n*Delivery button*: who the spell reaches: 1. you only, 2. a target you touch, 3. one creature at range, 4. an area around you, or 5. an area at range.", "top", [Rect2i(18, 46, 122, 10)]],
	[19, Rect2i(506, 86, 119, 300), "*Detonation button*: when the spell goes off: on hitting 1. any surface, 2. any organic surface, or 3. any creature that walks into its delayed area.\n*Damage Type button*: the spell's element: fire, frost, shock, poison, or magica.\n*Cost*, *Duration*, and *Magnitude*: the spell's current values, shown for reference only. They can't be changed here.", "top", [Rect2i(614, 155, 17, 17)]],
	# HELP20 (options bar): SCREEN SIZE is OPTIONS now (all settings), no CD music, DROP TO DOS goes to the desktop.
	[20, Rect2i(22, 250, 120, 150), "*Sound*: the volume of sound effects.\n*Music*: the volume of the music.\n*Options*: every game setting, screen size and help included.", "middle"],
	[20, Rect2i(504, 250, 121, 150), "*Controls*: see and change the game's keys.\n*End Game*: leave this game and start again with a new character.\n*Drop to DOS*: quit to the desktop.", "middle"],
	# HELP21 (controls): DEFAULT is the original's keys, the WASD pill the port's set; the port's TOGGLE, HOLSTER and
	# SPRINT slots; the View-Based keys as bound.
	[21, Rect2i(20, 58, 120, 330), "This is the *Controls Screen*. Rest the cursor on any part for its label and help. To change a key or mouse button, click its slot, then press the new key or button. \"*Default*\" brings back the original controls, \"*WASD*\" the modern set.\n\n*Toggle*, *Holster*, and *Sprint* are new: tap Toggle for the \"+\" cursor, tap Holster to put your weapon away, hold Sprint to run.", "top", [Rect2i(18, 46, 122, 11)]],
	[21, Rect2i(506, 56, 119, 334), "^View-Based and Cursor-Based Movement^\n*View-Based* [Default]: the {keys} move you and the mouse looks around.\n*Cursor-Based* [Alternative]: you face and move with a cursor. Over the view it shows as an arrow or an \"X\". Click once on an arrow to move that way. Click once on the \"X\" to touch, take, use, or examine things, talk to a creature, or aim a readied spell.", "top"],
	# HELP22 (conversation): the original's top-right scroll stops mid-sentence. Port words, finished.
	[22, Rect2i(500, 30, 126, 159), "Your replies are listed on the right. Click one to answer. You can't leave until you have picked a reply. [If there are none, click \"*Exit*\" to go back to the game.]", "middle"],
]

const MOUSE_NAMES := {-1: "Left-click", -2: "Right-click", -4: "Middle-click"}
const KEY_WORDS := {"SPCBAR": "Space", "LSHIFT": "Left Shift", "RSHIFT": "Right Shift", "CTRL": "Ctrl", "ALT": "Alt",
	"ENTER": "Enter", "TAB": "Tab", "ESC": "Esc", "UP": "Up-arrow", "DOWN": "Down-arrow", "LEFT": "Left-arrow",
	"RIGHT": "Right-arrow", "INS": "Insert", "DEL": "Delete", "HOME": "Home", "END": "End", "PG UP": "Page Up",
	"PGUP": "Page Up", "PG DN": "Page Down", "PGDN": "Page Down", "BKSPC": "Backspace", "CAPS": "Caps Lock"}

static var _cache := {}   # page -> [signature, Image]


static func blocks_for(page: int) -> Array:
	return BLOCKS.filter(func(b: Array) -> bool: return int(b[0]) == page)


## The code bound to an action (one of the 26, or a port action; 0 = unbound).
static func code_of(action: String, ctrl: Dictionary) -> int:
	var i := Bindings.ACTIONS.find(action)
	if i >= 0:
		var keys: Array = ctrl.get("keys", [])
		return int(keys[i]) if i < keys.size() else 0
	i = Bindings.PORT_ACTIONS.find(action)
	var port: Array = ctrl.get("port_keys", [])
	return int(port[i]) if i >= 0 and i < port.size() else 0


## A key's name as the help's prose says it ("Space", "Left Shift", "Left-click", "E").
static func key_word(code: int) -> String:
	if MOUSE_NAMES.has(code):
		return MOUSE_NAMES[code]
	var n := Bindings.key_name(code)
	if KEY_WORDS.has(n):
		return KEY_WORDS[n]
	return n if n.length() <= 3 else n.capitalize()


static func _key_markup(code: int) -> String:
	var w := key_word(code)
	return ("\"*%s*\"" % w) if w.length() == 1 else ("*%s*" % w)


static func _cond(c: String, ctrl: Dictionary) -> bool:
	var neg := c.begins_with("!")
	if neg:
		c = c.substr(1)
	var v := false
	if c.begins_with("opt:"):
		v = bool(Callable(Settings, c.substr(4)).call())
	else:
		v = code_of(c, ctrl) != 0
	return v != neg


## The text with the conditions and keys filled in (still with * and ^ marks).
static func expand(text: String, ctrl: Dictionary) -> String:
	var out := ""
	var i := 0
	while i < text.length():
		var at := text.find("[?", i)
		if at < 0:
			out += text.substr(i)
			break
		out += text.substr(i, at - i)
		var close := text.find("]", at)
		var stop := text.find("[/?]", close)
		var body := text.substr(close + 1, stop - close - 1)
		if _cond(text.substr(at + 2, close - at - 2), ctrl):
			out += body
		i = stop + 4
	var re := RegEx.create_from_string("\\{([%-]?)([a-z_]+)\\}")
	var res := ""
	var last := 0
	for m: RegExMatch in re.search_all(out):
		res += out.substr(last, m.get_start() - last)
		last = m.get_end()
		var mode := m.get_string(1)
		var action := m.get_string(2)
		if action == "keys":
			res += move_keys_word(ctrl)
			continue
		var code := code_of(action, ctrl)
		if mode == "":
			res += _key_markup(code)
		elif MOUSE_NAMES.has(code):
			var w: String = MOUSE_NAMES[code]
			res += "*%s*" % (w.to_lower() if mode == "-" else w)
		else:
			res += ("press " if mode == "-" else "Press ") + _key_markup(code)
	return res + out.substr(last)


## The four movement keys together: "arrow keys", "WASD keys" (the keys blue), or "W/A/S/D keys" for longer names.
static func move_keys_word(ctrl: Dictionary) -> String:
	var names := []
	for a: String in ["forwards", "left", "backwards", "right"]:
		names.append(Bindings.key_name(code_of(a, ctrl)))
	if names == ["UP", "LEFT", "DOWN", "RIGHT"]:
		return "arrow keys"   # black, as the art writes it
	var short := names.all(func(n: String) -> bool: return n.length() == 1)
	return "*%s* keys" % ("".join(names) if short else "/".join(names))


## Words of runs: [[ [text, colour], ... ], ...] per line break; "" marks a blank line. A line break = one Array.
static func _paragraphs(marked: String) -> Array:
	var lines := []
	for raw: String in marked.split("\n"):
		var words := []
		var col := BLACK
		var cur := []   # runs of the current word
		var buf := ""
		for ch: String in raw:
			if ch == "*" or ch == "^":
				if buf != "":
					cur.append([buf, col])
					buf = ""
				var c2 := BLUE if ch == "*" else RED
				col = BLACK if col == c2 else c2
			elif ch == " ":
				if buf != "":
					cur.append([buf, col])
					buf = ""
				if not cur.is_empty():
					words.append(cur)
					cur = []
			else:
				buf += ch
		if buf != "":
			cur.append([buf, col])
		if not cur.is_empty():
			words.append(cur)
		lines.append(words)
	return lines


static var _font: RefCounted = null
static var _atlas: Image = null


static func _glyphs() -> bool:
	if _font == null:
		_font = load("res://scripts/bs_font.gd").load_font(HelpKeys.FONT)
		if _font != null:
			_atlas = _font.texture.get_image()
	return _font != null


## A glyph's inked columns; the hyphen 3 wide, as the art letters it ("equipped-and-armed"; the font's is a dash).
static func _cols(r: Rect2, ch: String) -> Vector2i:
	var cols := HelpKeys._ink_cols(_atlas, r)
	if ch == "-":
		cols.y = mini(cols.y, cols.x + 2)
	return cols


## A run's width in columns (HelpKeys.draw_text's advance: ink + 1 blank column per letter).
static func run_width(s: String) -> int:
	if not _glyphs() or s == "":
		return 0
	var w := 0
	for ch: String in s:
		var g: Variant = _font.glyphs.get(ch.unicode_at(0))
		if g == null:
			w += HelpKeys.SPACE
			continue
		var cols := _cols(g, ch)
		w += cols.y - cols.x + 2
	return w - 1


static func word_width(word: Array) -> int:
	var w := 0
	for r: Array in word:
		w += run_width(str(r[0])) + 1
	return w - 1


## The block's lines: [[x offset, word], ...] per line, wrapped to the box's width. Also the widest line.
static func wrap_text(marked: String, width: int) -> Dictionary:
	var out := []
	var widest := 0
	var too_wide := false
	for para: Array in _paragraphs(marked):
		var line := []
		var x := 0
		for word: Array in para:
			var w := word_width(word)
			too_wide = too_wide or w > width
			if not line.is_empty() and x + WORD_GAP + w > width:
				out.append(line)
				line = []
				x = 0
			if not line.is_empty():
				x += WORD_GAP
			line.append([x, word])
			x += w
			widest = maxi(widest, x)
		out.append(line)
	return {"lines": out, "widest": widest, "too_wide": too_wide}


## Height of n lines in rows.
static func height_of(n: int) -> int:
	return 0 if n <= 0 else (n - 1) * PITCH + GLYPH_ROWS


## Laid out: {"lines", "top" (caps top of line 1), "fits", "widest", "height"}.
static func layout(block: Array, ctrl: Dictionary) -> Dictionary:
	var box: Rect2i = block[1]
	var w := wrap_text(expand(str(block[2]), ctrl), box.size.x)
	var lines: Array = w["lines"]
	while not lines.is_empty() and (lines.back() as Array).is_empty():
		lines.pop_back()
	var h := height_of(lines.size())
	var top := box.position.y
	if str(block[3]) == "middle":
		top += maxi((box.size.y - h) / 2, 0)
	return {"lines": lines, "top": top, "fits": h <= box.size.y and not bool(w["too_wide"]) and int(w["widest"]) <= box.size.x,
		"widest": w["widest"], "height": h}


## Heal the painted text inside `r` out of the parchment (each text pixel takes the mean of the parchment around
## it, from the outside in). The torn edges' dark pixels stay (_near_edge), so `r` may reach past the box to take
## the original's lines that ran nearer the edge.
const HEAL_MARGIN := 12
static func heal(img: Image, r: Rect2i, force := false) -> void:
	r = r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var todo := {}
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var c := img.get_pixel(x, y)
			if _ink(c) or (force and HelpKeys.is_text(c)) or ((HelpKeys.is_text(c) or _mid(c)) and not _near_edge(img, x, y)):
				todo[Vector2i(x, y)] = true
	for _pass in 12:
		if todo.is_empty():
			break
		var done := {}
		for p: Vector2i in todo:
			var sum := Color(0, 0, 0, 0)
			var n := 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var q := p + Vector2i(dx, dy)
					if (dx == 0 and dy == 0) or todo.has(q) or q.x < 0 or q.y < 0 or q.x >= img.get_width() or q.y >= img.get_height():
						continue
					sum += img.get_pixel(q.x, q.y)
					n += 1
			if n >= 2:
				done[p] = sum / float(n)
		if done.is_empty():
			break
		for p: Vector2i in done:
			var c: Color = done[p]
			c.a = 1.0
			img.set_pixel(p.x, p.y, c)
			todo.erase(p)


## Parchment: light and yellow (the stone around the scrolls is dark and grey, the torn edges dark brown).
static func parchment(c: Color) -> bool:
	return c.r8 + c.g8 + c.b8 >= 180 and c.r8 - c.b8 >= 35


## A pixel of the scroll's torn edge or the stone, not a letter: the edges shade through many browns, while a letter
## on clean parchment has at most a few in-between pixels around it (its anti-aliasing, healed with it).
const EDGE_MIDS := 5


## The art's own letter colours, exactly (healed even beside an edge: the original's lines that ran into one).
static func _ink(c: Color) -> bool:
	var v := Color8(c.r8, c.g8, c.b8)
	return v == BLUE or v == BLACK or v == RED or v == Color8(0, 98, 0)


static func _mid(c: Color) -> bool:
	return not parchment(c) and not HelpKeys.is_text(c)


static func _near_edge(img: Image, x: int, y: int) -> bool:
	var n := 0
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var qx := x + dx
			var qy := y + dy
			if qx < 0 or qy < 0 or qx >= img.get_width() or qy >= img.get_height() or _mid(img.get_pixel(qx, qy)):
				n += 1
	return n >= EDGE_MIDS


## Draw a run with its caps top at `top` (HelpKeys.draw_text's letters, any colour). Returns the width drawn.
static func draw_run(img: Image, x: int, top: int, s: String, col: Color) -> int:
	if not _glyphs():
		return 0
	var x0 := x
	for ch: String in s:
		var g: Variant = _font.glyphs.get(ch.unicode_at(0))
		if g == null:
			x += HelpKeys.SPACE
			continue
		var r: Rect2 = g
		var mode := HelpKeys._mode(_atlas, r, ch)
		var cols := _cols(r, ch)
		for gy in int(r.size.y):
			for gx in range(cols.x, cols.y + 1):
				if _atlas.get_pixel(int(r.position.x) + gx, int(r.position.y) + gy).a <= 0.0:
					continue
				for ty: int in HelpKeys._rows_for(gy, mode):
					var px := x + gx - cols.x
					var py := top + ty
					if px >= 0 and px < img.get_width() and py >= 0 and py < img.get_height():
						img.set_pixel(px, py, col)
		x += cols.y - cols.x + 2
	return x - x0 - 1


## The page's art with the modern text lettered in (a copy), or `img` itself when the page has no modern block.
static func patch(img: Image, page: int, ctrl: Dictionary) -> Image:
	var blocks := blocks_for(page)
	if blocks.is_empty():
		return img
	var sig := ""
	var lays := []
	for b: Array in blocks:
		var l := layout(b, ctrl)
		lays.append(l)
		sig += expand(str(b[2]), ctrl) + "|"
	if _cache.has(page) and _cache[page][0] == sig:
		return _cache[page][1]
	var out := img.duplicate() as Image
	out.convert(Image.FORMAT_RGBA8)
	for i in blocks.size():
		var box: Rect2i = blocks[i][1]
		heal(out, box.grow(HEAL_MARGIN))
		if (blocks[i] as Array).size() > 4:
			for r: Rect2i in blocks[i][4]:
				heal(out, r, true)
		var l: Dictionary = lays[i]
		var top := int(l["top"])
		for line: Array in l["lines"]:
			for item: Array in line:
				var x := box.position.x + int(item[0])
				for run: Array in item[1]:
					x += draw_run(out, x, top, str(run[0]), run[1]) + 1
			top += PITCH
	_cache[page] = [sig, out]
	return out
