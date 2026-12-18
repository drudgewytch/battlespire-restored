extends RefCounted
## The class list, load and SAVE with the original's naming, numbering and overwrite rule (0x3B39C section 4).
## - The list (0x3EDDE4) is every class file in number order, shown "Name (level)" ("%s (%d)", 0xD6298): the player's
##   install classes (build/classes, exported from GAMEDATA with the cloud_saves overlay) and the port's saves under
##   user://classes/. A user file shadows the install class of the same number; a classNNN.deleted tombstone hides an
##   install class (the port never writes the player's GAMEDATA).
## - SAVE: "Saving out your level %d class..."; "Name (play number)" compared with the list ignoring case (0x7816C);
##   a match asks to overwrite (EXIST0) and YES deletes that class; then +0x20A = POINTS, +0x29F = the play number,
##   the lowest unused number, "Your level %d class has been saved.". The DONE checks are not run.
## - File: {"format": "bs-class", "version": 1, <classes.py record keys>, "spells": [...], "items": [...]} (port
##   JSON). Items carry "bought" (object flag 0x10): the class's own items plus what is selected in the shop.

const CharacterMaker := preload("res://scripts/character_maker.gd")

const DIR := "user://classes/"
const TEST_DIR := "user://test_classes/"   # + the process id: parallel test runs share user://
const FORMAT := "bs-class"
const VERSION := 1
const RECORD_KEYS := ["name", "sex", "race", "face", "class_name", "level", "points", "wounds", "attributes", "skills",
	"skills_effective", "picks", "advantages"]
const ITEM_KEYS := ["type", "name", "material", "condition", "max_condition", "weight_half", "qty", "flags", "digit", "potion"]

static var _dir := DIR
static var _test_locked := false   # a test run (selftest / uitest / --only): user://classes/ is never used
static var _install_override: Variant = null
static var warnings: Array = []


static func dir() -> String:
	return _dir


## Tests: the user://test_classes/ sandbox, emptied.
static func use_test_dir() -> void:
	_dir = TEST_DIR.trim_suffix("/") + "_%d/" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(_dir)
	for f: String in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))


## The end of a test run (selftest / uitest / --only): the sandbox folder goes, files and all.
static func remove_test_dir() -> void:
	load("res://scripts/personal_save.gd").remove_test_dir()   # the personal saves' sandbox goes too
	var d := TEST_DIR.trim_suffix("/") + "_%d/" % OS.get_process_id()
	if not DirAccess.dir_exists_absolute(d):
		return
	for f: String in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(f))
	DirAccess.remove_absolute(d)


## Back to user://classes/ (after tests). In a test run (lock_test_dir) it stays in the sandbox, so a group that
## restores the real folder cannot let a later group (the level end saves the class) write the player's classes.
static func use_real_dir() -> void:
	_dir = (TEST_DIR.trim_suffix("/") + "_%d/" % OS.get_process_id()) if _test_locked else DIR


## The test runners (app._tests_settings): the sandbox for the whole run.
static func lock_test_dir() -> void:
	_test_locked = true
	use_test_dir()


## A port class file the sheet can use: 21 skills, 12 picks, the 8 attributes, item and spell entries as objects.
static func _shape_ok(d: Dictionary) -> bool:
	if not (d.get("skills") is Array and (d["skills"] as Array).size() == 21 and d.get("picks") is Array
			and (d["picks"] as Array).size() == 12 and d.get("attributes") is Dictionary and d.get("advantages") is Dictionary):
		return false
	for k: String in ["spells", "items"]:
		if not (d.get(k, []) is Array):
			return false
		for e: Variant in d.get(k, []):
			if not (e is Dictionary):
				return false
	return true


## Tests: replace the install list (index.json entries) or null for the real one.
static func set_install_override(list: Variant) -> void:
	_install_override = list


## build/classes/index.json: [{number, file, class_name, level, source}].
static func install_index() -> Array:
	if _install_override is Array:
		return _install_override
	var idx: Variant = Data.read_json(Data.build_dir.path_join("classes/index.json"))
	return idx if idx is Array else []


static func label(class_name_text: String, level: int) -> String:
	var fmt := CharacterMaker.string("class_entry")
	return (fmt if fmt != "" else "%s (%d)") % [class_name_text, level]


## The class list shows the class name alone, with " (level)" only past level 1 (the original shows "Name (level)" for
## every class). label() stays the original's text for SAVE's name check.
static func display_label(class_name_text: String, level: int) -> String:
	return class_name_text if level <= 1 else label(class_name_text, level)


## Entries the install-saves overlay brought along that are not real classes (a blank class name, or a "Test" class)
## stay hidden. The files are left alone.
static func junk(class_name_text: String, source: String) -> bool:
	if source != "install-saves":
		return false
	var n := class_name_text.strip_edges()
	return n == "" or RegEx.create_from_string("(?i)^test\\s*\\d*$").search(n) != null


static func _user_files() -> Dictionary:
	var out := {}
	if not DirAccess.dir_exists_absolute(_dir):
		return out
	for f: String in DirAccess.get_files_at(_dir):
		var m := RegEx.create_from_string("^class(\\d{3})\\.json$").search(f)
		if m:
			out[int(m.get_string(1))] = _dir.path_join(f)
	return out


static func _read_user(path: String) -> Dictionary:
	var d: Variant = Data.read_json(path)
	if not (d is Dictionary) or (d as Dictionary).get("format") != FORMAT or not _shape_ok(d):
		warnings.append(path)
		push_warning("class file skipped (unreadable or not a port class): " + path)
		return {}
	return d


