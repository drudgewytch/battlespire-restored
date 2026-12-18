extends RefCounted
## Personal character saves (the question about keeping multiplayer characters). The original keeps only the class
## auto-save at each level end (0x3B39C: the class's attributes, skills, spells and the items carried, no found loot's
## state, no score); PERSONAL SAVES ORIGINAL keeps exactly that. Modern: each machine also keeps its characters whole,
## one file per character (coop_save.gd char_key: name and sex), written at every level end, every co-op save and on
## leaving a modern co-op game: {format "bs-character", version 1, key, name, sex, race, face, class_name, play (the
## level reached), file (its campaign map), score, kills (the last network game's), tier (a network class's points /
## 100, 0 = single player), saved (unix time), record (player.gd snapshot: stats, effects, inventory, caster; no
## place)} in save_codec.gd's typed text (shared item instances survive). YOUR CHARACTERS (creation.gd) offers them:
## single player starts the level reached afresh with the character; network games take it under the host's rules
## (`to_carry`, `refusal`).

const SaveCodec := preload("res://scripts/save_codec.gd")
const CoopSave := preload("res://scripts/coop_save.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Settings := preload("res://scripts/settings.gd")
const ClassStore := preload("res://scripts/class_store.gd")
const ActiveEffects := preload("res://scripts/active_effects.gd")
const Inventory := preload("res://scripts/inventory.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")

const DIR := "user://characters/"
const TEST_DIR := "user://test_characters"   # + _<pid>/ while the class store is in its test folder
const FORMAT := "bs-character"
const VERSION := 1
const MAX_FILES := 200
## The snapshot keys a personal save keeps (the place, the ride, the clocks belong to the level it was made in).
const RECORD_KEYS := ["stats", "effects", "inventory", "caster", "weapon_cycle"]


static func dir() -> String:
	if ClassStore.dir() != ClassStore.DIR:
		return TEST_DIR + "_%d/" % OS.get_process_id()   # test runs: never the player's folder
	return DIR


static func remove_test_dir() -> void:
	var d := TEST_DIR + "_%d/" % OS.get_process_id()
	if not DirAccess.dir_exists_absolute(d):
		return
	for f: String in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(f))
	DirAccess.remove_absolute(d)


static func clear_test_dir() -> void:
	var d := dir()
	if d == DIR or not DirAccess.dir_exists_absolute(d):
		return
	for f: String in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(f))


## The file of a character key: a hash, so any name is a safe file name.
static func file_of(key: String) -> String:
	return dir().path_join("char_%s.json" % key.sha256_text().left(16))


static func enabled() -> bool:
	return Settings.personal_saves()


## A record fit to keep: timed effects ended (their bonuses taken back, permanent ones kept), the place dropped.
static func clean_record(snap: Dictionary) -> Dictionary:
	var rec := {}
	for k: String in RECORD_KEYS:
		if snap.has(k):
			rec[k] = snap[k]
	var st: Dictionary = (rec.get("stats", {}) as Dictionary).duplicate(true)
	st.erase("effects")
	st.erase("automap")   # each level starts unexplored (0x43CFD)
	for k: String in ["confused_until", "water_breathing_until", "air_stamp"]:
		st.erase(k)   # times on the running level's clock: the character resumes on another one
	var fx: RefCounted = ActiveEffects.new()
	var fd: Variant = rec.get("effects", {})
	fx.restore((fd as Dictionary).duplicate(true) if fd is Dictionary else {})
	fx.clear(st)
	rec["stats"] = st
	rec["effects"] = fx.snapshot()
	return rec


## Write the character of `p` (a player node, or a snapshot dictionary): `play` = the level it reached, `file` that
## level's campaign map; `extra` = score, kills. Returns the path, or "" when nothing was written.
static func store(p: Variant, play: int, file: String, extra := {}) -> String:
	if not enabled():
		return ""
	var snap: Dictionary = p.snapshot() if p is Object else (p as Dictionary)
	var st: Dictionary = snap.get("stats", {})
	if str(st.get("class_name", "")) == "":
		return ""
	var rec := clean_record(snap)
	var key := CoopSave.char_key(st)
	var e := {"format": FORMAT, "version": VERSION, "key": key, "name": str(st.get("name", "")),
		"sex": str(st.get("sex", "M")), "race": int(st.get("race", 0)), "face": st.get("face", [0, 1, 1]),
		"class_name": str(st.get("class_name", "")), "play": maxi(play, 1), "file": file,
		"score": int(extra.get("score", 0)), "kills": int(extra.get("kills", 0)), "tier": int(st.get("tier", 0)),
		"saved": int(Time.get_unix_time_from_system()), "record": rec}
	if SaveCodec.check(e) != "":
		push_warning("personal save: %s can't be written" % SaveCodec.check(e))
		return ""
	DirAccess.make_dir_recursive_absolute(dir())
	var path := file_of(key)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(SaveCodec.to_text(e))
	f.close()
	# A host's save may bring an older record of this character; the further one is kept beside it
	var was := _read(path)
	if not was.is_empty() and _further(was, e):
		DirAccess.copy_absolute(path, path + ".bak")
	DirAccess.rename_absolute(tmp, path)   # whole or not at all
	return path


