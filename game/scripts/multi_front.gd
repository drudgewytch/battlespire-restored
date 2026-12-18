extends Node
## The multiplayer front end after MULT00 (GAME.EXE 0x31CDA..0x3201B section 2). Every screen is the original's picture
## with its own button table and tooltips (multi.json) on the menu kit; a change of picture is the sparkle fade.
## - CREATE: MULT09 game type (D / C / T) -> MULT06 level list (by LEVELS.TXT column 4, 0x640CD; the map catalogue
##   adds mod maps) -> DETH00 limits (deathmatch or a C row only) -> MULT07 options -> Create hosts the game (Net)
##   and character creation follows (`to_creation`).
## - JOIN: the join list (MULT06's picture: the LAN games, and the port's address field under it) -> MULT08 password
##   (always) -> MULT03 waiting -> MULT04 denied, or character creation. Back on each screen goes one step back; Back
##   on MULT09 or the join list emits `back` (MULT00 again). BROWSER = the SERVER BROWSER (server_browser.gd
##   draws and drives it; modern menus only); its joins take the same MULT08 / MULT03 / MULT04 steps, and their way
##   back is the browser (`join_back`).

signal back
signal to_creation

const MenuScreen := preload("res://scripts/menu_screen.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const ModMaps := preload("res://scripts/mod_maps.gd")
const TextField := preload("res://scripts/text_field.gd")
const Settings := preload("res://scripts/settings.gd")
const NetSession := preload("res://scripts/net_session.gd")
const ServerBrowser := preload("res://scripts/server_browser.gd")
const ServerAnnouncer := preload("res://scripts/server_announcer.gd")
const MasterClient := preload("res://scripts/master_client.gd")
const JoinCode := preload("res://scripts/join_code.gd")
const FrontArtScript := preload("res://scripts/front_art.gd")
const OptionsList := preload("res://scripts/options_list.gd")
const OptionsArt := preload("res://scripts/options_art.gd")
const ButtonWord := preload("res://scripts/button_word.gd")
const OptionsScreenScript := preload("res://scripts/options_screen.gd")

const LIST_RECT := Rect2(41, 85, 562, 303)   # the list box 0x16CFE's region (41,85)-(603,388)
const LIST_LINE := 16.0                       # 16 px rows (font 1)
const LIST_ROWS := 18
const LIST_BAR := Color8(66, 66, 132)         # the list box's bar (0x16FDB)
const HEADER_AT := Vector2(320, 27)           # the header line (frames 0x345D5 / 0x3437B), centred
const DCLICK_MS := 8 * 54.925                 # the default double-click window
const ADDRESS_RECT := Rect2(41, 420, 459, 26) # port: the direct address field under the list
const ADDRESS_TIP := "Type an address (a name or number, :port optional) to join that game directly."
const ADDRESS_EMPTY := "[ Type an address to join directly ]"   # JOIN CODES original
const CODE_TIP := "Type the host's join code (like BS-7Q4K2M) or an address, then press Enter."
const CODE_EMPTY := "[ Type a join code or address ]"   # the box says it takes a code
const DENIED_X := 310.0                       # MULT04's five lines (0x34B42): centred at x 310, y 300..380
const DENIED_Y := 300.0
const DENIED_STEP := 20.0
const DETH_VALUE_X := 400.0                   # DETH00's values "%d" centred at x 400 (0x36EE0)
const DETH_VALUE_Y := [278.0, 328.0, 376.0]
const DETH_ENTRY := [Vector2(360, 280), Vector2(360, 328), Vector2(360, 376)]   # the number entries
const DETH_KEYS := ["time", "points", "kills"]
const GLOW_X := [116, 201, 287, 372, 457]     # MULT07 (0x348EE): GLOW over the chosen points, y 283
const GLOW_Y := 283
const GLOW_MON_X := [240, 327]                # and monsters on / off, y 383
const GLOW_MON_Y := 383
const NAME_AT := Vector2(320, 98)             # the game name centred, or the placeholder
const NAME_ENTRY := Vector2(117, 98)
const PASS_AT := Vector2(320, 193)
const PASS_ENTRY := Vector2(117, 193)
const JOIN_PASS_AT := Vector2(320, 209)       # MULT08 (0x34AE4)
const JOIN_PASS_ENTRY := Vector2(134, 209)
## Port (Settings.port_tooltips): why MULT04 came up, as a top message.
const REASONS := {"password": "The game asked for a different password.", "full": "The game is full.",
	"started": "That game has already started.", "map": "Your copy of this map differs from the host's.",
	"no_map": "You don't have this game's map.", "version": "The host runs a different version of Battlespire Restored.",
	"no_answer": "No game answered at that address.", "host_left": "The host closed the game.",
	"connect": "That address could not be reached.", "booted": "You were booted from the game.",
	"data": "Your converted game data and the host's come from different converter versions.",
	"exe": "Your GAME.EXE and the host's are different versions of the game.",
	"banned": "That server has banned this computer.", "kicked": "The host's checks removed you from the game.",
	"moved": "The game moved on to the next level: join again.", "character": "The host refused your character.",
	"idle": "You were removed for inactivity.", "admin": "The server removed you from the game.",
	"ban": "That server has banned this computer.",
	"no_master": "Join codes need a master server (the SERVER BROWSER's MASTER field).",
	"code_unknown": "No game has that join code.", "relay_busy": "The master's relay is full: try again soon."}
## Map download (not original): a game on a mod map this machine lacks offers the map (MAPDL: MULT03's picture with the
## question or the progress, DOWNLOAD and CANCEL). Its failures always say why (the original has no such screen to keep
## plain).
const MAP_REASONS := {"map_check": "The map from that game failed its check.",
	"map_game": "The map from that game holds the original's files.",
	"map_stopped": "The download stopped. Try joining again.", "map_busy": "Busy: try again in a moment.",
	"map_converter": "Map downloads need the converter. Reinstall to download maps."}
const MAPDL_YES := Rect2(240, 416, 160, 32)   # where MULT03's WAITING FOR RESPONSE was (mapdl_art)
const MAPDL_LINE_Y := 388.0                   # its question or progress, between the creature and the pill
const MAPDL_TEXT := Rect2i(166, 412, 328, 38) # MULT03's painted words
const MAPDL_YES_TIP := "Download this game's map, check it against your copy of Battlespire, then join."
const MAPDL_NO_TIP := "Don't download: back to the list."
var dl_title := ""                            # MAPDL: the map's name
var dl_bytes := 0
var dl_done := 0
var dl_phase := ""                            # "offer", "downloading", "checking"
const NET_FAILED := "Could not start the network game: port %d is already in use."   # port (0x31D20's place)
## 8-bots: the port's row under MULT07's buttons for deathmatch and team games: BOTS and SKILL.
const BOTS_RECT := Rect2(41, 436, 150, 32)    # the bottom row's pills (in the game's own pill art)
const SKILL_RECT := Rect2(199, 436, 150, 32)
## The network settings belong to the game being set up, not to a menu of their own. MULT07's SETTINGS pill (bottom
## row, right) opens GAME SETTINGS over it: the MORE OPTIONS screen itself (the game's own SCREEN00 panel, pills and
## gold lettering; settings screens look like the game's), showing only the rows for the mode being hosted. The values
## are the same remembered settings (options_list.gd rows on the hidden page), so dedicated servers and the tests read
## them as before. Its DONE (Esc) comes back to MULT07.
const SETTINGS_RECT := Rect2(357, 436, 150, 32)
const SETTINGS_LABEL := "GAME SETTINGS"   # the pop-up's own name (SETTINGS alone is the hub's screen)
const SETTINGS_TIP := "Settings for this game: listing, join codes, checks and the mode's own rules."
const SETTINGS_TITLE := "GAME SETTINGS"
const SETTINGS_BACK_TIP := "Back to the game's options."
const HOSTED_ROWS := ["list_games", "original_join_codes", "host_checks", "saved_chars"]   # every hosted game
const COOP_ROWS := ["original_coop", "difficulty", "coop_pause", "drop_in", "level_check"]   # DIFFICULTY
const PVP_ROWS := ["original_time_limit", "bot_chat", "drop_in"]
const BOTS_TIP := "Computer players to fill the game (not in the original). Right-click goes back."
const SKILL_TIP := "How well the computer players play (not in the original). Right-click goes back."
const BOT_CHOICES := [0, 1, 2, 3, 4, 5, 6, 7, -2, -3, -4, -5, -6, -7, -8]   # n bots, or -n = FILL to n players
const BotSkill := preload("res://scripts/bot_skill.gd")
const CoopUnlock := preload("res://scripts/coop_unlock.gd")
const COOP_POINTS := "Co-op games use the single player points."
const COOP_MONSTERS := "Co-op games always have monsters."
## LOAD SAVE on the modern co-op level list hosts the game from a save.
const LOAD_SAVE_RECT := Rect2(36, 436, 150, 32)   # bottom left, under the list frame's left edge (was beside Done)
const LOAD_SAVE_LABEL := "LOAD SAVE"
const LOAD_SAVE_TIP := "Host the game from a saved game. Friends get their saved characters back."
const CoopSaveScript := preload("res://scripts/coop_save.gd")

var app: Node = null
var net: Node = null                          # the Net autoload (tests: their own session)
var screen: CanvasLayer = null
var current := ""
var type := NetRules.Type.COOP
var rows: Array = []                          # LIST: catalogue rows; JOIN: the LAN games
var sel := -1
var top := 0
var row: Dictionary = {}                      # the picked map
var limits := {"time": 0, "points": 0, "kills": 0}
var points := NetRules.DEFAULT_POINTS
## [0xDA40E] monsters on: a global set to 1 at start-up (0x14972) and by YES, cleared by NO and by a C row's MULT07
## (0x346A1); it is not reset between games.
static var monsters_global := true
var monsters: bool:
	get:
		return monsters_global
	set(v):
		monsters_global = v
var game_name := TextField.new(NetRules.NAME_MAX)
var game_pass := TextField.new(NetRules.NAME_MAX)
var limit_fields := [TextField.new(4, true), TextField.new(7, true), TextField.new(4, true)]
var join_pass := TextField.new(NetRules.NAME_MAX)
var address := TextField.new(64)
var editing: RefCounted = null
var target := {}                              # the game being joined: {ip, port}
var bot_choice := 0                           # 8-bots: index into BOT_CHOICES (0 bots on every visit)
var bot_skill := BotSkill.DEFAULT
var settings_screen: CanvasLayer = null       # GAME SETTINGS (options_screen.gd), made when first opened
var reason := ""
var _over := Node2D.new()
var _clock := 0.0
var _last_click := {"row": -1, "ms": -100000.0}
var browser: RefCounted = null                # the SERVER BROWSER while it is in use
var join_back := "JOIN"                       # where MULT08 / MULT03 / MULT04 go back to


func _ready() -> void:
	add_to_group("multi_front")   # help_page.gd: no automatic help in multiplayer flows
	if net == null:
		net = get_node_or_null("/root/Net")
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.pressed.connect(_on_pressed)
	screen.other_key.connect(_on_key)
	screen.clicked_empty.connect(_on_empty)
	screen.wheel.connect(func(step: int) -> void: _scroll(step))
	screen.right_pressed.connect(_on_right_pressed)
	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)
	screen.root.move_child(_over, screen.root.get_child_count() - 3)   # under the messages and the tooltip
	net.games_changed.connect(_on_games)
	net.join_result.connect(_on_join_result)
	net.map_offer.connect(_on_map_offer)
	net.map_progress.connect(func(done: int, total: int) -> void:
		dl_done = done
		dl_bytes = total
		_over.queue_redraw())
	net.map_state.connect(_on_map_state)


