extends RefCounted
## The modern main menu's art and the OPTIONS hub's (front_end.gd; the design notes),
## built at run time from the player's own front-end pictures (build/menus/ui). Nothing of the original is stored
## in the repo: every piece is cut from the install the first time a screen needs it, then cached.
## - plate(): MULT01 with the inside of the blade ring as plain stone. MULT01, MULT00, CLAS00 and FACE00 share the
##   same stone pixel for pixel; the rows where MULT01 has its two pills come from pictures with plain stone there.
## - pill(): a pill as drawn on one picture: the pixels where that picture differs from the plate, row by row from
##   the first differing pixel to the last, so it keeps its own outline and drop shadow.
## - blank_pill(): SINGLE PLAYER's pill with its lettering healed out (options_art.gd's heal()).
## - word(): the gold capitals, letter by letter from the front end's own words, each with its dark lower-left edge;
##   1 px apart and 11 px between words, as on the pictures. Letters the front end never shows (B, K, Q, X) fall
##   back to options_art.gd's CONTROLS lettering.
## - main_menu(): SELECT SCENARIO with no title plaque (it read as a fifth button; the stone under it comes from
##   DETH00, which shares MULT01's stone pixel for pixel) and NEW GAME, LOAD GAME, MULTI PLAYER, OPTIONS at the
##   original's 37 px pitch, centred where the plaque and the pills sat together. hub(): the header re-lettered
##   OPTIONS, six pills at 31 px (a pill is 31 rows, so their outlines touch) and MULT02's Cancel button in the Exit
##   button's place.

const MenuScreen := preload("res://scripts/menu_screen.gd")
const OptionsArt := preload("res://scripts/options_art.gd")

const SOURCES := ["MULT01", "MULT02", "MULT00", "CLAS00", "FACE00", "DETH00"]
const COLS := Vector2i(180, 450)                   # the ring's inside: the columns the plate and the pills use
## [picture, first row, end row]: plain stone for MULT01's pill rows (MULT00's pills start at 274, CLAS00's end at 277)
const PLATE := [["MULT00", 258, 274], ["FACE00", 274, 278], ["CLAS00", 278, 327]]
const NOISE := 24 / 255.0                          # summed RGB difference the pictures' dithering can show
const PILL_ABOVE := 2                              # spare rows cut above a button top (the pills start at it)
const PILL_H := 36                                 # rows of a pill with its shadow
const SINGLE_Y := 258                              # MULT01 / MULT02's button tops (table 0xEDBC8)
const MULTI_Y := 295
const HEAL := Rect2i(55, 6, 165, 22)               # the lettering band in a cut pill
const TEXT_DY := 6                                 # the lettering's top below a button's top (264 - 258)
const TEXT_CX := 312.0                             # the pills' lettering centre (SINGLE PLAYER, LOAD SAVED GAME ...)
const HEADER_HEAL := Rect2i(228, 163, 182, 26)     # SELECT SCENARIO on MULT01's header pill
const HEADER_TOP := 169
const HEADER_CX := 317.0
const CANCEL := Rect2i(560, 400, 80, 80)           # MULT02's Cancel button (MULT01's Exit is in the same place)
## The SELECT SCENARIO plaque on MULT01 with its shadow (rows 159-199, columns 170-458) and a margin of the stone round
## it; DETH00 has plain stone there (its own lettering starts at row 206) and equals MULT01 everywhere else in it.
const PLAQUE := Rect2i(166, 157, 295, 46)
const PLAQUE_STONE := "DETH00"
## The modern pills: the original's 37 px pitch (MULT01's SINGLE / MULTI PLAYER at 258 / 295), 16 rows above where they
## sat under the plaque (221 .. 332): centred 14 rows below what the plaque and the pills filled together (159 .. 366),
## about halfway to the blade ring's centre ("move the buttons down just a bit").
const MAIN_ROWS := [205, 242, 279, 316]
## Every modern ring menu (SELECT SCENARIO, the OPTIONS hub, MULT00, MULT09) is built on the same plate, so the blade
## ring and the crossed blades stay put, and its pills sit on MAIN_ROWS (one more row, 353, for the hub's fifth pill;
## the crossed blades start at 388).
const HUB_ROWS := [205, 242, 279, 316, 353]
const LETTER_GAP := 1
const WORD_GAP := 11
const BAND := 16
const DARK_EDGE := 160.0 / 3.0 / 255.0       # mean RGB below which a pixel touching a letter is its edge (stone ~74)
## [picture, lettering top, x0, x1, text]: the front end's own words, in the order letters are taken from them.
const WORDS := [["MULT02", 301, 260, 360, "NEW GAME"], ["MULT02", 264, 224, 400, "LOAD SAVED GAME"],
	["MULT01", 169, 236, 400, "SELECT SCENARIO"], ["MULT01", 264, 246, 384, "SINGLE PLAYER"],
	["MULT01", 301, 249, 380, "MULTI PLAYER"], ["MULT00", 280, 231, 402, "CREATE NEW GAME"],
	["MULT00", 320, 267, 367, "JOIN GAME"], ["FACE00", 306, 345, 500, "RANDOMIZE FACE"],
	["FACE00", 97, 254, 590, "HAIR EYES MOUTH"]]

