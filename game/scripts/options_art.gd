extends RefCounted
## The MORE OPTIONS screen's art (options_screen.gd), built at run time from the player's own menu pictures
## (build/menus/ui) plus two files of the project's own (game/art/options). Nothing of the original
## is stored in the repo: every piece below is cut from the install when the screen first opens, then cached.
## - panel(): SCREEN00's own 6 px border (corners and edge strips, repeated) around the generated stone.
## - row_pill(): SCREEN00's RESOLUTION pill with its red value oval, the lettering healed out (each row of the
##   letters is interpolated between the stone either side, with the generated grey stone as fine detail), cut out
##   along its outline, and widened by repeating a plain stretch of its own stone and of the oval.
## - short_pill(): SCREEN00's DONE pill (as is for DONE; healed and widened or narrowed for the other pills).
## - arrow(): PLST00's steel scroll arrows, steel pixels only.
## - word(): text in the menu lettering: gold capitals cut from CONTROLS.BSI's own labels (every letter but Q and
##   Z, plus "."); anything else falls back to font 1 coloured like them.

const MenuScreen := preload("res://scripts/menu_screen.gd")
const BsFont := preload("res://scripts/bs_font.gd")

const STONE := "res://art/options/panel_stone.png"
const DETAIL := "res://art/options/pill_detail.png"
const BORDER := 6
const LABEL_H := 18          # a CONTROLS label row's lettering band (as the CONTROLS port art)
const LETTER_GAP := 1
const SPACE_W := 7

## SCREEN00 (345 x 189) pieces, in its own pixels.
const ROW_SRC := Rect2i(28, 19, 287, 40)          # the RESOLUTION pill, rows 19-58
const ROW_HEAL := [Rect2i(52, 27, 110, 23), Rect2i(197, 23, 61, 29)]   # RESOLUTION, ". LOW"
const ROW_EXT := [[65, 278], [62, 282], [59, 286], [59, 287], [54, 296], [50, 296], [46, 299], [43, 299], [41, 301],
	[39, 308], [37, 310], [35, 311], [34, 311], [33, 311], [33, 311], [32, 311], [31, 311], [30, 311], [29, 314],
	[28, 314], [28, 314], [28, 314], [28, 314], [28, 313], [29, 312], [29, 311], [29, 310], [32, 308], [36, 307],
	[37, 306], [37, 304], [39, 299], [42, 297], [43, 295], [47, 295], [48, 292], [56, 286], [62, 276], [68, 275],
	[74, 275]]
const ROW_STONE_STRIP := [66, 22, 2]   # plain (healed) stone under the label: x, width, copies inserted after it
const ROW_OVAL_STRIP := [222, 22, 1]    # the healed middle of the red oval
const DONE_SRC := Rect2i(114, 132, 135, 36)       # the DONE pill, rows 132-167
const DONE_HEAL := Rect2i(155, 138, 52, 22)
const DONE_CX2 := 362                              # twice its centre column: right edge = 362 - left edge
const DONE_LEFT := [163, 157, 151, 144, 141, 139, 126, 124, 122, 120, 119, 118, 117, 116, 115, 114, 114, 114, 114,
	114, 114, 114, 116, 116, 117, 118, 118, 125, 126, 126, 129, 129, 129, 140, 140, 140]
const DONE_STRIP := 56                             # x in the cut pill: its plain middle, for widening / narrowing
## PLST00's steel arrows (its scroll column), in its own pixels.
const ARROW_UP_SRC := Rect2i(292, 14, 24, 42)
const ARROW_DOWN_SRC := Rect2i(292, 130, 24, 43)

const ROW_W := 287 + 22 * 2 + 22 * 1
const ROW_H := 40
const GOLD := Color8(230, 170, 60)

## CONTROLS.BSI's labels: [x0, x1, row] (row top = 16 + 32 x row) and their text, for the letters' shapes.
const LABELS := [[10, 175, 0, "INVENTORY"], [10, 175, 1, "AUTOMAP"], [10, 175, 2, "CHAR. SHEET"], [10, 175, 3, "CHAT BAR"],
	[10, 175, 4, "CHAT ROOM"], [10, 175, 5, "FULLSCREEN"], [10, 175, 6, "EXIT VEHICLE"], [10, 175, 7, "SWITCH WEAPON"],
	[10, 175, 8, "SPECIAL MOVES"], [10, 175, 9, "SWING WEAPON"], [10, 175, 10, "SNEAK MODE"], [10, 175, 11, "SPELLBOOK"],
	[250, 366, 0, "FORWARDS"], [250, 366, 1, "BACKWARDS"], [250, 366, 2, "LEFT"], [250, 366, 3, "RIGHT"], [250, 366, 4, "JUMP"],
	[250, 366, 5, "TURN RIGHT"], [250, 366, 6, "TURN LEFT"], [250, 366, 7, "LOOK UP"], [250, 366, 8, "LOOK DOWN"],
	[250, 366, 9, "MOVE UP"], [250, 366, 10, "MOVE DOWN"], [250, 366, 11, "CURSOR"], [445, 588, 0, "SELECT"],
	[445, 588, 1, "LANTERN"], [445, 588, 2, "MOUSE REVERSE"]]