func _process(delta: float) -> void:
	_clock += delta * 1000.0
	if current == "BROWSER" and browser != null:
		browser.process(delta)
	if editing != null:
		_over.queue_redraw()


## CREATE NEW GAME (MULT00 -> 0x31D3A): the game type.
func start_create() -> void:
	go("MULT09")


## JOIN GAME (MULT00 -> 0x31FFB): the list, querying the LAN.
func start_join() -> void:
	if net.start_browse() != OK:
		screen.message(NetRules.text("net_init_failed"))
	# A started game leaves the LAN list, so a player who dropped out finds its game's address typed in
	if rejoin_ready() and address.text == "":
		address.text = str(net.rejoin_target)
	go("JOIN")


## SERVER BROWSER (MULT00's third pill, modern menus): the internet and LAN games in one list.
func start_browser() -> void:
	if net.start_browse() != OK:
		screen.message(NetRules.text("net_init_failed"))
	go("BROWSER")


## The game is hosted or joined and character creation takes over; this node waits, hidden and deaf to the session, so
## Cancel on creation's first screen can come back one step (`resume`).
func suspend() -> void:
	_stop_edit(false)
	current = ""
	if browser != null:
		browser.leave()
	if screen.is_open:
		screen.close()


## Back from creation's first screen (the game already left): the host to MULT07 as it was set, a joiner to the list it
## joined from (the join list or the SERVER BROWSER).
func resume(was_host: bool) -> void:
	go("MULT07" if was_host else join_back)


