extends "res://scripts/menu_screen.gd"
## The options bar (GAME.EXE 0x2EA56): OPTIONS.BSI swapped in for the Command Bar in one frame (a hard cut), with the
## HUD's scale and place. 11 buttons (0xED8DC, tooltips 0xE82F9): FULLSCREEN, SCREEN SIZE (re-lettered OPTIONS: it
## opens MORE OPTIONS), CONTROLS, LOAD, SAVE, END GAME, DROP TO DOS, the SOUND and MUSIC sliders, Exit (Esc), "?" (help
## topic 20, also queued on open). Mouselook is off while it is up and the keys go to it. OPTNON00 shows "ON" while the
## Full Screen View is on; OPTN07 / OPTN08 fill the sliders when the volume is above 5 (code). Volume = (x - 120) x 127
## / w, clamped 0-127 (0x2F050 / 0x2F0D2).

signal closed

const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const Settings := preload("res://scripts/settings.gd")
const SaveGame := preload("res://scripts/save_game.gd")

const OptionsBarArt := preload("res://scripts/options_bar_art.gd")
const OPTIONS_TIP := "Game options, screen size included."
const HELP_TOPIC := 20
const FILL_ABOVE := 5            # code: the slider fills are drawn only above 5
const SaveLoadScreen := preload("res://scripts/save_load_screen.gd")
const SpellCaster := preload("res://scripts/spell_caster.gd")
enum B { FULLSCREEN, SCREEN_SIZE, CONTROLS, LOAD, SAVE, END_GAME, DROP_TO_DOS, SOUND, MUSIC, EXIT, HELP }

var level: Node = null           # level_viewer.gd
var player: Node = null
var confirm: CanvasLayer = null  # SURE00
var saveload: CanvasLayer = null # save_load_screen.gd: LOAD / SAVE
var help: CanvasLayer = null
var _sure_for := -1
var _on_tag: Sprite2D = null
var _fx_fill: Sprite2D = null
var _mu_fill: Sprite2D = null
var _mouse_before := Input.MOUSE_MODE_CAPTURED
var last_thumbnail: Image = null   # code (0x2EA55): the play screen as the bar opens, for SAVE


func _init() -> void:
	super._init()   # layer, PROCESS_MODE_ALWAYS, hidden
	place = Place.HUD
	pause_world = false   # set on each open (open_bar)


func _ready() -> void:
	super._ready()
	setup("OPTIONS", table("OPTIONS"))
	var relabelled: Texture2D = OptionsBarArt.texture()   # SCREEN SIZE reads OPTIONS
	if relabelled != null:
		art.texture = relabelled
	if buttons.size() > B.SCREEN_SIZE:
		buttons[B.SCREEN_SIZE]["tooltip"] = OPTIONS_TIP
	if buttons.size() > B.SOUND:
		buttons[B.SOUND]["tooltip"] = preload("res://scripts/sound_screen.gd").TIP_SOUND
	_on_tag = add_art("OPTNON00")
	_fx_fill = add_art("OPTN07")
	_mu_fill = add_art("OPTN08")
	for s: Sprite2D in [_fx_fill, _mu_fill]:
		s.region_enabled = true
	confirm = ConfirmDialog.new()
	confirm.image = "SURE00"
	add_child(confirm)
	confirm.layer = 16
	confirm.answered.connect(_on_sure)
	help = HelpPage.new()
	add_child(help)
	saveload = SaveLoadScreen.new()
	saveload.level = level
	saveload.app = level.app if level != null else null
	add_child(saveload)
	pressed.connect(_on_pressed)
	dragged.connect(_on_dragged)


func open_bar() -> void:
	if is_open:
		return
	var nf: Variant = level.get("net_flow") if level != null else null
	if nf is Node and is_instance_valid(nf) and nf.get("tally") != null:
		return   # never over the tally's Done button
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	last_thumbnail = SaveGame.capture(get_viewport())   # before OPTIONS.BSI is up: the play screen with the Command Bar
	# : the bar pauses single play (the manual's "ESC freezes time"); a network game never pauses, and original keeps
	# the code's running world
	pause_world = not Settings.original_esc_pause() and not (level != null and bool(level.get("net_game")))
	open(false)   # a hard cut: the bar is pushed directly (no fade)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	refresh()
	help.queue_auto(HELP_TOPIC, 1, player)   # code (0x2EB1B)


