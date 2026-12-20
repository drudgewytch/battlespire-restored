extends "res://scripts/port_panel.gd"
## SETUP where there is no installer (macOS, Linux): the player points the game at their own
## Battlespire and it does the rest. Port screen, not original. On Windows the installer does this job and
## setup_screen.gd is only a notice; app.gd show_setup() picks between them.
##
## As few choices as possible: no data folder to pick, no separate checking step.
##   find      looks for Battlespire in the usual places; found: SET UP, not found: CHOOSE FOLDER. A folder dropped
##             on the window works in both
##   working   GOG's Windows installer is unpacked first when that is what was chosen (bsre.release unpack; nothing in
##             it is run, and the unpacked files are removed afterwards); the folder is checked, then converted into user://converted through the bundled converter
##             (converter_runner.gd), with a bar; CANCEL stops it and leaves earlier data as it was
##   done      PLAY starts the game again with the new data
##   error     what went wrong in plain words, CHOOSE FOLDER and TRY AGAIN
##   move      macOS: the game is running from the disk image or from where it was downloaded; it has to be in
##             Applications first, or its icon can't be set and it would be gone with the image

signal quit_requested
signal restart_requested

const ConverterRunner := preload("res://scripts/converter_runner.gd")
const DataScript := preload("res://scripts/data.gd")
const MacApp := preload("res://scripts/mac_app.gd")

const TITLE := "SETUP"
const PANEL_W := 600.0
const PAD := 24.0
const HEAD := 38.0
const BAR_H := 18.0
const NEED_BYTES := 1600 * 1024 * 1024   # the new data beside the old while it is swapped in
const UNPACK_BYTES := 800 * 1024 * 1024   # the unpacked installer, while setting up
const KEY_ENTER := 28

const LABELS := {"setup": "SET UP", "choose": "CHOOSE", "again": "TRY AGAIN", "cancel": "CANCEL",
	"play": "PLAY", "quit": "QUIT"}
const TIPS := {
	"setup": "Set up this copy of Battlespire.",
	"choose": "Choose GOG's installer, or the folder your copy of Battlespire is in.",
	"again": "Try setting up again.",
	"cancel": "Stop setting up.",
	"play": "Start the game.",
	"quit": "Quit Battlespire Restored.",
}
const WELCOME := {
	"missing": "Welcome! Battlespire Restored needs your own copy of Battlespire (GOG or Steam). Setting it up takes a few minutes and is only done once.",
	"no_manifest": "Setting up your copy of Battlespire did not finish. It needs to be set up again.",
	"outdated": "This version of Battlespire Restored needs your copy of Battlespire set up again. Your saves and settings are kept.",
}
const CHOOSE := ("Drag one of these onto this window, or press CHOOSE:\n"
	+ "- GOG: the Windows installer you download from your GOG library (setup_...battlespire....exe).\n"
	+ "- GOG or Steam: an installed Battlespire folder, with GAME.EXE and GAMEDATA inside.")
## Linux file windows often pick only files, so there the folder is named by a file in it (_chosen).
const CHOOSE_LINUX := ("Drag one of these onto this window, or press CHOOSE:\n"
	+ "- GOG: the Windows installer you download from your GOG library (setup_...battlespire....exe).\n"
	+ "- GOG or Steam: GAME.EXE, in the folder where Battlespire is installed.")

## What the bar says it is doing, by the converter's step.
const DOING := {"extract": "Reading your game files", "levels": "Building the levels", "sprites": "Preparing the pictures",
	"monsters": "Preparing the creatures", "items": "Preparing the items", "talk": "Preparing the conversations",
	"talk_clips": "Preparing the voices", "videos": "Preparing the videos", "sounds": "Preparing the sounds",
	"menus": "Preparing the menus", "automap": "Drawing the maps"}

