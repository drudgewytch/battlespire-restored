extends RefCounted
## The options bar's SCREEN SIZE button reads OPTIONS and opens MORE OPTIONS (which has the SCREEN SIZE row now). Built
## at run time from the player's own OPTIONS.BSI (nothing of the original in the repo): SCREEN SIZE's lettering healed
## out (options_art.gd's heal) and OPTIONS lettered in with the bar's own letters, cut from CONTROLS, DROP TO DOS and
## SCREEN SIZE (front_art.gd's letter cutter: the gold plus the dark edge touching it).

const FrontArt := preload("res://scripts/front_art.gd")
const OptionsArt := preload("res://scripts/options_art.gd")

const PIC := "OPTIONS"
const HEAL := Rect2i(192, 17, 117, 21)          # SCREEN SIZE's letters: x 196-304, rows 20-34 of the 640 x 100 picture
const TOP := 20                                 # the top row's lettering (the bottom row's is 61)
const CX := 250.0                               # SCREEN SIZE's centre column
const GAP := 2                                  # the bar's letters stand 2 px apart
## [letter, first column, last column, lettering top] measured on OPTIONS.BSI
const LETTERS := {"O": [317, 326, 61], "P": [472, 481, 61], "T": [340, 349, 61], "I": [281, 284, 20],
	"N": [249, 257, 20], "S": [196, 204, 20]}
const WORD := "OPTIONS"

static var _tex: Texture2D = null


static func image() -> Image:
	var src := OptionsArt.source(PIC)
	if src == null:
		return null
	var img := src.duplicate() as Image
	OptionsArt.heal(img, HEAL, OptionsArt._generated(OptionsArt.DETAIL), Vector2i(5, 3))
	var cuts := []
	var w := 0
	for ch in WORD:
		var l: Array = LETTERS[ch]
		var c: Image = FrontArt._cut_letter(src, Vector2i(l[0], l[1]), l[2])
		cuts.append(c)
		w += c.get_width() - 2 + GAP
	w -= GAP
	var x := int(roundf(CX - w / 2.0))
	for c: Image in cuts:
		img.blend_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i(x - 1, TOP - 1))
		x += c.get_width() - 2 + GAP
	return img


static func texture() -> Texture2D:
	if _tex == null:
		var img := image()
		if img != null:
			_tex = ImageTexture.create_from_image(img)
	return _tex
