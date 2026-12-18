extends "res://scripts/menu_screen.gd"
## SOUND (port screen; the front end's OPTIONS hub, front_end.gd, and in play the OPTIONS SCREEN's SOUND row): SOUND (the
## master of every sound but the music) and MUSIC, which in play are the options bar's sliders too, and the creatures'
## cries and the spoken dialogue as shares of SOUND, only here. An overlay panel like MORE OPTIONS
## (options_art.gd's panel and DONE pill), with CONTROLS.BSI's own slider art: its teal bar (DOUBLE CLICK RATE's,
## 169 x 9) filled red as the CONTROLS screen fills it. Volume = (x - x0) x 127 / w, clamped 0-127, as on the bar
## (0x2F050 / 0x2F0D2); it is saved and applied while dragging. DONE (Esc) closes it.

signal closed

const Settings := preload("res://scripts/settings.gd")
const OptionsArt := preload("res://scripts/options_art.gd")
const ControlsScreen := preload("res://scripts/controls_screen.gd")

enum B { EFFECTS, CREATURES, DIALOGUE, MUSIC, DONE }
const PANEL := Rect2(160, 110, 320, 266)
const TITLE := "SOUND"
const TITLE_Y := 122.0
const LABELS := ["SOUND", "CREATURES", "DIALOGUE", "MUSIC"]
const LABEL_X := 182.0
const BAR_SRC := Rect2i(452, 196, 169, 9)   # CONTROLS.BSI: DOUBLE CLICK RATE's bar
const BAR_X := 290.0
const BAR_Y := [165.0, 205.0, 245.0, 285.0]
const HIT_PAD := 4.0                         # the bar's hit box reaches 4 px above and below it
const DONE := Rect2(252, 326, 135, 36)
const TIP_SOUND := "Change the volume of every sound but the music."   # the options bar's SOUND says it too
const TIP_CREATURES := "Change the volume of creatures' cries. SOUND lowers them too."
const TIP_DIALOGUE := "Change the volume of spoken dialogue. SOUND lowers it too."
const TIP_MUSIC := "Change the music volume."
const TIP_DONE := "Done."

var _layer := Node2D.new()


func _init() -> void:
	super._init()
	place = Place.OVERLAY
	pause_world = false


func _ready() -> void:
	super._ready()
	layer = 15
	setup("", [])
	var bar := table("OPTIONS")
	var tips := [TIP_SOUND, TIP_CREATURES, TIP_DIALOGUE,
		str(bar[8]["tooltip"]) if bar.size() > 8 else TIP_MUSIC]
	for k in LABELS.size():
		buttons.append({"rect": bar_rect(k).grow_individual(0, HIT_PAD, 0, HIT_PAD), "key": null, "flags": FLAG_DRAG, "tooltip": tips[k]})
	var esc: Variant = null
	var s00 := table("SCREEN00")
	if s00.size() > 2:
		esc = (s00[2] as Dictionary).get("key")   # DONE's hot key (Esc)
	buttons.append({"rect": DONE, "key": esc if esc != null else 1, "flags": 0x23, "tooltip": TIP_DONE})
	_layer.draw.connect(_draw_layer)
	root.add_child(_layer)
	root.move_child(_layer, root.get_child_count() - 3)
	pressed.connect(_on_pressed)
	dragged.connect(_on_dragged)


## The bar of row k (inclusive ends, like the menus' hit boxes: 169 x 9 pixels).
static func bar_rect(k: int) -> Rect2:
	return Rect2(BAR_X, BAR_Y[k], BAR_SRC.size.x - 1, BAR_SRC.size.y - 1)


func open_sound() -> void:
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	_layer.queue_redraw()


func _on_pressed(i: int) -> void:
	if i == B.DONE:
		close()
		closed.emit()


## The options bar's rule (options_bar.gd volume_at): (x - x0) x 127 / w, clamped 0-127.
static func volume_at(x: float, r: Rect2) -> int:
	return clampi(int((x - r.position.x) * 127.0 / r.size.x), 0, 127)


func _on_dragged(i: int, x: float) -> void:
	var v := volume_at(x, bar_rect(i))
	if i == B.EFFECTS:
		Settings.set_effects_volume(v)
		Sound.set_effects_volume(v)
	elif i == B.CREATURES:
		Settings.set_creature_volume(v)
		Sound.set_creature_volume(v)
	elif i == B.DIALOGUE:
		Settings.set_dialogue_volume(v)
		Sound.set_dialogue_volume(v)
	elif i == B.MUSIC:
		Settings.set_music_volume(v)
		Sound.set_music_volume(v)
	_layer.queue_redraw()


func _draw_layer() -> void:
	var panel := OptionsArt.texture_of("panel_sound", OptionsArt.panel(Vector2i(PANEL.size)))
	if panel != null:
		_layer.draw_texture(panel, PANEL.position)
	_word(Vector2(PANEL.get_center().x - OptionsArt.text_width(TITLE) / 2.0, TITLE_Y), TITLE)
	var src := OptionsArt.source("CONTROLS")
	var bar_tex: Texture2D = null
	if src != null:
		bar_tex = OptionsArt.texture_of("sound_bar", src.get_region(BAR_SRC))
	var vols := [Settings.effects_volume(), Settings.creature_volume(), Settings.dialogue_volume(), Settings.music_volume()]
	for k in LABELS.size():
		var r := bar_rect(k)
		_word(Vector2(LABEL_X, r.get_center().y - OptionsArt.LABEL_H / 2.0), LABELS[k])
		if bar_tex != null:
			_layer.draw_texture(bar_tex, r.position)
		var w := roundf(float(BAR_SRC.size.x) * float(vols[k]) / 127.0)
		if w > 0.0:
			_layer.draw_rect(Rect2(r.position, Vector2(w, BAR_SRC.size.y)), ControlsScreen.FILL)
	var done := OptionsArt.texture_of("done", OptionsArt.short_pill(false, 0))
	if done != null:
		_layer.draw_texture(done, DONE.position)


func _word(at: Vector2, text: String) -> void:
	var t := OptionsArt.texture_of("w" + text.to_upper(), OptionsArt.word(text))
	if t != null:
		_layer.draw_texture(t, at.round())