var runner: RefCounted = ConverterRunner.new()
var state := ""
var status := ""            # Data.data_status() when opened
var install := ""
var job := ""               # "detect" / "unpack" / "validate" / "convert" while the converter runs
var setup_exe := ""         # GOG's installer, when that is what was chosen
var unpack_dir := ""        # where it is unpacked; removed when setting up ends
var step_label := ""
var done_frac := 0.0
var shown_frac := 0.0       # the drawn bar eases towards done_frac: some steps take a minute
var no_media := false       # converted without a CD image: no videos or voices
var fail: Dictionary = {}
var data_dir := ""
var log_path := ""
var space_override := -1    # tests: free bytes to assume
var unmoved_override := -1  # tests: 1 / 0 for MacApp.needs_moving()
var dialog: FileDialog = null
var pills: Array = []
var panel := Rect2()
var body := Rect2()
var bar := Rect2()
var legal_y := 0.0


func _ready() -> void:
	super._ready()
	pressed.connect(func(i: int) -> void:
		if i >= 0 and i < pills.size():
			press(str(pills[i])))
	get_window().files_dropped.connect(_on_dropped)
	data_dir = Data.default_data_dir()
	unpack_dir = OS.get_user_data_dir().path_join("gog-unpacked")
	log_path = OS.get_user_data_dir().path_join("logs").path_join("setup.log")


## Never leave the converter running behind a closed game.
func _exit_tree() -> void:
	runner.cancel()
	_clear_unpacked()


func open_setup(for_status := "") -> void:
	status = for_status if for_status != "" else Data.data_status()
	print("SETUP: ", status)   # the package check reads this line
	open(false)
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	var unmoved: bool = MacApp.needs_moving() if unmoved_override < 0 else unmoved_override == 1
	if unmoved:
		_go("move")
		return
	install = Data.location_install()   # the copy it was set up from before, when it is still there
	if install != "" and (DirAccess.dir_exists_absolute(install) or FileAccess.file_exists(install)):
		_go("find")
		return
	find()


# --- the steps -------------------------------------------------------------------------------------------------

func find() -> void:
	install = ""
	_run("detect", ["detect"], "find")


## `path`: the player's Battlespire folder, or GOG's Windows installer.
func set_up(path: String) -> void:
	install = path
	setup_exe = ""
	done_frac = 0.0
	shown_frac = 0.0
	step_label = ""
	if is_installer(path):
		setup_exe = path
		if not _space_for(NEED_BYTES + UNPACK_BYTES):
			return
		_run("unpack", ["unpack", path, unpack_dir], "working")
		return
	_run("validate", ["validate", path], "working")


## GOG's installer rather than a program of the game (GAME.EXE, INSTALL.EXE): those lie in the game's folder.
static func is_installer(path: String) -> bool:
	return path.get_extension().to_lower() == "exe" and path.get_file().to_upper() != "GAME.EXE" \
		and not DirAccess.dir_exists_absolute(path) and not DirAccess.dir_exists_absolute(path.get_base_dir().path_join("GAMEDATA"))


func _space_for(need: int) -> bool:
	var space := free_space()
	if space >= 0 and space < need:
		show_error({"code": "space", "message": "There isn't enough free space. Setting up needs %s, and %s is free." % [
			_size(need), _size(space)]})
		return false
	return true


func _convert(root_dir: String) -> void:
	if not _space_for(NEED_BYTES):
		return
	DirAccess.make_dir_recursive_absolute(log_path.get_base_dir())
	_run("convert", ["convert", root_dir, data_dir, "--log", log_path], "working")


## Removes the unpacked installer: only the folder bsre.release unpack made and marked.
func _clear_unpacked() -> void:
	if unpack_dir == "" or not FileAccess.file_exists(unpack_dir.path_join("__unpacked__")):
		return
	_remove_tree(unpack_dir)


