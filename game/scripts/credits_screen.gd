extends "res://scripts/menu_screen.gd"
## CREDITS (port screen, the front end's OPTIONS hub; front_end.gd): a panel like MORE OPTIONS (options_art.gd) with
## the lines rising slowly through it, fading in at the bottom and out at the top, then starting again. The original
## game's full credits, then the port's. The install's data has no credits (none in GAME.EXE, TEXT.RSC or the other
## GAMEDATA files; checked and again): they are the manual's credits page (Manual.pdf, page V), written out here as
## names. DONE (Esc) closes it.

signal closed

const OptionsArt := preload("res://scripts/options_art.gd")

enum B { DONE }
const PANEL := Rect2(130, 40, 380, 410)
const TITLE := "CREDITS"
const TITLE_Y := 52.0
const AREA := Rect2(140, 80, 360, 312)     # where the lines rise
const FADE := 24.0                          # px over which a line fades at either edge
const LINE_H := 20.0
const SPEED := 24.0                         # px a second
const START := 2.0 * 20.0                   # scroll on opening: two lines up, so the panel isn't empty
const DONE := Rect2(252, 402, 135, 36)
const TIP_DONE := "Done."
const TEXT := Color8(230, 222, 205)
## [text, gold]: a gold line is a heading in the menu lettering; "©" is drawn (the game's fonts stop at 0x7F).
const LINES := [["THE ELDER SCROLLS LEGEND", true], ["BATTLESPIRE", true], ["", false],
	["LEAD PROGRAMMER", true], ["Julian Lefay", false], ["", false],
	["EXECUTIVE PRODUCER", true], ["C. S. Weaver", false], ["", false],
	["PROGRAMMING", true], ["Marvin Herbold", false], ["Julian Lefay", false], ["", false],
	["ART", true], ["Richard Guy", false], ["Mark Jones", false], ["Gary Noonan", false], ["Louise Sandoval", false], ["", false],
	["COVER ILLUSTRATION", true], ["Mark Jones", false], ["", false],
	["DESIGN AND DIALOGUE", true], ["Dan Greenberg", false], ["Richard Guy", false], ["Julian Lefay", false], ["Ken Rolston", false], ["", false],
	["LEVEL DESIGN", true], ["Richard Guy", false], ["Gary Noonan", false], ["", false],
	["ANIMATION SEQUENCES", true], ["XL Translab", false], ["", false],
	["MUSIC", true], ["Absolute Pitch", false], ["", false],
	["MANUAL", true], ["Ed Chang", false], ["Kate Springle", false], ["", false],
	["MANUAL DESIGN", true], ["Peggy Meile", false], ["Casper Uhl", false], ["", false],
	["BETA TEST COORDINATOR", true], ["Judith Weller", false], ["", false],
	["BETA TESTERS", true], ["Anahid Avakian", false], ["Mary Barzee", false], ["Steve Berra", false], ["Barry Boland", false],
	["Chris Boucher", false], ["Nick Boughen", false], ["Vickie Boughen", false], ["Michael Boutin", false],
	["Marc Bridger", false], ["Pierre d'Albertis", false], ["Bob Deutsch", false], ["Mary Jo DiBella", false],
	["Paul Gittins", false], ["Warren Gunther", false], ["Gregory Hedges", false], ["Pam Humphreys", false],
	["Kurt Kemmling", false], ["Stephen Korejwo", false], ["Jack Labout", false], ["Kyle Okula", false],
	["Jim Pedicord", false], ["Steve Pusztai", false], ["Russell Roach", false], ["James Sablatura", false],
	["Jim Scarlett", false], ["Rod Springer", false], ["Larry Sudlow", false], ["Lawrence Szydlowski", false],
	["Graham Tinsley", false], ["Gary Vandegrift", false], ["Timothy Verpoorten", false], ["Bill Waldheim", false],
	["Mara Wasserman", false], ["Charles Waugh", false], ["Suzanne Weiss", false], ["LaRae Wilkins", false],
	["Michael Wilkins", false], ["Stephen Wilkinson", false], ["", false],
	["SPECIAL THANKS", true], ["Todd Howard, Bruce Nesmith,", false], ["Juan Sanchez, Don Nalezyty,", false],
	["Jimmy Alam, Richard Fox,", false], ["John Pearson, Sean Conlon,", false], ["Hugh Riley, Aleem Ali,", false],
	["Bill Woodford, John Lee,", false], ["Vlatko Andonov,", false], ["wives, families and friends.", false], ["", false],
	["Original game © Bethesda Softworks", false], ["", false], ["", false],
	["Godot port: drudgewytch", false]]

