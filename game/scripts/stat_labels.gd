extends RefCounted
## The original's sheets letter the eight attribute pills by hand in an italic face as "Str. Int. Wil Agi. end. per.
## Spd. Luck" (CHAR00-CHAR07 on the left, CSCR00 / CSCR01 on the right), with End and Per in lower case: it is the
## original art, not the port. The port re-letters all eight in the menu lettering (options_art.gd's gold capitals)
## with the game's own abbreviations (creation.json attr_abbrev, GAME.EXE 0xE8B15: STR INT WIL AGI END PER SPD LCK), so
## the column reads alike. Built at run time from the player's own pictures; menu_screen.gd's setup() asks for it.

const OptionsArt := preload("res://scripts/options_art.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")

## the lettering's rows on each pill (measured: CHAR00 left column, CSCR00 right column)
const ROWS := [[91, 100], [141, 150], [189, 199], [238, 249], [289, 299], [340, 349], [386, 398], [437, 447]]
const ROWS_RIGHT := [[37, 46], [87, 96], [135, 145], [184, 195], [235, 245], [286, 295], [332, 344], [383, 393]]
const LEFT := Vector2i(12, 53)      # the left pills' lettering columns, with a margin (x 15-50)
const RIGHT := Vector2i(559, 600)   # the right pills' (x 562-597)
const PICS_LEFT := ["CHAR00", "CHAR01", "CHAR02", "CHAR03", "CHAR05", "CHAR07"]
const PICS_RIGHT := ["CSCR00", "CSCR01"]
const FALLBACK := ["STR", "INT", "WIL", "AGI", "END", "PER", "SPD", "LCK"]

static var _tex := {}


static func handles(pic: String) -> bool:
	return pic in PICS_LEFT or pic in PICS_RIGHT


static func abbrevs() -> Array:
	var a: Array = CharacterMaker.tables().get("strings", {}).get("attr_abbrev", {}).get("texts", [])
	return a if a.size() == 8 else FALLBACK


static func image(pic: String) -> Image:
	var src := OptionsArt.source(pic)
	if src == null:
		return null
	var img := src.duplicate() as Image
	var right := pic in PICS_RIGHT
	var cols: Vector2i = RIGHT if right else LEFT
	var rows: Array = ROWS_RIGHT if right else ROWS
	var names := abbrevs()
	var detail := OptionsArt._generated(OptionsArt.DETAIL)
	for i in 8:
		var y0: int = rows[i][0] - 2
		var y1: int = rows[i][1] + 2
		OptionsArt.heal(img, Rect2i(cols.x, y0, cols.y - cols.x + 1, y1 - y0 + 1), detail, Vector2i(i * 7, i * 3))
		var w := OptionsArt.word(str(names[i]))
		var cx := (cols.x + cols.y) / 2.0
		var cy := (y0 + y1) / 2.0
		var at := Vector2i(int(roundf(cx - w.get_width() / 2.0)), int(roundf(cy - w.get_height() / 2.0)))
		img.blend_rect(w, Rect2i(Vector2i.ZERO, w.get_size()), at)
	return img


static func texture(pic: String) -> Texture2D:
	if not handles(pic):
		return null
	if not _tex.has(pic):
		var img := image(pic)
		_tex[pic] = ImageTexture.create_from_image(img) if img != null else null
	return _tex[pic]
