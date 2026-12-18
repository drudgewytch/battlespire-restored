extends RefCounted
## Not original. A mod names original content and the player's converted data fills it in: user://mods/maps/<folder>/
## manifest.json + <FILE>.glb + <FILE>.json (map_catalogue.gd lists them) user://mods/data/<mod>/*.json data patches
## (R11-18): {"format": "bs-data-patch", "version": 1, "patches":
##                                   [{"file": "creatures" | "items" | "spells", "name": "<record>", "set": {...}}]}
##   user://mods/textures/<mod>/<BSI>.png   a texture by its BSI name (R11-19)
## Folders are read in name order; the first to name a record or a texture wins. MODS OFF (Settings.mods_enabled)
## ignores patches and textures (R11-16); data patches never apply in a network game (R11-17).

const Settings := preload("res://scripts/settings.gd")
const ItemsScript := preload("res://scripts/items.gd")
const SpellsScript := preload("res://scripts/spells.gd")

static var root := "user://mods"   # tests point this at their own folder
static var _textures: Variant = null   # BSI (upper case) -> PNG path
static var _map_textures := ""         # map download: the loaded map's own textures folder ("" = none)
static var _patches: Variant = null    # file key -> [patch...]
static var log_lines: Array = []       # warnings about patches (also pushed to the Godot log)
## The converted files a patch can change: key -> [path under the build folder, the list's key ("" = the root)].
const PATCHABLE := {"creatures": ["monsters/creatures.json", ""], "items": ["items/items.json", "templates"],
	"spells": ["spells/spells.json", "templates"]}


static func maps_dir() -> String:
	return root.path_join("maps")


static var _seen_enabled: Variant = null


## MODS as set now; a change since the last look forgets what was read (and the tables built from it).
static func enabled() -> bool:
	var on := Settings.mods_enabled()
	if _seen_enabled != null and on != _seen_enabled:
		_seen_enabled = on
		refresh()
	_seen_enabled = on
	return on


## Forget what was read (a new root, MODS switched, a network game starting) and the tables built from patched data.
static func refresh() -> void:
	_textures = null
	_patches = null
	log_lines.clear()
	ItemsScript._tables = {}
	SpellsScript._tables = {}


static func _folders(kind: String) -> Array:
	var d := DirAccess.open(root.path_join(kind))
	if d == null:
		return []
	var names := Array(d.get_directories())
	names.sort()
	return names.map(func(n: String) -> String: return root.path_join(kind).path_join(n))


## Map download: a downloaded map's own textures (its folder's textures/<BSI>.png) are searched first while its level
## is loaded, for that level only; they are part of the map, so MODS OFF doesn't hide them.
static func use_map_textures(dir: String) -> void:
	_map_textures = dir


static func clear_map_textures() -> void:
	_map_textures = ""


## The PNG a mod gives for texture `bsi`, or "" (none, or MODS is off).
static func texture_png(bsi: String) -> String:
	if _map_textures != "":
		var own := _map_textures.path_join(bsi.to_upper() + ".png")
		if FileAccess.file_exists(own):
			return own
	if not enabled():
		return ""
	if _textures == null:
		var t := {}
		for dir: String in _folders("textures"):
			var d := DirAccess.open(dir)
			if d == null:
				continue
			for f: String in d.get_files():
				if f.get_extension().to_lower() == "png":
					var key := f.get_basename().to_upper()
					if not t.has(key):
						t[key] = dir.path_join(f)
		_textures = t
	return str((_textures as Dictionary).get(bsi.to_upper(), ""))


static func _net_game() -> bool:
	var ml := Engine.get_main_loop() as SceneTree
	var net: Node = ml.root.get_node_or_null("Net") if ml else null
	return net != null and net.has_method("active") and bool(net.active())


static func _load_patches() -> Dictionary:
	if _patches == null:
		var by := {}
		for dir: String in _folders("data"):
			for f: String in Array(DirAccess.get_files_at(dir)).filter(func(n: String) -> bool: return n.get_extension().to_lower() == "json"):
				var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(f)))
				if not (j is Dictionary) or str(j.get("format", "")) != "bs-data-patch":
					_warn("%s: not a bs-data-patch file, skipped" % dir.path_join(f))
					continue
				for p: Variant in j.get("patches", []):
					if p is Dictionary and PATCHABLE.has(str(p.get("file", ""))) and p.get("set") is Dictionary:
						var e: Dictionary = (p as Dictionary).duplicate(true)
						e["from"] = dir.path_join(f)
						by.get_or_add(str(p["file"]), []).append(e)
					else:
						_warn("%s: a patch needs file (creatures, items or spells), name and set" % dir.path_join(f))
		_patches = by
	return _patches


static func _warn(t: String) -> void:
	log_lines.append(t)
	push_warning("mods: " + t)


## Data.read_json's hook: the data of `path` with the mods' patches applied (when `path` is a patchable file).
static func patched(path: String, v: Variant) -> Variant:
	if v == null:
		return v
	var key := ""
	for k: String in PATCHABLE:
		if path.replace("\\", "/").ends_with(str(PATCHABLE[k][0])):
			key = k
	if key == "" or not enabled() or _net_game():
		return v
	var patches: Array = _load_patches().get(key, [])
	if patches.is_empty():
		return v
	var list_key: String = PATCHABLE[key][1]
	var rows: Variant = v if list_key == "" else (v as Dictionary).get(list_key) if v is Dictionary else null
	if not (rows is Array):
		return v
	var done := {}   # record name -> the folder that set it first
	for p: Dictionary in patches:
		var name := str(p.get("name", "")).to_lower()
		var rec: Variant = null
		for r: Variant in rows:
			if r is Dictionary and str(r.get("name", "")).to_lower() == name:
				rec = r
				break
		if rec == null:
			_warn("%s: no %s record named %s" % [p["from"], key, p.get("name", "")])
			continue
		var owner := str(p["from"]).get_base_dir()
		if done.has(name) and done[name] != owner:
			continue   # an earlier folder patched this record: it wins
		done[name] = owner
		_merge(rec, p["set"], "%s: %s %s" % [p["from"], key, p.get("name", "")])
	return v


## Sets each key of `src` that `dst` already has, with a value of the same kind (a map merges); warns on the rest.
static func _merge(dst: Dictionary, src: Dictionary, where: String) -> void:
	for k: Variant in src:
		if not dst.has(k):
			_warn("%s: no key %s, skipped" % [where, k])
			continue
		var a: Variant = dst[k]
		var b: Variant = src[k]
		var num := func(x: Variant) -> bool: return typeof(x) in [TYPE_INT, TYPE_FLOAT]
		if a is Dictionary and b is Dictionary:
			_merge(a, b, where + "." + str(k))
		elif (num.call(a) and num.call(b)) or typeof(a) == typeof(b):
			dst[k] = b
		else:
			_warn("%s: %s wants a %s, skipped" % [where, k, type_string(typeof(a))])
