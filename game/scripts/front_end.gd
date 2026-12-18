extends Node
## The front end (GAME.EXE 0x31B50 section 4). After STORY.SMK (app.gd), CD track 6 plays and SELECT SCENARIO (MULT01)
## comes up: SINGLE PLAYER (S) -> MULT02: LOAD SAVED GAME (L), NEW GAME (N), Cancel (Esc) -> back to MULT01; MULTI
## PLAYER (M) -> MULT00: CREATE NEW GAME / JOIN GAME (multi_front.gd, then character creation under the network rules,
## the level and the chat room), back (Esc); Exit (Esc) -> SURE00 "ARE YOU SURE ?" -> quit; no -> MULT01 again. Every
## picture change is the sparkle fade (all three pictures are 640 x 480). Menu code 0x29A (666) = back. NEW GAME runs
## character creation (creation.gd), then LOADING (fade) and the first level with the created character (the cinematic
## drop-in); LOAD SAVED GAME opens the load screen (0x31C46: LOAD00) and a load goes through LOADING with the fade,
## then the hard cut into play. The developer list is the app's developer key (Ctrl+Shift+D, debug builds only;
## app.gd dev_key).
##
## Modern main menu (Settings.original_main_menu() off, the default): SELECT SCENARIO keeps its BATTLESPIRE title,
## blade ring and Exit but shows no SELECT SCENARIO title plaque (it read as a fifth button), and the ring holds NEW
## GAME (N), LOAD GAME (L), MULTI PLAYER (M) and OPTIONS (O), moved up into the plaque's room, in the front end's own
## pill art and lettering (front_art.gd). MULT02's question (load or new) is folded in. OPTIONS opens the hub: MORE
## OPTIONS, CONTROLS, SOUND, REPLAY INTRO, INFO (CREDITS is inside it) and MULT02's round button (lettered Back, Esc)
## back to SELECT SCENARIO. Each hub screen's own way back (DONE, Exit, the intro's end) lands on the hub. The load
## screen and character creation return to the screen they were opened from (Cancel). Original mode is the original
## flow above, read each time SELECT SCENARIO comes up.

