extends "res://scripts/port_panel.gd"
## Both run the modkit with the bundled Python (converter_runner.gd), so a map maker installs only TrenchBroom: MAP
## MAKING `bsre.modkit setup --json`: TrenchBroom's game files and the texture set from the player's own
##                converted data, the example maps, and Compile / Launch profiles that call the bundled Python and
##                this game. The panel says where the textures went and to set TrenchBroom's Game Path.
##   SHARE A MAP  the maps in user://mods/maps; PACK runs `bsre.modkit pack --json` against the player's install
##                (the "nothing copied from the game" check) and zips a clean map next to its folder.
## DONE (Esc) goes back to OPTIONS SCREEN.

signal closed

const ConverterRunner := preload("res://scripts/converter_runner.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")

const TITLES := {"setup": "MAP MAKING", "pack": "SHARE A MAP"}
const PANEL_R := PANEL          # the whole of OPTIONS SCREEN's panel, so nothing of it shows around this one
const BODY := Rect2(44, 50, 552, 320)
const PILL_Y := 410.0
const LIST_ROWS := 8
const ROW_H := 20.0
const KEY_UP := 72
const KEY_DOWN := 80
const KEY_ENTER := 28
const TIP_DONE := "Back to OPTIONS."
const TIP_PACK := "Check the chosen map for bytes copied from the game, then zip it."
const NO_MAPS := "No maps in your mods folder yet. MAP MAKING sets up TrenchBroom; its Compile puts maps there."

var runner: RefCounted = ConverterRunner.new()
var mode := "setup"
var running := false
var report: Dictionary = {}
var maps: Array = []
var sel := -1
var pills: Array = []
var user_dir_override := ""     # tests: the user folder the setup writes to
var games_override := ""        # tests: TrenchBroom's games folder
var install_override := ""      # tests: the install pack checks against


func _init() -> void:
	super._init()
	place = Place.OVERLAY


func _ready() -> void:
	super._ready()
	pressed.connect(_on_pressed)
	clicked_empty.connect(_on_click)
	other_key.connect(_on_key)
	wheel.connect(func(step: int) -> void: select(sel + step))


func user_dir() -> String:
	return user_dir_override if user_dir_override != "" else OS.get_user_data_dir()


## The install pack checks against: the one the installer recorded, else BATTLESPIRE_DIR (developers).
func install_dir() -> String:
	if install_override != "":
		return install_override
	var i: String = Data.location_install()
	return i if i != "" else OS.get_environment("BATTLESPIRE_DIR")


func open_tool(m: String) -> void:
	mode = m
	report = {}
	running = false
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	if mode == "pack":
		maps = MapCatalogue.mods()
		sel = 0 if not maps.is_empty() else -1
		_set_pills(["pack", "done"])
	else:
		_set_pills(["done"])
		start_setup()


func _set_pills(ids: Array) -> void:
	pills = ids
	buttons = []
	for k in ids.size():
		var id: String = ids[k]
		var label := "PACK" if id == "pack" else "DONE"
		var r := pill_rect(BODY.position.x + BODY.size.x * (k + 0.5) / ids.size(), PILL_Y, label)
		buttons.append({"rect": r, "key": esc_key if id == "done" else KEY_ENTER, "flags": 0x23,
			"tooltip": TIP_DONE if id == "done" else TIP_PACK})
	redraw()


## The modkit setup's arguments: the converted data, TrenchBroom's Game Path in the user folder, this game as the
## Launch target and the bundled Python as the Compile tool.
func setup_args() -> Array:
	var u := user_dir()
	var a := ["setup", "--build", Data.build_dir, "--out", u.path_join("mods").path_join("trenchbroom"),
		"--game-exe", OS.get_executable_path(), "--python", ConverterRunner.python_path(), "--user-dir", u, "--json"]
	if not OS.has_feature("template"):   # the editor binary runs the project from its folder
		a += ["--game-project", ProjectSettings.globalize_path("res://").trim_suffix("/")]
	if games_override != "":
		a += ["--games", games_override]
	return a


func pack_args(folder: String) -> Array:
	return ["pack", ProjectSettings.globalize_path(folder), "--game", install_dir(), "--json"]


func start_setup() -> void:
	_start(setup_args())


func pack_selected() -> void:
	if running:
		return
	if sel < 0 or sel >= maps.size():
		message(NO_MAPS if maps.is_empty() else "Choose a map first.")
		return
	if install_dir() == "":
		report = {"result": "error", "message": "Where your Battlespire is installed is not recorded: please run the "
			+ "Battlespire Restored installer again."}
		redraw()
		return
	_start(pack_args(str(maps[sel]["dir"])))


func _start(args: Array) -> void:
	report = {}
	running = runner.start(PackedStringArray(args), "bsre.modkit")
	if not running:
		report = runner.result
	redraw()


