extends RefCounted
## A new word on one of the original's small round buttons (the red Cancel / Exit ball, the green Done ball), built at
## run time from the player's own picture: the old lettering is healed out (each masked row run filled between the
## ball's pixels either side) and the new word drawn in a small bold face coloured like the original lettering (its
## gold, a dark shadow below and to the left). The original has no "Back" or "Quit" ball, and its button letters have
## no B, k, Q or u to cut, so the face is a system font (Arial bold where there is one). Port art.

const TEXT_RECT := Rect2i(585, 442, 40, 11)   # the ball's lettering (MULT02 / MULT00 / MULT10 Cancel: x 588-621, y 444-450)
const GOLD_TOP := Color8(232, 206, 96)
const GOLD_BOTTOM := Color8(189, 139, 49)     # the original's two letter colours (213,189,74) and (189,139,49)
const SHADOW := Color8(98, 32, 16)            # the ball's darkest red, the letters' shadow
const SIZE := 11

static var _font: SystemFont = null


static func _letter(c: Color) -> bool:
	return c.r > 0.5 and c.g > 0.35


## The lettering in `rect` healed out of `img` (in place).
static func heal(img: Image, rect: Rect2i) -> void:
	var r := rect.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var w := r.size.x
	var h := r.size.y
	var m := PackedByteArray()
	m.resize(w * h)
	for y in h:
		for x in w:
			if _letter(img.get_pixel(r.position.x + x, r.position.y + y)):
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						var xx := x + dx
						var yy := y + dy
						if xx >= 0 and xx < w and yy >= 0 and yy < h:
							m[yy * w + xx] = 1
	for y in h:
		var x := 0
		while x < w:
			if m[y * w + x] == 0:
				x += 1
				continue
			var e := x
			while e + 1 < w and m[y * w + e + 1] == 1:
				e += 1
			var py := r.position.y + y
			var lc := img.get_pixel(maxi(r.position.x + x - 1, 0), py)
			var rc := img.get_pixel(mini(r.position.x + e + 1, img.get_width() - 1), py)
			for k in range(x, e + 1):
				var t := float(k - x + 1) / float(e - x + 2)
				var c := lc.lerp(rc, t)
				c.a = 1.0
				img.set_pixel(r.position.x + k, py, c)
			x = e + 1


static func font() -> SystemFont:
	if _font == null:
		_font = SystemFont.new()
		_font.font_names = PackedStringArray(["Arial", "Liberation Sans", "DejaVu Sans", "sans-serif"])
		_font.font_weight = 700
		_font.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	return _font


## The word's pixels as a mask (true = ink), with its width; [] when no font renders.
static func mask(text: String, size := SIZE) -> Array:
	var f := font()
	f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)   # loads the face
	var rids := f.get_rids()
	if rids.is_empty():
		return []
	var ts := TextServerManager.get_primary_interface()
	var rid: RID = rids[0]
	var sz := Vector2i(size, 0)
	var asc := ts.font_get_ascent(rid, size)
	var w := int(ceilf(f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)) + 2
	var h := int(ceilf(asc + ts.font_get_descent(rid, size))) + 2
	var ink := PackedByteArray()
	ink.resize(w * h)
	var x := 0.0
	var top := h
	var bottom := 0
	for ch in text:
		var g := ts.font_get_glyph_index(rid, size, ch.unicode_at(0), 0)
		ts.font_render_glyph(rid, sz, g)
		var ti := ts.font_get_glyph_texture_idx(rid, sz, g)
		var uv := ts.font_get_glyph_uv_rect(rid, sz, g)
		var off := ts.font_get_glyph_offset(rid, sz, g)
		if ti >= 0 and uv.size.x > 0.0:
			var gi := ts.font_get_texture_image(rid, sz, ti)
			var alpha := gi.detect_alpha() != Image.ALPHA_NONE
			for yy in int(uv.size.y):
				for xx in int(uv.size.x):
					var c := gi.get_pixel(int(uv.position.x) + xx, int(uv.position.y) + yy)
					if (c.a if alpha else c.r) > 0.5:
						var px := int(x + off.x) + xx + 1
						var py := int(asc + off.y) + yy + 1
						if px >= 0 and px < w and py >= 0 and py < h:
							ink[py * w + px] = 1
							top = mini(top, py)
							bottom = maxi(bottom, py)
		x += ts.font_get_glyph_advance(rid, size, g).x
	return [ink, w, h, top, bottom]


## `text` drawn into `img` centred on `centre` (its capitals' middle row at centre.y).
static func draw(img: Image, text: String, centre: Vector2) -> void:
	var mk := mask(text)
	if mk.is_empty():
		return
	var ink: PackedByteArray = mk[0]
	var w: int = mk[1]
	var h: int = mk[2]
	var top: int = mk[3]
	var bottom: int = mk[4]
	var x0 := int(roundf(centre.x - w / 2.0))
	var y0 := int(roundf(centre.y - (top + bottom) / 2.0))
	var put := func(x: int, y: int, c: Color) -> void:
		if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
			img.set_pixel(x, y, c)
	for y in h:   # the shadow first: one pixel down and to the left of the ink
		for x in w:
			if ink[y * w + x] == 1:
				put.call(x0 + x - 1, y0 + y + 1, SHADOW)
	for y in h:
		for x in w:
			if ink[y * w + x] == 1:
				var t := clampf(float(y - top) / maxf(1.0, float(bottom - top)), 0.0, 1.0)
				put.call(x0 + x, y0 + y, GOLD_TOP.lerp(GOLD_BOTTOM, t))


## The red ball's word on a copy of picture `img`: Cancel healed out, `text` lettered in.
static func relabel(img: Image, text: String, rect := TEXT_RECT) -> Image:
	var out := img.duplicate() as Image
	if out.is_compressed():
		out.decompress()
	out.convert(Image.FORMAT_RGBA8)
	heal(out, rect)
	draw(out, text, Vector2(rect.position.x + rect.size.x / 2.0, rect.position.y + rect.size.y / 2.0))
	return out