func close_bar() -> void:
	if not is_open:
		return
	confirm.visible = false
	help.close_now()
	if saveload != null and saveload.is_open:
		saveload.finish("cancelled")
	close()
	if _mouse_before == Input.MOUSE_MODE_CAPTURED:
		preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_CAPTURED)
	closed.emit()


func refresh() -> void:
	var fs: bool = player != null and player.get("stats") is Dictionary and bool(player.stats.get("fullscreen", false))
	if _on_tag:
		_on_tag.visible = fs
	_fill(_fx_fill, Settings.effects_volume())
	_fill(_mu_fill, Settings.music_volume())


func _fill(s: Sprite2D, v: int) -> void:
	if s == null or s.texture == null:
		return
	s.visible = v > FILL_ABOVE
	var w := float(s.texture.get_width())
	s.region_rect = Rect2(0, 0, roundf(w * float(v) / 127.0), s.texture.get_height())


static func volume_at(x: float, r: Rect2) -> int:
	return clampi(int((x - r.position.x) * 127.0 / r.size.x), 0, 127)


func _on_dragged(i: int, x: float) -> void:
	var v := volume_at(x, buttons[i]["rect"])
	if i == B.SOUND:
		Settings.set_effects_volume(v)
		Sound.set_effects_volume(v)
	elif i == B.MUSIC:
		Settings.set_music_volume(v)
		Sound.set_music_volume(v)
	refresh()


func _on_pressed(i: int) -> void:
	if confirm.visible or (saveload != null and saveload.is_open):
		return
	match i:
		B.FULLSCREEN:
			if player != null and player.has_method("toggle_fullscreen"):
				player.toggle_fullscreen()
			refresh()
		B.SCREEN_SIZE:
			_mouse_before = Input.MOUSE_MODE_VISIBLE   # no re-capture on the way to MORE OPTIONS (it re-centred the
			close_bar()                                # cursor); MORE OPTIONS' DONE captures again (_back_to_play) # code (0x2ED23): the bar closes, SCREEN00 opens; item 5: MORE OPTIONS instead
			if level != null:   # which has the SCREEN SIZE row
				level.open_more_options()
		B.CONTROLS:
			if level != null:
				level.open_controls()
		B.LOAD, B.SAVE:
			var coop: bool = SpellCaster.network_game and load("res://scripts/net_coop.gd").story_now()
			if SpellCaster.network_game and not coop:   # code (0x2EF60 / 0x2EF9A): "Not during network play!" in any network game
				if player != null:
					player.message.emit(SaveLoadScreen.string("network"))
			elif coop and not Net.is_host():   # modern co-op saves and loads are the host's
				if player != null:
					player.message.emit(load("res://scripts/net_coop.gd").HOST_ONLY)
			elif i == B.SAVE and player != null and bool(player.get("dead")):
				pass   # port bug fix: no saving a dead player (the bar can be up while dying: it doesn't pause)
			else:   # code (0x2F1F2 -> 0x31A62): the screen over the bar, which stays open under it
				saveload.open_mode("save" if i == B.SAVE else "load", last_thumbnail)
		B.END_GAME, B.DROP_TO_DOS:
			_sure_for = i
			confirm.ask()
		B.EXIT:
			close_bar()
		B.HELP:
			help.show_topic(HELP_TOPIC, 1, player)


func _on_sure(yes: bool) -> void:
	var what := _sure_for
	_sure_for = -1
	if not yes:
		return
	var app: Node = level.app if level != null else null
	close_bar()
	if app == null:
		return
	if what == B.END_GAME:
		app.show_front_end.call_deferred()   # code (0x2EFD7): back to the front end (no intro)
	elif what == B.DROP_TO_DOS:
		app.quit_game("options bar: DROP TO DOS, YES")