static func _remove_tree(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	d.include_hidden = true
	for f: String in d.get_files():
		d.remove(f)
	for sub: String in d.get_directories():
		if d.is_link(sub):
			d.remove(sub)
		else:
			_remove_tree(dir.path_join(sub))
	DirAccess.remove_absolute(dir)


func _run(kind: String, args: Array, then: String) -> void:
	job = kind
	if not runner.start(PackedStringArray(args)):
		job = ""
		show_error(runner.result)
		return
	_go(then)


func show_error(r: Dictionary) -> void:
	job = ""
	fail = r
	_clear_unpacked()
	_go("error")


func _finish(manifest: Dictionary) -> void:
	no_media = (manifest.get("sections", {}) as Dictionary).values().has("no_cd_image")
	Data.set_data_dir(data_dir, install)
	_clear_unpacked()
	_go("done")


func advance(ms: float) -> void:
	super.advance(ms)
	if state == "working" and shown_frac < done_frac + 0.04:
		# on towards the step's end even while nothing is reported, never far past what is known
		shown_frac = minf(minf(shown_frac + ms * 0.0001, 0.99), done_frac + 0.04) if shown_frac >= done_frac else done_frac
		redraw()
	if job == "":
		return
	if runner.running:
		for d: Dictionary in runner.poll():
			_on_line(d)
	if job != "" and not runner.running:
		_job_done(runner.result)


func _on_line(d: Dictionary) -> void:
	if job == "detect" and d.has("installs"):
		for i: Dictionary in d["installs"]:
			if bool(i.get("valid", false)):
				install = str(i.get("path", ""))
				break
	elif job == "convert" and d.has("step"):
		step_label = str(d.get("label", ""))
		done_frac = float(d.get("done", 0.0))
	layout()


func _job_done(r: Dictionary) -> void:
	var kind := job
	job = ""
	if str(r.get("result", "")) == "error" and kind != "detect":
		show_error(r)
		return
	match kind:
		"detect":   # looking is only a convenience: a failed look is the same as nothing found
			_go("find")
		"unpack":
			_run("validate", ["validate", str(r.get("root", ""))], "working")
		"validate":
			if bool(r.get("ok", false)):
				if setup_exe == "":
					install = str(r.get("root", install))
				_convert(str(r.get("root", install)))
			else:
				show_error({"code": str(r.get("result", "")), "message": str(r.get("message", "This folder can't be used."))})
		"convert":
			_finish(r.get("manifest", {}))


# --- pills -----------------------------------------------------------------------------------------------------

func pills_for(s: String) -> Array:
	match s:
		"find":
			if job == "detect":
				return ["quit"]
			return ["setup", "choose", "quit"] if install != "" else ["choose", "quit"]
		"working":
			return ["cancel"]
		"done":
			return ["play"]
		"error":
			return ["choose", "again", "quit"] if install != "" else ["choose", "quit"]
	return ["quit"]


func press(id: String) -> void:
	match id:
		"setup", "again":
			set_up(install)
		"choose":
			_choose_folder()
		"cancel":
			runner.cancel()
			job = ""
			_clear_unpacked()
			_go("find")
		"play":
			close()
			restart_requested.emit()
		"quit":
			runner.cancel()
			quit_requested.emit()


func _choose_folder() -> void:
	if dialog != null:
		dialog.queue_free()
	dialog = FileDialog.new()
	dialog.title = "Choose GOG's Battlespire installer, or your Battlespire folder"
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_ANY
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = DisplayServer.get_name() != "headless"
	if install != "" and DirAccess.dir_exists_absolute(install):
		dialog.current_dir = install
	dialog.dir_selected.connect(_chosen)
	dialog.file_selected.connect(_chosen)
	add_child(dialog)
	if DisplayServer.get_name() != "headless":
		dialog.popup_centered_ratio(0.6)


## What the player picked: GOG's installer, a folder, or a file in the game's folder (GAME.EXE), which means the folder.
func _chosen(p: String) -> void:
	set_up(p if DirAccess.dir_exists_absolute(p) or is_installer(p) else p.get_base_dir())


## Something dropped on the window.
func _on_dropped(files: PackedStringArray) -> void:
	if files.is_empty() or not state in ["find", "error"] or job != "":
		return
	_chosen(files[0])


## Free bytes where the data goes (its nearest existing folder); -1 when unknown.
func free_space() -> int:
	if space_override >= 0:
		return space_override
	var d := data_dir
	while not DirAccess.dir_exists_absolute(d) and d.get_base_dir() != d:
		d = d.get_base_dir()
	var da := DirAccess.open(d)
	return int(da.get_space_left()) if da != null else -1


static func _size(b: int) -> String:
	return "%.1f GB" % (b / 1073741824.0)


# --- what it shows ---------------------------------------------------------------------------------------------

func _go(s: String) -> void:
	state = s
	layout()


## The body's lines for this state: [[text, colour], ...] (tests read them too).
func body_lines() -> Array:
	match state:
		"move":
			return [["Almost there! Drag Battlespire Restored into your Applications folder first, then open it from there.", TEXT]]
		"find":
			var out := [[WELCOME.get(status, WELCOME["missing"]), TEXT]]
			if job == "detect":
				out.append(["Looking for Battlespire on this computer...", DIM_TEXT])
			elif install != "":
				out.append(["Found it: %s" % install, GOOD])
			else:
				out.append([CHOOSE_LINUX if OS.get_name() == "Linux" else CHOOSE, TEXT])
			return out
		"working":
			if job == "unpack":
				return [["Unpacking GOG's installer. This takes about a minute.", TEXT]]
			if job == "validate":
				return [["Checking your copy of Battlespire...", TEXT]]
			return [["Setting up your copy of Battlespire. This takes a few minutes. You can leave this window open and do something else.", TEXT],
				[DOING.get(step_label, "Getting things ready") + "...", DIM_TEXT]]
		"done":
			var out := [["All done! Battlespire is ready to play.", GOOD]]
			if no_media:
				out.append(["This copy has no CD image (game.gog on GOG), so there are no videos or voices.", TEXT])
			return out
		"error":
			var out := [[str(fail.get("message", "Something went wrong.")), BAD]]
			if str(fail.get("code", "")) in ["not_found", "missing_files", "not_installer"]:
				out.append([CHOOSE_LINUX if OS.get_name() == "Linux" else CHOOSE, TEXT])
			elif str(fail.get("code", "")) in ["step_failed", "internal", "swap_failed"]:
				out.append(["If it keeps happening, please report it with this file: %s" % log_path, DIM_TEXT])
			return out
	return []


## Sizes and centres the panel around what it says.
func layout() -> void:
	pills = pills_for(state)
	var w := PANEL_W - 2.0 * PAD
	var h := 0.0
	for l: Array in body_lines():
		h += wrap_lines(str(l[0]), w).size() * LINE_H + 4.0
	var bar_h := BAR_H + 14.0 if state == "working" else 0.0
	var total := HEAD + h + bar_h + 10.0 + PILL_H + 14.0 + wrap_lines(LEGAL, w).size() * LINE_H + 14.0
	panel = Rect2((640.0 - PANEL_W) / 2.0, maxf(4.0, roundf((480.0 - total) / 2.0)), PANEL_W, total)
	body = Rect2(panel.position.x + PAD, panel.position.y + HEAD, w, h)
	bar = Rect2(body.position.x, body.end.y + 6.0, w, BAR_H)
	var pill_y := body.end.y + bar_h + 10.0
	legal_y = pill_y + PILL_H + 14.0
	buttons = []
	for k in pills.size():
		var id: String = pills[k]
		var key: Variant = null
		if id in ["quit", "cancel"]:
			key = esc_key
		elif k == 0:
			key = KEY_ENTER
		buttons.append({"rect": pill_rect(body.position.x + w * (k + 0.5) / pills.size(), pill_y, LABELS[id]),
			"key": key, "flags": 0x23, "tooltip": TIPS[id]})
	redraw()


func _draw_layer() -> void:
	draw_panel(panel)
	draw_title(panel.get_center().x, panel.position.y + TITLE_Y - 12.0, TITLE)
	var y := body.position.y
	for l: Array in body_lines():
		y = draw_text(Vector2(body.position.x, y), str(l[0]), body.size.x, l[1]) + 4.0
	if state == "working":
		draw_bar(bar, shown_frac)
	for k in pills.size():
		draw_pill(buttons[k]["rect"], LABELS[pills[k]])
	draw_text(Vector2(body.position.x, legal_y), LEGAL, body.size.x, DIM_TEXT)


## Every word the screen shows (tests).
func screen_text() -> String:
	var parts := [TITLE]
	for l: Array in body_lines():
		parts.append(str(l[0]))
	for p: String in pills:
		parts.append(LABELS[p])
	parts.append(LEGAL)
	return "\n".join(parts)