var scroll := 0.0
var _layer := Node2D.new()


func _init() -> void:
	super._init()
	place = Place.OVERLAY
	pause_world = false


func _ready() -> void:
	super._ready()
	layer = 15
	setup("", [])
	var esc: Variant = null
	var s00 := table("SCREEN00")
	if s00.size() > 2:
		esc = (s00[2] as Dictionary).get("key")   # DONE's hot key (Esc)
	buttons.append({"rect": DONE, "key": esc if esc != null else 1, "flags": 0x23, "tooltip": TIP_DONE})
	_layer.draw.connect(_draw_layer)
	root.add_child(_layer)
	root.move_child(_layer, root.get_child_count() - 3)
	pressed.connect(_on_pressed)


func text_lines() -> Array:
	return LINES.map(func(l: Array) -> String: return str(l[0]))


func open_credits() -> void:
	scroll = START   # the first line already showing
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	_layer.queue_redraw()


func _on_pressed(i: int) -> void:
	if i == B.DONE:
		close()
		closed.emit()


func advance(ms: float) -> void:
	super.advance(ms)
	scroll += ms * SPEED / 1000.0
	var span := AREA.size.y + LINES.size() * LINE_H
	if scroll > span:
		scroll = fmod(scroll, span)
	_layer.queue_redraw()


func queue_redraw_text() -> void:
	_layer.queue_redraw()


func _draw_layer() -> void:
	var panel := OptionsArt.texture_of("panel_credits", OptionsArt.panel(Vector2i(PANEL.size)))
	if panel != null:
		_layer.draw_texture(panel, PANEL.position)
	_gold(Vector2(PANEL.get_center().x - OptionsArt.text_width(TITLE) / 2.0, TITLE_Y), TITLE, 1.0)
	var done := OptionsArt.texture_of("done", OptionsArt.short_pill(false, 0))
	if done != null:
		_layer.draw_texture(done, DONE.position)
	var f1: RefCounted = BsFont.load_font(1)
	var cx := AREA.get_center().x
	for i in LINES.size():
		var y := AREA.end.y - scroll + i * LINE_H
		if y < AREA.position.y - LINE_H or y > AREA.end.y:
			continue
		var a := clampf(minf((y - AREA.position.y) / FADE, (AREA.end.y - LINE_H - y) / FADE), 0.0, 1.0)
		if a <= 0.0:
			continue
		var t: String = LINES[i][0]
		if bool(LINES[i][1]):
			_gold(Vector2(cx - OptionsArt.text_width(t) / 2.0, y), t, a)
		elif f1 != null:
			_line(f1, cx, y + 1.0, t, Color(TEXT, a))


func _gold(at: Vector2, text: String, a: float) -> void:
	var t := OptionsArt.texture_of("w" + text.to_upper(), OptionsArt.word(text))
	if t != null:
		_layer.draw_texture(t, at.round(), Color(1, 1, 1, a))


## A line in font 1, centred on cx; "©" drawn as a ring round a small c.
func _line(f: RefCounted, cx: float, y: float, text: String, c: Color) -> void:
	var parts := text.split("©")
	var mark := 13.0
	var w := 0.0
	for k in parts.size():
		w += float(f.measure(parts[k]))
	w += mark * (parts.size() - 1)
	var x := roundf(cx - w / 2.0)
	for k in parts.size():
		f.draw(_layer, Vector2(x, y), parts[k], c)
		x += float(f.measure(parts[k]))
		if k < parts.size() - 1:
			var o := Vector2(x + mark / 2.0, y + 7.0)
			_layer.draw_arc(o, 5.5, 0.0, TAU, 24, c, 1.0)
			_layer.draw_arc(o, 2.5, 0.75, TAU - 0.75, 12, c, 1.0)
			x += mark