func advance(ms: float) -> void:
	super.advance(ms)
	if not running:
		return
	for d: Dictionary in runner.poll():
		if d.has("result"):
			report = d
	if not runner.running:
		running = false
		if report.is_empty():
			report = runner.result
		redraw()


## A result line from the modkit (the runner's poll, and tests).
func on_result(d: Dictionary) -> void:
	running = false
	report = d
	redraw()


func _on_pressed(i: int) -> void:
	if i < 0 or i >= pills.size():
		return
	match str(pills[i]):
		"pack":
			pack_selected()
		"done":
			runner.cancel()
			running = false
			close()
			closed.emit()


func select(k: int) -> void:
	if mode != "pack" or maps.is_empty() or running:
		return
	sel = clampi(k, 0, maps.size() - 1)
	report = {}
	redraw()


func row_at(p: Vector2) -> int:
	var y0 := BODY.position.y + LINE_H + 8.0
	if mode != "pack" or p.y < y0 or p.x < BODY.position.x or p.x > BODY.end.x:
		return -1
	var k := int((p.y - y0) / ROW_H)
	return k if k < mini(maps.size(), LIST_ROWS) else -1


func _on_click(p: Vector2) -> void:
	var k := row_at(p)
	if k >= 0:
		select(k)


func _on_key(e: InputEventKey) -> void:
	var code := Bindings.code_for_event(e)
	if code == KEY_UP:
		select(sel - 1)
	elif code == KEY_DOWN:
		select(sel + 1)


## What the panel says under the list (setup: everything): [[text, colour], ...].
func result_lines() -> Array:
	var out := []
	if running:
		out.append(["Writing TrenchBroom's files from your converted data..." if mode == "setup"
			else "Checking %s for bytes copied from the game..." % MapCatalogue.label(maps[sel]), DIM_TEXT])
		return out
	if report.is_empty():
		if mode == "pack":
			out.append([NO_MAPS if maps.is_empty() else "Choose a map, then PACK. The zip goes next to its folder.", TEXT])
		return out
	var r := str(report.get("result", ""))
	if mode == "setup" and r == "ok":
		var gp := str(report.get("game_path", ""))
		out.append(["Done: %d textures from your converted data are in %s." % [int(report.get("textures", 0)),
			gp.path_join("textures")], GOOD])
		out.append(["In TrenchBroom set Preferences > Battlespire > Game Path to %s" % gp, TEXT])
		if bool(report.get("games_found", false)):
			out.append(["TrenchBroom's game files are in %s." % str(report.get("games", "")), TEXT])
		else:
			out.append(["TrenchBroom was not found: run it once and SET UP again, or copy %s into its games folder."
				% str(report.get("games", "")), BAD])
		out.append(["Example maps: %s. Run > Compile puts a map in your mods folder; Run > Launch plays it here."
			% str(report.get("examples", "")), TEXT])
	elif mode == "pack" and r == "ok":
		out.append(["Packed, nothing copied from the game: %s" % str(report.get("zip", "")), GOOD])
	else:
		out.append([str(report.get("message", "That did not work.")), BAD])
		var f: Array = report.get("findings", [])
		if not f.is_empty():
			out.append([str(f[0]), DIM_TEXT])
	return out


func _draw_layer() -> void:
	draw_panel(PANEL_R)
	draw_title(PANEL_R.get_center().x, PANEL_R.position.y + TITLE_Y - 12.0, TITLES.get(mode, ""))
	var y := BODY.position.y
	if mode == "pack":
		draw_line_text(Vector2(BODY.position.x, y), "Your maps (user folder mods/maps):", TEXT)
		y += LINE_H + 8.0
		for k in mini(maps.size(), LIST_ROWS):
			var ry := y + k * ROW_H
			if k == sel:
				_layer.draw_rect(Rect2(BODY.position.x - 4, ry - 2, BODY.size.x + 8, ROW_H), SELECTED)
			draw_line_text(Vector2(BODY.position.x, ry + 2), elide("%s  (%s)" % [MapCatalogue.label(maps[k]),
				str(maps[k]["dir"]).get_file()], BODY.size.x), TEXT)
		y += LIST_ROWS * ROW_H + 8.0 if not maps.is_empty() else 0.0
	for l: Array in result_lines():
		y = draw_text(Vector2(BODY.position.x, y), str(l[0]), BODY.size.x, l[1]) + 4.0
	for k in pills.size():
		draw_pill(buttons[k]["rect"], "PACK" if pills[k] == "pack" else "DONE")


func screen_text() -> String:
	var parts := [TITLES.get(mode, "")]
	for l: Array in result_lines():
		parts.append(str(l[0]))
	return "\n".join(parts)