static var _cache := {}
static var _glyphs: Variant = null


static func available() -> bool:
	for n: String in SOURCES:
		if MenuScreen.texture(n) == null:
			return false
	return true


static func source(name: String) -> Image:
	return OptionsArt.source(name)


## MULT01 with plain stone where its pills are.
static func plate() -> Image:
	if _cache.has("plate"):
		return _cache["plate"]
	var base := source("MULT01")
	if base == null:
		return null
	var img := base.duplicate() as Image
	for p: Array in PLATE:
		var s := source(str(p[0]))
		if s != null:
			var y0: int = p[1]
			img.blit_rect(s, Rect2i(COLS.x, y0, COLS.y - COLS.x, int(p[2]) - y0), Vector2i(COLS.x, y0))
	_cache["plate"] = img
	return img


static func _differs(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > NOISE


## The pill whose button top is `top` on picture `pic` (PILL_H rows from top - PILL_ABOVE, columns COLS).
static func pill(pic: String, top: int) -> Image:
	var key := "pill%s%d" % [pic, top]
	if _cache.has(key):
		return _cache[key]
	var s := source(pic)
	var pl := plate()
	var w := COLS.y - COLS.x
	var out := Image.create(w, PILL_H, false, Image.FORMAT_RGBA8)
	if s == null or pl == null:
		return out
	for r in PILL_H:
		var y := top - PILL_ABOVE + r
		var first := -1
		var last := -1
		for x in w:
			if _differs(s.get_pixel(COLS.x + x, y), pl.get_pixel(COLS.x + x, y)):
				if first < 0:
					first = x
				last = x
		# the faint edge of the outline / shadow: any difference touching the run counts
		while first > 0 and s.get_pixel(COLS.x + first - 1, y) != pl.get_pixel(COLS.x + first - 1, y):
			first -= 1
		while last >= 0 and last < w - 1 and s.get_pixel(COLS.x + last + 1, y) != pl.get_pixel(COLS.x + last + 1, y):
			last += 1
		for x in range(maxi(first, 0), last + 1):
			var c := s.get_pixel(COLS.x + x, y)
			c.a = 1.0
			out.set_pixel(x, r, c)
	_cache[key] = out
	return out


## SINGLE PLAYER's pill with no lettering.
static func blank_pill() -> Image:
	if _cache.has("blank"):
		return _cache["blank"]
	var img := pill("MULT01", SINGLE_Y).duplicate() as Image
	OptionsArt.heal(img, HEAL, OptionsArt._generated(OptionsArt.DETAIL), Vector2i(17, 9))
	_cache["blank"] = img
	return img


## A pill image at button top `top` (its outline starts PILL_ABOVE rows higher).
static func put_pill(img: Image, p: Image, top: int) -> void:
	img.blend_rect(p, Rect2i(Vector2i.ZERO, p.get_size()), Vector2i(COLS.x, top - PILL_ABOVE))


# --- the lettering --------------------------------------------------------------------------------------------

static func _load_glyphs() -> Dictionary:
	if _glyphs != null and not (_glyphs as Dictionary).is_empty():
		return _glyphs
	_glyphs = {}
	for wd: Array in WORDS:
		var s := source(str(wd[0]))
		if s == null:
			continue
		var top: int = wd[1]
		var x0: int = wd[2]
		var x1: int = wd[3]
		var text: String = wd[4]
		var blobs := []
		var x := x0
		while x <= x1:
			if not _gold_column(s, x, top):
				x += 1
				continue
			var e := x
			while e + 1 <= x1 and _gold_column(s, e + 1, top):
				e += 1
			blobs.append(Vector2i(x, e))
			x = e + 1
		var letters := text.replace(" ", "")
		if blobs.size() != letters.length():
			push_warning("front_art: %s %s has %d letter shapes" % [wd[0], text, blobs.size()])
			continue
		for i in letters.length():
			var ch := letters[i]
			if not (_glyphs as Dictionary).has(ch):
				# the lower-left edge only: a letter on darker stone (LOAD's L on MULT02) otherwise brings the
				# stone touching its right and top along, a dark ring on the lighter pills
				_glyphs[ch] = _cut_letter(s, blobs[i], top, true)
	return _glyphs


static func _gold_column(s: Image, x: int, top: int) -> bool:
	for y in range(top, top + BAND):
		if OptionsArt.lettering(s.get_pixel(x, y)):
			return true
	return false


## One letter: its gold pixels (columns b.x..b.y) plus the dark pixels touching them, in a 1 px margin.
## `shadow_only`: only the dark pixels below or left of the gold, the letter's own edge. The front end's words take
## this: where they sit on darker stone (FACE00's HAIR, MULT02's LOAD) the stone right of and above the gold is dark
## too, and came along as a box round H and a dark outline round L.
static func _cut_letter(s: Image, b: Vector2i, top: int, shadow_only := false) -> Image:
	var w := b.y - b.x + 3
	var h := BAND + 2
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var gold := PackedByteArray()
	gold.resize(w * h)
	for y in h:
		for x in w:
			var sx := b.x - 1 + x
			if sx >= b.x and sx <= b.y and OptionsArt.lettering(s.get_pixel(sx, top - 1 + y)):
				gold[y * w + x] = 1
	for y in h:
		for x in w:
			var c := s.get_pixel(b.x - 1 + x, top - 1 + y)
			if gold[y * w + x] == 1:
				out.set_pixel(x, y, Color(c.r, c.g, c.b, 1.0))
				continue
			if OptionsArt.lettering(c) or (c.r + c.g + c.b) / 3.0 >= DARK_EDGE:
				continue
			var touches := false
			for dy: int in (range(-1, 1) if shadow_only else range(-1, 2)):
				for dx: int in (range(0, 2) if shadow_only else range(-1, 2)):
					var xx := x + dx
					var yy := y + dy
					if xx >= 0 and xx < w and yy >= 0 and yy < h and gold[yy * w + xx] == 1:
						touches = true
			if touches:
				out.set_pixel(x, y, Color(c.r, c.g, c.b, 1.0))
	return out


static func has_glyph(ch: String) -> bool:
	return _load_glyphs().has(ch)


## [image, ink width, left margin] for a letter (the front end's own, else options_art's CONTROLS lettering).
static func _glyph(ch: String) -> Array:
	var g := _load_glyphs()
	if g.has(ch):
		var img: Image = g[ch]
		return [img, img.get_width() - 2, 1]
	if OptionsArt.has_glyph(ch):
		var o := OptionsArt.word(ch)
		return [o, o.get_width(), 0]
	return []


static func text_width(text: String) -> int:
	var w := 0
	for ch in text.to_upper():
		if ch == " ":
			w += WORD_GAP - LETTER_GAP
			continue
		var g := _glyph(ch)
		w += (int(g[1]) if not g.is_empty() else WORD_GAP) + LETTER_GAP
	return maxi(w - LETTER_GAP, 0)


## `text` drawn into `img` with the lettering's top at `top`, centred on `cx`.
static func draw_text(img: Image, text: String, cx: float, top: int) -> void:
	var x := int(roundf(cx - text_width(text) / 2.0))
	for ch in text.to_upper():
		if ch == " ":
			x += WORD_GAP - LETTER_GAP
			continue
		var g := _glyph(ch)
		if g.is_empty():
			x += WORD_GAP + LETTER_GAP
			continue
		var gi: Image = g[0]
		var m: int = g[2]
		img.blend_rect(gi, Rect2i(Vector2i.ZERO, gi.get_size()), Vector2i(x - m, top - m))
		x += int(g[1]) + LETTER_GAP


## The lettering alone as an image (BAND + 2 rows, the word's ink starting 1 px in).
static func word(text: String) -> Image:
	var out := Image.create(text_width(text) + 2, BAND + 2, false, Image.FORMAT_RGBA8)
	draw_text(out, text, (text_width(text) + 2) / 2.0, 1)
	return out


## A pill with `text` (blank pill, lettered) at button top `top`.
static func lettered_pill(img: Image, text: String, top: int) -> void:
	put_pill(img, blank_pill(), top)
	draw_text(img, text, TEXT_CX, top + TEXT_DY)


# --- the screens -----------------------------------------------------------------------------------------------

## SELECT SCENARIO, modern: no title plaque; NEW GAME (MULT02's pill, whole), LOAD GAME, MULTI PLAYER (MULT01's),
## OPTIONS, and CUSTOM MAPS while mod maps exist (the hub's fifth row; the first four rows are MAIN_ROWS).
static func main_menu(labels: Array) -> Image:
	var key := "main" + ",".join(labels)
	if _cache.has(key):
		return _cache[key]
	var pl := plate()
	if pl == null:
		return null
	var img := pl.duplicate() as Image
	var stone := source(PLAQUE_STONE)
	if stone != null:
		img.blit_rect(stone, PLAQUE, PLAQUE.position)
	for i in labels.size():
		var top: int = HUB_ROWS[i]
		match str(labels[i]):
			"NEW GAME":
				put_pill(img, pill("MULT02", MULTI_Y), top)
			"MULTI PLAYER":
				put_pill(img, pill("MULT01", MULTI_Y), top)
			_:
				lettered_pill(img, str(labels[i]), top)
	_cache[key] = img
	return img


## The OPTIONS hub: no header plaque (`title` is kept for the cache key), the pills, MULT02's Cancel button.
static func hub(title: String, labels: Array) -> Image:
	var key := "hub%s:%s" % [title, ",".join(labels)]
	if _cache.has(key):
		return _cache[key]
	var pl := plate()
	if pl == null:
		return null
	var img := pl.duplicate() as Image
	var stone := source(PLAQUE_STONE)   # no header plaque on the hub (options and settings are one), as the main menu
	if stone != null:
		img.blit_rect(stone, PLAQUE, PLAQUE.position)
	var m2 := source("MULT02")
	if m2 != null:
		img.blit_rect(m2, CANCEL, CANCEL.position)
	for i in labels.size():
		lettered_pill(img, str(labels[i]), HUB_ROWS[i])
	_cache[key] = img
	return img


## A ring menu on the plate: `header_pic`'s title plaque (the PLAQUE rect copied from that picture; MULT00 and MULT09
## have their plaques where MULT01 has its own), its own pills (button tops `tops`) moved to MAIN_ROWS, then `extra`
## lettered pills, and its round Cancel button.
static func ring_menu(header_pic: String, tops: Array, extra: Array) -> Image:
	var key := "ring%s%s%s" % [header_pic, tops, extra]
	if _cache.has(key):
		return _cache[key]
	var pl := plate()
	var src := source(header_pic)
	if pl == null or src == null:
		return null
	var img := pl.duplicate() as Image
	img.blit_rect(src, PLAQUE, PLAQUE.position)
	img.blit_rect(src, CANCEL, CANCEL.position)
	img.blit_rect(src, HELP_BALL, HELP_BALL.position)   # CLAS00's "?" (plain stone on MULT00 / MULT09)
	var row := 0
	for t: int in tops:
		put_pill(img, pill(header_pic, t), MAIN_ROWS[row])
		row += 1
	for label: String in extra:
		var p := pill("MULT00", MULTI_PILLS[1]).duplicate() as Image   # MULT00's wide pill, healed
		OptionsArt.heal(p, HEAL, OptionsArt._generated(OptionsArt.DETAIL), Vector2i(17, 9))
		put_pill(img, p, MAIN_ROWS[row])
		draw_text(img, label, TEXT_CX, MAIN_ROWS[row] + TEXT_DY)
		row += 1
	_cache[key] = img
	return img


## Item 21 follow-up (NAME THYSELF and SELECT GENDER put the blades higher): the other front-end screens with
## the blade ring are rebuilt on the same plate too, their pills on MAIN_ROWS and their round buttons copied from their
## own pictures (which share MULT01's stone pixel for pixel). LOADING is not a menu and keeps its own picture.
## NAME THYSELF's name field and PASSWORD's band are the title plaque's own pill without lettering ("keep the
## name thyself box centered"), one copy straight under the title: centred on it, the same width, clear of the ring.
## The typed text is centred in it. Nothing of NAME00's or MULT08's old field is used.
const BALLS := Rect2i(508, 408, 132, 72)           # the round Done / Cancel buttons at the bottom right
const HELP_BALL := Rect2i(608, 0, 32, 28)          # the "?" at the top right
const FIELD_TOP := PLAQUE.position.y + 48          # the copy's top (the title plaque's rect, 46 rows, plus a gap)
const FIELD_TEXT_Y := FIELD_TOP + HEADER_TOP - PLAQUE.position.y - 1   # font 1's top in the field
const FIELD_RECT := Rect2(175, FIELD_TOP + 2, 282, 40)                 # the pill inside the copy (a click area)


## The plate with its header plaque re-lettered `title` (the heal widened for a long title).
static func titled_plate(title: String) -> Image:
	var pl := plate()
	if pl == null:
		return null
	var img := pl.duplicate() as Image
	var w := maxi(HEADER_HEAL.size.x, text_width(title) + 16)
	var heal := Rect2i(int(HEADER_CX - w / 2.0), HEADER_HEAL.position.y, w, HEADER_HEAL.size.y)
	OptionsArt.heal(img, heal, OptionsArt._generated(OptionsArt.DETAIL), Vector2i(3, 21))
	draw_text(img, title, HEADER_CX, HEADER_TOP)
	return img


## The title plaque (PLAQUE rect of the plate) with its lettering healed out.
static func blank_plaque() -> Image:
	if _cache.has("blank_plaque"):
		return _cache["blank_plaque"]
	var img := titled_plate("")
	var out := Image.create(PLAQUE.size.x, PLAQUE.size.y, false, Image.FORMAT_RGBA8)
	if img != null:
		out.blit_rect(img, PLAQUE, Vector2i.ZERO)
	_cache["blank_plaque"] = out
	return out


static func _paste(img: Image, piece: Image, at: Vector2i) -> void:
	img.blend_rect(piece, Rect2i(Vector2i.ZERO, piece.get_size()), at)


## NAME THYSELF on the plate: the title in the plaque, NAME00's field on the first pill row, its buttons.
static func name_screen(title: String) -> Image:
	var key := "name" + title
	if _cache.has(key):
		return _cache[key]
	var img := titled_plate(title)
	if img == null:
		return null
	img.blit_rect(blank_plaque(), Rect2i(Vector2i.ZERO, PLAQUE.size), Vector2i(PLAQUE.position.x, FIELD_TOP))
	img.blit_rect(source("NAME00"), BALLS, BALLS.position)
	img.blit_rect(source("NAME00"), HELP_BALL, HELP_BALL.position)
	_cache[key] = img
	return img


## SELECT GENDER on the plate: the title in the plaque, MALE / FEMALE on the first two pill rows, its Cancel.
static func gender_screen(title: String, labels: Array) -> Image:
	var key := "gender%s%s" % [title, labels]
	if _cache.has(key):
		return _cache[key]
	var img := titled_plate(title)
	if img == null:
		return null
	for i in labels.size():
		lettered_pill(img, str(labels[i]), MAIN_ROWS[i])
	img.blit_rect(source("GENDER"), CANCEL, CANCEL.position)
	_cache[key] = img
	return img


## MULT08 (PASSWORD) on the plate: the title in the plaque, the band on the first pill row, its buttons.
static func password_screen(title: String) -> Image:
	var key := "pass" + title
	if _cache.has(key):
		return _cache[key]
	var img := titled_plate(title)
	if img == null:
		return null
	img.blit_rect(blank_plaque(), Rect2i(Vector2i.ZERO, PLAQUE.size), Vector2i(PLAQUE.position.x, FIELD_TOP))
	img.blit_rect(source("MULT08"), BALLS, BALLS.position)
	_cache[key] = img
	return img




## MULT00 with a third pill under JOIN GAME at the pills' own 39 px pitch: JOIN GAME's pill with its lettering healed
## out and `label` lettered in (modern menus only; original mode shows MULT00 as it is).
const MULTI_PILLS := [275, 314, 353]   # MULT00's button tops (table 0xEE001) and the third one
const TYPE_PILLS := [235, 274, 314]    # MULT09's button tops (DEATHMATCH, COOPERATIVE, TEAM VS TEAM)


static func multi_menu(label: String) -> Image:
	var key := "multi" + label
	if _cache.has(key):
		return _cache[key]
	var src := source("MULT00")
	if src == null or plate() == null:
		return null
	var img := src.duplicate() as Image
	var p := pill("MULT00", MULTI_PILLS[1]).duplicate() as Image
	OptionsArt.heal(p, HEAL, OptionsArt._generated(OptionsArt.DETAIL), Vector2i(17, 9))
	put_pill(img, p, MULTI_PILLS[2])
	draw_text(img, label, TEXT_CX, MULTI_PILLS[2] + TEXT_DY)
	_cache[key] = img
	return img


static func texture_of(key: String, img: Image) -> ImageTexture:
	var k := "tex" + key
	if not _cache.has(k) and img != null:
		_cache[k] = ImageTexture.create_from_image(img)
	return _cache.get(k)


## Column blobs of gold lettering in the BAND rows from `top` between x0 and x1 (tests: one per letter).
static func gold_blobs(img: Image, top: int, x0: int, x1: int) -> int:
	var n := 0
	var inside := false
	for x in range(x0, x1 + 1):
		var g := _gold_column(img, x, top)
		if g and not inside:
			n += 1
		inside = g
	return n


## YOUR CHARACTERS on CHOOSE CLASS's picture (CLAS01): its header plaque's lettering (rows 76-95, columns 216-402)
## healed out and `title` lettered in, as the OPTIONS hub's header.
const CLAS01_HEAL := Rect2i(212, 73, 196, 26)
const CLAS01_TOP := 79
const CLAS01_CX := 309.0


static func characters_screen(title: String) -> Image:
	var key := "chars" + title
	if _cache.has(key):
		return _cache[key]
	var src := source("CLAS01")
	if src == null:
		return null
	var img := src.duplicate() as Image
	OptionsArt.heal(img, CLAS01_HEAL, OptionsArt._generated(OptionsArt.DETAIL), Vector2i(3, 21))
	draw_text(img, title, CLAS01_CX, CLAS01_TOP)
	_cache[key] = img
	return img
