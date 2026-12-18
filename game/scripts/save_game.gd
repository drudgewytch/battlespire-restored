extends RefCounted
## Saved games (GAME.EXE SaveGame 0x30307 / LoadGame 0x303FE section 1).
## - save.json: {"format": "bs-save", "version", "name", "saved_at", "level", "play", "zone", "state"} written by
##   save_codec.gd; the state is level_viewer.gd save_state()
## - slot.json: the same header without the state (the screens list names without reading whole saves; the original
##   keeps the name apart too, SAVENAME.DAT)
## - image.png: the 80 x 50 thumbnail (IMAGE.RAW: RGB555, 0x31040).
## The port never reads or writes the original's SAVE0-9. Port fixes (labelled): a slot is checked before anything is
## torn down (the original's "Invalid save game format." came after the teardown and was fatal), and a write never
## leaves half a save (the original deleted the slot, then wrote with plain open/write/close): the new file is
## written under a temporary name first and renamed once complete.

const SaveCodec := preload("res://scripts/save_codec.gd")
const SpellCaster := preload("res://scripts/spell_caster.gd")

const DIR := "user://saves/"
const TEST_DIR := "user://test_saves"   # + "_<pid>/": every copy of the project shares user://
const FORMAT := "bs-save"
const VERSION := 1
const SLOTS := 10
const AUTO := "auto"
const QUICK := "quick"                  # the quick-save key's slot (quick_saves.gd)
const NAME_MAX := 23                    # code: the editor 0x16561 with max 0x17
const FILE := "save.json"
const HEADER := "slot.json"
const IMAGE := "image.png"
const TMP := "save.json.tmp"
const THUMB := Vector2i(80, 50)

static var _dir := DIR
static var test_frame: Image = null     # tests: the frame the thumbnail is taken from (headless has none)


static func dir() -> String:
	return _dir


## Tests: user://test_saves_<pid>/, emptied.
static func use_test_dir() -> void:
	_dir = TEST_DIR + "_%d/" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(_dir)
	for d: String in DirAccess.get_directories_at(_dir):
		_clear(_dir.path_join(d))
		DirAccess.remove_absolute(_dir.path_join(d))


## A test run locks the test folder: "the real folder" is then the test one, so no autosave reaches the player's saves.
static var _locked := false


static func lock_test_dir() -> void:
	_locked = true
	use_test_dir()


static func use_real_dir() -> void:
	_dir = TEST_DIR + "_%d/" % OS.get_process_id() if _locked else DIR


static func slot_dir(slot: Variant) -> String:
	return _dir.path_join(str(slot) if str(slot) in [AUTO, QUICK] else "slot%d" % int(slot))


static func _clear(path: String) -> void:
	for f: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))


## The frame the thumbnail is taken from, as the original's 640 x 480 screen: the window's centred 4:3 part (the
## play view with the Command Bar at the bottom centre), scaled to 640 x 480 (port: the window can be any size).
static func frame_640(win: Image) -> Image:
	var img := win.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	var tw := h * 4 / 3
	var r := Rect2i((w - tw) / 2, 0, tw, h) if w >= tw else Rect2i(0, (h - w * 3 / 4) / 2, w, w * 3 / 4)
	if r.size != Vector2i(w, h):
		img = img.get_region(r)
	if img.get_size() != Vector2i(640, 480):
		img.resize(640, 480, Image.INTERPOLATE_LANCZOS)
	return img


## code (0x31040): point samples of the 640 x 480 frame, x = 8 i (i 0-79), y = trunc(9.0 j) (j 0-49), kept as RGB555
## (IMAGE.RAW) and expanded back to 8 bits per channel with (v << 3) | (v >> 2).
static func thumbnail_from(frame: Image) -> Image:
	var t := Image.create(THUMB.x, THUMB.y, false, Image.FORMAT_RGB8)
	for j in THUMB.y:
		var y := int(9.0 * j)
		for i in THUMB.x:
			var c := frame.get_pixel(8 * i, y)
			t.set_pixel(i, j, Color8(_q(c.r8), _q(c.g8), _q(c.b8)))
	return t


static func _q(v: int) -> int:
	var f := v >> 3
	return (f << 3) | (f >> 2)


## The thumbnail of what `vp` shows now (the options bar takes it as it opens, 0x2EA55). Black when there's no
## frame (a headless run).
static func capture(vp: Viewport) -> Image:
	var frame: Image = test_frame
	if frame == null and vp != null and vp.get_texture() != null and DisplayServer.get_name() != "headless":
		frame = vp.get_texture().get_image()
	if frame == null or frame.is_empty():
		var black := Image.create(THUMB.x, THUMB.y, false, Image.FORMAT_RGB8)
		black.fill(Color.BLACK)
		return black
	return thumbnail_from(frame_640(frame))