## {number, label (shown), key (the original's "Name (level)"), source: "install" | "install-saves" | "user", path},
## in number order.
static func entries() -> Array[Dictionary]:
	var by := {}
	for e: Dictionary in install_index():
		var n := int(e["number"])
		if FileAccess.file_exists(_dir.path_join("class%03d.deleted" % n)):
			continue
		var cn := str(e.get("class_name", ""))
		var lvl := int(e.get("level", 1))
		if junk(cn, str(e.get("source", "install"))):
			continue
		by[n] = {"number": n, "label": display_label(cn, lvl), "key": label(cn, lvl),
			"source": str(e.get("source", "install")), "path": Data.build_dir.path_join("classes").path_join(str(e["file"]))}
	var users := _user_files()
	for n: int in users:
		var d := _read_user(users[n])
		if d.is_empty():
			continue
		by[n] = {"number": n, "label": display_label(str(d.get("class_name", "")), int(d.get("level", 1))),
			"key": label(str(d.get("class_name", "")), int(d.get("level", 1))), "source": "user", "path": users[n]}
	var keys := by.keys()
	keys.sort()
	var out: Array[Dictionary] = []
	for n: int in keys:
		out.append(by[n])
	return out


## A class record (classes.py keys) with its spells and items; {} when there is none.
static func load_class(number: int) -> Dictionary:
	for e: Dictionary in entries():
		if int(e["number"]) == number:
			var d: Variant = Data.read_json(str(e["path"]))
			if d is Dictionary:
				var rec := normalize(d)
				rec["number"] = number
				rec["source"] = e["source"]
				return rec
	return {}


## JSON numbers come back as floats: the record with ints where the sheet keeps ints.
static func normalize(d: Dictionary) -> Dictionary:
	var rec := d.duplicate(true)
	for k: String in ["race", "level", "points", "wounds", "version", "number", "tier"]:
		if rec.has(k):
			rec[k] = int(rec[k])
	for k: String in ["skills", "skills_effective", "picks", "face"]:
		if rec.get(k) is Array:
			rec[k] = (rec[k] as Array).map(func(v: Variant) -> int: return int(v))
	for k: String in ["attributes", "advantages"]:
		if rec.get(k) is Dictionary:
			var o := {}
			for f: String in rec[k]:
				var v: Variant = rec[k][f]
				o[f] = v if v is bool else int(v)
			rec[k] = o
	for k: String in ["spells", "items"]:
		var l := []
		for e: Variant in rec.get(k, []):
			var o := {}
			for f: String in e:
				var v: Variant = e[f]
				o[f] = int(v) if v is float else v
			l.append(o)
		rec[k] = l
	return rec


static func _item_record(it: Dictionary, bought: bool) -> Dictionary:
	var r := {}
	for k: String in ITEM_KEYS:
		if it.has(k):
			r[k] = it[k]
	if it.get("magic") is Dictionary:
		r["magic_id"] = int(it["magic"].get("id", 0))
		r["charges"] = int(it["magic"].get("charges", 0))
		r["max"] = int(it["magic"].get("max", 0))
	elif it.has("magic_id"):
		for k: String in ["magic_id", "charges", "max"]:
			r[k] = it.get(k, 0)
	r["bought"] = bought
	return r


static func _delete(e: Dictionary) -> void:
	var n := int(e["number"])
	var user := _dir.path_join("class%03d.json" % n)
	if FileAccess.file_exists(user):
		DirAccess.remove_absolute(user)
	for ie: Dictionary in install_index():
		if int(ie["number"]) == n:
			var f := FileAccess.open(_dir.path_join("class%03d.deleted" % n), FileAccess.WRITE)
			f.store_string("")
			f.close()


## SAVE: {"result": "saved" | "exists", "number", "messages": [saving, saved]}. `lists` = the shop lists, whose
## selected items are written as bought.
static func save(cls: Dictionary, play_number: int, overwrite: bool, lists := {}) -> Dictionary:
	var msgs := [CharacterMaker.string("saving") % play_number]
	var want := label(str(cls.get("class_name", "")), play_number).to_lower()
	for e: Dictionary in entries():
		if str(e["key"]).to_lower() == want:   # code (0x7816C): compared ignoring case (A-Z folded)
			if not overwrite:
				return {"result": "exists", "number": int(e["number"]), "messages": msgs}
			_delete(e)
			break
	var used := {}
	for e: Dictionary in entries():
		used[int(e["number"])] = true
	var n := 0
	while used.has(n):
		n += 1
	var rec := {"format": FORMAT, "version": VERSION}
	for k: String in RECORD_KEYS:
		rec[k] = cls.get(k)
	rec["level"] = play_number
	rec["points"] = int(cls["points"])
	if cls.has("tier"):
		rec["tier"] = int(cls["tier"])   # a network class's point tier (player +0x2E1, points / 100; 0x372DE)
	rec["spells"] = (cls.get("spells", []) as Array).duplicate(true)
	var items := []
	for it: Dictionary in cls.get("items", []):
		items.append(_item_record(it, bool(it.get("bought", false))))
	for page: String in ["equipment", "magic"]:
		for it: Dictionary in lists.get(page, []):
			if bool(it.get("selected", false)):
				items.append(_item_record(it, true))
	rec["items"] = items
	DirAccess.make_dir_recursive_absolute(_dir)
	var f := FileAccess.open(_dir.path_join("class%03d.json" % n), FileAccess.WRITE)
	f.store_string(JSON.stringify(rec, " "))
	f.close()
	msgs.append(CharacterMaker.string("saved") % play_number)
	return {"result": "saved", "number": n, "messages": msgs}