static var _src := {}
static var _glyphs: Variant = null
static var _space := SPACE_W
static var _cache := {}


static func source(name: String) -> Image:
	if not _src.has(name):
		var t: Texture2D = MenuScreen.texture(name)
		var img: Image = t.get_image() if t != null else null
		if img != null:
			img = img.duplicate()
			if img.is_compressed():
				img.decompress()
			img.convert(Image.FORMAT_RGBA8)
		_src[name] = img
	return _src[name]


static func _generated(path: String) -> Image:
	if not _src.has(path):
		var img: Image = null
		var tex: Variant = load(path) if ResourceLoader.exists(path) else null
		if tex is Texture2D:
			img = (tex as Texture2D).get_image()
		if img == null and FileAccess.file_exists(path):
			img = Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			img = img.duplicate()
			if img.is_compressed():
				img.decompress()
			img.convert(Image.FORMAT_RGBA8)
		_src[path] = img
	return _src[path]


## The labels' gold / brown lettering (as the CONTROLS port art reads it).
static func lettering(c: Color) -> bool:
	return c.a > 0.0 and c.r - c.b > 0.18 and c.r > 0.27


## Wider than lettering(): the letters' darker gold edge too, but not the red oval (for healing).
static func is_gold(c: Color) -> bool:
	return c.r > 0.33 and c.r - c.b > 0.2 and c.g - c.b > 0.06 and c.r > c.g


# --- the panel -------------------------------------------------------------------------------------------------

static func panel(size: Vector2i) -> Image:
	var key := "panel%s" % size
	if _cache.has(key):
		return _cache[key]
	var s := source("SCREEN00")
	var stone := _generated(STONE)
	if s == null or stone == null:
		return null
	var out := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	for y in range(0, size.y, stone.get_height()):
		for x in range(0, size.x, stone.get_width()):
			out.blit_rect(stone, Rect2i(Vector2i.ZERO, stone.get_size()), Vector2i(x, y))
	var sw := s.get_width()
	var sh := s.get_height()
	var b := BORDER
	var span := Vector2i(sw - 2 * b, sh - 2 * b)
	for x in range(b, size.x - b, span.x):   # top and bottom edges
		var w := mini(span.x, size.x - b - x)
		out.blit_rect(s, Rect2i(b, 0, w, b), Vector2i(x, 0))
		out.blit_rect(s, Rect2i(b, sh - b, w, b), Vector2i(x, size.y - b))
	for y in range(b, size.y - b, span.y):   # left and right edges
		var hh := mini(span.y, size.y - b - y)
		out.blit_rect(s, Rect2i(0, b, b, hh), Vector2i(0, y))
		out.blit_rect(s, Rect2i(sw - b, b, b, hh), Vector2i(size.x - b, y))
	out.blit_rect(s, Rect2i(0, 0, b, b), Vector2i(0, 0))
	out.blit_rect(s, Rect2i(sw - b, 0, b, b), Vector2i(size.x - b, 0))
	out.blit_rect(s, Rect2i(0, sh - b, b, b), Vector2i(0, size.y - b))
	out.blit_rect(s, Rect2i(sw - b, sh - b, b, b), Vector2i(size.x - b, size.y - b))
	_cache[key] = out
	return out


# --- pills -----------------------------------------------------------------------------------------------------

## The long row pill with its blank red oval (ROW_W x ROW_H, transparent outside the outline).
static func row_pill() -> Image:
	if _cache.has("row"):
		return _cache["row"]
	var s := source("SCREEN00")
	if s == null:
		return Image.create(ROW_W, ROW_H, false, Image.FORMAT_RGBA8)
	var img := s.duplicate() as Image
	var d := _generated(DETAIL)
	heal(img, ROW_HEAL[0], d, Vector2i(5, 3))
	heal(img, ROW_HEAL[1], d, Vector2i(40, 10))
	var cut := img.get_region(ROW_SRC)
	_cut(cut, func(y: int) -> Vector2i:
		var e: Array = ROW_EXT[y]
		return Vector2i(int(e[0]) - ROW_SRC.position.x, int(e[1]) - ROW_SRC.position.x))
	# widen: the oval's middle first (further right), then the plain stone
	cut = _insert(cut, int(ROW_OVAL_STRIP[0]) - ROW_SRC.position.x, int(ROW_OVAL_STRIP[1]), int(ROW_OVAL_STRIP[2]))
	cut = _insert(cut, int(ROW_STONE_STRIP[0]) - ROW_SRC.position.x, int(ROW_STONE_STRIP[1]), int(ROW_STONE_STRIP[2]))
	_cache["row"] = cut
	return cut


