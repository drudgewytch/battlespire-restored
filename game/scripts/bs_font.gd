extends RefCounted
## The game's bitmap fonts (FONT0001-0010.FNT, exported as atlases to build/text/fonts).
## Glyphs are characters 0x21-0x7F (code 0x139C0 tests signed, so everything else is a 5 px blank); a glyph
## advances its width + 1, a space 5. Fonts 1-5 are 16 px high, 6-10 9 px.

const BLANK := 5

static var _cache := {}

var number := 0
var height := 16
var texture: Texture2D = null
var glyphs := {}   # char code -> Rect2


static func load_font(n: int) -> RefCounted:
	if _cache.has(n):
		return _cache[n]
	var meta: Variant = Data.read_json(Data.build_dir.path_join("text/fonts.json"))
	var png := Data.build_dir.path_join("text/fonts/FONT%04d.png" % n)
	if not (meta is Dictionary) or not meta.has(str(n)) or not FileAccess.file_exists(png):
		return null
	var f: RefCounted = load("res://scripts/bs_font.gd").new()
	f.number = n
	f.height = int(meta[str(n)]["height"])
	f.texture = Data.load_png(png)
	for k: String in meta[str(n)]["glyphs"]:
		var r: Array = meta[str(n)]["glyphs"][k]
		f.glyphs[int(k)] = Rect2(r[0], r[1], r[2], r[3])
	_cache[n] = f
	return f


## Font `n` with every lit pixel white, to be tinted when drawn (fonts 6-10 have a colour of their own).
static func white(n: int) -> RefCounted:
	if _cache.has(-n):
		return _cache[-n]
	var base := load_font(n)
	if base == null:
		return null
	var img: Image = base.texture.get_image()
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var a := img.get_pixel(x, y).a
			if a > 0.0:
				img.set_pixel(x, y, Color(1, 1, 1, a))
	var f: RefCounted = load("res://scripts/bs_font.gd").new()
	f.number = n
	f.height = base.height
	f.glyphs = base.glyphs
	f.texture = ImageTexture.create_from_image(img)
	_cache[-n] = f
	return f


func _glyph(c: int) -> Variant:
	return glyphs.get(c) if c >= 0x21 and c <= 0x7F else null


func glyph_width(ch: String) -> int:
	var g: Variant = _glyph(ch.unicode_at(0))
	return int((g as Rect2).size.x) if g != null else 0


func advance(c: int) -> int:
	var g: Variant = _glyph(c)
	return int((g as Rect2).size.x) + 1 if g != null else BLANK


func measure(text: String) -> int:
	var w := 0
	for i in text.length():
		w += advance(text.unicode_at(i))
	return w


## Draw `text` squeezed across to `sx` of its width (list_fit.gd): each glyph's left and right edges land on whole
## layout pixels, so with nearest filtering the font stays crisp (columns drop, nothing blurs).
func draw_scaled(ci: CanvasItem, at: Vector2, text: String, sx: float, tint := Color.WHITE) -> void:
	if sx >= 0.999:
		draw(ci, at, text, tint)
		return
	var x := 0.0
	for i in text.length():
		var c := text.unicode_at(i)
		var g: Variant = _glyph(c)
		if g != null:
			var gr := g as Rect2
			var l := roundf(at.x + x * sx)
			var r := roundf(at.x + (x + gr.size.x) * sx)
			ci.draw_texture_rect_region(texture, Rect2(l, at.y, maxf(r - l, 1.0), gr.size.y), gr, tint)
		x += advance(c)


## Draw `text` with its top-left at `at` on a CanvasItem (call from its _draw).
func draw(ci: CanvasItem, at: Vector2, text: String, tint := Color.WHITE) -> void:
	var x := at.x
	for i in text.length():
		var c := text.unicode_at(i)
		var g: Variant = _glyph(c)
		if g != null:
			ci.draw_texture_rect_region(texture, Rect2(Vector2(x, at.y), (g as Rect2).size), g, tint)
		x += advance(c)