static func _further(a: Dictionary, b: Dictionary) -> bool:
	var at := func(e: Dictionary) -> Array:
		var st: Dictionary = (e["record"] as Dictionary)["stats"]
		return [int(st.get("level", 1)), int(e.get("play", 1))]
	return at.call(a) > at.call(b)


static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v: Variant = SaveCodec.from_text(FileAccess.get_file_as_string(path))
	if not (v is Dictionary) or str(v.get("format", "")) != FORMAT or int(v.get("version", 0)) != VERSION \
			or not (v.get("record") is Dictionary) or not ((v["record"] as Dictionary).get("stats") is Dictionary):
		return {}
	preload("res://scripts/items.gd").mend_potions(v["record"])
	return v


## Every saved character, the latest first.
static func entries() -> Array:
	var out := []
	var d := dir()
	if not DirAccess.dir_exists_absolute(d):
		return out
	var files := DirAccess.get_files_at(d)
	for f: String in files:
		if f.begins_with("char_") and f.ends_with(".json") and out.size() < MAX_FILES:
			var e := _read(d.path_join(f))
			if not e.is_empty():
				out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["saved"]) > int(b["saved"]))
	return out


static func load_entry(key: String) -> Dictionary:
	return _read(file_of(key))


## The list's line: "Name, Class (level N)" (the class list's "%s (%d)" form after the name).
static func label(e: Dictionary) -> String:
	return "%s, %s" % [str(e.get("name", "")), ClassStore.label(str(e.get("class_name", "")), int(e.get("play", 1)))]


static func _strip(list: Array, keep: Callable) -> Array:
	var out := []
	for it: Variant in list:
		if not (it is Dictionary) or not keep.call(it):
			continue
		if (it as Dictionary).get("contents") is Array:
			it["contents"] = _strip(it["contents"], keep)
		out.append(it)
	return out


## The game's SAVED CHARS ("off", "kit", "gear"); a game without the key takes none.
static func saved_chars(settings: Dictionary) -> String:
	var v := str(settings.get("saved_chars", "off"))
	return v if v in Settings.SAVED_CHARS else "off"


## Whether a game of `settings` is a deathmatch, team or flag game (where the budget applies).
static func pvp(settings: Dictionary) -> bool:
	return NetRules.competitive(int(settings.get("type", NetRules.Type.COOP)), str(settings.get("letter", "N")))


## The level's carry (app.carry) for a saved character: the record as it was, timed effects gone, keys and goal items
## left out (they belong to the game they were found in), worn and ready items still worn. `settings` = the network
## game's ({} = single player); in a network game without SAVED CHARS: WITH GEAR only the class kit comes (stats.kit,
## the items it was made with, fresh).
static func to_carry(e: Dictionary, settings := {}) -> Dictionary:
	var rec: Dictionary = (e.get("record", {}) as Dictionary).duplicate(true)
	var st: Dictionary = rec.get("stats", {})
	var fx: RefCounted = ActiveEffects.new()
	fx.restore(rec.get("effects", {}) if rec.get("effects") is Dictionary else {})
	st["effects"] = fx
	var inv: RefCounted = Inventory.from_snapshot(rec.get("inventory", {}))
	var keep := func(it: Dictionary) -> bool: return not int(it.get("type", -1)) in NetRules.CRITICAL_TYPES
	if not settings.is_empty() and saved_chars(settings) != "gear":
		inv = Inventory.new(int(st.get("attributes", {}).get("str", 50)))
		for it: Variant in st.get("kit", []):
			if it is Dictionary:
				var x: Dictionary = (it as Dictionary).duplicate(true)
				x["uid"] = load("res://scripts/items.gd").uid()
				inv.items.append(x)
	else:
		inv.items = _strip(inv.items, keep)
		for slot: Variant in (inv.worn as Dictionary).keys():
			var w: Variant = inv.worn[slot]
			if not (w is Dictionary) or not _holds(inv.items, w):
				inv.worn.erase(slot)
		if inv.weapon is Dictionary and not _holds(inv.items, inv.weapon):
			inv.weapon = null
		if inv.alternate is Dictionary and not _holds(inv.items, inv.alternate):
			inv.alternate = null
	return {"stats": st, "inventory": inv, "caster": rec.get("caster", {}), "personal": str(e.get("key", ""))}


static func _holds(list: Array, it: Dictionary) -> bool:
	for x: Variant in list:
		if is_same(x, it):
			return true
		if x is Dictionary and (x as Dictionary).get("contents") is Array and _holds(x["contents"], it):
			return true
	return false


## Why a network game refuses this character ([] = taken): only PvP games have a budget, the class list's rule
## (0x33CA3-0x33E37: a class above the game's points). Co-op takes any character (LEVEL CHECK only warns).
static func refusal(e: Dictionary, settings: Dictionary) -> Array:
	if not pvp(settings):
		return []
	return NetRules.class_refusal(int(e.get("tier", 0)), int(settings.get("points", NetRules.DEFAULT_POINTS)))


## LEVEL CHECK WARN: the line when a co-op game is on another level than the character reached ("" none).
static func level_line(e: Dictionary, settings: Dictionary) -> String:
	if pvp(settings) or str(settings.get("level_check", "warn")) == "allow":
		return ""
	var play := int(settings.get("play", 1))
	if int(e.get("play", 1)) == play:
		return ""
	return LEVEL_LINE % [int(e.get("play", 1)), play]


const LEVEL_LINE := "This character reached level %d. The game is on level %d."   # port words
