extends Node
## Character creation from NAME THYSELF to CHOOSE CLASS (GAME.EXE 0x33502 ... 0x33ED3). Each screen is a 640 x 480
## picture on the menu kit (menu_screen.gd) with the table tools/bsre/creation.py read from GAME.EXE; a change of
## picture is the sparkle fade.
## - NAME (NAME00): the name field 0x16BCA at (170, 242), max 31 characters, "_" caret; Enter or Done goes on.
## - GENDER (GENDER): MALE / FEMALE go straight on (+0x226 bit 8).
## - RACE (CHAR13): six pictures; the selection's border BRDR00 (0x33F81) pulses through its 21 frames, one per 42 ms
##   of the clock (0x15F1B, the BSI's timing), round the picture at the hotspot's (x0 + 12, y0 - 4), and slides there
##   from the old race in 400 ms (0x33FF7 stamps the clock, 0x2093A lerps); the description TEXT.RSC 0x434 + race
##   below; a click selects, a double click or Done confirms; Right / Left step along the grid without wrapping,
##   Up / Down jump a row (0x34093: scan codes 0x4D, 0x4B, 0x48, 0x50; Tab / Backspace also step).
## - FACE (FACE00): the live body (portrait.gd) and each part in its box; the top arrow of a column steps forward
##   through the list, the bottom one back (0x32C60 / 0x32CC7); RANDOMIZE FACE (0x32EC7).
## - PICKCLASS (CLAS00): EXISTING CLASS / NEW CLASS. The class sheet (class_sheet.gd) takes over from PICKCLASS /
##   CHOOSECLASS and hands back `finished(carry)`. Network games (`net` set and active): each screen sets the lobby
##   status (0x5E207: Picking Name .. Modifying Class); the play number is the game's; NEW CLASS gets the game's points
##   with the missed level bonuses (0x372DE); CHOOSE CLASS lists levels 1 .. play number (0x337EE), says "Choose your
##   level N character." on co-op / team past play 1 (0x33661), and refuses a class above the game's points
##   (0x33CA3-0x33E37).

signal finished(carry: Dictionary)
signal cancelled