## The browser's Cancel (Esc): MULT00 again.
func browser_back() -> void:
	net.stop_browse()
	if browser != null:
		browser.leave()
	back.emit()


## The browser picked a game: MULT08 when it asks for a password, else straight to MULT03.
func join_from_browser(t: Dictionary, needs_password: bool) -> void:
	target = t
	join_back = "BROWSER"
	if needs_password:
		go("MULT08")
	else:
		join_pass.text = ""
		try_join()


## A reconnect is possible: this machine holds the dropped game's token and the character it left with.
func rejoin_ready() -> bool:
	return str(net.get("rejoin_token")) != "" and str(net.get("rejoin_target")) != "" and app != null \
		and app.get("net_last_carry") is Dictionary and not (app.get("net_last_carry") as Dictionary).is_empty()


## The server browser's green ball reads Join, not MULT06's Done; the LAN join list keeps Done.
const JOIN_WORD := "Join"
const JOIN_BALL_RECT := Rect2i(526, 441, 41, 11)   # MULT06 Done lettering: x 533-559, y 443-449 (as MULT10's)
var _join_art: Texture2D = null
func _join_ball() -> void:
	if _join_art == null:
		var src := OptionsArt.source("MULT06")
		if src != null:
			_join_art = ImageTexture.create_from_image(ButtonWord.relabel(src, JOIN_WORD, JOIN_BALL_RECT))
	if _join_art != null:
		screen.art.texture = _join_art


func go(pic: String) -> void:
	_stop_edit(false)
	current = pic
	var old: Texture2D = SparkleFade.capture(get_viewport()) if screen.is_open else null
	screen.press_fx = pic == "BROWSER"   # the pressed look: the port's SERVER BROWSER only
	match pic:
		"LIST":
			var t6 := NetRules.table("MULT06").duplicate()
			if coop_locked():
				t6.append(_rect_button(LOAD_SAVE_RECT, LOAD_SAVE_TIP, null))
			screen.setup("MULT06", t6)
			CoopSaveScript.resume_data = {}   # a game from a save starts again here
			CoopSaveScript.absent = {}
			rows = MapCatalogue.listed_for_type(type)
			if coop_locked() and not dev_levels():   # modern co-op offers the levels the host has reached
				rows = CoopUnlock.filter_rows(rows, CoopUnlock.host_play())
			sel = -1
			top = 0
		"BROWSER":
			if not net.browsing():
				net.start_browse()
			if browser == null:
				browser = ServerBrowser.new(self, net)
			join_back = "BROWSER"
			screen.setup("MULT06", browser.table())
			_join_ball()
			browser.enter()
		"JOIN":
			join_back = "JOIN"
			if not net.browsing():
				net.start_browse()   # back from MULT03 / MULT04 / MULT08: the list lives again
			var t := NetRules.table("JOIN").duplicate()
			t.append({"rect": [int(ADDRESS_RECT.position.x), int(ADDRESS_RECT.position.y), int(ADDRESS_RECT.end.x), int(ADDRESS_RECT.end.y)],
				"flags": [35, 0], "key": null, "tooltip": ADDRESS_TIP if Settings.original_join_codes() else CODE_TIP})
			screen.setup("MULT06", t)
			rows = net.games.duplicate()
			sel = clampi(sel, -1, rows.size() - 1)
		"DETH00":
			limits = {"time": 0, "points": 0, "kills": 0}   # code (0x37095): all off on entry (TIME LIMIT original)
			if not Settings.original_time_limit():   # a match must end; 15 min plus 25 kills, or 10 captures on a flag map
				limits["time"] = NetRules.limit_on("time", c_row())
				if c_row():
					limits["points"] = NetRules.limit_on("points", true)
				else:
					limits["kills"] = NetRules.limit_on("kills", false)
			for f: RefCounted in limit_fields:
				f.text = ""
			screen.setup(pic, NetRules.table(pic))
		"MULT07":
			if c_row():
				monsters = false   # code (0x346A1): no monsters on a flag map
			elif coop_locked():
				monsters = true   # modern co-op keeps monsters on
				points = CoopUnlock.POINTS   # and single player's points
			elif type != NetRules.Type.COOP:
				monsters = false   # deathmatch and team games open with monsters off
			bot_choice = 0   # no bots unless the host asks, every time
			screen.setup(pic, mult07_table())
		"MULT08":
			join_pass.text = ""
			screen.setup(pic, NetRules.table(pic))
			if ring_menus():   # on the plate, the password band on the first pill row
				screen.art.texture = FrontArtScript.texture_of("pass", FrontArtScript.password_screen(PASS_TITLE))
				screen.buttons[0]["rect"] = FrontArtScript.FIELD_RECT   # the band is the plaque's pill under the title
		"MAPDL":
			var t := NetRules.table("MULT03").duplicate()
			t[0] = (t[0] as Dictionary).duplicate()
			t[0]["tooltip"] = MAPDL_NO_TIP   # the picture's own red Cancel (Esc)
			t.append(_rect_button(MAPDL_YES, MAPDL_YES_TIP, null))
			screen.setup("MULT03", t)
			var art := mapdl_art()
			if art != null:
				screen.art.texture = art
		"MULT09":
			screen.setup(pic, type_table())
			if ring_menus():   # on MULT01's plate, so the blades don't move after MULT00
				screen.art.texture = FrontArtScript.texture_of("type", FrontArtScript.ring_menu("MULT09", type_tops(), []))
		_:
			screen.setup(pic, NetRules.table(pic))
	if not screen.is_open:
		screen.open()
	else:
		screen.start_fade(old)
	_over.queue_redraw()


