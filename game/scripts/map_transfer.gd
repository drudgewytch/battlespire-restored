extends RefCounted
## Not original: mod maps are a port addition. The bundle is the map's own files (manifest, .glb, .json, its interiors'
## .glb and .json) and the PNGs of the textures it names that the converted data lacks (the host's own texture mods).
## Original textures stay names the joiner's install fills in; sounds never travel.
##
## On the wire (inside the join handshake's auth messages, net_session.gd) the bundle is one byte string, cut into
## CHUNK-byte parts and sent at RATE bytes a second:
##   "BSMB" u32 version (1) u32 entries, then per entry: u16 name length, name (UTF-8), u32 data length, data.
##   Names: "folder" (the host's folder name, a hint), "manifest", "glb", "json", "tex/<NAME>.png",
##   "zone/<NAME>.glb", "zone/<NAME>.json".

const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const MapCheck := preload("res://scripts/map_check.gd")
const Mods := preload("res://scripts/mods.gd")

const CHUNK := 48 * 1024
const RATE := 512 * 1024
const MAGIC := 0x424D5342   # "BSMB" little-endian
const MAX_ENTRIES := MapCheck.MAX_TEXTURES + 2 * MapCheck.MAX_INTERIORS + 8


## The bundle of a catalogue row: {} for an original level, unreadable files, or a texture the map names that is
## neither in this machine's converted data nor in its texture mods (a broken map isn't served).
static func bundle_for(row: Dictionary) -> Dictionary:
	if str(row.get("source", "")) != "mod":
		return {}
	var dir := str(row.get("dir", ""))
	var stem := str(row.get("file", ""))
	var b := {"folder": folder_hint(dir), "manifest": _bytes(dir.path_join("manifest.json")),
		"glb": _bytes(dir.path_join(stem + ".glb")), "json": _bytes(dir.path_join(stem + ".json")),
		"textures": {}, "interiors": {}}
	for k: String in ["manifest", "glb", "json"]:
		if (b[k] as PackedByteArray).is_empty():
			return {}
	var level: Variant = JSON.parse_string((b["json"] as PackedByteArray).get_string_from_utf8())
	if not (level is Dictionary):
		return {}
	var levels := [level]
	for e: Variant in level.get("interiors", []):
		var z := str(e.get("name", "")) if e is Dictionary else ""
		var zb := {"glb": _bytes(dir.path_join(z + ".glb")), "json": _bytes(dir.path_join(z + ".json"))}
		if z == "" or (zb["glb"] as PackedByteArray).is_empty() or (zb["json"] as PackedByteArray).is_empty():
			return {}
		b["interiors"][z] = zb
		var zj: Variant = JSON.parse_string((zb["json"] as PackedByteArray).get_string_from_utf8())
		if zj is Dictionary:
			levels.append(zj)
	var conv := Data.levels_dir().path_join("textures")
	for lv: Dictionary in levels:
		var mats: Variant = lv.get("materials", {})
		for k: Variant in (mats as Dictionary) if mats is Dictionary else {}:
			var m: Variant = mats[k]
			if not (m is Dictionary):
				continue
			var bsi := str(m.get("bsi", "")).to_upper()
			if bsi == "" or b["textures"].has(bsi + ".png"):
				continue
			if FileAccess.file_exists(conv.path_join("%s_%d.png" % [bsi, int(m.get("frame", 0))])) \
					or FileAccess.file_exists(conv.path_join(bsi + "_0.png")):
				continue   # the joiner's own install supplies it
			var png := map_texture(row, bsi)
			if png == "":
				return {}   # named but nowhere: a broken map
			b["textures"][bsi + ".png"] = _bytes(png)
	return b


## The PNG this machine draws for a texture of this map that the converted data lacks: the map's own textures
## folder (a downloaded map's), else the texture mods.
static func map_texture(row: Dictionary, bsi: String) -> String:
	var own := str(row.get("dir", "")).path_join("textures").path_join(bsi.to_upper() + ".png")
	if FileAccess.file_exists(own):
		return own
	return Mods.texture_png(bsi)


## The host's folder name without a downloaded copy's "-<hash8>" suffix.
static func folder_hint(dir: String) -> String:
	var f := dir.trim_suffix("/").get_file()
	var re := RegEx.create_from_string("-[0-9a-f]{8}$")
	if dir.get_base_dir().get_file() == "downloaded" and re.search(f):
		f = f.left(f.length() - 9)
	return f


static func _bytes(p: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) else PackedByteArray()


static func pack_bundle(b: Dictionary) -> PackedByteArray:
	var entries := []
	entries.append(["folder", str(b.get("folder", "")).to_utf8_buffer()])
	for k: String in ["manifest", "glb", "json"]:
		entries.append([k, b.get(k, PackedByteArray())])
	var tex: Dictionary = b.get("textures", {})
	for n: Variant in tex:
		entries.append(["tex/" + str(n), tex[n]])
	var zones: Dictionary = b.get("interiors", {})
	for z: Variant in zones:
		entries.append(["zone/%s.glb" % z, zones[z]["glb"]])
		entries.append(["zone/%s.json" % z, zones[z]["json"]])
	var out := PackedByteArray()
	out.resize(12)
	out.encode_u32(0, MAGIC)
	out.encode_u32(4, 1)
	out.encode_u32(8, entries.size())
	for e: Array in entries:
		var name: PackedByteArray = (e[0] as String).to_utf8_buffer()
		var data: PackedByteArray = e[1]
		var head := PackedByteArray()
		head.resize(2)
		head.encode_u16(0, name.size())
		out.append_array(head)
		out.append_array(name)
		head.resize(4)
		head.encode_u32(0, data.size())
		out.append_array(head)
		out.append_array(data)
	return out


## The bundle from its bytes, {} when they don't parse (lengths past the end, a repeated or unknown name, too many).
static func unpack_bundle(p: PackedByteArray) -> Dictionary:
	if p.size() < 12 or p.size() > MapCheck.MAX_BYTES + 64 * 1024 or p.decode_u32(0) != MAGIC or p.decode_u32(4) != 1:
		return {}
	var n := p.decode_u32(8)
	if n > MAX_ENTRIES:
		return {}
	var b := {"textures": {}, "interiors": {}}
	var at := 12
	for k in n:
		if at + 2 > p.size():
			return {}
		var nl := p.decode_u16(at)
		at += 2
		if nl == 0 or nl > 64 or at + nl + 4 > p.size():
			return {}
		var name := p.slice(at, at + nl).get_string_from_utf8()
		at += nl
		var dl := p.decode_u32(at)
		at += 4
		if dl > p.size() - at:
			return {}
		var data := p.slice(at, at + dl)
		at += dl
		if name in ["manifest", "glb", "json"]:
			if b.has(name):
				return {}
			b[name] = data
		elif name == "folder":
			b["folder"] = data.get_string_from_utf8()
		elif name.begins_with("tex/"):
			var t := name.substr(4)
			if t == "" or t.contains("/") or b["textures"].has(t):
				return {}
			b["textures"][t] = data
		elif name.begins_with("zone/") and (name.ends_with(".glb") or name.ends_with(".json")):
			var z := name.substr(5).get_basename()
			var kind := name.get_extension()
			if z == "" or z.contains("/"):
				return {}
			var e: Dictionary = b["interiors"].get_or_add(z, {})
			if e.has(kind):
				return {}
			e[kind] = data
		else:
			return {}
	if at != p.size():
		return {}
	return b
