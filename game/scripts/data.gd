extends Node
## Autoload "Data": where the converted game assets live, and helpers to load them.
##
## The project ships no game data. The Python toolkit (tools/bsre, `python -m bsre.refresh`)
## converts the player's own install into a build folder; this finds it, in order:
##   1. command line:  godot --path game -- --data=C:/path/to/build
##   2. environment variable BSRE_BUILD
##   3. the folder saved in user://data_location.cfg (an exported game only: the SETUP screen writes it)
##   4. ../build next to this project (the toolkit's default), only when running from the editor or the source tree
##   5. otherwise user://converted (a release that has not converted yet: SETUP opens, data_status() != "ok")

const Mods := preload("res://scripts/mods.gd")   # 11: the mods folder
const UserDirMigration := preload("res://scripts/user_dir_migration.gd")

## The shape of the converted output this game reads; tools/bsre/release.py DATA_VERSION writes it into manifest.json.
## Bumped only when the converted output changes shape: an older manifest asks the player to convert again.
const DATA_VERSION := 1
const LOCATION_CFG := "user://data_location.cfg"   # section "data": dir (converted folder), install (game folder)

var build_dir := ""
var location_cfg := LOCATION_CFG   # tests point this at a test folder


func _init() -> void:
	preload("res://scripts/user_dir_migration.gd").run_at_startup()   # the rename: the old user folder copied once


func _ready() -> void:
	var args := preload("res://scripts/launch_args.gd").current()
	var source := source_build_dir()
	var cfg := location_dir() if uses_location_file(args, source) else ""
	build_dir = resolve_build_dir(args, OS.get_environment("BSRE_BUILD"), cfg, source)
	if build_dir == "":
		build_dir = default_data_dir()


## The data folder: the first non-empty of the --data= argument, BSRE_BUILD, the location file's folder and the
## source tree's ../build ("" in an exported game). "" when none is given.
static func resolve_build_dir(user_args: PackedStringArray, env_build: String, cfg_dir: String, source_build: String) -> String:
	for a in user_args:
		if a.begins_with("--data=") and a.length() > 7:
			return a.substr(7)
	for d: String in [env_build, cfg_dir, source_build]:
		if d != "":
			return d
	return ""


## Only an exported game reads the location file: the source tree and the editor share the user folder with the
## release, and a release conversion must not switch a developer's ../build (or a test run's data).
static func uses_location_file(args: PackedStringArray, source_build: String) -> bool:
	return source_build == "" and not _is_test_run(args)


static func _is_test_run(args: PackedStringArray) -> bool:
	for a in args:
		for t: String in UserDirMigration.TEST_ARGS:
			if a == t or (t.ends_with("=") and a.begins_with(t)):
				return true
	return false


## ../build beside the project when running from the editor or the source tree; "" in an exported game.
func source_build_dir() -> String:
	if OS.has_feature("editor") or not OS.has_feature("template"):
		return ProjectSettings.globalize_path("res://").path_join("../build").simplify_path()
	return ""


func default_data_dir() -> String:
	return OS.get_user_data_dir().path_join("converted")


## The converted folder saved in the location file ("" when there is none).
func location_dir() -> String:
	var c := ConfigFile.new()
	if c.load(location_cfg) != OK:
		return ""
	return str(c.get_value("data", "dir", ""))


## The game folder last converted from ("" when unknown).
func location_install() -> String:
	var c := ConfigFile.new()
	if c.load(location_cfg) != OK:
		return ""
	return str(c.get_value("data", "install", ""))


## Remembers the converted folder and the install it came from, and reads data from that folder from now on.
func set_data_dir(dir: String, install: String) -> void:
	var c := ConfigFile.new()
	c.load(location_cfg)   # keeps any other keys
	c.set_value("data", "dir", dir)
	c.set_value("data", "install", install)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(location_cfg).get_base_dir())
	c.save(location_cfg)
	build_dir = dir


## build_dir/manifest.json as written by the converter; {} when missing or unreadable.
func manifest() -> Dictionary:
	return read_manifest(build_dir)


static func read_manifest(dir: String) -> Dictionary:
	var f := FileAccess.open(dir.path_join("manifest.json"), FileAccess.READ)
	if f == null:
		return {}
	var m: Variant = JSON.parse_string(f.get_as_text())
	return m if m is Dictionary else {}


## "ok", "missing" (no levels/index.json), "no_manifest" (data without a manifest: a half-written or pre-release
## folder; fine from the source tree, where ../build has none) or "outdated" (data_version older than DATA_VERSION).
func data_status() -> String:
	return status_of(build_dir, source_build_dir())


static func status_of(dir: String, source_build: String) -> String:
	if not FileAccess.file_exists(dir.path_join("levels").path_join("index.json")):
		return "missing"
	var m := read_manifest(dir)
	if m.is_empty():
		return "ok" if source_build != "" else "no_manifest"
	var v: Variant = m.get("data_version", 0)
	if not (v is float or v is int) or int(v) < DATA_VERSION:
		return "outdated"
	return "ok"


func levels_dir() -> String:
	return build_dir.path_join("levels")


func models_dir() -> String:
	return build_dir.path_join("models")


func textures_dir() -> String:
	return build_dir.path_join("extract/png")


func has_build() -> bool:
	return FileAccess.file_exists(levels_dir().path_join("index.json"))


## Exported levels in game order: [{name, file, title, slot, mode, has_start}, ...]
func level_index() -> Array:
	var idx: Variant = read_json(levels_dir().path_join("index.json"))
	return idx if idx is Array else []


## Menu label for one index entry.
func level_label(e: Dictionary) -> String:
	if e.get("title") != null:
		return "%s  %s" % [str(e["slot"]), str(e["title"])]
	return "%s (unused/test)" % e["name"]


func read_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	return Mods.patched(path, JSON.parse_string(f.get_as_text()))   # 11: user://mods data patches (mods.gd)


## Load a .glb from disk at runtime (no editor import step). Returns null on failure.
func load_glb(path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(path, state)
	if err != OK:
		push_error("Could not load %s (error %d)" % [path, err])
		return null
	return doc.generate_scene(state) as Node3D


## Load a PNG from disk as a texture. Returns null on failure.
func load_png(path: String) -> ImageTexture:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


## Every file under `dir` (recursive) whose name ends with `ext`, as absolute paths.
func list_files(dir: String, ext: String) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.to_lower().ends_with(ext):
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		out.append_array(list_files(dir.path_join(sub), ext))
	return out