## The modern ring menus (MULT00's SERVER BROWSER form) keep the blade ring of SELECT SCENARIO.
static func ring_menus() -> bool:
	return not Settings.original_join_screens() and FrontArtScript.available()


const PASS_TITLE := "PASSWORD"


## MULT08's password: the original's places, or centred in the field under the title on the plate (modern menus).
static func pass_at() -> Vector2:
	return Vector2(FrontArtScript.HEADER_CX, FrontArtScript.FIELD_TEXT_Y) if ring_menus() else JOIN_PASS_AT


## MULT09's buttons, the three pills on the plate's rows in the modern menus. There COOPERATIVE sits on the first row
## and DEATHMATCH under it (TYPE_ROWS); the buttons keep their indexes and hot keys (D, C, T). The original join
## screens keep the original's order.
const TYPE_ROWS := [1, 0, 2]   # the plate row of DEATHMATCH, COOPERATIVE, TEAM VS TEAM


static func type_table() -> Array:
	var t := NetRules.table("MULT09").duplicate(true)
	if ring_menus():
		for i in mini(3, t.size()):
			var r: Array = t[i]["rect"]
			var top0: int = FrontArtScript.MAIN_ROWS[TYPE_ROWS[i]]
			t[i]["rect"] = [r[0], top0, r[2], top0 + (int(r[3]) - int(r[1]))]
	return t


## The MULT09 pills (their tops in MULT09's picture) in plate-row order for the modern picture.
static func type_tops() -> Array:
	var out := [0, 0, 0]
	for i in 3:
		out[TYPE_ROWS[i]] = FrontArtScript.TYPE_PILLS[i]
	return out


## GAME SETTINGS' pill: bottom left where no BOTS / SKILL row is (co-op, flag, as LOAD SAVE on the level list), else
## to the right of that row.
func settings_rect() -> Rect2:
	return SETTINGS_RECT if bots_row() else Rect2(LOAD_SAVE_RECT.position, SETTINGS_RECT.size)


## MULT07's buttons: the original's, then BOTS / SKILL (deathmatch and team; never co-op), then SETTINGS....
func mult07_table() -> Array:
	var t7 := NetRules.table("MULT07").duplicate()
	var extra := [[settings_rect(), SETTINGS_TIP]]
	if bots_row():   # 8-bots: the port's BOTS / SKILL row
		extra = [[BOTS_RECT, BOTS_TIP], [SKILL_RECT, SKILL_TIP]] + extra
	for e: Array in extra:
		t7.append(_rect_button(e[0], e[1], null))
	return t7


static func _rect_button(r: Rect2, tip: String, key: Variant) -> Dictionary:
	return {"rect": [int(r.position.x), int(r.position.y), int(r.end.x), int(r.end.y)], "flags": [35, 0], "key": key, "tooltip": tip}


## SETTINGS...' index in MULT07's table.
func settings_index() -> int:
	return NetRules.table("MULT07").size() + (2 if bots_row() else 0)


## The settings GAME SETTINGS shows for the mode being hosted.
func settings_ids() -> Array:
	var mode_rows: Array = COOP_ROWS if type == NetRules.Type.COOP else PVP_ROWS
	if type == NetRules.Type.COOP or type == NetRules.Type.TEAM:
		mode_rows = mode_rows + ["friendly_fire"]   # games with partners or teammates
	return HOSTED_ROWS + mode_rows


func open_settings() -> void:
	if settings_screen == null:
		settings_screen = OptionsScreenScript.new()
		add_child(settings_screen)
		settings_screen.closed.connect(func() -> void: _over.queue_redraw())
	_over.queue_redraw()
	settings_screen.only_ids = settings_ids()
	settings_screen.title = SETTINGS_TITLE
	settings_screen.buttons[settings_screen.B.DONE]["tooltip"] = SETTINGS_BACK_TIP
	settings_screen.open_options(null)


func settings_up() -> bool:
	return settings_screen != null and settings_screen.is_open


## A bottom-row pill (BOTS, SKILL, SETTINGS): SCREEN00's DONE pill sized to the box, its words in the menu lettering.
func _pill(r: Rect2, text: String) -> void:
	var extra := int(r.size.x) - OptionsArt.DONE_SRC.size.x
	var p: Texture2D = OptionsArt.texture_of("pill_blank%d" % extra, OptionsArt.short_pill(true, extra))
	if p != null:
		_over.draw_texture(p, Vector2(r.position.x, r.get_center().y - p.get_height() / 2.0))
	var w := OptionsArt.word(text)
	var t: Texture2D = OptionsArt.texture_of("w" + text.to_upper(), w)
	var fit := minf(1.0, (r.size.x - 34.0) / maxf(1.0, w.get_width()))   # inside the pill's round ends
	_over.draw_texture_rect(t, Rect2(Vector2(roundf(r.get_center().x - w.get_width() * fit / 2.0),
		roundf(r.get_center().y - w.get_height() * fit / 2.0)), Vector2(w.get_size()) * fit), false)


## 8-bots: MULT07 shows the bots row for deathmatch and team games only (never co-op).
func bots_row() -> bool:
	return type != NetRules.Type.COOP


func bots_label() -> String:
	var v: int = BOT_CHOICES[bot_choice]
	return "BOTS: %s" % (str(v) if v >= 0 else "FILL %d" % -v)


## A modern co-op game (CO-OP MODERN): the host's reached levels, monsters on, single player's points. (testing): with
## the developer key's rule (debug builds only) the co-op list offers every level. The test app keeps the player's
## rule (its runs are debug builds too).
func dev_levels() -> bool:
	return app != null and bool(app.get("dev_key_enabled")) and not app.has_method("_test_main")


func coop_locked() -> bool:
	return type == NetRules.Type.COOP and not Settings.original_coop()


func c_row() -> bool:
	return str(row.get("letter", "")) == "C"