const MenuScreen := preload("res://scripts/menu_screen.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const HelpPage := preload("res://scripts/help_page.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")
const ClassStore := preload("res://scripts/class_store.gd")
const Portrait := preload("res://scripts/portrait.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const ListFit := preload("res://scripts/list_fit.gd")
const Settings := preload("res://scripts/settings.gd")
const Character := preload("res://scripts/character.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const PersonalSave := preload("res://scripts/personal_save.gd")
const CoopSave := preload("res://scripts/coop_save.gd")
const NetCoop := preload("res://scripts/net_coop.gd")
const FrontArt := preload("res://scripts/front_art.gd")
const NET_STATUS := {"CHARS": 2, "NAME": 2, "GENDER": 3, "RACE": 4, "FACE": 5, "PICKCLASS": 6, "CHOOSECLASS": 6, "SHEET": 7}   # 0x5E207

const BACK := {"GENDER": "NAME", "RACE": "GENDER", "FACE": "RACE", "PICKCLASS": "FACE", "CHOOSECLASS": "PICKCLASS"}
const DCLICK_MS := 8 * 54.925             # the default double-click window (8 ticks, CONTROLS)
const RACE_BORDER := "BRDR00"             # code (0x33F81)
const RACE_BORDER_SHIFT := Vector2(12, -4)   # code (0x340CD / 0x340E3)
const RACE_SLIDE_MS := 400.0               # code (0x2095C, 0xD5660 = 400.0)
const RACE_TEXT_RECT := Rect2(166, 397, 382, 70)
const TEXT_BROWN := Color(0.24, 0.14, 0.06)
const NAME_FONT := 1                      # S08: white serif (font 1 is the white one)
const NAME_MAX := 31                      # code (0x33591): the input call's limit
const FACE_BODY_SHIFT := Vector2(0, 71)   # S12 measured: the body sits 71 px lower than on the inventory screen
const FACE_PART_CENTERS := [Vector2(258, 192), Vector2(400, 193), Vector2(547, 193)]   # S12 measured: each part centred here
const LIST_RECT := Rect2(219, 147, 177, 182)   # code (0x33741: the list widget 0x16CFE at (219,147)-(396,329))
const LIST_FIT := [0.0, 396.0]            # modern (list_fit.gd): text inset from x0, last x; CLAS01's scroll spans 213-400
const LIST_ROWS := 11                     # code (0x170B6): (329 - 147) / the font's height
const LIST_LINE := 16.0                   # code (0x14DC2): font 3's height
const LIST_FONT := 3                      # S17: black serif; the selected row white (font 1)
const LIST_BAR := Color8(66, 66, 132)
const LIST_UP := Rect2(423, 159, 22, 42)   # code (0x33741 pushes: (423,159)-(444,200))
const LIST_DOWN := Rect2(423, 268, 22, 32) # code ((423,268)-(444,299))

var app: Node = null
var screen: CanvasLayer = null
var help: CanvasLayer = null
var sheet: Node = null                    # class_sheet.gd while the sheet is up
var current := ""
var ch := {"name": "", "sex": "M", "race": 0, "face": [0, 1, 1]}
var race_sel := 0
var class_entries: Array = []
var class_sel := 0
var class_top := 0
var cls: Dictionary = {}                  # the sheet's class (also kept after the sheet takes over)
var mode := ""                            # "new" / "existing"
var play_number := 1
var net: Node = null                      # the network session (Net) when this is a network game
## YOUR CHARACTERS, the personal saves (personal_save.gd) before NAME THYSELF; the list widget is CHOOSE CLASS's
## (class_entries / class_sel / class_top hold its rows while it is up).
var chars: Array = []
var chars_shown := false
var _warned := -1                         # LEVEL CHECK WARN: the row whose warning was shown (a second Done goes on)
var _over := Node2D.new()
var _body := Sprite2D.new()
var _parts: Array = []
var _last_click := {"what": "", "ms": -100000.0}
var _clock_ms := 0.0
var _race_from := Vector2.ZERO
var _race_slide_start := -1.0             # the clock when the border set off; -1 none (0x3EE040 = 0)


func _ready() -> void:
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.pressed.connect(_on_pressed)
	screen.other_key.connect(_on_key)
	screen.clicked_empty.connect(_on_empty)
	screen.wheel.connect(_on_wheel)
	_body.centered = false
	_body.position = FACE_BODY_SHIFT
	screen.root.add_child(_body)
	for i in 3:
		var s := Sprite2D.new()
		s.centered = false
		screen.root.add_child(s)
		_parts.append(s)
	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)
	for n: Node in [_body] + _parts + [_over]:
		screen.root.move_child(n, screen.root.get_child_count() - 3)   # under the messages and the tooltip
	help = HelpPage.new()
	add_child(help)


func _process(delta: float) -> void:
	_clock_ms += delta * 1000.0
	if current == "RACE" and sheet == null:
		_over.queue_redraw()   # the border pulses


func tables() -> Dictionary:
	return CharacterMaker.tables().get("tables", {})


func roles() -> Array:
	return (tables().get(table_key(current), {}).get("buttons", []) as Array).map(func(b: Dictionary) -> String: return str(b.get("role", "")))


func role_index(role: String) -> int:
	return roles().find(role)


## Start at NAME THYSELF (NEW GAME on MULT02).
func start() -> void:
	if networked():
		play_number = int(net.settings.get("play", 1))
	ch = {"name": "", "sex": "M", "race": 0, "face": Portrait.default_face("M", 0)}
	race_sel = 0
	chars = personal_chars()
	chars_shown = not chars.is_empty()
	var mine := own_saved_char()
	if not mine.is_empty():   # this PC's character in the game's save: straight back in
		claim_saved.call_deferred(mine)
		return
	go("CHARS" if chars_shown else "NAME")


## CLASS on the ready screen (chat_room.gd, deathmatch, team and flag games). The class part of the flow for
## the character already in the game: YOUR CHARACTERS when personal saves apply (a saved character brings its own
## name and face), else PICK CLASS (EXISTING CLASS, NEW CLASS) with the name, sex, race and face kept. Cancel on the
## first screen gives up (cancelled); the finished carry goes to the level, which applies it.
var class_change := false


func start_class_change(identity: Dictionary) -> void:
	class_change = true
	if networked():
		play_number = int(net.settings.get("play", 1))
	ch = {"name": str(identity.get("name", "")), "sex": str(identity.get("sex", "M")), "race": int(identity.get("race", 0)),
		"face": (identity.get("face", Portrait.default_face(str(identity.get("sex", "M")), int(identity.get("race", 0)))) as Array).duplicate()}
	race_sel = int(ch["race"])
	chars = personal_chars()
	chars_shown = not chars.is_empty()
	go("CHARS" if chars_shown else "PICKCLASS")


## The saved characters this game can take: none with PERSONAL SAVES original, in an original-rules co-op game (the
## class files only, as the original), or without any save. None in single player, whose NEW GAME goes straight to NAME
## THYSELF as the original's (a saved game is LOAD GAME's). none unless the host's SAVED CHARACTERS lets them in (OFF
## by default).
func personal_chars() -> Array:
	if not networked():
		return []
	var saved := saved_game_chars()
	return saved + _personal_saves()


## The characters of the save the host is playing from that nobody has taken (Net.settings["resume"]), first on YOUR
## CHARACTERS whatever PERSONAL SAVES and SAVED CHARS say.
func saved_game_chars() -> Array:
	# Only the PC that made a character may have it; one whose PC the save doesn't know is anyone's
	var out := []
	var h := CoopSave.pc_hash(str(net.my_key()), str(net.settings.get("resume_salt", "")))
	for e: Variant in net.settings.get("resume", []):
		if e is Dictionary and str(e.get("pc_hash", "")) in ["", h]:
			var x: Dictionary = (e as Dictionary).duplicate()
			x["resume"] = true
			out.append(x)
	return out


## The saved character this PC played in the host's save ({} when none).
func own_saved_char() -> Dictionary:
	if not networked():
		return {}
	var h := CoopSave.pc_hash(str(net.my_key()), str(net.settings.get("resume_salt", "")))
	for e: Dictionary in saved_game_chars():
		if h != "" and str(e.get("pc_hash", "")) == h:
			return e
	return {}


func claim_saved(e: Dictionary) -> void:
	net.set_profile({"name": str(e.get("name", "")), "sex": str(e.get("sex", "M")), "race": int(e.get("race", 0)),
		"face": (e.get("face", [0, 1, 1]) as Array).duplicate()})
	finished.emit(CoopSave.claim_carry(e))


func _personal_saves() -> Array:
	if not PersonalSave.enabled():
		return []
	if PersonalSave.saved_chars(net.settings) == "off":
		return []
	if not PersonalSave.pvp(net.settings) and not NetCoop.story(net.settings):
		return []
	return PersonalSave.entries()


## The table / picture a screen uses (YOUR CHARACTERS is drawn on CHOOSE CLASS's).
static func table_key(s: String) -> String:
	return "CHOOSECLASS" if s == "CHARS" else s


func list_screen() -> bool:
	return current == "CHOOSECLASS" or current == "CHARS"


## Show a screen: its picture and table, the sparkle fade from what was up.
func go(s: String) -> void:
	current = s
	_race_slide_start = -1.0   # code (0x33F6D): no slide on arrival
	var pic: String = CharacterMaker.tables().get("pictures", {}).get(table_key(s), "")
	var old: Texture2D = SparkleFade.capture(get_viewport()) if screen.is_open else null
	screen.setup(pic, tables().get(table_key(s), {}).get("buttons", []))
	_net_status(s)
	_ring_art(s)
	if s == "CHARS":
		var art: Image = FrontArt.characters_screen(CHARS_TITLE) if FrontArt.available() else null
		if art != null:
			screen.art.texture = FrontArt.texture_of("chars", art)   # the header re-lettered YOUR CHARACTERS
		class_entries = [{"label": NEW_CHARACTER}]
		for e: Dictionary in chars:
			class_entries.append({"label": SAVED_GAME_LABEL % [str(e.get("name", "")), ClassStore.label(str(e.get("class_name", "")),
				int(e.get("level_no", 1)))] if e.get("resume") == true else PersonalSave.label(e)})
		class_sel = 0
		class_top = 0
		_warned = -1
	if s == "CHOOSECLASS":
		class_entries = ClassStore.entries()
		if networked():   # 0x337EE(1, play number): levels 1 .. play only
			class_entries = class_entries.filter(func(e: Dictionary) -> bool:
				return NetRules.class_level_ok(int(ClassStore.load_class(int(e["number"])).get("level", 1)), play_number))
			var m := NetRules.level_class_message(int(net.settings.get("type", 2)), str(net.settings.get("letter", "N")), play_number)
			if m != "":
				screen.message(m)
		class_sel = clampi(class_sel, 0, maxi(class_entries.size() - 1, 0))
		class_top = clampi(class_top, 0, maxi(class_entries.size() - LIST_ROWS, 0))
	if not screen.is_open:
		screen.open()
	else:
		screen.start_fade(old)
	_refresh()
	_auto_help()


## Item 21 follow-up: NAME THYSELF, SELECT GENDER and PICK CLASS sit on the main menu's plate, so the blade ring and
## the crossed blades stay where SELECT SCENARIO has them, and their pills on its rows (front_art.gd). MAIN MENU:
## ORIGINAL keeps the original pictures.
const RING_TITLES := {"NAME": "NAME THYSELF", "GENDER": "SELECT GENDER"}
const NAME_NEEDED := "Your character needs a name."   # port: a blank name is refused (the original let it through)
const GENDER_LABELS := ["MALE", "FEMALE"]


static func ring_art() -> bool:
	return FrontArt.available() and not Settings.original_main_menu()


## The name's place on NAME THYSELF: the original's (170, 242), left-aligned; on the plate centred in the field
## (keep the box centred), so `width` is the text's width in pixels.
static func name_at(width: float) -> Vector2:
	if ring_art():
		return Vector2(roundf(FrontArt.HEADER_CX - width / 2.0), FrontArt.FIELD_TEXT_Y)
	return Vector2(170, 242)


## Where the typed name is drawn: the name and its "_" caret are centred together on the ring art,
## so an empty field's caret sits in the middle of the field.
static func name_text_at(f: RefCounted, typed: String) -> Vector2:
	return name_at(float(f.measure(typed + "_")))


func _ring_art(s: String) -> void:
	if not ring_art() or not s in ["NAME", "GENDER", "PICKCLASS"]:
		return
	match s:
		"NAME":
			screen.art.texture = FrontArt.texture_of("c_name", FrontArt.name_screen(RING_TITLES["NAME"]))
		"GENDER":
			screen.art.texture = FrontArt.texture_of("c_gender", FrontArt.gender_screen(RING_TITLES["GENDER"], GENDER_LABELS))
		"PICKCLASS":
			screen.art.texture = FrontArt.texture_of("c_pick", FrontArt.ring_menu("CLAS00", [207, 247], []))
	if s != "NAME":
		for i in mini(2, screen.buttons.size()):   # the two pills onto the plate's rows
			var r: Rect2 = screen.buttons[i]["rect"]
			screen.buttons[i]["rect"] = Rect2(r.position.x, FrontArt.MAIN_ROWS[i], r.size.x, r.size.y)
	screen.art.position = Vector2.ZERO


func networked() -> bool:
	return net != null and (net.active() or net_moved)


## the server went on to its next map while the character was being made. The network
## rules (the game's points, its saved characters) stay; front_end.gd joins the server again at Done.
var net_moved := false


## The lobby status for this screen (Status 35; the chat room shows it).
func _net_status(s: String) -> void:
	if networked() and NET_STATUS.has(s):
		net.set_profile({"status": NET_STATUS[s], "name": str(ch.get("name", "")), "sex": str(ch.get("sex", "M")),
			"race": int(ch.get("race", 0)), "face": (ch.get("face", [0, 1, 1]) as Array).duplicate()})


func _refresh() -> void:
	var face_up := current == "FACE"
	_body.visible = face_up
	for s: Sprite2D in _parts:
		s.visible = face_up
	if face_up:
		_update_face()
	_over.queue_redraw()


func _update_face() -> void:
	var img := Portrait.compose(ch["sex"], int(ch["race"]), ch["face"])
	_body.texture = ImageTexture.create_from_image(img) if img != null else null
	for i in 3:
		var nm := Portrait.file_name(ch["sex"], int(ch["race"]), Portrait.PARTS[i], int(ch["face"][i]))
		var e := Portrait.entry(nm)
		var s: Sprite2D = _parts[i]
		s.texture = null
		if e.is_empty():
			continue
		var pimg := Portrait._image(nm)
		if pimg != null:
			s.texture = ImageTexture.create_from_image(pimg)
			s.position = (FACE_PART_CENTERS[i] - Vector2(pimg.get_size()) / 2.0).floor()


## Port (every screen's help pops up the first time): the creation screen's page, queued on arrival (the
## original queues these too, 0x33584 ...; once per run here, as there is no character yet).
func _auto_help() -> void:
	var h: Array = CharacterMaker.tables().get("help", {}).get(table_key(current), [])
	if not h.is_empty() and help != null:
		help.queue_auto(int(h[0][0]), int(h[0][1]), null)


func _help() -> void:
	var h: Array = CharacterMaker.tables().get("help", {}).get(table_key(current), [])
	if not h.is_empty():
		help.show_topic(int(h[0][0]), int(h[0][1]), null)


func back() -> void:
	if class_change and (current == "CHARS" or (current == "PICKCLASS" and not chars_shown)):
		screen.close()
		cancelled.emit()   # the class change given up: the character stays as it was
		return
	if class_change and current == "PICKCLASS":
		go("CHARS")
		return
	if current == "NAME" and chars_shown:
		go("CHARS")   # back to YOUR CHARACTERS
	elif current == "NAME" or current == "CHARS":
		screen.close()
		cancelled.emit()
	elif BACK.has(current):
		go(BACK[current])


func _double(what: String) -> bool:
	var d: bool = _last_click["what"] == what and _clock_ms - float(_last_click["ms"]) <= DCLICK_MS
	_last_click = {"what": what, "ms": _clock_ms}
	return d


func _on_pressed(i: int) -> void:
	if help.is_open() or sheet != null:
		return
	var r: Array = roles()
	if i < 0 or i >= r.size():
		return
	var role: String = r[i]
	if role == "help":
		_help()
		return
	if role == "cancel":
		back()
		return
	match current:
		"NAME":
			if role == "done":
				_name_done()
		"GENDER":
			if role == "male" or role == "female":
				var sex := "M" if role == "male" else "F"
				if sex != ch["sex"]:
					ch["sex"] = sex
					ch["face"] = Portrait.default_face(sex, int(ch["race"]))
				go("RACE")
		"RACE":
			if role.begins_with("race"):
				var k := int(role.substr(4))
				var dbl := _double(role) and k == race_sel
				select_race(k)
				if dbl:
					go("FACE")
			elif role == "done":
				go("FACE")
		"FACE":
			var steps := {"hair_back": ["hair", 1], "hair_fwd": ["hair", -1], "eyes_back": ["eyes", 1],
				"eyes_fwd": ["eyes", -1], "mouth_back": ["mouth", 1], "mouth_fwd": ["mouth", -1]}
			if steps.has(role):
				var part: String = steps[role][0]
				var k: int = Portrait.PARTS.find(part)
				ch["face"][k] = Portrait.cycle(ch["sex"], int(ch["race"]), part, int(ch["face"][k]), int(steps[role][1]))
				_refresh()
			elif role == "randomize":
				var rng := RandomNumberGenerator.new()
				rng.randomize()
				ch["face"] = Portrait.randomize(ch["sex"], int(ch["race"]), rng)
				_refresh()
			elif role == "done":
				go("PICKCLASS")
		"PICKCLASS":
			if role == "existing":
				go("CHOOSECLASS")
			elif role == "new":
				var c := CharacterMaker.new_class(ch)
				if networked():   # 0x372DE: the game's points, tier = points / 100, plus the missed level bonuses
					var gp := int(net.settings.get("points", NetRules.DEFAULT_POINTS))
					c["points"] = NetRules.new_class_points(gp, play_number)
					c["tier"] = NetRules.tier_of(gp)
				open_sheet(c, "new")
		"CHOOSECLASS":
			if role == "done":
				open_existing()
		"CHARS":
			if role == "done":
				pick_char()


## Done on YOUR CHARACTERS. NEW CHARACTER: NAME THYSELF. A saved character: single player, the level it reached
## (afresh, with it); a network game, the game's map with it under the host's rules (a PvP budget refuses as the class
## list does; LEVEL CHECK WARN says so once, a second Done goes on).
func pick_char() -> void:
	if class_sel <= 0 or class_sel > chars.size():
		go("PICKCLASS" if class_change else "NAME")   # a class change keeps the name and face
		return
	var e: Dictionary = chars[class_sel - 1]
	if e.get("resume") == true:
		claim_saved(e)   # a character of the host's save, as it was saved
		return
	if networked():
		var lines := PersonalSave.refusal(e, net.settings)
		if not lines.is_empty():
			for l: String in lines:
				screen.message(l)
			return
		var warn := PersonalSave.level_line(e, net.settings)
		if warn != "" and _warned != class_sel:
			_warned = class_sel
			screen.message(warn)
			return
		net.set_profile({"name": str(e.get("name", "")), "sex": str(e.get("sex", "M")), "race": int(e.get("race", 0)),
			"face": (e.get("face", [0, 1, 1]) as Array).duplicate()})
		finished.emit(PersonalSave.to_carry(e, net.settings))
		return
	var c := PersonalSave.to_carry(e)
	c["file"] = str(e.get("file", ""))
	finished.emit(c)


const NEW_CHARACTER := "NEW CHARACTER"   # port words: the first row of YOUR CHARACTERS
const CHARS_TITLE := "YOUR CHARACTERS"
const SAVED_GAME_LABEL := "%s, %s - saved game"   # a character of the host's save


func select_race(k: int) -> void:
	_race_from = race_frame_at(race_sel)   # code (0x34019): from the old race's place
	_race_slide_start = _clock_ms
	race_sel = posmod(k, 6)
	if int(ch["race"]) != race_sel:
		ch["race"] = race_sel
		ch["face"] = Portrait.default_face(ch["sex"], race_sel)
	_over.queue_redraw()


## The border's place for race k at rest (code 0x340BD: the hotspot's x0 + 12, y0 - 4).
func race_frame_at(k: int) -> Vector2:
	var b: Array = tables().get("RACE", {}).get("buttons", [])
	if k < 0 or k >= b.size():
		return Vector2.ZERO
	return Vector2(b[k]["rect"][0], b[k]["rect"][1]) + RACE_BORDER_SHIFT


## The border's place now: a straight slide from the old race for 400 ms, truncated (0x2093A, 0x755A0 chop).
func race_frame_pos() -> Vector2:
	var to := race_frame_at(race_sel)
	if _race_slide_start < 0.0:
		return to
	var e := _clock_ms - _race_slide_start
	if e > RACE_SLIDE_MS:
		_race_slide_start = -1.0
		return to
	return (_race_from + (to - _race_from) * (e / RACE_SLIDE_MS)).floor()


func race_frame_rect() -> Rect2:
	return Rect2(race_frame_pos(), Vector2(MenuScreen.size_of(RACE_BORDER)))


## BRDR00's frame at clock t: (t / timing) mod frames (0x15F1B; timing 42 ms from the BSI header).
func race_frame_index(t: float) -> int:
	var e := MenuScreen.entry(RACE_BORDER)
	var n: int = (e.get("frames", []) as Array).size()
	var timing := int(e.get("timing", 0))
	if timing <= 0:
		timing = 80   # code (0x15F45): a zero timing reads as 80
	return int(t / timing) % n if n > 0 else 0


func open_existing() -> void:
	if class_entries.is_empty():
		return
	var rec := ClassStore.load_class(int(class_entries[class_sel]["number"]))
	if rec.is_empty():
		return
	if networked():   # 0x33CA3-0x33E37: a class above the game's points is refused with both lines
		var lines := NetRules.class_refusal(int(rec.get("tier", 0)), int(net.settings.get("points", NetRules.DEFAULT_POINTS)))
		if not lines.is_empty():
			for l: String in lines:
				screen.message(l)
			return
	open_sheet(CharacterMaker.from_class(rec, ch, play_number), "existing")


## The class sheet takes over (class_sheet.gd); without it the class is just kept.
func open_sheet(c: Dictionary, m: String) -> void:
	cls = c
	mode = m
	var from := current
	current = "SHEET"
	_net_status("SHEET")
	var Sheet: Variant = load("res://scripts/class_sheet.gd") if ResourceLoader.exists("res://scripts/class_sheet.gd") else null
	if Sheet == null:
		return
	sheet = Sheet.new()
	sheet.creation = self
	add_child(sheet)
	sheet.done.connect(_on_sheet_done)
	sheet.cancelled.connect(func() -> void:
		sheet.queue_free()
		sheet = null
		go("PICKCLASS" if from == "PICKCLASS" else "CHOOSECLASS"))
	sheet.open(c, m)


func _on_sheet_done(carry: Dictionary) -> void:
	var st: Variant = carry.get("stats")
	if st is Dictionary:
		if cls.has("tier"):
			st["tier"] = int(cls["tier"])   # a network class's point tier, for a PvP game's budget later
		var kit := []
		for it: Variant in carry.get("items", []):
			if it is Dictionary:
				var x: Dictionary = (it as Dictionary).duplicate(true)
				x.erase("uid")
				kit.append(x)
		st["kit"] = kit   # the items it was made with (SAVED CHARS: CLASS KIT brings only these)
	finished.emit(carry)


# --- the list on CHOOSE CLASS ------------------------------------------------------------------------------

func move_class(d: int) -> void:
	if class_entries.is_empty():
		return
	class_sel = clampi(class_sel + d, 0, class_entries.size() - 1)
	if class_sel < class_top:
		class_top = class_sel
	elif class_sel >= class_top + LIST_ROWS:
		class_top = class_sel - LIST_ROWS + 1
	_over.queue_redraw()


func up_arrow_lit() -> bool:
	return class_top > 0


func _on_empty(p: Vector2) -> void:
	if help.is_open() or sheet != null:
		return
	if list_screen():
		if LIST_UP.has_point(p):
			move_class(-1)
		elif LIST_DOWN.has_point(p):
			move_class(1)
		elif _in_list(p) and not class_entries.is_empty():
			var row := mini(int((p.y - LIST_RECT.position.y) / LIST_LINE), LIST_ROWS - 1)   # 0x171C5 keeps it in view
			var k := mini(class_top + row, class_entries.size() - 1)   # code (0x1747D): past the end takes the last
			var dbl := _double("class%d" % k) and k == class_sel
			class_sel = k
			_over.queue_redraw()
			if dbl:
				if current == "CHARS":
					pick_char()
				else:
					open_existing()


## The list's hotspot, both ends included (code 0x16E25).
func _in_list(p: Vector2) -> bool:
	return p.x >= LIST_RECT.position.x and p.x <= LIST_RECT.end.x and p.y >= LIST_RECT.position.y and p.y <= LIST_RECT.end.y


## Modern addition, kept in original mode: the wheel is one arrow click.
func _on_wheel(step: int) -> void:
	if help.is_open() or sheet != null:
		return
	if list_screen():
		move_class(step)


## The visible rows' bar rects (code 0x17036: rows from y0, the font's height apart, x0..x1 inclusive).
func class_row_rects() -> Array:
	var out := []
	for row in mini(LIST_ROWS, class_entries.size() - class_top):
		out.append(Rect2(LIST_RECT.position.x, LIST_RECT.position.y + row * LIST_LINE, LIST_RECT.size.x + 1, LIST_LINE))
	return out


## NAME THYSELF's Done / Enter: a name of only spaces (or none) stays on the screen with a line saying why; a real
## one goes on, its outer spaces trimmed.
func _name_done() -> void:
	var nm := str(ch["name"]).strip_edges()
	if nm == "":
		screen.message(NAME_NEEDED)
		return
	ch["name"] = nm
	go("GENDER")


func _on_key(e: InputEventKey) -> void:
	if help.is_open() or sheet != null:
		return
	match current:
		"NAME":
			if e.keycode == KEY_ENTER or e.keycode == KEY_KP_ENTER:
				_name_done()
			elif e.keycode == KEY_ESCAPE:
				back()
			elif e.keycode == KEY_BACKSPACE:
				ch["name"] = str(ch["name"]).left(-1)
				_over.queue_redraw()
			elif e.unicode >= 0x20 and e.unicode < 0x7F and str(ch["name"]).length() < NAME_MAX:
				ch["name"] = str(ch["name"]) + char(e.unicode)
				_over.queue_redraw()
		"RACE":   # code (0x3419D-0x342A0); Tab / Backspace step without the end checks there (port: kept in range)
			if (e.keycode == KEY_RIGHT or e.keycode == KEY_TAB) and race_sel < 5:
				select_race(race_sel + 1)
			elif (e.keycode == KEY_LEFT or e.keycode == KEY_BACKSPACE) and race_sel > 0:
				select_race(race_sel - 1)
			elif e.keycode == KEY_UP and race_sel > 2:
				select_race(race_sel - 3)
			elif e.keycode == KEY_DOWN and race_sel < 3:
				select_race(race_sel + 3)
			elif e.keycode == KEY_ESCAPE:
				back()
		"CHOOSECLASS", "CHARS":
			if e.keycode == KEY_DOWN:
				move_class(1)
			elif e.keycode == KEY_UP:
				move_class(-1)
			elif e.keycode == KEY_ESCAPE:
				back()
		_:
			if e.keycode == KEY_ESCAPE:
				back()


## The port's one-line class note (hidden in original mode): the attributes the class raised and whether its primary
## skills are weapons or magic, worked out from its record (the port's own words).
func class_note(k: int) -> String:
	if not Settings.port_tooltips() or current == "CHARS" or k < 0 or k >= class_entries.size():
		return ""
	var rec := ClassStore.load_class(int(class_entries[k]["number"]))
	if rec.is_empty():
		return ""
	var high := []
	var abbr: Array = CharacterMaker.tables().get("strings", {}).get("attr_abbrev", {}).get("texts", [])
	for i in Character.ATTRIBUTES.size():
		if int(rec["attributes"][Character.ATTRIBUTES[i]]) > 50 and i < abbr.size():
			high.append(str(abbr[i]))
	var weapons := 0
	for s in 3:
		weapons += 1 if int(rec["picks"][s]) >= 14 else 0
	var kind := "combat" if weapons >= 2 else ("magic" if weapons == 0 else "mixed play")
	return "port: relies on %s, suited to %s" % [", ".join(high) if not high.is_empty() else "all attributes alike", kind]


# --- drawing -------------------------------------------------------------------------------------------------

static func wrap_text(f: RefCounted, text: String, width: float) -> Array:
	var lines := []
	var line := ""
	for word: String in text.replace("\n", " ").split(" ", false):
		var t := word if line == "" else line + " " + word
		if f != null and f.measure(t) > width and line != "":
			lines.append(line)
			line = word
		else:
			line = t
	if line != "":
		lines.append(line)
	return lines


func race_text() -> String:
	var rt: Array = CharacterMaker.tables().get("race_text", [])
	return with_race_trait(race_sel, bonus_text_fixed(race_sel, str(rt[race_sel]))) if race_sel < rt.size() else ""


## The race page names the race's element trait (Advantages.RACE_TRAITS) in one short line, in the advantages' own
## words.
const RACE_TRAIT_TEXT := {1: " [Race: increased resistance to Magic]", 2: " [Race: increased resistance to Cold]",
	3: " [Race: low tolerance to Magic]"}


static func race_trait_line(race: int) -> String:
	return "" if Settings.original_race_traits() else str(RACE_TRAIT_TEXT.get(race, ""))


## `text` with the trait line before its skill bonus list (the list stays last), or at the end without one.
static func with_race_trait(race: int, text: String) -> String:
	var line := race_trait_line(race)
	if line == "":
		return text
	var at := text.rfind(" [")
	return text + line if at < 0 else text.substr(0, at) + line + text.substr(at)


## The High Elf's description lists "Illusion +5", but the bonus (jump table 0x3BA6E, CharacterMaker.RACE_BONUS) goes
## to Missile. Modern: the text names the skill that gets it. The text is the player's own export, patched as it's
## shown; each fix is race -> [the skill the text names, the skill the bonus goes to], applied only while the table
## still says so.
const RACE_TEXT_FIX := {3: [10, 19]}


static func bonus_text_fixed(race: int, text: String) -> String:
	if Settings.original_race_text() or not RACE_TEXT_FIX.has(race):
		return text
	var named: int = RACE_TEXT_FIX[race][0]
	var real: int = RACE_TEXT_FIX[race][1]
	var bonus: Dictionary = CharacterMaker.RACE_BONUS[race]
	if bonus.has(named) or not bonus.has(real):
		return text
	var from := "%s +%d" % [Character.SKILLS[named], int(bonus[real])]
	var at := text.rfind(from)
	if at < 0:
		return text
	return text.substr(0, at) + "%s +%d" % [Character.SKILLS[real], int(bonus[real])] + text.substr(at + from.length())


func _draw_over() -> void:
	match current:
		"NAME":
			var f: RefCounted = BsFont.load_font(NAME_FONT)
			if f != null:
				f.draw(_over, name_text_at(f, str(ch["name"])), str(ch["name"]) + "_")
		"RACE":
			var bt := MenuScreen.texture(RACE_BORDER, race_frame_index(_clock_ms))
			if bt != null:
				_over.draw_texture(bt, race_frame_pos())
			var f6: RefCounted = BsFont.load_font(10)
			if f6 != null:
				var lines: Array = wrap_text(f6, race_text(), RACE_TEXT_RECT.size.x)
				var y: float = RACE_TEXT_RECT.position.y
				for l: String in lines:
					f6.draw(_over, Vector2(RACE_TEXT_RECT.get_center().x - f6.measure(l) / 2.0, y), l)
					y += f6.height
		"CHOOSECLASS", "CHARS":
			var f2: RefCounted = BsFont.load_font(LIST_FONT)
			for row in LIST_ROWS:
				var k := class_top + row
				if k >= class_entries.size():
					break
				var at := LIST_RECT.position + Vector2(0, row * LIST_LINE)   # code (0x1732E): the text at x0
				if k == class_sel:
					_over.draw_rect(Rect2(LIST_RECT.position.x, LIST_RECT.position.y + row * LIST_LINE, LIST_RECT.size.x + 1, LIST_LINE), LIST_BAR)
				var fk: RefCounted = BsFont.load_font(1) if k == class_sel else f2
				if fk != null:
					ListFit.draw_row(_over, fk, str(class_entries[k]["label"]), at, LIST_RECT.position.x + LIST_FIT[0], LIST_FIT[1])
