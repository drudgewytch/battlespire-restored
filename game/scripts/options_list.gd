extends RefCounted
## The MORE OPTIONS screen's list (options_screen.gd): every port setting. Its page and its place on the page are
## options_groups.gd's (a row without a line there shows on the GENERAL page). An entry:
##   id, label (the pill's capitals), tip (its tooltip), values / names (the cycle and what the oval shows),
##   get / set (Callables), original / modern (the value "All original" / "All modern" give it; null = a player
##   preference the pair leaves alone), kind ("cycle", "childguard", "pin", "key", "action").
## "Modern" is the port's default for each option (the rule: modern presentation by default, the original
## behind an option); "original" is GAME.EXE's behaviour.
##
## Adding an option is one line in `_list()`: _add(out, setting("original_sneak_vignette", "SNEAK SHADE", "Tooltip
## text.", false, true)) `setting(name, ...)` uses Settings.<name>() and Settings.set_<name>(v), and is skipped while
## settings.gd doesn't have them. Boolean original_* options show MODERN
## / ORIGINAL; pass `names` ({value: "TEXT"}) for anything else. Code that can't edit this file can call
## register(entry). The row shows on the GENERAL page until options_groups.gd's PAGE table gets its line (one more line
## there). Settings.NO_ROW: 35 small bug fixes and touches have no row here; their modern behaviour is always on.

const Settings := preload("res://scripts/settings.gd")

const MODERN_ORIGINAL := {false: "MODERN", true: "ORIGINAL"}
const ON_OFF := {true: "ON", false: "OFF"}

static var _extra: Array = []
static var _methods: Dictionary = {}


## The entries whose settings exist, in screen order.
static func entries() -> Array:
	var out := _list()
	for e: Dictionary in _extra:
		_add(out, e)
	return out