func _on_pressed(i: int) -> void:
	if settings_up():
		return   # GAME SETTINGS is over MULT07 and takes the clicks
	if editing != null and editing != address:
		_stop_edit(true)   # a click elsewhere commits the open entry (0x36E81 does it for Continue)
	match current:
		"MULT09":
			if i <= 2:
				type = [NetRules.Type.DEATHMATCH, NetRules.Type.COOP, NetRules.Type.TEAM][i]
				go("LIST")
			else:
				back.emit()
		"LIST":
			if i == 0:
				pick()
			elif i == 2:
				load_save_pressed()
			else:
				go("MULT09")
		"DETH00":
			if i <= 5:
				var k: String = DETH_KEYS[i / 2]
				limits[k] = NetRules.limit_on(k, c_row()) if i % 2 == 0 else 0
				limit_fields[i / 2].text = ""
			elif i <= 8:
				_edit(limit_fields[i - 6], true)
			elif i == 9:
				go("MULT07")
			else:
				go("LIST")
		"MULT07":
			if i <= 4:
				if coop_locked():
					screen.message(COOP_POINTS)
				else:
					points = NetRules.POINT_CHOICES[i]
			elif i == 5:
				_edit(game_name, false)
			elif i == 6:
				_edit(game_pass, false)
			elif i == 7:
				if c_row():
					screen.message(NetRules.text("no_monsters"))   # 0x34844
				else:
					monsters = true
			elif i == 8:
				if coop_locked():
					screen.message(COOP_MONSTERS)
				else:
					monsters = false
			elif i == 9:
				create()
			elif i == settings_index():
				open_settings()
			elif i == 11:
				bot_choice = (bot_choice + 1) % BOT_CHOICES.size()
			elif i == 12:
				bot_skill = BotSkill.next(bot_skill)
			else:
				go("DETH00" if NetRules.has_limits(type, str(row.get("letter", ""))) else "LIST")
		"BROWSER":
			if browser != null:
				browser.pressed(i)
		"JOIN":
			if i == 0:
				join_selected()
			elif i == 1:
				net.stop_browse()
				back.emit()
			else:
				_edit(address, false)
		"MULT08":
			if i == 0:
				_edit(join_pass, true)   # 0x34A97 clears the buffer
			elif i == 1:
				try_join()
			else:
				go(join_back)
		"MULT03":
			net.close()
			go(join_back)
		"MAPDL":
			if i == 1 and dl_phase == "offer":
				dl_phase = "downloading"
				net.accept_map()
			elif i != 1:
				cancel_map()
		"MULT04":
			go(join_back)
	_over.queue_redraw()


## MULT04 has one button (Done, Enter); the port lets Esc take the same way back (menu rule: one way back).


func _on_right_pressed(i: int) -> void:
	if settings_up():
		return
	if current == "BROWSER" and browser != null:
		browser.right_pressed(i)
	elif current == "MULT07" and bots_row() and i == 11:
		bot_choice = posmod(bot_choice - 1, BOT_CHOICES.size())
	elif current == "MULT07" and bots_row() and i == 12:
		bot_skill = BotSkill.next(bot_skill, -1)
	_over.queue_redraw()


## PICK (0x344D5): the selected row, its play number; DETH00 for deathmatch or a C row, else MULT07.
func pick() -> void:
	if sel < 0 or sel >= rows.size():
		screen.message(NetRules.text("no_level_selected"))
		return
	var chk: Dictionary = ModMaps.check_row(rows[sel], ModMaps.use_for_type(type))   # 11: a mod map's check (R11-12)
	if not (chk["errors"] as Array).is_empty():
		screen.message(str(chk["errors"][0]))
		return
	row = rows[sel]
	go("DETH00" if NetRules.has_limits(type, str(row.get("letter", ""))) else "MULT07")


## LOAD SAVE: the save list (the front end's load screen); a pick comes back to resume_picked.
func load_save_pressed() -> void:
	var fe: Node = get_parent()
	if fe != null and fe.has_method("open_coop_load"):
		fe.open_coop_load()


## A save picked for hosting: its co-op map, then MULT07 as for a picked level. "" or why not.
func resume_picked(data: Dictionary) -> String:
	var why := CoopSaveScript.host_resume(data, net)
	if why != "":
		screen.message(load("res://scripts/net_coop.gd").NOT_COOP_MAP)
		return why
	var r: Dictionary = CoopSaveScript.map_row_for(str(data.get("level", "")))
	row = r
	for k in rows.size():
		if str(rows[k].get("id", "")) == str(r.get("id", "")):
			row = rows[k]
			sel = k
	go("MULT07")
	return ""


## Create (0x34889): the name required (both strings trimmed), then the game is hosted with its advert.
func create() -> void:
	game_name.text = game_name.text.strip_edges()
	game_pass.text = game_pass.text.strip_edges()
	if game_name.text == "":
		screen.message(NetRules.text("need_name"))
		return
	var cfg := settings()
	var err: Error = net.host_game(cfg, game_pass.text)
	if err != OK:
		screen.message(NET_FAILED % int(net.port))
		return
	net.stop_browse()
	# LIST GAMES on and a master set: the game goes on the master server's list
	if Settings.list_games() and MasterClient.configured_url() != "":
		ServerAnnouncer.attach(net, MasterClient.configured_url())
	if not Settings.original_join_codes() and MasterClient.configured_url() != "":
		JoinCode.host(net, MasterClient.configured_url())   # a join code for friends behind NATs
	to_creation.emit()


