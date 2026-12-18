extends RefCounted
## Uses: "single" (single-play testing), "coop", "deathmatch", "team". Not original: the original's loader stops with a
## fatal error when a network game finds no start markers (0x5DC9B).

const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Mods := preload("res://scripts/mods.gd")


## The use a network game type is (MULT09's choice).
static func use_for_type(type: int) -> String:
	match type:
		NetRules.Type.DEATHMATCH:
			return "deathmatch"
		NetRules.Type.TEAM:
			return "team"
	return "coop"


## {errors: [...], warnings: [...]} for a level json `meta` used as `use`.
static func check(meta: Dictionary, use: String) -> Dictionary:
	var errs: Array = []
	var warns: Array = []
	var count := {}
	for f: Variant in meta.get("flats", []):
		if f is Dictionary:
			var k := str(f.get("file", "")).to_lower()
			count[k] = int(count.get(k, 0)) + 1
	var models := {}
	for o: Variant in meta.get("objects", []):
		if o is Dictionary:
			var m := str(o.get("model", "")).to_lower()
			models[m] = int(models.get(m, 0)) + 1
	if (meta.get("objects", []) as Array).is_empty():
		errs.append("the map has no geometry")
	var mode := str(meta.get("mode", "N"))
	if use == "single":
		if not count.has("start") and not count.has("bstart"):
			errs.append("no player start: add an info_player_start (or an info_player_blue)")
		return {"errors": errs, "warnings": warns}
	if not count.has("bstart"):
		errs.append("no blue start: add info_player_blue markers")
	if use == "team" and not count.has("rstart"):
		errs.append("no red start: add info_player_red markers")
	if use == "deathmatch" or (use == "team" and mode in ["N", "D"]):   # team respawns use the restart list there
		if not count.has("restart") and not count.has("monster1"):
			errs.append("no respawn point: add info_player_respawn markers")
	if use == "team" and mode == "C":
		for pair: Array in [["rflag", "ctf_flag_red"], ["bflag", "ctf_flag_blue"], ["rbase", "ctf_base_red"], ["bbase", "ctf_base_blue"]]:
			if int(models.get(pair[0], 0)) != 1:
				errs.append("a flag map needs exactly one %s (%d found)" % [pair[1], int(models.get(pair[0], 0))])
	for pair: Array in [["bstart", "info_player_blue"], ["rstart", "info_player_red"]]:
		var n := int(count.get(pair[0], 0))
		if (pair[0] == "bstart" or use == "team") and n > 0 and n < 8:
			warns.append("only %d %s markers: up to 8 players need 8" % [n, pair[1]])
	return {"errors": errs, "warnings": warns}


## The check of a catalogue row (map_catalogue.gd): its files read, then check(); the original rows always pass.
## A modkit map also notes models and textures this machine's converted data lacks.
static func check_row(r: Dictionary, use: String) -> Dictionary:
	if str(r.get("source", "")) != "mod":
		return {"errors": [], "warnings": []}
	var meta: Variant = Data.read_json(MapCatalogue.json_path(r))
	if not (meta is Dictionary) or (meta as Dictionary).is_empty():
		return {"errors": ["the map's files can't be read: compile it again"], "warnings": []}
	var m: Dictionary = (meta as Dictionary).duplicate()
	if not m.has("mode"):
		m["mode"] = str(r.get("letter", "N"))
	var out := check(m, use)
	if int(m.get("modkit", 0)) > 0:
		var tex := Data.levels_dir().path_join("textures")
		for o: Variant in m.get("objects", []):
			if o is Dictionary and str(o.get("model_ref", "")) != "" \
					and not FileAccess.file_exists(Data.models_dir().path_join(str(o["model_ref"]).to_upper() + ".glb")):
				out["warnings"].append("model %s is not in your converted models" % o["model_ref"])
		var mats: Variant = m.get("materials", {})
		for k: Variant in (mats as Dictionary) if mats is Dictionary else {}:
			var bsi := str(mats[k].get("bsi", ""))
			if not FileAccess.file_exists(tex.path_join(bsi + "_0.png")) and Mods.texture_png(bsi) == "":
				out["warnings"].append("texture %s is not in your converted textures" % bsi)
	return out


## The mod folder a name stands for (a TrenchBroom map's base name, as the compiler names its folder:
## letters, digits and _ only, 16 at most, lower case), or "" when no mod map has it.
static func folder_for(name: String) -> String:
	var re := RegEx.create_from_string("[^A-Za-z0-9_]")
	var want := re.sub(name, "_", true).to_upper().lstrip("_").rstrip("_").left(16).to_lower()
	for r: Dictionary in MapCatalogue.mods():
		var f := str(r["id"]).trim_prefix("mod:")
		if f.to_lower() == want or f.to_lower() == name.to_lower():
			return f
	return ""