const MenuScreen := preload("res://scripts/menu_screen.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const Creation := preload("res://scripts/creation.gd")

const SaveLoadScreen := preload("res://scripts/save_load_screen.gd")
const SaveGame := preload("res://scripts/save_game.gd")
const Settings := preload("res://scripts/settings.gd")
const FrontArt := preload("res://scripts/front_art.gd")
const ScreenSizeDialog := preload("res://scripts/screen_size_dialog.gd")
const OptionsScreen := preload("res://scripts/options_screen.gd")
const ControlsScreen := preload("res://scripts/controls_screen.gd")
const SoundScreen := preload("res://scripts/sound_screen.gd")
const AboutScreen := preload("res://scripts/about_screen.gd")
const MultiFront := preload("res://scripts/multi_front.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const CustomMapsScreen := preload("res://scripts/custom_maps_screen.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const ButtonWord := preload("res://scripts/button_word.gd")
const HUB_BACK := "Back"
const MUSIC_TRACK := 6   # code (0x31B81)

## The modern SELECT SCENARIO. Tooltips: MULT02's own for NEW GAME and LOAD GAME, MULT01's for MULTI PLAYER.
enum M { NEW, LOAD, MULTI, OPTIONS, EXIT, CUSTOM }   # CUSTOM: 11, only while mod maps exist
const MAIN_LABELS := ["NEW GAME", "LOAD GAME", "MULTI PLAYER", "OPTIONS"]
const MAIN_KEYS := [49, 38, 50, 24]   # scancodes N, L, M, O (MULT02 / MULT01 use N, L, M)
const OPTIONS_TIP := "Settings, controls, sound, the intro, credits and setup."
## The OPTIONS hub. CONTROLS says what the options bar says. SCREEN SIZE is gone (the screen size is a row of MORE
## OPTIONS now, as the options bar's OPTIONS button opens it in play).
enum H { MORE_OPTIONS, CONTROLS, SOUND, REPLAY_INTRO, INFO, CANCEL }
const HUB_TITLE := "OPTIONS"
## Not "ABOUT": the front end's lettering has no B.
const HUB_LABELS := ["GENERAL", "CONTROLS", "SOUND", "REPLAY INTRO", "INFO"]
const SOUND_TIP := "Change the sound effects and music volume."
const INTRO_TIP := "Watch the opening video again."
const INFO_TIP := "Version, legal notice, credits, licences and the data setup."
const BACK_TO_HUB := "Back to OPTIONS."   # every hub screen's way back
## Original mode: SELECT SCENARIO looks and works as the original, plus one discreet way to MORE OPTIONS (the only way
## back to the modern menu without starting a game): the O key, and an invisible hot spot over the bottom-left
## corner whose tooltip says so (the original's art and buttons are untouched).
const MORE_KEY := 24   # scancode O (the modern menu's OPTIONS key)
const MORE_SPOT := [0, 432, 159, 479]
const MORE_SPOT_TIP := "O: Options, the port's settings (MAIN MENU switches this menu)."
const BACK_TO_SCENARIO := "Back to SELECT SCENARIO."
## 11 (R11-13, not original): the modern SELECT SCENARIO's fifth pill, CUSTOM MAPS (key C), below OPTIONS on the
## hub's fifth row (FrontArt.HUB_ROWS[4], clear of the crossed blades), only while a mod map is installed; it opens
## CUSTOM MAPS (custom_maps_screen.gd), the single-play test picker. With no mod maps the menu keeps its four pills.
const CUSTOM_LABEL := "CUSTOM MAPS"
const CUSTOM_KEY := 46   # scancode C
const CUSTOM_TIP := "Play a custom map from the mods folder."
const PILL_X := Vector2i(195, 426)        # MULT01's buttons (inclusive), 28 rows high
const PILL_H := 28

var app: Node
var screen: CanvasLayer = null   # menu_screen.gd, one for every picture
var confirm: CanvasLayer = null  # SURE00
var current := ""                # MULT01 / MULT02 / MULT00 / HUB / LOADING
var start_at := "MULT01"         # app.show_front_end(start): the hub after REPLAY INTRO
var modern := true               # this visit's SELECT SCENARIO is the modern one
var back_to := "MULT02"          # where Cancel on the load screen or character creation returns
var options: CanvasLayer = null   # the hub's screens, made when first opened
var controls: CanvasLayer = null
var sound: CanvasLayer = null
var about: CanvasLayer = null    # INFO (about_screen.gd), CREDITS inside it
static var _controls_help_shown := false   # AUTO HELP: CONTROLS' page once per session here (no character to mark)
var _loading := false
var creation: Node = null        # creation.gd while the character is being made
var saveload: CanvasLayer = null # save_load_screen.gd in its "front" mode
var multi: Node = null           # multi_front.gd: the create / join screens after MULT00
var custom_maps: CanvasLayer = null   # custom_maps_screen.gd (11), made when first opened


func _ready() -> void:
	Sound.play_music(MUSIC_TRACK)
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.pressed.connect(_on_pressed)
	confirm = ConfirmDialog.new()
	confirm.image = "SURE00"
	add_child(confirm)
	confirm.layer = 16
	confirm.answered.connect(_on_sure)
	saveload = SaveLoadScreen.new()
	saveload.app = app
	add_child(saveload)
	saveload.pause_world = false   # no world here
	saveload.load_requested.connect(_on_load_slot)
	saveload.finished.connect(_on_load_screen_done)
	if start_at == "CUSTOM":   # 11: --custom-maps, or a --test-map that couldn't start
		go("MULT01")
		open_custom_maps(str(app.get("custom_maps_message")) if app != null and app.get("custom_maps_message") != null else "")
		return
	if start_at == "FOLLOW":
		return   # open_follow_offer comes next (MULT00 would close the connection that asked)
	go(start_at)


## Show a picture with its buttons (the sparkle fade from what was on screen).
func go(pic: String) -> void:
	current = pic
	if pic == "MULT00":
		Net.close()   # code (0x5CE63(1)): MULT00 leaves any game first
		Net.stop_browse()
	var old: Texture2D = SparkleFade.capture(get_viewport()) if screen.is_open else null
	if pic == "MULT01":
		modern = not Settings.original_main_menu() and FrontArt.available()
	screen.press_fx = (pic == "MULT01" and modern) or pic == "HUB" or (pic == "MULT00" and browser_pill())   # the pressed look: port pills only
	if pic == "MULT01" and modern:
		screen.setup("MULT01", main_table())
		var labels := main_labels()
		screen.art.texture = FrontArt.texture_of("main" if labels.size() == MAIN_LABELS.size() else "main_custom",
			FrontArt.main_menu(labels))
	elif pic == "HUB":
		screen.setup("MULT01", hub_table())   # a 640 x 480 picture: the sparkle fade, as between MULT01 and MULT02
		screen.art.texture = FrontArt.texture_of("hub", hub_art())
	elif pic == "MULT01":
		screen.setup(pic, original_table())
	elif pic == "MULT00" and browser_pill():
		screen.setup(pic, multi_table())   # MULT00 with the SERVER BROWSER pill (modern; item 21: on the plate)
		screen.art.texture = FrontArt.texture_of("multi", FrontArt.ring_menu("MULT00", FrontArt.MULTI_PILLS.slice(0, 2),
			[BROWSER_LABEL]))
	else:
		screen.setup(pic, MenuScreen.table(pic) if pic != "LOADING" else [])
	if not screen.is_open:
		screen.open()
	else:
		screen.start_fade(old)


## The hub's picture: its pills, and MULT02's round Cancel re-lettered Back (it goes back).
static func hub_art() -> Image:
	var img := FrontArt.hub(HUB_TITLE, HUB_LABELS)
	return ButtonWord.relabel(img, HUB_BACK) if img != null else null


static func has_custom_maps() -> bool:
	return not MapCatalogue.mods().is_empty()


## No CUSTOM MAPS pill on the main menu, mod maps or not (mod maps are played from the network level lists;
## TrenchBroom's --custom-maps / --test-map still open the screen). True brings the pill back.
static var custom_pill := false


static func shows_custom_pill() -> bool:
	return custom_pill and has_custom_maps()


## The modern SELECT SCENARIO's pills: the four, then CUSTOM MAPS while mod maps exist.
static func main_labels() -> Array:
	return MAIN_LABELS + [CUSTOM_LABEL] if shows_custom_pill() else MAIN_LABELS.duplicate()


## MULT00's third pill in the modern menus, SERVER BROWSER (key B): internet and LAN games in one list. SERVER LIST:
## ORIGINAL (Settings.original_join_screens) keeps MULT00 as the original's two pills.
const BROWSER_LABEL := "SERVER BROWSER"
const BROWSER_KEY := 48   # scancode B
const BROWSER_TIP := "Find games on the internet and the LAN, with filters."


static func browser_pill() -> bool:
	return not Settings.original_join_screens() and FrontArt.available()




## MULT00's table (CREATE, JOIN, back) with the pills on the plate's rows and SERVER BROWSER at index 3.
static func multi_table() -> Array:
	var out := MenuScreen.table("MULT00").duplicate(true)
	for i in mini(2, out.size()):
		var r: Array = out[i]["rect"]
		var top0: int = FrontArt.MAIN_ROWS[i]
		out[i]["rect"] = [r[0], top0, r[2], top0 + (int(r[3]) - int(r[1]))]
	var top: int = FrontArt.MAIN_ROWS[2]
	out.append(_button(186, top, 439, top + 25, BROWSER_KEY, BROWSER_TIP))
	return out


## A button record as menus.json has them (inclusive rect).
static func _button(x0: int, y0: int, x1: int, y1: int, key: Variant, tip: String) -> Dictionary:
	return {"rect": [x0, y0, x1, y1], "flags": [35, 0], "key": key, "tooltip": tip}


## The modern SELECT SCENARIO's buttons: the four pills, MULT01's own Exit, then the CUSTOM MAPS pill (M.CUSTOM).
static func main_table() -> Array:
	var m01 := MenuScreen.table("MULT01")
	var m02 := MenuScreen.table("MULT02")
	var tips := [str(m02[1]["tooltip"]) if m02.size() > 1 else "Start a new game.",
		str(m02[0]["tooltip"]) if m02.size() > 0 else "Load a previously saved game.",
		str(m01[1]["tooltip"]) if m01.size() > 1 else "Select multiplayer mode.", OPTIONS_TIP]
	var out := []
	for i in MAIN_LABELS.size():
		var top: int = FrontArt.MAIN_ROWS[i]
		out.append(_button(PILL_X.x, top, PILL_X.y, top + PILL_H, MAIN_KEYS[i], tips[i]))
	out.append(m01[2] if m01.size() > 2 else _button(576, 416, 639, 479, 1, "Exits Battlespire and returns to DOS."))
	if shows_custom_pill():   # 11: index M.CUSTOM, the fifth pill
		var top: int = FrontArt.HUB_ROWS[MAIN_LABELS.size()]
		out.append(_button(PILL_X.x, top, PILL_X.y, top + PILL_H, CUSTOM_KEY, CUSTOM_TIP))
	return out


## The original SELECT SCENARIO's buttons (MULT01's table) plus the hidden MORE OPTIONS spot (index 3, key O).
static func original_table() -> Array:
	var out := MenuScreen.table("MULT01").duplicate()
	out.append(_button(MORE_SPOT[0], MORE_SPOT[1], MORE_SPOT[2], MORE_SPOT[3], MORE_KEY, MORE_SPOT_TIP))
	return out


## The hub's buttons: its five pills, then MULT02's Cancel (Esc), lettered Back.
static func hub_table() -> Array:
	var bar := MenuScreen.table("OPTIONS")
	var m02 := MenuScreen.table("MULT02")
	var tips := [ScreenSizeDialog.MORE_TIP, str(bar[2]["tooltip"]) if bar.size() > 2 else "Customize keyboard and mouse controls.",
		SOUND_TIP, INTRO_TIP, INFO_TIP]
	var out := []
	for i in HUB_LABELS.size():
		var top: int = FrontArt.HUB_ROWS[i]
		out.append(_button(PILL_X.x, top, PILL_X.y, top + PILL_H, null, tips[i]))
	out.append(m02[2] if m02.size() > 2 else _button(576, 416, 639, 479, 1, "Back to previous menu."))
	return out


func _sub_open() -> bool:
	for s: CanvasLayer in [options, controls, sound, about, custom_maps]:
		if s != null and s.is_open:
			return true
	return false


func _on_pressed(i: int) -> void:
	if confirm.visible or _loading or creation != null or saveload.is_open or _sub_open() or multi != null:
		return
	match current:
		"MULT01":
			if modern:
				match i:
					M.NEW:
						new_game()
					M.LOAD:
						open_load()
					M.MULTI:
						go("MULT00")
					M.OPTIONS:
						go("HUB")
					M.EXIT:
						confirm.ask()
					M.CUSTOM:
						open_custom_maps()
				return
			match i:
				0:
					go("MULT02")
				1:
					go("MULT00")
				2:
					confirm.ask()
				3:
					open_entry(H.MORE_OPTIONS)   # the port's hidden way to the settings
		"MULT02":
			match i:
				0:
					open_load()
				1:
					new_game()
				2:
					go("MULT01")
		"HUB":
			if i == H.CANCEL:
				go("MULT01")
			else:
				open_entry(i)
		"MULT00":
			match i:
				0, 1:
					open_multi(i == 0)
				2:
					go("MULT01")
				3:
					open_browser()


## The map question for a player following a dedicated server (multi_front.gd follow_offer).
func open_follow_offer(f: Dictionary, title: String, n: int) -> void:
	multi = MultiFront.new()
	multi.app = app
	add_child(multi)
	multi.back.connect(_on_multi_back)
	multi.to_creation.connect(_on_multi_creation)
	multi.follow_offer(f, title, n)
	screen.close()


## CREATE NEW GAME / JOIN GAME: the multiplayer screens take over until the game is hosted or joined.
func open_multi(create: bool, browse := false) -> void:
	multi = MultiFront.new()
	multi.app = app
	add_child(multi)
	multi.back.connect(_on_multi_back)
	multi.to_creation.connect(_on_multi_creation)
	if create:
		multi.start_create()
	elif browse:
		multi.start_browser()
	else:
		multi.start_join()
	screen.close()


## SERVER BROWSER, the multiplayer screens' browser form (multi_front.gd).
func open_browser() -> void:
	open_multi(false, true)


## Back from MULT09 or the join list: MULT00 with the fade.
func _on_multi_back() -> void:
	go("MULT00")
	_drop_multi()


func _drop_multi() -> void:
	if multi != null:
		multi.close()
		multi.queue_free()
		multi = null


## The game is hosted or joined: character creation under the network rules (0x321E2; statuses to the lobby). In the
## modern join screens the multiplayer screens wait underneath, so Cancel on the first creation screen goes back one
## step (MULT07 for the host, the join list for a joiner); the original's (0x32215) is MULT00.
var _multi_host := false


var _rejoin := {}   # the server moved on during creation: {target, password, points}


func _on_multi_creation() -> void:
	_rejoin = {}
	_multi_host = Net.is_host()
	if multi != null and not Settings.original_join_screens():
		multi.suspend()
	else:
		_drop_multi()
	back_to = "MULT00"
	if not Net.ended.is_connected(_on_net_ended):
		Net.ended.connect(_on_net_ended)
	creation = Creation.new()
	creation.app = app
	creation.net = Net
	add_child(creation)
	creation.finished.connect(_on_net_created)
	creation.cancelled.connect(_on_creation_cancelled)
	creation.start()


## The game ended while the character was being made (the host left or stopped answering): MULT00 with a message; the
## creation screens go.
func _on_net_ended(reason: String) -> void:
	if creation == null and not _loading:
		return
	if reason in ["moved", "host_left"] and Net.settings.get("dedicated") == true \
			and bool(Net.settings.get("drop_in", false)) and str(Net.get("_join_target")) != "":
		# a match ending threw away the character being made. It is finished in
		# peace, and Done joins the server's match of that moment (app.gd _follow_server)
		_rejoin = {"target": str(Net.get("_join_target")), "password": str(Net.password),
			"points": int(Net.settings.get("points", 0))}
		if creation != null:
			creation.net_moved = true
		return
	if _loading:
		return
	creation.queue_free()
	creation = null
	_drop_multi()
	go("MULT00")
	if NetRules.ENDED_LINES.has(reason):
		screen.message(NetRules.ENDED_LINES[reason])


## Done on the class sheet in a network game: LOADING with the fade, then the game's map (app.start_network_game).
func _on_net_created(carry: Dictionary) -> void:
	_loading = true
	Net.set_status(NetRules.St.LOADING)   # 0x12A43
	_drop_multi()
	go("LOADING")
	if creation != null:
		creation.queue_free()
		creation = null
	if screen.fade != null and screen.fade.running:
		await screen.fade.finished
	for k in 2:
		await get_tree().process_frame
	if app != null and is_inside_tree():
		screen.close()
		if Net.active():
			app.start_network_game(carry, carry.has("personal"))   # a saved character has its race bonus
		elif not _rejoin.is_empty():
			app.follow_created(_rejoin, carry)
		else:
			_loading = false
			go("MULT00")   # the game ended during LOADING


func _on_sure(yes: bool) -> void:
	if yes and app != null:
		app.quit_game("front end: EXIT, YES")


## LOAD GAME / LOAD SAVED GAME: the load screen; its Cancel comes back here.
func open_load() -> void:
	back_to = current
	saveload.open_mode("front")


## NEW GAME: character creation (creation.gd) from NAME THYSELF; Cancel there comes back to the screen NEW GAME was
## chosen on (MULT02, or the modern SELECT SCENARIO).
func new_game() -> void:
	back_to = current if current in ["MULT01", "MULT02"] else "MULT02"
	creation = Creation.new()
	creation.app = app
	add_child(creation)
	creation.finished.connect(_on_created)
	creation.cancelled.connect(_on_creation_cancelled)
	creation.start()
	screen.close()   # the creation screen is open by now, so the game cursor stays (counted)


func _on_creation_cancelled() -> void:
	if creation != null:
		creation.queue_free()
		creation = null
	if multi != null and not Settings.original_join_screens():   # the game left, one multiplayer screen back
		Net.close()
		multi.resume(_multi_host)
		return
	_drop_multi()
	go(back_to)


## No creation node is left.
func _on_created(carry: Dictionary) -> void:
	_loading = true
	go("LOADING")
	if creation != null:
		creation.queue_free()
		creation = null
	if screen.fade != null and screen.fade.running:
		await screen.fade.finished
	for k in 2:   # LOADING is on screen while the level loads
		await get_tree().process_frame
	if app != null and is_inside_tree():
		screen.close()
		if carry.has("personal"):
			app.continue_character(carry)   # a saved character goes on from the level it reached
		else:
			app.start_new_game(carry)


## LOAD on the load screen (0x322F3 -> 0x31CB8): LOADING with the fade, then the saved game. The slot is checked
## first (port): one this version can't read stays on the load screen with the message.
func _on_load_slot(slot: Variant) -> void:   # 0-9, or the autosave
	var r: Dictionary = SaveGame.read(slot)
	if not r["ok"]:
		saveload.message(SaveLoadScreen.string("bad_format"))
		return
	if _coop_load:   # LOAD SAVE on the co-op list: the save is the hosted game's
		if multi != null and multi.resume_picked(r["data"]) == "":
			_coop_load = false
			saveload.finish("loaded")
		else:
			saveload.message(load("res://scripts/net_coop.gd").NOT_COOP_MAP)
		return
	_loading = true
	go("LOADING")
	saveload.finish("loaded")
	if screen.fade != null and screen.fade.running:
		await screen.fade.finished
	for k in 2:   # LOADING is on screen while the level loads
		await get_tree().process_frame
	if app != null and is_inside_tree():
		screen.close()
		app.load_game(slot, true)


## Cancel on the load screen (0x32355, menu code 0x29A): back with the fade to where it was opened (MULT02, or the
## modern SELECT SCENARIO).
func _on_load_screen_done(result: String) -> void:
	if _coop_load:
		_coop_load = false
		return   # back to the co-op level list, still underneath
	if result == "cancelled":
		go(back_to)


## LOAD SAVE on the modern co-op level list: the save list over it.
var _coop_load := false


func open_coop_load() -> void:
	_coop_load = true
	# The multiplayer screens are made after the load screen, so their modal screen took every click and key first;
	# the load screen goes last, ahead of them
	move_child(saveload, -1)
	saveload.open_mode("front")


## A hub entry. The screens are the game's own (SCREEN SIZE, MORE OPTIONS, CONTROLS) or the port's (SOUND, CREDITS),
## each over the hub; their way back closes them and the hub is there underneath.
func open_entry(i: int) -> void:
	match i:
		H.MORE_OPTIONS:
			_options_screen()
			if current == "HUB":
				OptionsScreen.last_group = "general"   # the hub's GENERAL pill: the settings at their GENERAL page
			options.buttons[OptionsScreen.B.DONE]["tooltip"] = BACK_TO_HUB if current == "HUB" else BACK_TO_SCENARIO
			options.from_hub = current == "HUB"
			options.open_options(null)
		H.CONTROLS:
			if controls == null:
				controls = ControlsScreen.new()
				add_child(controls)
				controls.buttons[ControlsScreen.B.EXIT]["tooltip"] = BACK_TO_HUB
			controls.open_controls(null)   # no character: TURN RATE and VIEW / CURSOR are the character's own
			if _controls_help_shown:
				controls.help.close_now()   # the auto page has no character to remember it: once is enough
			_controls_help_shown = true
		H.SOUND:
			if sound == null:
				sound = SoundScreen.new()
				add_child(sound)
				sound.buttons[SoundScreen.B.DONE]["tooltip"] = BACK_TO_HUB
			sound.open_sound()
		H.REPLAY_INTRO:
			if app != null:
				screen.close()
				Sound.stop_music()   # the intro has its own soundtrack; the hub starts track 6 again
				app.play_intro("HUB")
		H.INFO:
			if about == null:
				about = AboutScreen.new()
				add_child(about)
			about.open_about()



func _options_screen() -> CanvasLayer:
	if options == null:
		options = OptionsScreen.new()
		add_child(options)
		options.closed.connect(_on_options_closed)
	return options


## CUSTOM MAPS (11) over SELECT SCENARIO; TEST plays the chosen map (app.test_map), DONE comes back here.
func open_custom_maps(note := "") -> void:
	if custom_maps == null:
		custom_maps = CustomMapsScreen.new()
		add_child(custom_maps)
		custom_maps.test_requested.connect(_on_custom_test)
	custom_maps.open_maps(note)


func _on_custom_test(folder: String) -> void:
	var why: String = app.test_map(folder) if app != null else "no app"
	if why != "":
		custom_maps.message(why)


## MORE OPTIONS opened from the original SELECT SCENARIO: back there as a new visit, so MAIN MENU shows at once.
func _on_options_closed() -> void:
	if current == "MULT01":
		go("MULT01")


func _exit_tree() -> void:
	if screen != null:
		screen.close()
