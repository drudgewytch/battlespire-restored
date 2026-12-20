extends RefCounted
## Linux: the game's entry in the desktop's applications menu, with its icon.
##
## The download is a folder that runs from anywhere, and the gold icon is made from the player's own copy during setup
## (tools/bsre/branding.py), so the entry can only be written afterwards. It is the player's own
## (~/.local/share/applications): nothing is installed system-wide. Steam's "Add a Non-Steam Game" lists it too.

const STAMP := "user://linux_entry.cfg"
const FILE := "battlespire-restored.desktop"


## Where the player's own menu entries go.
static func entry_path() -> String:
	var data := OS.get_environment("XDG_DATA_HOME")
	if not data.begins_with("/"):   # the standard: unset or relative means the default
		data = OS.get_environment("HOME").path_join(".local/share")
	return data.path_join("applications").path_join(FILE)


## The entry's text for the program at `exe` with the picture `icon`.
static func entry_text(exe: String, icon: String) -> String:
	var run := exe
	for c: String in ["\\", "\"", "`", "$"]:   # quoted argument, then the file format's own escape of the backslash
		run = run.replace(c, "\\" + c)
	run = run.replace("\\", "\\\\").replace("%", "%%")
	return "\n".join(["[Desktop Entry]", "Type=Application", "Version=1.0", "Name=Battlespire Restored",
		"Comment=An Elder Scrolls Legend: Battlespire", "Exec=\"%s\"" % run, "Icon=" + icon.replace("\\", "\\\\"),
		"Terminal=false", "Categories=Game;RolePlaying;", "StartupWMClass=Battlespire Restored", ""])


## Adds the game to the applications menu. Once for each place the game is run from: a moved folder gets a new entry,
## and a player who removed the entry doesn't get it back at every start.
static func add_entry(png: String) -> void:
	if OS.get_name() != "Linux" or not OS.has_feature("template") or not FileAccess.file_exists(png):
		return
	var exe := OS.get_executable_path()
	var c := ConfigFile.new()
	c.load(STAMP)
	if str(c.get_value("entry", "done", "")) == exe or not write_entry(entry_path(), exe, ProjectSettings.globalize_path(png)):
		return
	c.set_value("entry", "done", exe)
	c.save(STAMP)


static func write_entry(path: String, exe: String, icon: String) -> bool:
	if exe.contains("\n") or DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(entry_text(exe, icon))
	return f.get_error() == OK
