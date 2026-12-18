extends "res://scripts/menu_screen.gd"
## A port screen on MORE OPTIONS' panel (options_art.gd): the stone panel in SCREEN00's border, a gold title, body text
## in font 1, and stone pills lettered in the menu lettering (as CREDITS and CUSTOM MAPS). SETUP's notice and INFO are
## built on it.
##
## SETUP's notice also shows before any data exists, when none of that art is there (it is cut from the player's own
## menu pictures). Then the same layout is drawn plainly: the generated stone (game/art/options), a drawn
## border, flat pills and a book face from the system (plain_font()), coloured as the game's lettering.

const OptionsArt := preload("res://scripts/options_art.gd")

## The legal line SETUP's notice and INFO both show.
const LEGAL := ("Battlespire Restored is an unofficial fan project. It needs your own copy of An Elder Scrolls Legend: "
	+ "Battlespire (GOG or Steam) and contains no data from it. Not affiliated with or endorsed by Bethesda Softworks "
	+ "or ZeniMax Media. The Elder Scrolls and Battlespire are trademarks of ZeniMax Media Inc.")

const PANEL := Rect2(20, 12, 600, 456)
const TITLE_Y := 20.0
const TEXT := Color8(230, 222, 205)
const DIM_TEXT := Color8(160, 150, 134)
const BAD := Color8(235, 110, 90)
const GOOD := Color8(150, 210, 120)
const SELECTED := Color(0.9, 0.7, 0.25, 0.25)
const PILL_H := 36.0
const PILL_MIN_W := 183.0          # the page pair's pill (OPTIONS SCREEN)
const PILL_TEXT_PAD := 34          # a word clear of the pill's round ends
const LINE_H := 16.0
const PLAIN_FONT_SIZE := 13
const STONE_DARK := Color8(46, 40, 36)
const STONE_EDGE := Color8(122, 104, 80)
const DIM := Color(0.5, 0.47, 0.44)

static var _plain_font: Font = null

var _layer := Node2D.new()
var esc_key: Variant = 1          # SCREEN00's DONE hot key (Esc) when the data has it


func _init() -> void:
	super._init()
	place = Place.FULL
	pause_world = false
	press_fx = true


func _ready() -> void:
	super._ready()
	layer = 15
	setup("", [])
	var s00 := table("SCREEN00")
	if s00.size() > 2 and (s00[2] as Dictionary).get("key") != null:
		esc_key = (s00[2] as Dictionary).get("key")
	_layer.draw.connect(_draw_layer)
	root.add_child(_layer)
	root.move_child(_layer, root.get_child_count() - 3)


## The plain look's font: a book face the system has (Georgia, Palatino, ...), else Godot's own.
static func plain_font() -> Font:
	if _plain_font == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Georgia", "Palatino Linotype", "Book Antiqua", "Cambria", "Times New Roman",
			"serif"])
		f.fallbacks = [ThemeDB.fallback_font]
		_plain_font = f
	return _plain_font


## True when the player's menu art is there (converted data); false draws the plain look.
static func game_art() -> bool:
	return OptionsArt.source("SCREEN00") != null


func redraw() -> void:
	_layer.queue_redraw()


## Screens draw here (the layer under the messages and the tooltip).
func _draw_layer() -> void:
	pass


# --- pieces ----------------------------------------------------------------------------------------------------

func draw_panel(r: Rect2) -> void:
	var img: Image = OptionsArt.panel(Vector2i(r.size)) if game_art() else null
	if img != null:
		_layer.draw_texture(OptionsArt.texture_of("panel%s" % r.size, img), r.position)
		return
	var stone := OptionsArt._generated(OptionsArt.STONE)
	if stone != null:
		var key := "plain_panel%s" % r.size
		var tiled: Image = null
		if OptionsArt.texture_of(key, null) == null:
			tiled = Image.create(int(r.size.x), int(r.size.y), false, Image.FORMAT_RGBA8)
			for y in range(0, int(r.size.y), stone.get_height()):
				for x in range(0, int(r.size.x), stone.get_width()):
					tiled.blit_rect(stone, Rect2i(Vector2i.ZERO, stone.get_size()), Vector2i(x, y))
		_layer.draw_texture(OptionsArt.texture_of(key, tiled), r.position)
	else:
		_layer.draw_rect(r, STONE_DARK)
	_layer.draw_rect(r.grow(-1.0), STONE_EDGE, false, 2.0)
	_layer.draw_rect(r.grow(-4.0), STONE_DARK, false, 2.0)


