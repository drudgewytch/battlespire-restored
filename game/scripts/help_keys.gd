extends RefCounted
## The help pages' key names (port, the modern default; Settings.original_help_keys shows the art as it is).
## HELPnn.BSI is painted art with the original's default keys baked in ("Enter", F12, the arrows ...). Where a page
## names a key the player has rebound, the name is painted over with the bound key, as CONTROLS names it, in the
## pages' own lettering: the blue keywords (0, 0, 131) and black text (16, 16, 8) of the art, drawn with FONT0006's
## glyphs (the same 5-px-wide letters; the art's capitals are 8 rows, the font's 7, so one row is doubled). The old
## word's pixels are filled from the parchment just above and below the line, and the rest of the line moves up
## or along to close or open the gap. Keys the original reserves (Esc, F1-F8) and Enter in a text field (HELP05,
## HELP15) are not bindings and stay. With CURSOR TOGGLE bound, HELP11's "+" cursor paragraph gains a line.

const Bindings := preload("res://scripts/bindings.gd")

const BLUE := Color8(0, 0, 131)
const BLACK := Color8(16, 16, 8)
const LINE_ROWS := 9       # a text line: caps from its top row, descenders to row 8
const FONT := 6
const SPACE := 3           # the art's words are 4 blank columns apart (HELP11: Press "Enter" and): 1 + 3

## The template is what replaces it, %s = the key's name in blue, the rest in black.
const MENTIONS := [
	[11, 78, 108, 21, "cursor", "\"%s\""],          # HELP11: hold for the "+" cursor
	[11, 505, 528, 232, "fullscreen", "\"%s\""],    # toggles Command Bar View / Full Screen View
	[12, 38, 68, 104, "move_keys", "%s"],           # HELP12: the arrows keys to move (black in the art)
	[12, 525, 564, 80, "forwards", "%s"],           # up-arrow to step forward
	[12, 563, 616, 94, "backwards", "%s"],          # down-arrow
	[12, 525, 546, 136, "right", "%s"],             # right- and left-arrows to side-step
	[12, 571, 618, 136, "left", "%s"],
	[12, 533, 541, 220, "char_sheet", "%s"],        # F9
	[12, 533, 544, 276, "inventory", "%s"],         # F10
	[12, 93, 107, 314, "switch_weapon", "\"%s\""],  # "A" to arm a weapon
	[12, 120, 131, 328, "inventory", "%s"],         # F10
	[12, 22, 59, 160, "select", "%s"],              # Left-click
	[12, 22, 65, 272, "swing_weapon", "%s"],        # Right-click
	[13, 51, 60, 53, "automap", "%s"],              # HELP13: F11
	[13, 549, 566, 80, "spellbook", "[%s]"],        # [F12]
	[13, 51, 62, 109, "spellbook", "%s"],           # F12
	[13, 534, 550, 108, "spellbook", "%s.]"],       # F12.]
	[13, 590, 614, 136, "special_moves", "%s key"], # press the space / bar (over two lines): "the Q key"
	[13, 507, 520, 150, "special_moves", ""],
	[13, 588, 612, 192, "special_moves", "%s key"],
	[13, 507, 520, 206, "special_moves", ""],
	[13, 91, 102, 277, "jump", "%s"],               # Alt
	[13, 77, 88, 319, "jump", "%s"],
	[13, 70, 81, 333, "jump", "%s"],
	[14, 507, 540, 80, "cursor", "\"%s,\""],        # HELP14: press and hold "Enter,"
	[14, 17, 40, 133, "look_up", "%s"],             # Insert or Home keys
	[14, 57, 80, 133, "look_down", "%s"],
	[14, 17, 54, 161, "select", "%s,"],             # left-click
	[17, 402, 413, 389, "lantern", "\"%s\""],       # HELP17: the "L" hotkey
	[17, 429, 443, 402, "switch_weapon", "\"%s\""], # press "A"
]
## HELP11's second line (the "+" cursor paragraph ends there): CURSOR TOGGLE's line goes after it.
const TOGGLE_PAGE := 11
const TOGGLE_LINE := [40, 35]   # text from x 40, caps top row 35 (lines are 14 rows apart: 21, 35, 49)
const TOGGLE_TEXT := "Or tap \"%s\" to toggle it."


static func is_text(c: Color) -> bool:
	var r := c.r8
	var g := c.g8
	var b := c.b8
	return r + g + b < 110 or (b > r + 60 and b > g + 60)