static func _list() -> Array:
	var out := []
	# Display (the old MORE... row; Ctrl+F6 / Ctrl+F7 / Ctrl+F9 still switch these in play)
	_add(out, setting("original_fog", "FOG", "Fog: Modern fades softly with no cut-off. Original stops drawing far away.",
		false, true))
	_add(out, setting("lighting_mode", "LIGHTING", "Lighting: Original is the game's own. Modern uses lit surfaces (not original).",
		"modern", "original", {"original": "ORIGINAL", "modern": "MODERN"}))   # ALL MODERN = modern lighting
	_add(out, setting("atmosphere", "ATMOSPHERE", "Atmosphere: Classic is the original. Dark dims the levels (not original).",
		"classic", "classic", {"classic": "CLASSIC", "dark": "DARK"}))
	_add(out, {"id": "screen_size", "label": "SCREEN SIZE", "tip": "How much of the screen the view fills, 1 to 7 (7 is the whole screen).",
		"values": [1, 2, 3, 4, 5, 6, 7], "names": ["1", "2", "3", "4", "5", "6", "7"], "kind": "cycle", "original": null,
		"modern": null, "get": func() -> int: return Settings.screen_size(),
		"set": func(v: Variant) -> void: Settings.set_screen_size(int(v))})   # the old SCREEN SIZE dialog's slider
	_add(out, setting("resolution", "RESOLUTION", "Window: its size. Monitor, Fill: the 3D view's size. 640x480 is the original's.",
		"high", "low", {"high": "NATIVE", "low": "640X480", "1280x720": "1280X720", "1920x1080": "1920X1080",
		"2560x1440": "2560X1440", "3840x2160": "3840X2160"}))
	_add(out, setting("original_death_view", "DEATH VIEW", "Death: Modern falls and fades out. Original drops the view straight down.",
		false, true))
	_add(out, setting("original_effect_icons", "EFFECT ICONS", "Effect icons: Modern adds time left under each. Original shows icons only.",
		false, true))
	_add(out, setting("automap_facing_line", "MAP LINE", "Automap: show the line for the way you face (Original: barely visible).",
		true, false, ON_OFF))
	_add(out, setting("original_sneak_view", "SNEAK VIEW", "Sneaking: Modern darkens the view's edges too. Original shows the icon only.",
		false, true))
	# Help and text
	_add(out, setting("auto_help", "AUTO HELP", "Help pages pop up the first time a screen opens.",
		null, null, ON_OFF))
	_add(out, setting("port_tooltips", "EXTRA TIPS", "Extra lines on the creation screens and why a join failed (not original).",
		true, false, ON_OFF))
	_add(out, setting("captions", "CAPTIONS", "Captions over the spoken videos.", null, null, ON_OFF))
	_add(out, setting("coop_talks", "CO-OP TALKS", "How you follow a nearby teammate's conversation in co-op.", null, null, {"subtitles": "SUBTITLES", "window": "WINDOW", "off": "OFF"}))
	_add(out, setting("original_text_panel", "TEXT PANEL", "Plaque text: Modern sits on a soft dark panel. Original on hard dark bands.",
		false, true))
	# Play
	_add(out, setting("original_spell_effects", "STEALTH SPELLS", "Stealth spells, Running: Modern work, Original don't. Online: the host's.",
		false, true))
	_add(out, setting("original_item_display", "ITEM CHARGES", "Item labels: Modern show a magic item's charges. Original hide them.",
		false, true))
	_add(out, setting("original_creation_elements", "ELEMENTS", "Resistances bought at creation: Modern work. Original do nothing.",
		false, true))
	_add(out, setting("original_quick_move", "ITEM CLICKS", "Modern double-click equips or takes, right-click uses. Original double-click uses.",
		false, true))
	_add(out, setting("original_stealth_backstab", "BACKSTAB", "Sneaking, backstabs: Modern work, Original don't. Online: the host's.",
		false, true))
	# Mouse
	_add(out, {"id": "mouse_reverse", "label": "INVERT MOUSE", "tip": "Mouse up looks down (as MOUSE REVERSE on CONTROLS).",
		"values": [false, true], "names": ["OFF", "ON"], "kind": "cycle", "original": null, "modern": null,
		"get": func() -> bool: return bool(Settings.controls()["mouse_reverse"]),
		"set": func(v: Variant) -> void:
			var c := Settings.controls()
			c["mouse_reverse"] = bool(v)
			Settings.set_controls(c)})
	# Family
	var cg := setting("childguard", "CHILDGUARD", "Childguard: the original's family setting. A PIN guards switching it off.",
		null, null, ON_OFF)
	if not cg.is_empty():
		cg["kind"] = "childguard"
	_add(out, cg)
	_add(out, {"id": "childguard_pin", "label": "PIN", "tip": "Set a 4 to 8 digit PIN for Childguard, or clear it.",
		"values": [false, true], "names": ["SET", "CLEAR"], "kind": "pin", "original": null, "modern": null,
		"get": func() -> bool: return Settings.childguard_pin_set(), "set": func(_v: Variant) -> void: pass})
	# Later options: one line each, here.
	# MAIN MENU is left out of ALL ORIGINAL / ALL MODERN (null, null): choosing the original front end is deliberate
	_add(out, setting("original_main_menu", "MAIN MENU", "Modern: New Game, Load Game, Options. Original: Single Player first.", null, null))
	_add(out, setting("original_vehicles", "VEHICLES", "Boats: Modern faces the course, a stuck boat backs off. Original as the code.", false, true))
	_add(out, setting("original_time_limit", "TIME LIMIT", "Match time: Modern real minutes and warnings. Original's short ones.", false, true))
	_add(out, setting("original_water_look", "WATER LOOK", "Water: Modern ripples stay put. Original's follow you in coarse columns.", false, true))
	_add(out, setting("original_last_music", "LAST MUSIC", "Last level: Modern plays its own CD track. Original plays no music.", false, true))
	_add(out, setting("bot_chat", "BOT CHAT", "Computer players (not in the original) say a short line on a kill or death.", null, null, ON_OFF))
	_add(out, setting("mods_enabled", "MODS", "Mods folder: ON uses its data and texture changes. OFF ignores them.", null, null, ON_OFF))
	# The map tools, run with the bundled Python (map_tools_screen.gd over this screen)
	_add(out, action("sound_levels", "SOUND", "OPEN", "Sound, creatures, dialogue and music volume."))
	_add(out, action("map_making", "MAP MAKING", "SET UP", "Set up TrenchBroom to make maps: textures from your data, Compile, Launch."))
	_add(out, action("map_share", "SHARE A MAP", "PACK", "Check a map of yours for copied game files and zip it to share."))
	# Preferences (null, null) and switches
	_add(out, setting("window_mode", "WINDOW", "Window. Monitor: the game alone on the screen. Fill: a borderless window.", null, null, {"windowed": "WINDOW", "fullscreen": "MONITOR", "borderless": "FILL"}))
	# ALL ORIGINAL gives the original's view, ALL MODERN leaves the player's choice (a preference like the other
	# DISPLAY rows; the port's default is the original's view)
	var fov_names := {0: "ORIGINAL"}
	for d in range(60, 155, 5):
		fov_names[d] = str(d)
	_add(out, setting("fov", "FIELD OF VIEW", "Degrees across at 16:9. Wider screens see more. Original is the game's own.", null, 0, fov_names))
	_add(out, hud_size_row())
	_add(out, setting("smooth_textures", "TEXTURES", "Sharp is the original's pixels. Smooth filters walls and figures.", null, null, {false: "SHARP", true: "SMOOTH"}))
	_add(out, setting("msaa", "ANTI-ALIAS", "Smooths the edges of walls and objects (costs speed).", null, null, {0: "OFF", 2: "2X", 4: "4X", 8: "8X"}))
	_add(out, setting("vsync", "VSYNC", "Wait for the screen: no tearing, frame rate capped at the display's.", null, null, ON_OFF))
	_add(out, setting("fps_limit", "FPS LIMIT", "Cap the frame rate to save power. Off draws as fast as it can.", null, null, {0: "OFF", 30: "30", 60: "60", 120: "120", 144: "144"}))
	# A real choice, so a row; the original has no crosshair
	_add(out, setting("crosshair", "CROSSHAIR", "A small + at the centre of the view (not in the original).", null, null, ON_OFF))
	_add(out, setting("brightness", "BRIGHTNESS", "Brighten or darken the 3D view (the game's own look is 0).", null, null, {0: "0", 1: "+1", 2: "+2", -2: "-2", -1: "-1"}))
	_add(out, setting("text_size", "TEXT SIZE", "Size of messages, captions and tooltips in play.", null, null, {"small": "SMALL", "normal": "NORMAL", "large": "LARGE", "largest": "LARGEST"}))   # SMALL
	_add(out, setting("high_contrast", "CONTRAST", "High: darker panels behind text and outlined letters.", null, null, {false: "NORMAL", true: "HIGH"}))
	_add(out, setting("reduced_flashing", "FLASHING", "Reduced: a softer, rarer red hit flash and steady flames.", null, null, {false: "NORMAL", true: "REDUCED"}))
	_add(out, setting("difficulty", "DIFFICULTY", "Easy halves creatures' blows. Normal is the original. Co-op uses the host's.", null, "normal", {"normal": "NORMAL", "easy": "EASY", "hard": "HARD"}))
	_add(out, setting("autosave", "AUTOSAVE", "Save to the autosave at each level start. A loads it on the load screen.", null, null, ON_OFF))
	_add(out, setting("original_hot_keys", "HOT KEYS", "Spell keys: Modern also takes 1-8 when unbound. Original F1-F8 only.", false, true))
	_add(out, setting("original_jump_charge", "JUMP CHARGE", "Jumps: Modern charges in 1.5 s and holds. Original in 2 s, dropped after 1 s full.", false, true))
	_add(out, setting("original_wear_warning", "WEAR WARNING", "Modern warns when gear is badly worn. Original says nothing until it breaks.", false, true))
	# The original has no switch (the bow goes when the worn arrows run out)
	_add(out, setting("auto_arrows", "AUTO ARROWS", "When your arrows run out, the next arrows you carry are readied at once.", true, false, ON_OFF))
	_add(out, setting("item_sort", "ITEM ORDER", "Inventory lists: as taken (drag to reorder) or sorted by kind and name.", null, null, {false: "AS TAKEN", true: "SORTED"}))
	_add(out, setting("original_walk_speed", "WALK SPEED", "Speed sets your pace either way. Original as the code, diagonals faster.", false, true))
	_add(out, setting("original_save_confirm", "SAVE CONFIRM", "Modern asks before saving over a game or a quick load. Original never asks.", false, true))
	_add(out, quick_key("quick_save_key", "SAVE KEY", "Quick save: a key that saves at once. Right-click clears it.", 1))
	_add(out, quick_key("quick_load_key", "LOAD KEY", "Quick load: a key that loads the quick save. Right-click clears it.", 2))
	_add(out, setting("original_coop", "CO-OP", "Co-op: Modern plays the whole story together. Original's cut-down rules.", false, true))
	_add(out, setting("coop_pause", "CO-OP PAUSE", "Hosting modern co-op: the game stops while every player is in a menu.", null, false, ON_OFF))
	_add(out, setting("list_games", "LIST GAMES", "Hosting: list your games for anyone to join. This shows your IP address.", null, false, ON_OFF))
	_add(out, setting("drop_in", "DROP-IN", "Others can join after the game has started.", true, false, ON_OFF))
	_add(out, setting("friendly_fire", "FRIENDLY FIRE", "Hosting co-op and team games: partners' and teammates' attacks hurt.", true, true, ON_OFF))
	_add(out, setting("personal_saves", "PERSONAL SAVES", "Keep each character whole (gear, loot, level) to play on anywhere.", true, false, ON_OFF))
	_add(out, setting("saved_chars", "SAVED CHARS", "Hosting: saved characters may join, with the class kit only or with gear.",
		null, null, {"off": "OFF", "kit": "CLASS KIT", "gear": "WITH GEAR"}))   # replaces BRING GEAR
	_add(out, setting("level_check", "LEVEL CHECK", "Hosting co-op: warn when a saved character comes from another level.", null, null, {"warn": "WARN", "allow": "ALLOW"}))
	_add(out, setting("original_join_codes", "JOIN CODES", "Online: Modern hosts get a code like BS-7Q4K2M, no open port needed.", false, true))
	_add(out, setting("host_checks", "HOST CHECKS", "Hosting: check clients' speed, reach and damage. Auto = dedicated only.", "auto", "off", {"auto": "AUTO", "on": "ON", "off": "OFF"}))
	return out