## The game's public settings: the 11-byte block's fields, the map by id and hash, the advert text.
func settings() -> Dictionary:
	var s := NetRules.settings_block({"type": type, "play": int(row.get("play", 1)), "row": int(row.get("row", -1)),
		"monsters": monsters, "points": points, "time": int(limits["time"]), "point_limit": int(limits["points"]),
		"kill_limit": int(limits["kills"])})
	s["name"] = game_name.text
	s["original_time_limit"] = Settings.original_time_limit()   # TIME LIMIT is the host's, for everyone
	s["original_ctf"] = Settings.original_ctf()   # FLAG GAME is the host's, for everyone
	s["original_item_respawn"] = Settings.original_item_respawn()   # : the host's, for everyone
	s["original_pvp_magic"] = Settings.original_pvp_magic()
	s["original_pvp_bows"] = Settings.original_pvp_bows()
	s["original_pvp_items"] = Settings.original_pvp_items()
	s["original_respawn_spot"] = Settings.original_respawn_spot()   # the host's, for everyone
	s["original_start_spots"] = Settings.original_start_spots()   # the host's, for everyone
	s["original_coop"] = Settings.original_coop()   # CO-OP is the host's, for everyone
	s["coop_pause"] = Settings.coop_pause()   # CO-OP PAUSE too
	s["difficulty"] = Settings.difficulty()   # modern co-op plays at the host's (difficulty.gd level)
	s["original_spell_effects"] = Settings.original_spell_effects()   # the host's, for everyone (spells.gd game_rules)
	s["original_stealth_backstab"] = Settings.original_stealth_backstab()
	s["friendly_fire"] = Settings.friendly_fire()   # the host's, for everyone
	if type == NetRules.Type.COOP and not CoopSaveScript.resume_data.is_empty():   # a game from a save: its characters
		s["resume_salt"] = "%08x%08x" % [randi(), randi()]
		s["resume"] = CoopSaveScript.resume_list(CoopSaveScript.absent, str(s["resume_salt"]))
	s["drop_in"] = Settings.drop_in()   # DROP-IN, SAVED CHARS and LEVEL CHECK are the host's too
	s["original_mp_join"] = Settings.original_mp_join()   # deathmatch and team joining after the start
	s["saved_chars"] = Settings.saved_chars()
	s["level_check"] = Settings.level_check()
	if bots_row():   # 8-bots: the host's own (bot_roster.gd); the clients never use them
		var v: int = BOT_CHOICES[bot_choice]
		s["bots"] = maxi(v, 0)
		s["bot_fill"] = -v if v < 0 else 0
		s["bot_skill"] = bot_skill
	s["info"] = NetRules.info_string(game_name.text, str(row.get("code", "")), type, points, monsters)
	s["map"] = str(row.get("id", ""))
	s["hash"] = MapCatalogue.content_hash(row)
	s["file"] = str(row.get("file", ""))
	s["code"] = str(row.get("code", ""))
	s["letter"] = str(row.get("letter", "N"))
	s["title"] = MapCatalogue.label(row)   # map download: the joiner's offer names the map
	return s


## JOIN (0x34316): a typed address wins over the list; else the selected game; else the message.
func join_selected() -> void:
	var a := address.text.strip_edges()
	if a != "":
		target = parse_address(a)
		if JoinCode.is_code(a) and not Settings.original_join_codes():
			target = {"code": JoinCode.normal(a), "ip": "", "port": 0}   # a join code, not an address
		go("MULT08")
		return
	if sel < 0 or sel >= rows.size():
		screen.message(NetRules.text("no_game_selected"))
		return
	target = {"ip": str(rows[sel]["ip"]), "port": int(rows[sel]["port"])}
	go("MULT08")


## "host", "host:port" -> {ip, port} (the game port by default).
static func parse_address(a: String) -> Dictionary:
	if a.begins_with("[") and a.contains("]"):   # [IPv6]:port
		var e := a.find("]")
		var rest := a.substr(e + 1)
		return {"ip": a.substr(1, e - 1), "port": int(rest.substr(1)) if rest.begins_with(":") and rest.substr(1).is_valid_int() else NetSession.GAME_PORT}
	if a.count(":") > 1:
		return {"ip": a, "port": NetSession.GAME_PORT}   # a bare IPv6 address
	var k := a.rfind(":")
	if k > 0 and a.substr(k + 1).is_valid_int():
		return {"ip": a.left(k), "port": int(a.substr(k + 1))}
	return {"ip": a, "port": NetSession.GAME_PORT}


## Try (MULT08, 0x322F3 -> 0x7716C): the join request with the password; MULT03 waits for the answer.
func try_join() -> void:
	_stop_edit(true)
	net.stop_browse()
	reason = ""
	if target.has("code"):   # resolve, punch, relay (join_code.gd); the answer comes as join_result
		if MasterClient.configured_url() == "":
			_on_join_result(false, "no_master")
			return
		JoinCode.join(net, str(target["code"]), join_pass.text.strip_edges(), MasterClient.configured_url())
		go("MULT03")
		return
	if net.join_game(str(target.get("ip", "")), int(target.get("port", NetSession.GAME_PORT)), join_pass.text.strip_edges()) != OK:
		_on_join_result(false, "connect")
		return
	go("MULT03")


func _on_join_result(ok: bool, why: String) -> void:
	if current == "MAPDL":
		current = "MULT03"   # the download ended: its answer is the join's
	if current != "MULT03" and not (current == "MULT08" and not ok):
		return
	if ok:
		# A reconnect goes straight back into the running game with the character it left with
		if why == "rejoin" and app != null and app.has_method("rejoin_network_game") and not (app.get("net_last_carry") as Dictionary).is_empty():
			app.rejoin_network_game.call_deferred()
			return
		var kept := kept_here()
		if why == "dropin" and not kept.is_empty() and int(net.settings.get("points", 0)) == int(kept["points"]):
			app.start_network_game.call_deferred(kept["carry"], true)   # the character it followed with
			return
		to_creation.emit()
		return
	reason = why
	go("MULT04")
	if MAP_REASONS.has(why):
		screen.message(MAP_REASONS[why])
	elif Settings.port_tooltips() and REASONS.has(why):
		screen.message(REASONS[why])
	if not kept_here().is_empty():
		screen.message(app.KEPT_LINE)


# --- map download ---------------------------------------------------------------------------------------------

static func size_text(n: int) -> String:
	return "%.1f MB" % (n / 1048576.0) if n >= 1048576 else "%d KB" % maxi(1, ceili(n / 1024.0))


static func offer_line(title: String, n: int) -> String:
	return "This game uses %s (%s). Download it?" % [title, size_text(n)]


static func progress_line(title: String, pct: int) -> String:
	return "Downloading %s... %d%%" % [title, pct]


static func checking_line(title: String) -> String:
	return "Checking %s..." % title


## The line MAPDL shows now.
func dl_line() -> String:
	match dl_phase:
		"offer":
			return offer_line(dl_title, dl_bytes)
		"downloading":
			return progress_line(dl_title, int(100.0 * dl_done / maxf(1.0, dl_bytes)))
		"checking":
			return checking_line(dl_title)
	return ""