## The key name the template takes for `action` when it differs from the original default the art shows, else "".
static func rebound_name(action: String, ctrl: Dictionary) -> String:
	if action == "move_keys":   # the four movement keys together: "WASD", or "W/A/S/D" for longer names
		var names := []
		var changed := false
		for a: String in ["forwards", "left", "backwards", "right"]:
			var n := rebound_name(a, ctrl)
			changed = changed or n != ""
			names.append(Bindings.key_name(int(ctrl["keys"][Bindings.ACTIONS.find(a)])))
		if not changed:
			return ""
		var short := names.all(func(n: String) -> bool: return n.length() == 1)
		return "".join(names) if short else "/".join(names)
	var i := Bindings.ACTIONS.find(action)
	var keys: Array = ctrl.get("keys", [])
	if i < 0 or i >= keys.size():
		return ""
	var orig: Array = Bindings.original_defaults()
	if int(keys[i]) == int(orig[i]):
		return ""
	return Bindings.key_name(int(keys[i]))


## The page's art with the player's keys painted in (a copy; `img` is left alone). Nothing to change: `img` itself.
## `skip`: help_text.gd blocks already re-lettered (their mentions and the toggle line are left alone).
static func patch(img: Image, page: int, ctrl: Dictionary, skip: Array = []) -> Image:
	var todo := []
	var in_skip := func(x: int, y: int) -> bool:
		for b: Array in skip:
			if (b[1] as Rect2i).grow(14).has_point(Vector2i(x, y)):   # the box and what help_text heals round it
				return true
		return false
	for m: Array in MENTIONS:
		if int(m[0]) == page and not in_skip.call(int(m[1]), int(m[3])):
			var name := rebound_name(str(m[4]), ctrl)
			if name != "":
				todo.append([m, name])
	var toggle := ""
	var port: Array = ctrl.get("port_keys", [])
	if page == TOGGLE_PAGE and not port.is_empty() and int(port[0]) != 0 and not in_skip.call(TOGGLE_LINE[0] + 20, TOGGLE_LINE[1]):   # the paragraph re-lettered: its own toggle line
		toggle = Bindings.key_name(int(port[0]))
	if todo.is_empty() and toggle == "":
		return img
	var out := img.duplicate() as Image
	out.convert(Image.FORMAT_RGBA8)
	todo.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0][1]) > int(b[0][1]))   # right to left on a line
	for t: Array in todo:
		var m: Array = t[0]
		var blue_len := 0 if str(m[4]) == "move_keys" else str(t[1]).length()   # black in the art, black here
		replace(out, int(m[1]), int(m[2]), int(m[3]), (str(m[5]) % t[1]) if str(m[5]) != "" else "", str(m[5]).find("%s"), blue_len)
	if toggle != "":
		var top: int = TOGGLE_LINE[1]
		var end := line_end(out, int(TOGGLE_LINE[0]), top)
		var text := TOGGLE_TEXT % toggle
		draw_text(out, end + 5, top, text, text.find("\"") + 1, toggle.length())
	return out


## The last text column of the line from x (letters and words at most 8 px apart).
static func line_end(img: Image, x: int, top: int) -> int:
	var end := x
	var gap := 0
	var w := img.get_width()
	while x < w - 1 and gap <= 8:
		x += 1
		if _col_has_text(img, x, top):
			end = x
			gap = 0
		else:
			gap += 1
	return end


static func _col_has_text(img: Image, x: int, top: int) -> bool:
	for y in range(top - 1, top + LINE_ROWS + 1):
		if y >= 0 and y < img.get_height() and is_text(img.get_pixel(x, y)):
			return true
	return false


## Replace the token x0..x1 on the line at `top` with `text` (the part from `blue_at`, `blue_len` letters, blue),
## moving the rest of the line by the difference in width.
static func replace(img: Image, x0: int, x1: int, top: int, text: String, blue_at: int, blue_len: int) -> void:
	var end := line_end(img, x1, top)
	var nxt := x1 + 1
	while nxt <= end and not _col_has_text(img, nxt, top):
		nxt += 1
	var rest := []   # [x - nxt, y, colour] of the text after the token
	if nxt <= end:
		for x in range(nxt, end + 1):
			for y in range(top - 1, top + LINE_ROWS + 1):
				var c := img.get_pixel(x, y)
				if is_text(c):
					rest.append([x - nxt, y, c])
	erase(img, x0, end, top)
	var w := draw_text(img, x0, top, text, blue_at, blue_len)
	var at := x0   # no new word: the rest closes up to where the token began
	if text != "":
		at = x0 + w + (nxt - x1 - 1)   # the same space as before
	for p: Array in rest:
		var x := at + int(p[0])
		if x >= 0 and x < img.get_width():
			img.set_pixel(x, int(p[1]), p[2])


