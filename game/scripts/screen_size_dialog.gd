extends "res://scripts/menu_screen.gd"
## SCREEN SIZE (GAME.EXE 0x2ED23): SCREEN00.BSI, 345 x 188 at its offset over the 3D view (not 640 x 480, so no fade).
## Buttons (0xED9D9, tooltips 0xE8325): RESOLUTION (SCREEN01 "HIGH" over the art's "LOW": HIGH = the modern render, LOW
## = the 480-line original-mode render), SCREEN SIZE 1-7 = (x - 323) / 16 + 1 drawn as 7 segments (SCREEN02 clipped to
## size / 7), DONE (Esc) writes the settings (SCREEN.DAT in the original). Port (now the MORE OPTIONS screen): a "MORE"
## stone pill beside DONE opens options_screen.gd, which lists every port setting (display, Childguard and its PIN, the
## automap line, the death view and the rest). It stays in original presentation too: it is the only way back to the
## modern settings. SCREEN SIZE's own size and resolution carry over: MORE doesn't save them, and the screen's
## RESOLUTION row is the same setting as RESOLUTION, read back when it returns here. From the front end's OPTIONS hub
## (front_end.gd) there is no MORE pill (`show_more` off): MORE OPTIONS is the hub's own pill there, and DONE goes back
## to the hub.

signal closed

const Settings := preload("res://scripts/settings.gd")
const OptionsArt := preload("res://scripts/options_art.gd")
const OptionsScreen := preload("res://scripts/options_screen.gd")

enum B { RESOLUTION, SIZE, DONE, MORE }
## The MORE pill: SCREEN00's DONE pill narrowed by 47 px, right of DONE (DONE is (253,288)-(388,323) on screen).
const MORE := Rect2(392, 288, 88, 36)
const MORE_NARROW := -47
const MORE_TIP := "Options: the port's settings, original or modern."

var level: Node = null
var size := 7
var resolution := "high"
var options: CanvasLayer = null   # options_screen.gd
var show_more := true             # set before it enters the tree
var _high: Sprite2D = null
var _segs: Sprite2D = null
var _pills := Node2D.new()


func _init() -> void:
	super._init()   # layer, PROCESS_MODE_ALWAYS, hidden
	place = Place.OVERLAY
	pause_world = false


func _ready() -> void:
	super._ready()
	setup("SCREEN00", table("SCREEN00"))
	_high = add_art("SCREEN01")
	_segs = add_art("SCREEN02")
	_segs.region_enabled = true
	_pills.draw.connect(_draw_pills)
	root.add_child(_pills)
	root.move_child(_pills, root.get_child_count() - 3)
	buttons.append({"rect": MORE if show_more else Rect2(-100, -100, 0, 0), "key": null, "flags": 0x23, "tooltip": MORE_TIP})   # B.MORE
	pressed.connect(_on_pressed)
	options = OptionsScreen.new()
	add_child(options)
	options.closed.connect(_back_from_options)


func open_dialog() -> void:
	size = Settings.screen_size()
	resolution = Settings.resolution()
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	refresh()


func refresh() -> void:
	if _high:
		_high.visible = resolution == "high"
	if _segs and _segs.texture:
		var w := float(_segs.texture.get_width())
		_segs.region_rect = Rect2(0, 0, roundf(w * float(size) / 7.0), _segs.texture.get_height())
	_pills.queue_redraw()


## code (0x2EE93): size = (x - 323) / 16 + 1, 1..7
static func size_at(x: float) -> int:
	return clampi(int(x - 323.0) / 16 + 1, 1, 7)


func _on_pressed(i: int) -> void:
	match i:
		B.RESOLUTION:
			resolution = "low" if resolution == "high" else "high"
			if level:
				level.apply_screen(size, resolution)
		B.SIZE:
			size = size_at(last_click.x)
			if level:
				level.apply_screen(size, resolution)
		B.DONE:
			done()
		B.MORE:
			if show_more:   # the hub's placeholder can't open it
				open_more()
	refresh()


## MORE: this dialog makes way for the MORE OPTIONS screen (a hard cut, as between the original's dialogs).
func open_more() -> void:
	close()
	options.open_options(level)


func _back_from_options() -> void:
	resolution = Settings.resolution()   # MORE OPTIONS' RESOLUTION row is this setting
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	refresh()


func done() -> void:
	Settings.set_screen_size(size)
	Settings.set_resolution(resolution)
	if level:
		level.apply_screen(size, resolution)
	close()
	closed.emit()


func _draw_pills() -> void:
	if not show_more:
		return
	var t := OptionsArt.texture_of("more", OptionsArt.short_pill(true, MORE_NARROW))
	if t != null:
		_pills.draw_texture(t, MORE.position)
	var w := OptionsArt.word("MORE")
	var wt := OptionsArt.texture_of("wMORE", w)
	if wt != null:
		_pills.draw_texture(wt, (MORE.get_center() - Vector2(w.get_width(), w.get_height()) / 2.0).round())