## code (0x31104): the ten slots for the screens: {slot, exists, name, thumbnail (Image or null), version_ok}.
## A slot exists when its save file is there (0x31468 opens savename.dat).
static func entries() -> Array:
	var out := []
	for s in SLOTS:
		var d := slot_dir(s)
		var e := {"slot": s, "exists": FileAccess.file_exists(d.path_join(FILE)), "name": "", "thumbnail": null,
			"version_ok": false}
		if e["exists"]:
			var h: Variant = JSON.parse_string(FileAccess.get_file_as_string(d.path_join(HEADER))) \
				if FileAccess.file_exists(d.path_join(HEADER)) else null
			if h is Dictionary:
				e["name"] = str(h.get("name", ""))
				e["version_ok"] = str(h.get("format", "")) == FORMAT and int(h.get("version", 0)) == VERSION
			if FileAccess.file_exists(d.path_join(IMAGE)):
				var img := Image.load_from_file(ProjectSettings.globalize_path(d.path_join(IMAGE)))
				if img != null and img.get_size() == THUMB:
					e["thumbnail"] = img
		out.append(e)
	return out


## SaveGame (0x30307): "" or why not ("reserved", "network", "dead", "write_error"). Single player only: any network
## game refuses (0xE82F5).
static func write(slot: Variant, save_name: String, thumbnail: Image, lv: Node, from_screen := true) -> String:
	var reserved: bool = str(slot) in [AUTO, QUICK]   # the autosave and the quick save
	if reserved and from_screen:
		return "reserved"
	if not (reserved or (int(slot) >= 0 and int(slot) < SLOTS)):
		return "reserved"
	var coop: Node = lv.get("net_coop")
	if SpellCaster.network_game and not (coop != null and coop.is_host()):
		return "network"   # a modern co-op game's host saves
	if lv.get("player") != null and bool(lv.player.dead):
		return "dead"
	var st: Dictionary = lv.save_state()
	var header := {"format": FORMAT, "version": VERSION, "name": save_name.left(NAME_MAX),
		"saved_at": int(Time.get_unix_time_from_system()), "level": st["level"], "play": st["play"], "zone": st["zone"]}
	var data := header.duplicate()
	data["state"] = st["state"]
	var text := SaveCodec.to_text(data)
	if text == "":
		return "write_error"
	var d := slot_dir(slot)
	DirAccess.make_dir_recursive_absolute(d)
	var f := FileAccess.open(d.path_join(TMP), FileAccess.WRITE)
	if f == null:
		return "write_error"
	var stored := f.store_string(text)
	f.close()
	if not stored:
		DirAccess.remove_absolute(d.path_join(TMP))
		return "write_error"
	for name: String in DirAccess.get_files_at(d):   # code (0x145B3): the slot is cleared before the new save
		if name != TMP:
			DirAccess.remove_absolute(d.path_join(name))
	if DirAccess.rename_absolute(d.path_join(TMP), d.path_join(FILE)) != OK:
		return "write_error"
	var h := FileAccess.open(d.path_join(HEADER), FileAccess.WRITE)
	if h != null:
		h.store_string(JSON.stringify(header, "\t", true))
		h.close()
	if thumbnail != null:
		thumbnail.save_png(d.path_join(IMAGE))
	return ""


## The save in `slot`, checked without touching the running game: {"ok", "message", "data"}. "missing" for an
## empty slot; "bad_format" (0xD5DB2's meaning) for a damaged file, another format or version, or a level this
## install doesn't have.
static func read(slot: Variant) -> Dictionary:
	var path := slot_dir(slot).path_join(FILE)
	if not FileAccess.file_exists(path):
		return {"ok": false, "message": "missing", "data": {}}
	var data: Variant = SaveCodec.from_text(FileAccess.get_file_as_string(path))
	if not (data is Dictionary) or str(data.get("format", "")) != FORMAT or not (data.get("version") is int) \
			or int(data["version"]) != VERSION or not (data.get("state") is Dictionary) \
			or not (data["state"].get("player") is Dictionary):
		return {"ok": false, "message": "bad_format", "data": {}}
	var level := str(data.get("level", ""))
	if level == "" or not FileAccess.file_exists(Data.levels_dir().path_join(level + ".glb")):
		return {"ok": false, "message": "bad_format", "data": {}}
	preload("res://scripts/items.gd").mend_potions(data["state"])
	return {"ok": true, "message": "", "data": data}