## HUD SIZE. only the sizes that fit the window now (hud.gd max_size); a stored size too big for it shows as the size
## drawn.
static func hud_size_row() -> Dictionary:
	if not has_setting("hud_size"):
		return {}
	var Hud: GDScript = load("res://scripts/hud.gd")
	var tree := Engine.get_main_loop() as SceneTree
	var top: int = Hud.max_size(tree.root.get_visible_rect().size) if tree != null and tree.root != null else 4
	var values := [0]
	var names := ["AUTO"]
	for k in range(1, top + 1):
		values.append(k)
		names.append("X%d" % k)
	return {"id": "hud_size", "label": "HUD SIZE", "tip": "Command bar size: Auto grows with big screens, or a size that fits.",
		"values": values, "names": names, "kind": "cycle", "original": null, "modern": null,
		"get": func() -> int:
			var v := Settings.hud_size()
			return mini(v, top) if v > 0 else 0,
		"set": func(v: Variant) -> void: Settings.set_hud_size(int(v))}


## A row that runs a tool instead of holding a value; the oval says what a click does.
static func action(id: String, label: String, verb: String, tip: String) -> Dictionary:
	return {"id": id, "label": label, "tip": tip, "values": [], "names": [], "kind": "action", "original": null,
		"modern": null, "get": func() -> String: return verb, "set": func(_v: Variant) -> void: pass,
		"name_of": func() -> String: return verb}