## Where the row pill's red oval is (its middle, in the pill's pixels).
static func oval_centre_x() -> int:
	return (238 - ROW_SRC.position.x) + int(ROW_STONE_STRIP[1]) * int(ROW_STONE_STRIP[2]) + int(ROW_OVAL_STRIP[1]) / 2


## The DONE pill: blank (lettering healed) or as is; `extra` px wider (repeated middle) or narrower (middle removed).
static func short_pill(blank: bool, extra: int) -> Image:
	var key := "short%s%d" % [blank, extra]
	if _cache.has(key):
		return _cache[key]
	var s := source("SCREEN00")
	if s == null:
		return Image.create(maxi(DONE_SRC.size.x + extra, 1), DONE_SRC.size.y, false, Image.FORMAT_RGBA8)
	var img := s.duplicate() as Image
	if blank:
		heal(img, DONE_HEAL, _generated(DETAIL), Vector2i(90, 20))
	var cut := img.get_region(DONE_SRC)
	_cut(cut, func(y: int) -> Vector2i:
		var l: int = DONE_LEFT[y]
		return Vector2i(l - DONE_SRC.position.x, DONE_CX2 - l - DONE_SRC.position.x))
	if extra > 0:
		var strip := 24
		var copies := extra / strip
		cut = _insert(cut, DONE_STRIP, strip, copies)
		if extra % strip > 0:
			cut = _insert(cut, DONE_STRIP, extra % strip, 1)
	elif extra < 0:
		cut = _remove(cut, cut.get_width() / 2 + extra / 2, -extra)
	_cache[key] = cut
	return cut


## Transparent outside each row's [L, R].
static func _cut(img: Image, ext: Callable) -> void:
	for y in img.get_height():
		var e: Vector2i = ext.call(y)
		for x in img.get_width():
			if x < e.x or x > e.y:
				img.set_pixel(x, y, Color(0, 0, 0, 0))


## `copies` copies of columns [x, x + w) inserted right after them.
static func _insert(img: Image, x: int, w: int, copies: int) -> Image:
	if copies <= 0 or w <= 0:
		return img
	var h := img.get_height()
	var out := Image.create(img.get_width() + w * copies, h, false, Image.FORMAT_RGBA8)
	out.blit_rect(img, Rect2i(0, 0, x + w, h), Vector2i.ZERO)
	var flipped := img.get_region(Rect2i(x, 0, w, h))
	flipped.flip_x()
	for k in copies:   # alternate copies mirrored, so every join continues the stone either side of it
		if k % 2 == 0:
			out.blit_rect(flipped, Rect2i(0, 0, w, h), Vector2i(x + w * (k + 1), 0))
		else:
			out.blit_rect(img, Rect2i(x, 0, w, h), Vector2i(x + w * (k + 1), 0))
	out.blit_rect(img, Rect2i(x + w, 0, img.get_width() - x - w, h), Vector2i(x + w * (copies + 1), 0))
	return out


static func _remove(img: Image, x: int, w: int) -> Image:
	var h := img.get_height()
	var out := Image.create(img.get_width() - w, h, false, Image.FORMAT_RGBA8)
	out.blit_rect(img, Rect2i(0, 0, x, h), Vector2i.ZERO)
	out.blit_rect(img, Rect2i(x + w, 0, img.get_width() - x - w, h), Vector2i(x, 0))
	for y in h:   # the join blended over 4 px either side
		for k in range(1, 5):
			var a := out.get_pixel(x - k, y) if x - k >= 0 else Color(0, 0, 0, 0)
			var b := out.get_pixel(x + k - 1, y) if x + k - 1 < out.get_width() else Color(0, 0, 0, 0)
			if a.a == 0.0 or b.a == 0.0:
				continue
			var t := 0.5 - float(k) / 10.0
			out.set_pixel(x - k, y, a.lerp(b, t))
			out.set_pixel(x + k - 1, y, b.lerp(a, t))
	return out


