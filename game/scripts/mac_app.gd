extends RefCounted
## The macOS app bundle the game runs from: where it is, and its icon in Finder, the Dock and Launchpad.
##
## The game's icon is the original's own, in gold, made from the player's copy during setup (tools/bsre/branding.py),
## so it can't be inside the download. On Windows the installer writes it into the exe. Here the app gets it as a
## custom icon, the same thing Finder's Get Info window does when a picture is pasted on the icon.

const STAMP := "user://mac_icon.cfg"
const SET_ICON := ("ObjC.import('AppKit');function run(a){var i=$.NSImage.alloc.initWithContentsOfFile(a[0]);"
	+ "return $.NSWorkspace.sharedWorkspace.setIconForFileOptions(i,a[1],0)?'ok':'no'}")


## ".../Battlespire Restored.app" for the program at `exe` (".../Contents/MacOS/<name>"), "" when it is in no bundle.
static func bundle_of(exe: String) -> String:
	var b := exe.get_base_dir().get_base_dir().get_base_dir()
	return b if b.ends_with(".app") else ""


static func bundle() -> String:
	return bundle_of(OS.get_executable_path()) if OS.get_name() == "macOS" else ""


## Files shipped with the game (the converter, the notices): Contents/Resources in a bundle, else beside the program.
static func resources_dir() -> String:
	var b := bundle()
	return b.path_join("Contents/Resources") if b != "" else OS.get_executable_path().get_base_dir()


## The app is still on the disk image, or macOS runs it from a hidden read-only copy because it was never moved.
static func unmoved(app: String) -> bool:
	return app.contains("/AppTranslocation/") or app.begins_with("/Volumes/Battlespire Restored")


static func needs_moving() -> bool:
	return unmoved(bundle())


## Gives the app its gold icon, in the background. Once for each copy of the app: an update brings the plain icon
## back and gets it again, and a Mac that does not allow it is not asked at every start.
static func apply_icon(png: String) -> void:
	var app := bundle()
	if app == "" or needs_moving() or not FileAccess.file_exists(png):
		return
	var mark := "%s|%d" % [app, FileAccess.get_modified_time(OS.get_executable_path())]
	var c := ConfigFile.new()
	c.load(STAMP)
	if str(c.get_value("icon", "done", "")) == mark:
		return
	c.set_value("icon", "done", mark)
	c.save(STAMP)
	OS.create_process("/usr/bin/osascript", ["-l", "JavaScript", "-e", SET_ICON, ProjectSettings.globalize_path(png), app])
