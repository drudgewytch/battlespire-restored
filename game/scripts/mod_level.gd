extends RefCounted
## A level's mod hooks at load (not original), run by level_viewer.gd right after the .glb is read and before collision
## is built:
## - a modkit map (json "modkit" >= 1, compiled by tools/bsre/modkit): its "model_ref" objects become the player's
##   converted models (build/models/<NAME>.glb) at their place, named "obj<id>_<NAME>" like any level object, and their
##   textures join the level's material list; every face texture is put on by BSI name (R11-4)
## - any level: a mod's texture PNG (mods.gd, user://mods/textures) replaces the converted texture of that name
##   (R11-19); the original shading indexes it by nearest colour (index_texture, used by level_lighting.gd)
## - a modkit map's special/sky faces (material "modkit_sky") are drawn as the level's sky (sky_face.gd).

const Mods := preload("res://scripts/mods.gd")
const SkyFace := preload("res://scripts/sky_face.gd")
const ALPHABET := "0123456789abcdefghijklmnopqrstuvwxyz~_#%"
const CLIP := "modkit_clip"

static var _index_cache := {}   # PNG path -> its index texture
static var _tex_names: Variant = null   # converted level texture names, sorted


static func prepare(level_root: Node3D, meta: Dictionary) -> void:
	var modkit := int(meta.get("modkit", 0)) > 0
	if modkit:
		instance_models(level_root, meta)
		no_shadows(level_root, meta)
	apply_textures(level_root, meta, modkit)