## A row that takes a key for a port action (controls.port_keys[index]); options_screen.gd asks for it.
static func quick_key(id: String, label: String, tip: String, index: int) -> Dictionary:
	var Bindings: GDScript = load("res://scripts/bindings.gd")
	if index >= (Bindings.PORT_ACTIONS as Array).size():
		return {}
	var code_of := func() -> int:
		var pk: Array = Settings.controls().get("port_keys", [])
		return int(pk[index]) if index < pk.size() else 0
	return {"id": id, "label": label, "tip": tip, "values": [], "names": [], "kind": "key", "index": index,
		"original": null, "modern": null, "get": code_of, "set": func(_v: Variant) -> void: pass,
		"name_of": func() -> String:
			var c: int = code_of.call()
			return "NONE" if c == 0 else Bindings.key_name(c)}


## An entry for Settings.<name>() / Settings.set_<name>(v); {} while settings.gd lacks them.
static func setting(name: String, label: String, tip: String, modern: Variant, original: Variant, names := {}) -> Dictionary:
	if not has_setting(name):
		return {}
	var shown := names if not names.is_empty() else MODERN_ORIGINAL
	var values := []
	var texts := []
	for v: Variant in shown:
		values.append(v)
		texts.append(str(shown[v]))
	if modern != null and values.has(modern):   # the port's default first
		var i := values.find(modern)
		values.push_front(values.pop_at(i))
		texts.push_front(texts.pop_at(i))
	return {"id": name, "label": label, "tip": tip, "values": values, "names": texts, "kind": "cycle",
		"get": Callable(Settings, name), "set": Callable(Settings, "set_" + name), "original": original, "modern": modern}


