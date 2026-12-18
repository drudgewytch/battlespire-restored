extends RefCounted
## Not original: mod maps are a port addition. Runs on bytes only: nothing here hands the data to Godot's glTF loader,
## the PNG loader or the level code. A bundle: {"manifest": bytes, "glb": bytes, "json": bytes, "textures":
## {"NAME.png": bytes}, "interiors": {"NAME": {"glb": bytes, "json": bytes}}} (interiors: a modkit map's own extra
## zones, R11-28) check_bundle answers "" or a reason key: "size", "manifest", "glb", "json", "texture".

const MAX_BYTES := 16 << 20
const MAX_TEXTURES := 64
const MAX_TEXTURE_SIDE := 1024
const MAX_STRING := 4096
const MAX_INTERIORS := 32
## What the loader would build from a .glb (the largest real map has 60 nodes and 175 parts).
const MAX_NODES := 4096
const MAX_PARTS := 8192          # mesh primitives, counted once per node that shows them
const MAX_DEPTH := 64
const MAX_BUILT := 64 << 20      # bytes of geometry, counted each time a part uses them
## The level .json's top-level keys a modkit-compiled map may have (tools/bsre/modkit/compile.py meta() and
## zone_meta(), plus "checks", "water_color" and "listed").
const LEVEL_KEYS := ["water_color", "listed", "name", "modkit", "title", "mode", "code", "play", "metres_per_unit",
	"missing_models", "materials", "views", "lights", "flats", "objects", "texture_coverage", "unresolved_textures",
	"inferred_textures", "interiors", "lighting", "sky", "water", "texts", "books", "monsters", "checks"]
const MANIFEST_KEYS := {"format": TYPE_STRING, "version": TYPE_FLOAT, "file": TYPE_STRING, "title": TYPE_STRING,
	"mode": TYPE_STRING, "code": TYPE_STRING, "play": TYPE_FLOAT, "modkit": TYPE_FLOAT, "map": TYPE_STRING,
	"uses": TYPE_ARRAY, "listed": TYPE_BOOL}
## glTF keys that would make the loader fetch or build more than geometry and named materials.
const GLB_BANNED := ["images", "textures", "samplers", "animations", "skins", "cameras", "extensions",
	"extensionsUsed", "extensionsRequired"]