## A map kit object with shadows 0 (Bloodpit's turning laser kept every shadowed light near it redrawing each frame):
## its meshes cast no shadow.
static func no_shadows(level_root: Node3D, meta: Dictionary) -> int:
	var n := 0
	for o: Dictionary in meta.get("objects", []):
		if not bool(o.get("no_shadow", false)):
			continue
		var node := level_root.find_child(str(o.get("node", "")), true, false)
		if node == null:
			continue
		var all: Array = [node] + node.find_children("*", "GeometryInstance3D", true, false)
		for g: Node in all:
			if g is GeometryInstance3D:
				(g as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				n += 1
	return n


## The BSI-name prefix a 32-bit texture code packs (bsre.textures.decode_name: base 40, digit 39 ends it).
static func decode_name(code: int) -> String:
	var out := ""
	var div := 40 ** 5
	for i in 6:
		var digit := code / div
		if digit == 39 or digit >= ALPHABET.length():
			break
		out += ALPHABET[digit]
		code %= div
		div /= 40
	return out.to_upper()


## The converted texture a code names (the exact name, else the first starting with it, as the game's "<name>*.BSI").
static func texture_for_code(code: int) -> String:
	var prefix := decode_name(code)
	if prefix == "":
		return ""
	if _tex_names == null:
		var names := {}
		for f: String in DirAccess.get_files_at(Data.levels_dir().path_join("textures")):
			if f.ends_with(".shade.json"):
				names[f.trim_suffix(".shade.json").to_upper()] = true
		var list := names.keys()
		list.sort()
		_tex_names = list
	if (_tex_names as Array).has(prefix):
		return prefix
	for n: String in _tex_names:
		if n.begins_with(prefix):
			return n
	return ""


## XnGine angles (2048 a turn) as a Godot basis: C. Rz(a2) Rx(a0) Ry(-a1). C (bsre.level.godot_rotation).
static func godot_basis(a: Array) -> Basis:
	var t := [float(a[0]) * TAU / 2048.0, float(a[1]) * TAU / 2048.0, float(a[2]) * TAU / 2048.0]
	var r := Basis(Vector3(0, 0, 1), t[2]) * Basis(Vector3(1, 0, 0), t[0]) * Basis(Vector3(0, 1, 0), -t[1])
	var c := Basis(Vector3(1, 0, 0), Vector3(0, -1, 0), Vector3(0, 0, -1))
	return c * r * c


## The mesh of converted model `name` (build/models), its materials named in `mats` by texture; null if missing.
static func model_mesh(name: String, mats: Dictionary) -> Mesh:
	var path := Data.models_dir().path_join(name.to_upper() + ".glb")
	if not FileAccess.file_exists(path):
		return null
	var scene := Data.load_glb(path)
	if scene == null:
		return null
	var found := scene.find_children("*", "MeshInstance3D", true, false)
	var mesh: Mesh = (found[0] as MeshInstance3D).mesh if not found.is_empty() else null
	scene.free()
	if mesh == null:
		return null
	mesh = fit_uvs(mesh)
	for s in mesh.get_surface_count():
		var mat := mesh.surface_get_material(s) as BaseMaterial3D
		var mn := String(mat.resource_name) if mat else ""
		if mn.begins_with("tex_") and mn.substr(4).is_valid_int() and not mats.has(mn):
			var bsi := texture_for_code(int(mn.substr(4)))
			if bsi != "":
				mats[mn] = {"bsi": bsi, "frame": 0}
	return mesh


## The converted models (build/models) are written untextured, so their UVs are on the converter's placeholder 128 x
## 128 texel scale (bsre.export_level.GlbBuilder.add_model); the original levels' copies are on each texture's own
## size. (Bloodpit's chest: half the door on its front, two rows of wood on its lid): a copy of `mesh` whose untextured
## tex_<code> surfaces are brought to their texture's size (its .shade.json), as the levels draw them. Textured or
## plain-colour surfaces are left as they are.
const PLACEHOLDER_UV := 128.0


static func fit_uvs(mesh: Mesh) -> Mesh:
	var dir := Data.levels_dir().path_join("textures")
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var mat := mesh.surface_get_material(s)
		var mn := String(mat.resource_name) if mat else ""
		var bm := mat as BaseMaterial3D
		if bm != null and bm.albedo_texture == null and mn.begins_with("tex_") and mn.substr(4).is_valid_int() \
				and arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array:
			var bsi := texture_for_code(int(mn.substr(4)))
			var shade: Variant = Data.read_json(dir.path_join(bsi + ".shade.json")) if bsi != "" else null
			if shade is Dictionary and float(shade.get("width", 0)) > 0 and float(shade.get("height", 0)) > 0:
				var k := Vector2(PLACEHOLDER_UV / float(shade["width"]), PLACEHOLDER_UV / float(shade["height"]))
				var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
				for i in uv.size():
					uv[i] *= k
				arrays[Mesh.ARRAY_TEX_UV] = uv
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arrays)
		out.surface_set_material(s, mat)
	out.resource_name = mesh.resource_name
	return out


static func instance_models(level_root: Node3D, meta: Dictionary) -> void:
	var geo := level_root.find_child("geometry", true, false) as Node3D
	if geo == null:
		geo = level_root
	if not (meta.get("materials") is Dictionary):
		meta["materials"] = {}
	var cache := {}
	var motion: PropMotion = null
	for o: Dictionary in meta.get("objects", []):
		var ref := str(o.get("model_ref", ""))
		if ref == "":
			continue
		if not cache.has(ref):
			cache[ref] = model_mesh(ref, meta["materials"])
		if cache[ref] == null:
			push_warning("modkit: model %s is not in the converted models; object %d left out" % [ref, int(o.get("id", 0))])
			continue
		var mi := MeshInstance3D.new()
		mi.name = str(o["node"])
		mi.mesh = cache[ref]
		var p: Array = o.get("pos", [0, 0, 0])
		mi.transform = Transform3D(godot_basis(o.get("angs", [0, 0, 0])), Vector3(p[0], p[1], p[2]))
		geo.add_child(mi)
		if float(o.get("spin", 0.0)) != 0.0 or float(o.get("bob", 0.0)) != 0.0:
			if motion == null:
				motion = PropMotion.new()
				motion.name = "prop_motion"
				level_root.add_child(motion)
			motion.add(mi, float(o.get("spin", 0.0)), float(o.get("bob", 0.0)))