## The lettering in `rect` taken out: each row's run of letter pixels (grown by 2) is interpolated between the
## pixels either side, smoothed with the rows above and below, plus the generated stone's fine detail.
static func heal(img: Image, rect: Rect2i, detail: Image, off: Vector2i) -> void:
	var r := rect.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var w := r.size.x
	var h := r.size.y
	var gold := PackedByteArray()
	gold.resize(w * h)
	for y in h:
		for x in w:
			if is_gold(img.get_pixel(r.position.x + x, r.position.y + y)):
				gold[y * w + x] = 1
	var m := PackedByteArray()
	m.resize(w * h)
	for y in h:
		for x in w:
			if gold[y * w + x] == 0:
				continue
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var xx := x + dx
					var yy := y + dy
					if xx >= 0 and xx < w and yy >= 0 and yy < h:
						m[yy * w + xx] = 1
	var base := {}
	for y in h:
		var x := 0
		while x < w:
			if m[y * w + x] == 0:
				x += 1
				continue
			var e := x
			while e + 1 < w and m[y * w + e + 1] == 1:
				e += 1
			var ax := r.position.x + x
			var bx := r.position.x + e
			var py := r.position.y + y
			var lc := _avg(img, ax - 2, ax - 1, py)
			var rc := _avg(img, bx + 1, bx + 2, py)
			for k in range(x, e + 1):
				var t := float(k - x + 1) / float(e - x + 2)
				base[y * w + k] = lc.lerp(rc, t)
			x = e + 1
	var hp := _detail_hp(detail)
	for i: int in base:
		var y := i / w
		var x := i % w
		var up: Color = base.get(i - w, img.get_pixel(r.position.x + x, r.position.y + y - 1)) if y > 0 else base[i]
		var dn: Color = base.get(i + w, img.get_pixel(r.position.x + x, r.position.y + y + 1)) if y < h - 1 else base[i]
		var c: Color = (up + (base[i] as Color) * 2.0 + dn) / 4.0
		var amp := 0.45 if c.r > c.g + 0.12 else 0.8
		var dv := 0.0
		if hp.size() > 0:
			var dw: int = detail.get_width()
			var dh: int = detail.get_height()
			dv = hp[posmod(y + off.y, dh) * dw + posmod(x + off.x, dw)] * amp
		img.set_pixel(r.position.x + x, r.position.y + y, Color(clampf(c.r + dv, 0, 1), clampf(c.g + dv, 0, 1),
			clampf(c.b + dv, 0, 1), 1.0))


static func _avg(img: Image, x0: int, x1: int, y: int) -> Color:
	var c := Color(0, 0, 0, 0)
	var n := 0
	for x in range(x0, x1 + 1):
		if x >= 0 and x < img.get_width():
			c += img.get_pixel(x, y)
			n += 1
	return c / float(maxi(n, 1))


## The detail map's high-pass (luminance less its 7 x 7 box mean, wrapping), as fractions.
static func _detail_hp(detail: Image) -> PackedFloat32Array:
	if _cache.has("hp"):
		return _cache["hp"]
	var out := PackedFloat32Array()
	if detail == null:
		return out
	var w := detail.get_width()
	var h := detail.get_height()
	var lum := PackedFloat32Array()
	lum.resize(w * h)
	for y in h:
		for x in w:
			var c := detail.get_pixel(x, y)
			lum[y * w + x] = (c.r + c.g + c.b) / 3.0
	out.resize(w * h)
	for y in h:
		for x in w:
			var s := 0.0
			for dy in range(-3, 4):
				for dx in range(-3, 4):
					s += lum[posmod(y + dy, h) * w + posmod(x + dx, w)]
			out[y * w + x] = lum[y * w + x] - s / 49.0
	_cache["hp"] = out
	return out


# --- arrows ----------------------------------------------------------------------------------------------------

static func arrow(up: bool) -> Image:
	var key := "arrow%s" % up
	if _cache.has(key):
		return _cache[key]
	var s := source("PLST00")
	var r := ARROW_UP_SRC if up else ARROW_DOWN_SRC
	if s == null:
		return Image.create(r.size.x, r.size.y, false, Image.FORMAT_RGBA8)
	var img := s.get_region(r)
	for y in img.get_height():
		for x in img.get_width():
			if not _steel(img.get_pixel(x, y)):
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	_cache[key] = img
	return img


## The arrows' steel, light and shaded (PLST00's stone behind them is darker and bluer: blue well above red).
static func _steel(c: Color) -> bool:
	var mx := maxf(c.r, maxf(c.g, c.b))
	return mx >= 72.0 / 255.0 or (c.b - c.r <= 16.0 / 255.0 and mx >= 40.0 / 255.0)