const GLB_MAGIC := 0x46546C67    # "glTF"
const CHUNK_JSON := 0x4E4F534A
const CHUNK_BIN := 0x004E4942
const PNG_SIG := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
const COMPONENT_SIZE := {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
const TYPE_COMPONENTS := {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}

static var _plain: RegEx = null    # a file stem: letters, digits, _ and -
static var _bsi: RegEx = null      # a texture name: letters, digits and _


static func _re_plain() -> RegEx:
	if _plain == null:
		_plain = RegEx.create_from_string("^[A-Za-z0-9_-]{1,32}$")
	return _plain


static func _re_bsi() -> RegEx:
	if _bsi == null:
		_bsi = RegEx.create_from_string("^[A-Za-z0-9_]{1,32}$")
	return _bsi


## Every byte of the bundle.
static func total_bytes(b: Dictionary) -> int:
	var n := 0
	for k: String in ["manifest", "glb", "json"]:
		if b.get(k) is PackedByteArray:
			n += (b[k] as PackedByteArray).size()
	if b.get("textures") is Dictionary:
		for t: Variant in b["textures"]:
			var v: Variant = b["textures"][t]
			n += (v as PackedByteArray).size() if v is PackedByteArray else 0
	if b.get("interiors") is Dictionary:
		for z: Variant in b["interiors"]:
			var e: Variant = b["interiors"][z]
			if e is Dictionary:
				for k: String in ["glb", "json"]:
					if e.get(k) is PackedByteArray:
						n += (e[k] as PackedByteArray).size()
	return n


## The map's content hash as peers compute it (map_catalogue.gd content_hash: SHA-256 of the .glb then the .json).
static func bundle_hash(b: Dictionary) -> String:
	if not (b.get("glb") is PackedByteArray and b.get("json") is PackedByteArray):
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(b["glb"])
	ctx.update(b["json"])
	return ctx.finish().hex_encode()


static func check_bundle(b: Dictionary) -> String:
	for k: String in ["manifest", "glb", "json"]:
		if not (b.get(k) is PackedByteArray):
			return "size" if k == "glb" or k == "json" else "manifest"
	if total_bytes(b) > MAX_BYTES:
		return "size"
	var man := _manifest(b["manifest"])
	if man.is_empty():
		return "manifest"
	if not check_glb(b["glb"]):
		return "glb"
	var level := _level_json(b["json"])
	if level.is_empty():
		return "json"
	# the interiors the level names, each with its own glb and json, matching the hash the level holds for it
	var want := {}
	var taken := {str(man.get("file", "")).to_lower(): true, "manifest": true}   # no file written twice
	for e: Variant in level.get("interiors", []):
		if not (e is Dictionary) or not _re_plain().search(str(e.get("name", ""))):
			return "json"
		var low := str(e["name"]).to_lower()   # Windows' file names ignore case
		if taken.has(low):
			return "json"   # the map's own stem, "manifest" or a second interior of that name: would overwrite a file
		taken[low] = true
		want[str(e["name"])] = str(e.get("hash", ""))
	if want.size() > MAX_INTERIORS:
		return "json"
	var zones: Variant = b.get("interiors", {})
	if not (zones is Dictionary) or (zones as Dictionary).size() != want.size():
		return "json"
	var names := _texture_names(level)
	for z: Variant in zones:
		var e: Variant = zones[z]
		if not want.has(str(z)) or not (e is Dictionary) or not (e.get("glb") is PackedByteArray) \
				or not (e.get("json") is PackedByteArray):
			return "json"
		if not check_glb(e["glb"]):
			return "glb"
		var zj := _level_json(e["json"])
		if zj.is_empty():
			return "json"
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(e["glb"])
		ctx.update(e["json"])
		if ctx.finish().hex_encode() != want[str(z)]:
			return "json"
		names.merge(_texture_names(zj))
	if names.has(""):
		return "json"
	var tex: Variant = b.get("textures", {})
	if not (tex is Dictionary):
		return "texture"
	if (tex as Dictionary).size() > MAX_TEXTURES:
		return "texture"
	for n: Variant in tex:
		var s := str(n)
		if s.get_extension() != "png" or not _re_bsi().search(s.get_basename()) \
				or not names.has(s.get_basename().to_upper()) or not (tex[n] is PackedByteArray):
			return "texture"
		var sz := png_size(tex[n])
		if sz == Vector2i.ZERO or sz.x > MAX_TEXTURE_SIDE or sz.y > MAX_TEXTURE_SIDE:
			return "texture"
	return ""


## The manifest as a dictionary, {} when it isn't a bs-map version 1 with a plain file name and the known keys.
static func _manifest(data: PackedByteArray) -> Dictionary:
	var m: Variant = JSON.parse_string(data.get_string_from_utf8())
	if not (m is Dictionary):
		return {}
	for k: Variant in m:
		if not MANIFEST_KEYS.has(str(k)) or typeof(m[k]) != MANIFEST_KEYS[str(k)]:
			return {}
	if str(m.get("format", "")) != "bs-map" or float(m.get("version", 0)) != 1.0:
		return {}
	if not _re_plain().search(str(m.get("file", ""))) or not str(m.get("mode", "")) in ["N", "D", "C"]:
		return {}
	if not _strings_ok(m):
		return {}
	return m


## The level json as a dictionary, {} when it isn't one, has a key the modkit doesn't write, or a long string.
static func _level_json(data: PackedByteArray) -> Dictionary:
	if data.size() > MAX_BYTES:
		return {}
	var j: Variant = JSON.parse_string(data.get_string_from_utf8())
	if not (j is Dictionary):
		return {}
	for k: Variant in j:
		if not str(k) in LEVEL_KEYS:
			return {}
	if j.has("materials") and not (j["materials"] is Dictionary):
		return {}
	if j.has("interiors") and not (j["interiors"] is Array):
		return {}
	if not _strings_ok(j):
		return {}
	return j


## The texture names a level's materials use (upper case): a name only, never a path. "" marks a bad one.
static func _texture_names(level: Dictionary) -> Dictionary:
	var out := {}
	var mats: Variant = level.get("materials", {})
	for k: Variant in mats:
		var m: Variant = mats[k]
		if not (m is Dictionary):
			out[""] = true
			continue
		var bsi := str(m.get("bsi", ""))
		out[bsi.to_upper() if _re_bsi().search(bsi) else ""] = true
	return out


## Every string (keys too) at most MAX_STRING characters; containers nested at most 64 deep.
static func _strings_ok(v: Variant, depth := 0) -> bool:
	if depth > 64:
		return false
	if v is String:
		return (v as String).length() <= MAX_STRING
	if v is Dictionary:
		for k: Variant in v:
			if not _strings_ok(str(k), depth + 1) or not _strings_ok(v[k], depth + 1):
				return false
	elif v is Array:
		for e: Variant in v:
			if not _strings_ok(e, depth + 1):
				return false
	return true


## A well-formed glTF binary holding geometry and named materials only: no images, textures, samplers, animations,
## skins, cameras or extensions; one buffer (the BIN chunk, no uri), every buffer view and accessor inside it.
static func check_glb(g: PackedByteArray) -> bool:
	if g.size() < 20 or g.decode_u32(0) != GLB_MAGIC or g.decode_u32(4) != 2 or g.decode_u32(8) != g.size():
		return false
	var jlen := g.decode_u32(12)
	if g.decode_u32(16) != CHUNK_JSON or jlen == 0 or 20 + jlen > g.size():
		return false
	var j: Variant = JSON.parse_string(g.slice(20, 20 + jlen).get_string_from_utf8())
	if not (j is Dictionary) or _has_banned(j):
		return false
	var bin_len := 0
	var at := 20 + jlen
	if at < g.size():
		if at + 8 > g.size() or g.decode_u32(at + 4) != CHUNK_BIN:
			return false
		bin_len = g.decode_u32(at)
		if at + 8 + bin_len != g.size():
			return false
	var bufs: Variant = j.get("buffers", [])
	if not (bufs is Array) or (bufs as Array).size() > 1:
		return false
	var buf_len := 0
	if (bufs as Array).size() == 1:
		var b0: Variant = bufs[0]
		if not (b0 is Dictionary) or b0.has("uri") or float(b0.get("byteLength", -1)) < 0 \
				or float(b0["byteLength"]) > bin_len:
			return false
		buf_len = int(b0["byteLength"])
	var views: Variant = j.get("bufferViews", [])
	if not (views is Array):
		return false
	for v: Variant in views:
		if not (v is Dictionary) or int(v.get("buffer", -1)) != 0:
			return false
		if not _whole(v, "byteOffset", 0) or not _whole(v, "byteLength", -1) or not _whole(v, "byteStride", 4):
			return false
		var off := float(v.get("byteOffset", 0))
		var n := float(v.get("byteLength", -1))
		if off + n > buf_len or float(v.get("byteStride", 4)) < 4 or float(v.get("byteStride", 4)) > 252:
			return false
	var accs: Variant = j.get("accessors", [])
	if not (accs is Array):
		return false
	var unbacked := 0.0   # bytes the loader would make up (zero-filled) for accessors without a buffer view
	for a: Variant in accs:
		if not (a is Dictionary) or a.has("sparse") or not _whole(a, "count", -1) or not _whole(a, "byteOffset", 0) \
				or (a.has("bufferView") and not _whole(a, "bufferView", -1)):
			return false   # a negative offset read outside the file's bytes (the loader doesn't check)
		var csize := int(COMPONENT_SIZE.get(int(a.get("componentType", 0)), 0))
		var ncomp := int(TYPE_COMPONENTS.get(str(a.get("type", "")), 0))
		var count := float(a.get("count", -1))
		if csize == 0 or ncomp == 0 or count < 0:
			return false
		var elem := csize * ncomp
		if count * elem > MAX_BYTES:
			return false   # no accessor bigger than the bundle may be (a huge count would fill memory)
		if not a.has("bufferView"):
			unbacked += count * elem
			if unbacked > MAX_BYTES:
				return false
			continue
		var vi := int(a["bufferView"])
		if vi < 0 or vi >= (views as Array).size():
			return false
		var view: Dictionary = views[vi]
		var stride := float(view.get("byteStride", elem))
		var need := float(a.get("byteOffset", 0)) + (stride * (count - 1) + elem if count > 0 else 0.0)
		if stride < elem or need > float(view.get("byteLength", 0)):
			return false
	return _check_parts(j, accs) and _check_indices(g.slice(at + 8) if bin_len > 0 else PackedByteArray(), j, accs, views)


## `d[key]` (or `missing` when absent) is a whole number, 0 or more.
static func _whole(d: Dictionary, key: String, missing: float) -> bool:
	var v: Variant = d.get(key, missing)
	return (v is float or v is int) and is_finite(float(v)) and float(v) >= 0.0 and float(v) == floorf(float(v)) and float(v) < 2147483648.0


static func _index(v: Variant, n: int) -> int:
	return int(v) if (v is float or v is int) and float(v) == floorf(float(v)) and float(v) >= 0.0 and float(v) < n else -1


## The meshes, nodes and scenes: every reference inside its list, each node under one parent at most, no loops, and no
## more of anything than a map needs (a loop or a long chain of nodes kept the loader busy for good).
static func _check_parts(j: Dictionary, accs: Array) -> bool:
	for k: String in ["meshes", "nodes", "scenes", "materials"]:
		if not (j.get(k, []) is Array) or (j.get(k, []) as Array).size() > MAX_NODES:
			return false
		for e: Variant in j.get(k, []):
			if not (e is Dictionary):
				return false
	var meshes: Array = j.get("meshes", [])
	var nodes: Array = j.get("nodes", [])
	var parts := []      # mesh -> its primitives
	var built := []      # mesh -> bytes
	for m: Dictionary in meshes:
		if not (m.get("primitives") is Array) or (m["primitives"] as Array).size() > MAX_PARTS:
			return false
		var bytes := 0.0
		for p: Variant in m["primitives"]:
			if not (p is Dictionary) or not (p.get("attributes") is Dictionary) or p.has("targets"):
				return false
			if p.has("material") and _index(p["material"], (j.get("materials", []) as Array).size()) < 0:
				return false
			var refs: Array = (p["attributes"] as Dictionary).values()
			if p.has("indices"):
				refs.append(p["indices"])
			for ref: Variant in refs:
				var i := _index(ref, accs.size())
				if i < 0:
					return false
				bytes += float(accs[i]["count"]) * int(COMPONENT_SIZE[int(accs[i]["componentType"])]) * int(TYPE_COMPONENTS[str(accs[i]["type"])])
		parts.append((m["primitives"] as Array).size())
		built.append(bytes)
	var parent := PackedInt32Array()
	parent.resize(nodes.size())
	parent.fill(-1)
	var all_parts := 0
	var all_bytes := 0.0
	for b: float in built:
		all_bytes += b
	for i in nodes.size():
		var n: Dictionary = nodes[i]
		if n.has("mesh"):
			var mi := _index(n["mesh"], meshes.size())
			if mi < 0:
				return false
			all_parts += int(parts[mi])
		if not (n.get("children", []) is Array):
			return false
		for c: Variant in n.get("children", []):
			var ci := _index(c, nodes.size())
			if ci < 0 or ci == i or parent[ci] >= 0:
				return false
			parent[ci] = i
	if all_parts > MAX_PARTS or all_bytes > MAX_BUILT:
		return false
	for i in nodes.size():
		var up := i
		var depth := 0
		while up >= 0:
			depth += 1
			if depth > MAX_DEPTH:
				return false   # too deep, or a loop
			up = parent[up]
	for s: Dictionary in j.get("scenes", []):
		if not (s.get("nodes", []) is Array):
			return false
		var seen := {}
		for r: Variant in s.get("nodes", []):
			var ri := _index(r, nodes.size())
			if ri < 0 or parent[ri] >= 0 or seen.has(ri):
				return false
			seen[ri] = true
	return not j.has("scene") or _index(j["scene"], (j.get("scenes", []) as Array).size()) >= 0


## Every index of a part points at one of its points, and a part's lists are equally long.
static func _check_indices(bin: PackedByteArray, j: Dictionary, accs: Array, views: Array) -> bool:
	var top := {}   # accessor -> its largest index
	for m: Dictionary in j.get("meshes", []):
		for p: Dictionary in m["primitives"]:
			var attrs: Dictionary = p["attributes"]
			if not attrs.has("POSITION"):
				return false
			var points := int(accs[int(attrs["POSITION"])]["count"])
			for k: Variant in attrs:
				if int(accs[int(attrs[k])]["count"]) != points:
					return false
			if not p.has("indices"):
				continue
			var i := int(p["indices"])
			var a: Dictionary = accs[i]
			var ct := int(a["componentType"])
			if str(a["type"]) != "SCALAR" or not ct in [5121, 5123, 5125] or not a.has("bufferView"):
				return false
			if not top.has(i):
				var view: Dictionary = views[int(a["bufferView"])]
				if view.has("byteStride"):
					return false
				var size := int(COMPONENT_SIZE[ct])
				var from := int(view.get("byteOffset", 0)) + int(a.get("byteOffset", 0))
				if from + size * int(a["count"]) > bin.size():
					return false
				var most := -1
				for k in int(a["count"]):
					var v := bin.decode_u16(from + k * 2) if size == 2 else (bin.decode_u32(from + k * 4) if size == 4 else bin[from + k])
					if v > most:
						most = v
				top[i] = most
			if int(top[i]) >= points:
				return false
	return true


static func _has_banned(v: Variant, depth := 0) -> bool:
	if depth > 64:
		return true
	if v is Dictionary:
		for k: Variant in v:
			if depth == 0 and str(k) in GLB_BANNED or str(k).begins_with("extension"):
				return true
			if _has_banned(v[k], depth + 1):
				return true
	elif v is Array:
		for e: Variant in v:
			if _has_banned(e, depth + 1):
				return true
	return false


## The picture size from a PNG's IHDR (the first chunk, as the decoder reads it); Vector2i.ZERO when not a PNG.
static func png_size(data: PackedByteArray) -> Vector2i:
	if data.size() < 33:
		return Vector2i.ZERO
	for k in 8:
		if data[k] != PNG_SIG[k]:
			return Vector2i.ZERO
	if data.slice(8, 16) != PackedByteArray([0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]):   # length 13, "IHDR"
		return Vector2i.ZERO
	var w := (data[16] << 24) | (data[17] << 16) | (data[18] << 8) | data[19]
	var h := (data[20] << 24) | (data[21] << 16) | (data[22] << 8) | data[23]
	if w <= 0 or h <= 0:
		return Vector2i.ZERO
	return Vector2i(w, h)