## Drawing only: what the prop collides with stays where it was placed. Runs on the level's time (stops while the game
## is paused).
class PropMotion extends Node:
	const BOB_MS := 2048.0
	var props: Array = []   # [mesh, its placed transform, spin rad/s, bob m, phase]
	var t := 0.0

	func add(mi: Node3D, spin_deg: float, bob_m: float) -> void:
		props.append([mi, mi.transform, deg_to_rad(spin_deg), bob_m, 0.25 * props.size()])

	func _process(delta: float) -> void:
		step(delta)

	## Move on `delta` seconds (tests drive this directly).
	func step(delta: float) -> void:
		t += delta
		for e: Array in props:
			var mi := e[0] as Node3D
			if not is_instance_valid(mi):
				continue
			var base: Transform3D = e[1]
			var xf := base
			xf.basis = Basis(Vector3.UP, float(e[2]) * t) * base.basis
			xf.origin.y = base.origin.y + float(e[3]) * sin(TAU * (t * 1000.0 / BOB_MS + float(e[4])))
			mi.transform = xf


## A texture from a PNG, filtered as the level textures are (nearest, mipmaps, repeat).
static func load_texture(path: String) -> Texture2D:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func apply_textures(level_root: Node3D, meta: Dictionary, modkit: bool) -> void:
	var mats: Dictionary = meta.get("materials", {}) if meta.get("materials") is Dictionary else {}
	var dir := Data.levels_dir().path_join("textures")
	var done := {}
	for mi: MeshInstance3D in level_root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		if modkit:
			SkyFace.paint(mi)
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if mat == null or done.has(mat):
				continue
			done[mat] = true
			if String(mat.resource_name) == CLIP:
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				mat.albedo_color = Color(1, 1, 1, 0)
				mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				continue
			var info: Variant = mats.get(String(mat.resource_name))
			if not (info is Dictionary):
				continue
			var bsi := str(info["bsi"]).to_upper()
			var png := Mods.texture_png(bsi)
			var path := png
			if path == "" and (modkit or mat.albedo_texture == null):
				path = dir.path_join("%s_%d.png" % [bsi, int(info.get("frame", 0))])
			if path == "" or not FileAccess.file_exists(path):
				continue
			var tex := load_texture(path)
			if tex == null:
				continue
			mat.albedo_texture = tex
			mat.albedo_color = Color.WHITE
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
			var shade: Variant = Data.read_json(dir.path_join(bsi + ".shade.json"))
			if shade is Dictionary and bool(shade.get("masked", false)):
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				mat.alpha_scissor_threshold = 0.5
			if png != "":
				mat.set_meta("mod_png", png)


## The original shading's index image for a mod PNG (R11-19): each pixel's nearest colour in the texture's own
## palette at full light (lut row 31; index = 2 x the lut column, as bsre.textures.write_shading packs it); a
## see-through pixel is index 0. Cached per PNG.
static func index_texture(png: String, lut: Texture2D) -> Texture2D:
	if _index_cache.has(png):
		return _index_cache[png]
	var img := Image.load_from_file(png)
	if img == null or img.is_empty() or lut == null:
		return null
	img.convert(Image.FORMAT_RGBA8)
	var limg := lut.get_image()
	limg.convert(Image.FORMAT_RGB8)
	var row := limg.get_height() - 1
	var pal := []
	for k in limg.get_width():
		pal.append(limg.get_pixel(k, row))
	var out := Image.create(img.get_width(), img.get_height(), false, Image.FORMAT_L8)
	var memo := {}
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var v := 0
			if c.a >= 0.5:
				var key := c.to_rgba32()
				if memo.has(key):
					v = memo[key]
				else:
					var best := 0
					var bd := INF
					for k in pal.size():
						var p: Color = pal[k]
						var d := (p.r - c.r) ** 2 + (p.g - c.g) ** 2 + (p.b - c.b) ** 2
						if d < bd:
							bd = d
							best = k
					v = best * 2
					memo[key] = v
			out.set_pixel(x, y, Color8(v, v, v))
	var t := ImageTexture.create_from_image(out)
	_index_cache[png] = t
	return t