static func has_setting(name: String) -> bool:
	if _methods.is_empty():
		for m: Dictionary in (Settings as Script).get_script_method_list():
			_methods[str(m["name"])] = true
	return _methods.has(name) and _methods.has("set_" + name)


static func _add(out: Array, e: Dictionary) -> void:
	if not e.is_empty():
		out.append(e)


static func register(e: Dictionary) -> void:
	unregister(str(e.get("id", "")))
	_extra.append(e)


static func unregister(id: String) -> void:
	_extra = _extra.filter(func(x: Dictionary) -> bool: return str(x.get("id", "")) != id)


static func find(id: String) -> Dictionary:
	for e: Dictionary in entries():
		if e["id"] == id:
			return e
	return {}


static func value(e: Dictionary) -> Variant:
	return (e["get"] as Callable).call()


static func set_value(e: Dictionary, v: Variant) -> void:
	(e["set"] as Callable).call(v)


## The value before the current one (a right click steps back).
static func prev_value(e: Dictionary) -> Variant:
	var vals: Array = e["values"]
	var i := vals.find(value(e))
	return vals[posmod(i - 1, vals.size())]


static func next_value(e: Dictionary) -> Variant:
	var vals: Array = e["values"]
	var i := vals.find(value(e))
	return vals[(i + 1) % vals.size()]


static func value_name(e: Dictionary) -> String:
	if e.has("name_of"):
		return str((e["name_of"] as Callable).call())
	var i := (e["values"] as Array).find(value(e))
	return str(e["names"][i]) if i >= 0 else str(value(e)).to_upper()


## "original" or "modern": set every entry that has a value for it (preferences stay). The ids changed.
static func set_all(mode: String) -> Array:
	if mode == "original" or mode == "modern":
		Settings.set_all_original_mp_join(mode == "original")   # the no-row MP join rule follows the pair
	return set_some(all_switch_entries(), mode)


## The entries ALL ORIGINAL / ALL MODERN cover: every row but GAME SETTINGS' (those are the host's choice, made on the
## game setup screen).
static func all_switch_entries() -> Array:
	var groups: GDScript = load("res://scripts/options_groups.gd")
	return entries().filter(func(e: Dictionary) -> bool: return groups.group_of(e) != groups.HIDDEN_PAGE)


## As set_all, for the entries `es` only (a MORE OPTIONS page pair, options_groups.gd).
static func set_some(es: Array, mode: String) -> Array:
	var changed := []
	for e: Dictionary in es:
		var v: Variant = e.get(mode)
		if v != null and value(e) != v:
			set_value(e, v)
			changed.append(e["id"])
	return changed


## "original" when every switch is at its original value, "modern" when every one is at the port's, else "mixed".
static func mode_of_all() -> String:
	return mode_of(all_switch_entries())


## As mode_of_all, for the entries `es` only.
static func mode_of(es: Array) -> String:
	var orig := true
	var mod := true
	for e: Dictionary in es:
		var v: Variant = value(e)
		if e.get("original") != null and v != e["original"]:
			orig = false
		if e.get("modern") != null and v != e["modern"]:
			mod = false
	if mod:
		return "modern"
	return "original" if orig else "mixed"
