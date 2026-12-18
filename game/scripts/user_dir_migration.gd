extends RefCounted
## The product's rename to Battlespire Restored. The user folder followed config/name
## (%APPDATA%/Godot/app_userdata/Battlespire Rebuild on Windows); it is now the custom user dir (%APPDATA%/Battlespire
## Restored). Once, at startup, a new folder without the player's settings or saves takes a copy of the old folder's
## contents. The old folder is never deleted or changed, and nothing in the new one is overwritten.

const OLD_NAME := "Battlespire Rebuild"
## What counts as the player's data: any of these in the new folder and nothing is copied.
const PLAYER_DATA := ["settings.cfg", "saves", "classes", "characters"]
## Test-run leftovers and caches the copy leaves behind (the runs and the engine make their own).
const SKIP_PREFIXES := ["test_", "settings_test", "settings_shot", "net_peer", "shader_cache"]
## Runs that never touch the player's folders (the test suites, the soak peer, the bot harness).
const TEST_ARGS := ["--selftest", "--uitest", "--only=", "--net-peer=", "--test-settings", "--bot-match="]


## The folder Godot used before the rename: <data dir>/Godot/app_userdata/<name> (%APPDATA% on Windows, Application
## Support on macOS), lowercase "godot" under ~/.local/share on Linux and the BSDs.
static func old_user_dir() -> String:
	var godot := "Godot" if OS.get_name() in ["Windows", "macOS"] else "godot"
	return OS.get_data_dir().path_join(godot).path_join("app_userdata").path_join(OLD_NAME)


static func has_player_data(dir: String) -> bool:
	for k: String in PLAYER_DATA:
		var p := dir.path_join(k)
		if FileAccess.file_exists(p) or DirAccess.dir_exists_absolute(p):
			return true
	return false


## Copies `old_dir` into `new_dir` when the old one exists and the new one has no player data. Returns the number of
## files copied (0 when nothing was to do).
static func migrate(old_dir: String, new_dir: String) -> int:
	if old_dir == new_dir or not DirAccess.dir_exists_absolute(old_dir) or has_player_data(new_dir):
		return 0
	return _copy_tree(old_dir, new_dir, true)


static func _copy_tree(from: String, to: String, top: bool) -> int:
	DirAccess.make_dir_recursive_absolute(to)
	var n := 0
	for f: String in DirAccess.get_files_at(from):
		if top and _skipped(f):
			continue
		var dst := to.path_join(f)
		if FileAccess.file_exists(dst):
			continue
		if DirAccess.copy_absolute(from.path_join(f), dst) == OK:
			n += 1
	for d: String in DirAccess.get_directories_at(from):
		if top and _skipped(d):
			continue
		n += _copy_tree(from.path_join(d), to.path_join(d), false)
	return n


static func _skipped(entry: String) -> bool:
	for p: String in SKIP_PREFIXES:
		if entry.begins_with(p):
			return true
	return false


static func is_test_run(args: PackedStringArray) -> bool:
	for a: String in args:
		for t: String in TEST_ARGS:
			if a == t or (t.ends_with("=") and a.begins_with(t)):
				return true
	return false


## Startup (Data's _init, before anything reads user://): the real folders, never in a test run.
static func run_at_startup() -> int:
	if is_test_run(preload("res://scripts/launch_args.gd").current()):
		return 0
	var n := migrate(old_user_dir(), OS.get_user_data_dir())
	if n > 0:
		print("user folder: copied %d files from %s" % [n, old_user_dir()])
	return n
