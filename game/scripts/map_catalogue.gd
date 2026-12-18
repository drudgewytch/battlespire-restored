extends RefCounted
## The maps a network game can be played on, from files:
## - the original rows: build/levels/maps.json, one manifest per LEVELS.TXT row (tools/bsre/multi.py, from the player's
##   own install); a row whose level file the install lacks (Dm5-7 in a build converted before 126) is hidden
## - mod maps: user://mods/maps/<folder>/manifest.json next to the map's <file>.glb and <file>.json (the modkit):
##   {"format": "bs-map", "version": 1, "file": "<stem>", "title": "...", "mode": "D" | "N" | "C", "code": "<short
##   code>", "play": n, "uses": [...]}. The id is "mod:<folder>"; a mod can't replace an original row. MULT06 filters
##   the list by the mode letter (0x640CD; net_rules.row_allowed). Not original: a mod D map whose manifest "uses" has
##   "team" (the compiler adds it when the map has info_player_red starts) is listed under TEAM VS TEAM too (row_ok).
##   Peers check a map by its content hash (SHA-256 of the .glb then the .json, as multi.py writes it). Map download: a
##   mod map a joiner lacks comes from the host (net_session.gd, map_transfer.gd) into
##   user://mods/maps/downloaded/<folder>-<hash8>/; those rows carry "downloaded": true and the id
##   "mod:<folder>-<hash8>"; a network game finds its map by hash first.

const NetRules := preload("res://scripts/net_rules.gd")

static var mods_dir := "user://mods/maps"   # tests point this at their own folder
static var _hash_cache := {}                # "<dir>|<file>|<size>|<mtime>" -> hash


## Every usable map, originals first (row order), then the mods by folder name.
static func all() -> Array:
	var out := []
	var m: Variant = Data.read_json(Data.levels_dir().path_join("maps.json"))
	if m is Dictionary:
		for e: Dictionary in m.get("maps", []):
			var r := e.duplicate()
			r["dir"] = Data.levels_dir()
			r["row"] = int(r.get("row", 0))
			r["play"] = int(r.get("play", 1))
			if bool(r.get("present", false)) and _files_exist(r):
				out.append(r)
	out.append_array(mods())
	return out


## The folder downloaded maps go to (never the player's own map folders).
static func downloaded_dir() -> String:
	return mods_dir.path_join("downloaded")


## The player's own mod maps (by folder name), then the downloaded ones.
static func mods() -> Array:
	var out := _mods_in(mods_dir, false)
	out.append_array(_mods_in(downloaded_dir(), true))
	return out


static func _mods_in(base: String, downloaded: bool) -> Array:
	var out := []
	var d := DirAccess.open(base)
	if d == null:
		return out
	var names := Array(d.get_directories())
	names.sort()
	for folder: String in names:
		if folder.begins_with(".") or (not downloaded and folder == "downloaded"):
			continue   # a download still coming in, or the downloads' own folder
		var dir := base.path_join(folder)
		var man: Variant = Data.read_json(dir.path_join("manifest.json"))
		if not (man is Dictionary) or str(man.get("format", "")) != "bs-map":
			continue
		var letter := str(man.get("mode", "N")).left(1).to_upper()
		if not letter in ["N", "D", "C"]:
			continue
		var r := {"id": "mod:" + folder, "row": -1, "file": str(man.get("file", "")), "code": str(man.get("code", folder.left(4))),
			"mode": letter, "letter": letter, "title": str(man.get("title", folder)),
			"play": int(man.get("play", 4 if letter != "N" else 1)), "source": "mod", "present": true, "dir": dir,
			"uses": (man["uses"] as Array).duplicate() if man.get("uses") is Array else [],
			"listed": man.get("listed", true) != false}
		if downloaded:
			r["downloaded"] = true
		if r["file"] != "" and _files_exist(r):
			out.append(r)
	return out


static func _files_exist(r: Dictionary) -> bool:
	return FileAccess.file_exists(glb_path(r)) and FileAccess.file_exists(json_path(r))


static func glb_path(r: Dictionary) -> String:
	return str(r.get("dir", Data.levels_dir())).path_join(str(r.get("file", "")) + ".glb")


static func json_path(r: Dictionary) -> String:
	return str(r.get("dir", Data.levels_dir())).path_join(str(r.get("file", "")) + ".json")


## MULT06's rows for a game type (0x640CD), plus the mod D maps with red starts under team (row_ok).
static func for_type(type: int) -> Array:
	return all().filter(func(r: Dictionary) -> bool: return row_ok(r, type))


## The host's map list (MULT06) for `type`: for_type without the maps compiled with listed 0 (the modkit's Feature
## Room, a map for building: Launch and --level still open it, and saves and level changes still find it).
static func listed_for_type(type: int) -> Array:
	return for_type(type).filter(func(r: Dictionary) -> bool: return r.get("listed", true) != false)


## A row's place in MULT06's list for `type`: by its letter (0x640CD); a mod D map whose "uses" has "team" also
## in team games (the original rows are never touched).
static func row_ok(r: Dictionary, type: int) -> bool:
	var letter := str(r.get("letter", ""))
	if NetRules.row_allowed(letter, type):
		return true
	return type == NetRules.Type.TEAM and letter == "D" and str(r.get("source", "")) == "mod" \
		and "team" in (r.get("uses", []) as Array if r.get("uses") is Array else [])


static func find(id: String) -> Dictionary:
	for r: Dictionary in all():
		if str(r["id"]) == id:
			return r
	return {}


## The map's content hash, computed from this machine's files (cached per file size and time).
static func content_hash(r: Dictionary) -> String:
	if r.is_empty() or not _files_exist(r):
		return ""
	var paths := [glb_path(r), json_path(r)]
	var key := ""
	for p: String in paths:
		key += "%s|%d|%d;" % [p, _size(p), FileAccess.get_modified_time(p)]
	if _hash_cache.has(key):
		return _hash_cache[key]
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for p: String in paths:
		var f := FileAccess.open(p, FileAccess.READ)
		if f == null:
			return ""
		while not f.eof_reached():
			var chunk := f.get_buffer(1 << 20)
			if chunk.is_empty():
				break
			ctx.update(chunk)
	var h := ctx.finish().hex_encode()
	_hash_cache[key] = h
	return h


static func _size(p: String) -> int:
	var f := FileAccess.open(p, FileAccess.READ)
	return f.get_length() if f != null else -1


## The mod map with this content hash ({} when none here).
static func by_hash(h: String) -> Dictionary:
	if h == "":
		return {}
	for r: Dictionary in mods():
		if content_hash(r) == h:
			return r
	return {}


## A network game's map: a mod map by the game's hash first (a downloaded copy, or the player's own when it is the
## same), else by the game's map id.
static func for_game(settings: Dictionary) -> Dictionary:
	var id := str(settings.get("map", ""))
	if id.begins_with("mod:"):
		var r := by_hash(str(settings.get("hash", "")))
		if not r.is_empty():
			return r
	return find(id)


## The hash this machine has for a map id ("" when the map is missing here).
static func local_hash(id: String) -> String:
	return content_hash(find(id))


## The row's text in MULT06's list (column 12, row +0x44).
static func label(r: Dictionary) -> String:
	return str(r.get("title", r.get("file", "")))