## Fill the line's text pixels in columns x0..x1 from the parchment just above and below the line.
static func erase(img: Image, x0: int, x1: int, top: int) -> void:
	var y_up := maxi(top - 2, 0)
	var y_dn := mini(top + LINE_ROWS + 1, img.get_height() - 1)
	for x in range(maxi(x0, 0), mini(x1 + 1, img.get_width())):
		var c0 := img.get_pixel(x, y_up)
		var c1 := img.get_pixel(x, y_dn)
		for y in range(y_up + 1, y_dn):
			if is_text(img.get_pixel(x, y)):
				var c := c0.lerp(c1, float(y - y_up) / float(y_dn - y_up))
				c.a = 1.0
				img.set_pixel(x, y, c)


## Draw `text` with its caps top at `top` (FONT0006's glyphs, fitted to the art's rows: _mode); the
## letters blue_at .. blue_at + blue_len - 1 blue, the rest black. Returns the width drawn.
static func draw_text(img: Image, x: int, top: int, text: String, blue_at := 0, blue_len := 0) -> int:
	var f: RefCounted = load("res://scripts/bs_font.gd").load_font(FONT)
	if f == null or text == "":
		return 0
	var atlas: Image = f.texture.get_image()
	var x_start := x
	for i in text.length():
		var ch := text[i]
		if ch == " ":
			x += SPACE
			continue
		var g: Variant = f.glyphs.get(ch.unicode_at(0))
		if g == null:
			x += SPACE
			continue
		var r: Rect2 = g
		var col := BLUE if i >= blue_at and i < blue_at + blue_len else BLACK
		var mode := _mode(atlas, r, ch)
		var cols := _ink_cols(atlas, r)
		for gy in int(r.size.y):
			for gx in range(cols.x, cols.y + 1):
				if atlas.get_pixel(int(r.position.x) + gx, int(r.position.y) + gy).a <= 0.0:
					continue
				for ty: int in _rows_for(gy, mode):
					var px := x + gx - cols.x
					var py := top + ty
					if px >= 0 and px < img.get_width() and py >= 0 and py < img.get_height():
						img.set_pixel(px, py, col)
		x += cols.y - cols.x + 2
	return x - x_start - 1


## How a glyph's rows map onto the art's (measured on HELP11's "Press" and "Enter"): the art's capitals, digits and
## ascenders are 8 rows where the font's are 7 (one row doubled); its x-height letters are the font's 6 rows one
## row lower; quotes sit one row higher; full stops and commas stay.
## A glyph's inked columns (the art's letters are packed 1 column apart; some of the font's carry blank edges).
static func _ink_cols(atlas: Image, r: Rect2) -> Vector2i:
	var c0 := int(r.size.x)
	var c1 := -1
	for gx in int(r.size.x):
		for gy in int(r.size.y):
			if atlas.get_pixel(int(r.position.x) + gx, int(r.position.y) + gy).a > 0.0:
				c0 = mini(c0, gx)
				c1 = maxi(c1, gx)
				break
	return Vector2i(c0, c1) if c1 >= 0 else Vector2i(0, int(r.size.x) - 1)


static func _mode(atlas: Image, r: Rect2, ch: String) -> int:
	if ch in [".", ","]:
		return 0
	if ch in ["\"", "'"]:
		return -1
	for gx in int(r.size.x):
		if atlas.get_pixel(int(r.position.x) + gx, int(r.position.y)).a > 0.0:
			return 3 if ch == "V" else 2   # reaches the top row: stretched
	return 1


## The font's V forks over two rows and ends in a 3-row point, so doubling row 4 drew a 4-row stem, a Y; the art's V
## (HELP11 "View") forks over three rows with the same 3-row point, so the V doubles its fork's last row (row 3)
## instead (mode 3).
static func _rows_for(gy: int, mode: int) -> Array:
	match mode:
		2:
			if gy < 4:
				return [gy]
			if gy == 4:
				return [4, 5]
			return [gy + 1]
		3:
			if gy < 3:
				return [gy]
			if gy == 3:
				return [3, 4]
			return [gy + 1]
		1:
			return [gy + 1]
		-1:
			return [gy - 1]
	return [gy]