## MULT03 without its painted WAITING FOR RESPONSE (the buttons lay over it): the stone just above and below the words
## over them, blended where they meet.
static var _mapdl_art: Texture2D = null
static func mapdl_art() -> Texture2D:
	if _mapdl_art != null:
		return _mapdl_art
	var src: Texture2D = MenuScreen.texture("MULT03")
	var img: Image = src.get_image() if src != null else null
	if img == null or img.get_size() != Vector2i(640, 480):
		return null
	img.convert(Image.FORMAT_RGBA8)
	var r := MAPDL_TEXT
	var old: Image = img.duplicate()
	for y in range(r.position.y, r.end.y):
		var k := smoothstep(424.0, 436.0, float(y))
		var up := y - 28                  # rows 384 up: under the creature's feet
		var down := mini(y + 30, 479)     # rows 450 up: the picture's last
		for x in range(r.position.x, r.end.x):
			img.set_pixel(x, y, old.get_pixel(x, up).lerp(old.get_pixel(x, down), k))
	_mapdl_art = ImageTexture.create_from_image(img)
	return _mapdl_art


## The dedicated server this player follows went on to a map this machine lacks (app.gd _follow_server): the same
## question as a first join. app.net_kept keeps the character for the join after it.
func follow_offer(f: Dictionary, title: String, n: int) -> void:
	if JoinCode.is_code(str(f["target"])):
		target = {"code": str(f["target"]), "ip": "", "port": 0}
	else:
		var at := str(f["target"]).rsplit(":", true, 1)
		target = {"ip": at[0], "port": int(at[1])}
	join_back = "JOIN"
	current = "MULT03"
	_on_map_offer(title, n)


## The character kept for the server being joined (app.net_kept), {} when there is none.
func kept_here() -> Dictionary:
	var k: Variant = app.get("net_kept") if app != null else null
	var to := str(target["code"]) if target.has("code") else "%s:%d" % [str(target.get("ip", "")), int(target.get("port", NetSession.GAME_PORT))]
	return k if k is Dictionary and str((k as Dictionary).get("target", "")) == to else {}


func _on_map_offer(title: String, n: int) -> void:
	if current != "MULT03" and current != "MAPDL":   # MAPDL: the server went on to another map while it asked
		net.decline_map()   # nobody to ask
		return
	dl_title = title
	dl_bytes = n
	dl_done = 0
	dl_phase = "offer"
	go("MAPDL")


func _on_map_state(state: String) -> void:
	if current != "MAPDL":
		return
	if state == "checking":
		dl_phase = "checking"
		_over.queue_redraw()
	elif state == "installed":
		dl_phase = ""
		go("MULT03")   # the join goes on


## CANCEL (or Esc) on MAPDL: the download and its check stop, nothing is kept, back to where the join started.
func cancel_map() -> void:
	dl_phase = ""
	net.decline_map()
	go(join_back)
	if not kept_here().is_empty():
		screen.message(app.KEPT_LINE)


func _on_games() -> void:
	if current == "BROWSER" and browser != null:
		browser.on_lan_changed()
		return
	if current != "JOIN":
		return
	var was: Variant = rows[sel] if sel >= 0 and sel < rows.size() else null
	rows = net.games.duplicate()
	sel = -1
	if was != null:
		for k in rows.size():
			if rows[k]["ip"] == was["ip"] and rows[k]["port"] == was["port"]:
				sel = k
	_over.queue_redraw()


# --- the list box (0x16CFE) and the entries -------------------------------------------------------------------

func _list_screen() -> bool:
	return current == "LIST" or current == "JOIN"


func row_rect(k: int) -> Rect2:
	return Rect2(LIST_RECT.position.x, LIST_RECT.position.y + (k - top) * LIST_LINE, LIST_RECT.size.x, LIST_LINE)


func row_at(p: Vector2) -> int:
	if not LIST_RECT.has_point(p):
		return -1
	var k := top + int((p.y - LIST_RECT.position.y) / LIST_LINE)
	return k if k < rows.size() and k < top + LIST_ROWS else -1


func _on_empty(p: Vector2) -> void:
	if editing != null and editing != address:
		_stop_edit(true)
	if current == "BROWSER" and browser != null:
		var b: int = browser.row_at(p)
		if b < 0:
			return
		var dbl_click: bool = _last_click["row"] == b and _clock - float(_last_click["ms"]) <= DCLICK_MS
		_last_click = {"row": b, "ms": _clock}
		browser.select(b)
		if dbl_click:
			browser.join_selected()
		return
	if not _list_screen():
		return
	var k := row_at(p)
	if k < 0:
		return
	var dbl: bool = _last_click["row"] == k and _clock - float(_last_click["ms"]) <= DCLICK_MS
	_last_click = {"row": k, "ms": _clock}
	select(k)
	if dbl:   # closing the list (a double click) runs PICK / JOIN (0x344D5 / 0x34316)
		if current == "LIST":
			pick()
		else:
			address.text = ""
			join_selected()


func select(k: int) -> void:
	if rows.is_empty():
		return
	sel = clampi(k, 0, rows.size() - 1)
	if sel < top:
		top = sel
	elif sel >= top + LIST_ROWS:
		top = sel - LIST_ROWS + 1
	if current == "JOIN" and address.text != "":
		_stop_edit(false)
		address.text = ""   # a picked game replaces the typed address
	_over.queue_redraw()


func _scroll(step: int) -> void:
	if current == "BROWSER" and browser != null:
		browser.scroll(step)
		return
	if not _list_screen():
		return
	top = clampi(top + step, 0, maxi(rows.size() - LIST_ROWS, 0))
	_over.queue_redraw()


func _edit(f: RefCounted, clear: bool) -> void:
	_stop_edit(true)
	editing = f
	f.start(clear)
	screen.text_entry = true
	_over.queue_redraw()


## End the open entry; `commit` applies a DETH00 number (clamped, 0x3719C).
func _stop_edit(commit: bool) -> void:
	if editing == null:
		return
	var f := editing
	editing = null
	f.stop()
	screen.text_entry = false
	if commit and current == "DETH00":
		var k: int = limit_fields.find(f)
		if k >= 0 and f.text != "":
			limits[DETH_KEYS[k]] = NetRules.clamp_limit(DETH_KEYS[k], int(f.text), c_row())
			f.text = ""
	_over.queue_redraw()