# --- the menu lettering ----------------------------------------------------------------------------------------

static func _load_glyphs() -> Dictionary:
	if _glyphs != null:
		return _glyphs
	_glyphs = {}
	var s := source("CONTROLS")
	if s == null:
		return _glyphs
	var gaps := []
	for l: Array in LABELS:
		var x0: int = l[0]
		var x1: int = l[1]
		var top := 16 + 32 * int(l[2])
		var text: String = l[3]
		var cols := []
		for x in range(x0, x1):
			var any := false
			for y in range(top, top + LABEL_H):
				if lettering(s.get_pixel(x, y)):
					any = true
					break
			cols.append(any)
		var blobs := []
		var x := 0
		while x < cols.size():
			if not cols[x]:
				x += 1
				continue
			var e := x
			while e + 1 < cols.size() and cols[e + 1]:
				e += 1
			blobs.append(Vector2i(x0 + x, x0 + e))
			x = e + 1
		var letters := text.replace(" ", "")
		if blobs.size() != letters.length():
			continue
		var bi := 0
		for i in text.length():
			var ch := text[i]
			if ch == " ":
				if bi > 0 and bi < blobs.size():
					gaps.append(blobs[bi].x - blobs[bi - 1].y - 1)
				continue
			var b: Vector2i = blobs[bi]
			bi += 1
			if (_glyphs as Dictionary).has(ch):
				continue
			var img := s.get_region(Rect2i(b.x, top, b.y - b.x + 1, LABEL_H))
			for yy in img.get_height():
				for xx in img.get_width():
					if not lettering(img.get_pixel(xx, yy)):
						img.set_pixel(xx, yy, Color(0, 0, 0, 0))
			_glyphs[ch] = img
	if not gaps.is_empty():
		gaps.sort()
		_space = clampi(int(gaps[gaps.size() / 2]) - LETTER_GAP, 4, 12)
	return _glyphs


static func has_glyph(ch: String) -> bool:
	return _load_glyphs().has(ch)


## A character not in the labels: font 1's glyph, coloured gold, in the lettering's band.
static func _fallback(ch: String) -> Image:
	var f: RefCounted = BsFont.load_font(1)
	if f == null or f.texture == null or not f.glyphs.has(ch.unicode_at(0)):
		return null
	var key := "fb" + ch
	if _cache.has(key):
		return _cache[key]
	var atlas: Image = (f.texture as Texture2D).get_image()
	atlas.convert(Image.FORMAT_RGBA8)
	var g: Rect2 = f.glyphs[ch.unicode_at(0)]
	var img := Image.create(int(g.size.x), LABEL_H, false, Image.FORMAT_RGBA8)
	for y in int(g.size.y):
		for x in int(g.size.x):
			var c := atlas.get_pixel(int(g.position.x) + x, int(g.position.y) + y)
			if c.a > 0.0:
				var k := float(y) / maxf(g.size.y - 1.0, 1.0)
				var gold := Color8(255, 205, 65).lerp(Color8(189, 139, 49), k)
				img.set_pixel(x, y + 1, Color(gold.r * c.r, gold.g * c.g, gold.b * c.b, c.a))
	_cache[key] = img
	return img


static func _glyph(ch: String) -> Image:
	var g := _load_glyphs()
	if g.has(ch):
		return g[ch]
	return _fallback(ch)


static func text_width(text: String) -> int:
	_load_glyphs()
	var w := 0
	for ch in text.to_upper():
		if ch == " ":
			w += _space + LETTER_GAP
			continue
		var g := _glyph(ch)
		w += (g.get_width() if g != null else _space) + LETTER_GAP
	return maxi(w - LETTER_GAP, 0)


## `text` (in capitals) in the menu lettering, LABEL_H high.
static func word(text: String) -> Image:
	var t := text.to_upper()
	var key := "w" + t
	if _cache.has(key):
		return _cache[key]
	var out := Image.create(maxi(text_width(t), 1), LABEL_H, false, Image.FORMAT_RGBA8)
	var x := 0
	for ch in t:
		if ch == " ":
			x += _space + LETTER_GAP
			continue
		var g := _glyph(ch)
		if g != null:
			out.blend_rect(g, Rect2i(Vector2i.ZERO, g.get_size()), Vector2i(x, 0))
			x += g.get_width() + LETTER_GAP
		else:
			x += _space + LETTER_GAP
	_cache[key] = out
	return out


static func texture_of(key: String, img: Image) -> ImageTexture:
	var k := "tex" + key
	if not _cache.has(k) and img != null:
		_cache[k] = ImageTexture.create_from_image(img)
	return _cache.get(k)