## Gold capitals centred on cx (the menu lettering, or the plain font in its colour).
func draw_title(cx: float, y: float, text: String, dim := false) -> void:
	if game_art():
		var t := OptionsArt.texture_of("w" + text.to_upper(), OptionsArt.word(text))
		if t != null:
			_layer.draw_texture(t, Vector2(roundf(cx - OptionsArt.text_width(text) / 2.0), y), DIM if dim else Color.WHITE)
			return
	var f := plain_font()
	var w := f.get_string_size(text.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	_layer.draw_string(f, Vector2(roundf(cx - w / 2.0), y + 14.0), text.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 16,
		OptionsArt.GOLD * (DIM if dim else Color.WHITE))


static func word_width(text: String) -> float:
	if game_art():
		return float(OptionsArt.text_width(text))
	return plain_font().get_string_size(text.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x


## A pill wide enough for `label` (at least the page pair's width), centred on cx.
static func pill_rect(cx: float, y: float, label: String) -> Rect2:
	var w := maxf(PILL_MIN_W, ceilf(word_width(label)) + PILL_TEXT_PAD)
	return Rect2(roundf(cx - w / 2.0), y, w, PILL_H)


func draw_pill(r: Rect2, label: String, dim := false) -> void:
	var extra := int(r.size.x) - int(OptionsArt.DONE_SRC.size.x)
	var img: Image = OptionsArt.short_pill(true, extra) if game_art() else null
	if img != null and img.get_width() > 1:
		_layer.draw_texture(OptionsArt.texture_of("pill%d" % extra, img), r.position, DIM if dim else Color.WHITE)
	else:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color8(92, 82, 70) * (DIM if dim else Color.WHITE)
		sb.border_color = STONE_EDGE
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(int(r.size.y / 2.0))
		_layer.draw_style_box(sb, r.grow(-2.0))
	draw_title(r.get_center().x, r.position.y + (r.size.y - OptionsArt.LABEL_H) / 2.0, label, dim)


func font() -> RefCounted:
	return BsFont.load_font(1) if game_art() else null


func text_width(text: String) -> float:
	var f := font()
	if f != null:
		return float(f.measure(ascii_fold(text)))
	return plain_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, PLAIN_FONT_SIZE).x


## `text` broken at spaces (and at "\n") into lines no wider than `width`; a word wider than a line (a long path)
## is broken after a "/" or, failing that, anywhere.
func wrap_lines(text: String, width: float) -> Array:
	var lines: Array = []
	for para: String in text.split("\n"):
		var cur := ""
		for w: String in para.split(" "):
			var t: String = w if cur == "" else cur + " " + w
			if text_width(t) <= width:
				cur = t
				continue
			if cur != "":
				lines.append(cur)
			cur = w
			while text_width(cur) > width and cur.length() > 1:
				var cut := cur.length() - 1
				while cut > 1 and text_width(cur.left(cut)) > width:
					cut -= 1
				var slash := cur.left(cut).rfind("/")
				if slash > 0:
					cut = slash + 1
				lines.append(cur.left(cut))
				cur = cur.substr(cut)
		lines.append(cur)
	return lines


const FOLD_FROM := "àáâãäåèéêëìíîïòóôõöùúûüýÿñçÀÁÂÃÄÅÈÉÊËÌÍÎÏÒÓÔÕÖÙÚÛÜÝÑÇøØß"
const FOLD_TO := "aaaaaaeeeeiiiiooooouuuuyyncAAAAAAEEEEIIIIOOOOOUUUUYNCoOs"


## The game's fonts stop at 0x7F: accented letters drawn as their plain ones, anything else beyond ASCII as "?".
static func ascii_fold(text: String) -> String:
	var out := ""
	for ch in text:
		if ch.unicode_at(0) < 0x80:
			out += ch
		else:
			var i := FOLD_FROM.find(ch)
			out += FOLD_TO[i] if i >= 0 else "?"
	return out


func draw_line_text(at: Vector2, text: String, c: Color) -> void:
	var f := font()
	if f != null:
		f.draw(_layer, at.round(), ascii_fold(text), c)
	else:
		_layer.draw_string(plain_font(), (at + Vector2(0, 12)).round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			PLAIN_FONT_SIZE, c)


## `text` cut to `width` with "..." when it is longer.
func elide(text: String, width: float) -> String:
	if text_width(text) <= width:
		return text
	var t := text
	while t.length() > 1 and text_width(t + "...") > width:
		t = t.left(-1)
	return t + "..."


## Wrapped text from `at`, at most `max_lines` (0: all); returns the y under it.
func draw_text(at: Vector2, text: String, width: float, c := TEXT, max_lines := 0) -> float:
	var y := at.y
	var lines := wrap_lines(text, width)
	if max_lines > 0 and lines.size() > max_lines:
		lines = lines.slice(0, max_lines)
	for l: String in lines:
		draw_line_text(Vector2(at.x, y), l, c)
		y += LINE_H
	return y


func draw_bar(r: Rect2, frac: float) -> void:
	_layer.draw_rect(r, STONE_DARK)
	_layer.draw_rect(Rect2(r.position + Vector2(2, 2), Vector2((r.size.x - 4.0) * clampf(frac, 0.0, 1.0), r.size.y - 4.0)),
		OptionsArt.GOLD)
	_layer.draw_rect(r, STONE_EDGE, false, 1.0)