func _on_key(e: InputEventKey) -> void:
	if settings_up():
		return
	if editing != null:
		var r: String = editing.key(e)
		if r == "enter":
			var was := editing
			_stop_edit(true)
			if current == "MULT08" and was == join_pass:
				try_join()
			elif current == "BROWSER" and browser != null and was == browser.master_field:
				browser.commit_master()
			elif current == "JOIN" and was == address:
				join_selected()
		elif r == "esc":
			_stop_edit(false)
		_over.queue_redraw()
		return
	if current == "MULT04" and e.keycode == KEY_ESCAPE:
		go(join_back)
		return
	if current == "MAPDL":
		if e.keycode == KEY_ESCAPE:
			cancel_map()
		elif e.keycode in [KEY_ENTER, KEY_KP_ENTER] and dl_phase == "offer":
			_on_pressed(1)
		return
	if current == "BROWSER" and browser != null:
		match e.keycode:
			KEY_DOWN:
				browser.select(browser.sel + 1)
			KEY_UP:
				browser.select(maxi(browser.sel - 1, 0))
			KEY_F5:
				browser.pressed(ServerBrowser.B.REFRESH)
		return
	if _list_screen():
		match e.keycode:
			KEY_DOWN:
				select(sel + 1)
			KEY_UP:
				select(maxi(sel - 1, 0))


## The back key from outside (front_end's Esc is each table's own hot key 1).
func close() -> void:
	_stop_edit(false)
	if browser != null:
		browser.leave()
	screen.close()


# --- drawing -------------------------------------------------------------------------------------------------

## Where typed text starts so that it and its "_" caret are centred together on `centre` (the caret's room is
## kept while it blinks off, so the text doesn't shift).
static func typing_at(f: RefCounted, centre: Vector2, typed: String) -> Vector2:
	return Vector2(roundf(centre.x - f.measure(typed + "_") / 2.0), centre.y)


func _centred(f: RefCounted, at: Vector2, text: String) -> void:
	if f != null:
		f.draw(_over, Vector2(roundf(at.x - f.measure(text) / 2.0), at.y), text)


func _draw_over() -> void:
	var f1: RefCounted = BsFont.load_font(1)
	if f1 == null:
		return
	match current:
		"BROWSER":
			if browser != null:
				browser.draw(_over, f1, editing, _clock)
		"LIST", "JOIN":
			_draw_list(f1)
			if current == "LIST" and coop_locked():
				_pill(LOAD_SAVE_RECT, LOAD_SAVE_LABEL)
		"DETH00":
			for k in 3:
				var on: bool = int(limits[DETH_KEYS[k]]) != 0
				var art := ("DEON0%d" if on else "DEOF0%d") % k
				var t := MenuScreen.texture(art)
				if t != null:
					_over.draw_texture(t, MenuScreen.offset_of(art))
				var fld: RefCounted = limit_fields[k]
				if fld == editing:
					f1.draw(_over, DETH_ENTRY[k], fld.shown(_clock))
				elif on:
					_centred(f1, Vector2(DETH_VALUE_X, DETH_VALUE_Y[k]), str(limits[DETH_KEYS[k]]))
		"MULT07":
			if settings_up():
				return   # GAME SETTINGS is over it: MULT07's own text and pills stay out of the way
			var glow := MenuScreen.texture("GLOW")
			var pk: int = NetRules.POINT_CHOICES.find(points)
			if glow != null and pk >= 0:
				_over.draw_texture(glow, Vector2(GLOW_X[pk], GLOW_Y))
			if glow != null:
				_over.draw_texture(glow, Vector2(GLOW_MON_X[0 if monsters else 1], GLOW_MON_Y))
			if game_name == editing:
				f1.draw(_over, typing_at(f1, NAME_AT, game_name.text) if ring_menus() else NAME_ENTRY, game_name.shown(_clock))
			else:
				_centred(f1, NAME_AT, game_name.text if game_name.text != "" else NetRules.text("enter_a_name"))
			if game_pass == editing:
				f1.draw(_over, typing_at(f1, PASS_AT, game_pass.text) if ring_menus() else PASS_ENTRY, game_pass.shown(_clock))
			else:
				_centred(f1, PASS_AT, game_pass.text if game_pass.text != "" else NetRules.text("no_password"))
			var boxes := [[settings_rect(), SETTINGS_LABEL]]
			if bots_row():   # 8-bots: the port's BOTS / SKILL row
				boxes = [[BOTS_RECT, bots_label()], [SKILL_RECT, "SKILL: " + bot_skill]] + boxes
			for e: Array in boxes:
				_pill(e[0], str(e[1]))
		"MULT08":
			if join_pass == editing:
				if ring_menus():   # typing: centred too, the caret after the text
					f1.draw(_over, typing_at(f1, pass_at(), join_pass.text), join_pass.shown(_clock))
				else:
					f1.draw(_over, JOIN_PASS_ENTRY, join_pass.shown(_clock))
			else:
				_centred(f1, pass_at(), join_pass.text if join_pass.text != "" else NetRules.text("no_password"))
		"MAPDL":
			_centred(f1, Vector2(320, MAPDL_LINE_Y), dl_line())
			if dl_phase == "offer":
				_pill(MAPDL_YES, "DOWNLOAD")
		"MULT04":
			for k in 5:
				_centred(f1, Vector2(DENIED_X, DENIED_Y + k * DENIED_STEP), NetRules.text("denied%d" % k))


func header() -> String:
	if current == "LIST":
		return NetRules.text("choose_level")
	if sel >= 0 and sel < rows.size():
		return NetRules.header_name(str(rows[sel]["info"]))
	return NetRules.text("pick_a_game") if not rows.is_empty() else NetRules.text("no_games")


func _draw_list(f1: RefCounted) -> void:
	_centred(f1, HEADER_AT, header())
	for k in range(top, mini(top + LIST_ROWS, rows.size())):
		var r := row_rect(k)
		if k == sel:
			_over.draw_rect(Rect2(r.position, Vector2(r.size.x + 1, r.size.y)), LIST_BAR)
		var t := MapCatalogue.label(rows[k]) if current == "LIST" else str(rows[k]["info"])
		f1.draw(_over, r.position + Vector2(2, 0), t)
	if current == "JOIN":   # the port's address field
		_over.draw_rect(ADDRESS_RECT, Color(0, 0, 0, 0.55))
		_over.draw_rect(ADDRESS_RECT, Color8(74, 106, 106), false, 1.0)
		var at := ADDRESS_RECT.position + Vector2(8, 5)
		if address == editing or address.text != "":
			f1.draw(_over, at, address.shown(_clock))
		else:
			f1.draw(_over, at, ADDRESS_EMPTY if Settings.original_join_codes() else CODE_EMPTY, Color(1, 1, 1, 0.55))
