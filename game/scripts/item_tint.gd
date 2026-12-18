extends RefCounted
## Item models coloured by what they are, as in the later Elder Scrolls games. A weapon's, an arrow's or a piece of
## armour's metal takes its material's colour (Iron .. Daedric); a potion's liquid (not its glass) takes its kind's
## colour. GAME.EXE draws every model with its own textures. Applied where a model is drawn: the inventory slots and
## the class sheet's preview (item_model_view.gd, Godot's materials), and the world item models and the first-person
## weapon (level_lighting.gd tint_model: the level shaders' tint uniform). A surface is told apart by its texture
## (build/items/models/index.json "materials": the glTF material -> BSI).

const POTION := 15
const ARROWS := 22
## The metal textures of the weapon and armour models (the grips, wood, leather and black stay as they are).
const METAL_PREFIXES := ["METL", "SWRD", "MISC", "GNLT", "1PLAT", "BCKT", "BELL"]
const LIQUID := "POTN00"
## Iron, Steel, Silver, Elven, Dwarven, Mithril, Adamantium, Ebony, Orcish, Daedric (Items.material_for's order).
const MATERIAL_COLOURS := [
	Color(0.72, 0.70, 0.68), Color(0.92, 0.94, 0.97), Color(1.0, 1.0, 1.0), Color(1.0, 0.88, 0.55),
	Color(0.95, 0.72, 0.42), Color(0.78, 0.9, 1.0), Color(0.62, 0.82, 0.66), Color(0.36, 0.34, 0.42),
	Color(0.62, 0.74, 0.48), Color(0.78, 0.30, 0.28)]
## Potion kind (its spell id; 40 spell points) -> liquid colour. Others: POTION_OTHER.
const POTION_COLOURS := {
	21: Color(0.95, 0.12, 0.10),   # Cure Health
	40: Color(0.20, 0.38, 1.0),    # spell points
	20: Color(0.25, 0.85, 0.20),   # Cure Poison
	4: Color(1.0, 0.9, 0.25),      # Detect Invisibility
	5: Color(0.85, 0.92, 1.0),     # Invisibility
	8: Color(0.6, 0.95, 1.0),      # Slow Fall
	15: Color(0.75, 0.35, 1.0),    # Spell Reflection
	16: Color(0.55, 0.25, 0.85),   # Spell Resistance
	17: Color(0.9, 0.3, 0.85),     # Spell Absorption
	22: Color(1.0, 0.55, 0.15),    # Jumping
	26: Color(0.7, 0.72, 0.78),    # Shield
}
const POTION_OTHER := Color(0.55, 0.85, 0.75)



## The colour for a surface with texture `bsi` of `item`, or null to leave it.
static func colour_for(item: Dictionary, bsi: String) -> Variant:
	var type := int(item.get("type", -1))
	var b := bsi.to_upper()
	if type == POTION:
		return POTION_COLOURS.get(int(item.get("potion", -1)), POTION_OTHER) if b == LIQUID else null
	var metal := (type >= 0 and type <= 14) or type == ARROWS or (type >= 24 and type <= 29)
	if not metal or not (METAL_PREFIXES.any(func(p: String) -> bool: return b.begins_with(p)) or grey_weapon_texture(b)):
		return null
	var m := clampi(int(item.get("material", 0)), 0, MATERIAL_COLOURS.size() - 1)
	return MATERIAL_COLOURS[m]


## Colour every surface of `root` for `item`. `mats`: glTF material name -> {"bsi"}. The surfaces must carry their own
## override materials (item_model_view.gd _unshade makes them). Returns how many surfaces were coloured.
static func apply(root: Node, item: Variant, mats: Dictionary) -> int:
	if root == null or not (item is Dictionary):
		return 0
	var n := 0
	var own := root.has_meta("tint_own")   # the instances of one packed model share its materials: copy them once
	root.set_meta("tint_own", true)
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count() if mi.mesh else 0:
			var m := mi.get_surface_override_material(s) as BaseMaterial3D
			var src := mi.mesh.surface_get_material(s)
			if m == null or src == null:
				continue
			if not own:
				m = m.duplicate() as BaseMaterial3D
				mi.set_surface_override_material(s, m)
			if not m.has_meta("tint_texture"):
				m.set_meta("tint_texture", m.albedo_texture)
			var info: Variant = mats.get(String(src.resource_name))
			var c: Variant = colour_for(item, str(info["bsi"])) if info is Dictionary else null
			var tex: Texture2D = m.get_meta("tint_texture")
			if c == null:
				m.albedo_color = Color.WHITE
				m.albedo_texture = tex
				continue
			if int(item.get("type", -1)) == POTION and tex != null:
				m.albedo_color = Color.WHITE
				m.albedo_texture = liquid_texture(tex, c)   # only the liquid (the glass keeps its colour)
			else:
				m.albedo_color = c
				m.albedo_texture = tex
			n += 1
	return n


## The first-person weapons' own textures (WEAP00..WEAP41, build/weapons/textures): the metal ones are the grey ones
## (mean saturation under GREY_SAT over the opaque pixels; the wood, grips and strings are brown or yellow).
const GREY_SAT := 0.15
static var _grey_weap := {}


static func grey_weapon_texture(bsi: String) -> bool:
	if not bsi.begins_with("WEAP"):
		return false
	if not _grey_weap.has(bsi):
		var img := Image.load_from_file(Data.build_dir.path_join("weapons/textures").path_join(bsi + "_0.png"))
		var grey := false
		if img != null and not img.is_empty():
			var sat := 0.0
			var n := 0
			for y in img.get_height():
				for x in img.get_width():
					var c := img.get_pixel(x, y)
					if c.a > 0.5:
						sat += c.s
						n += 1
			grey = n > 0 and sat / n < GREY_SAT
		_grey_weap[bsi] = grey
	return _grey_weap[bsi]


## A potion picture's liquid: its deep red and orange pixels (POTN00's band; the glass is teal, the cork brown). The
## same rule as the level shaders' is_liquid.
static func is_liquid(c: Color) -> bool:
	var hi := maxf(c.r, maxf(c.g, c.b))
	var lo := minf(c.r, minf(c.g, c.b))
	return hi > 0.02 and c.r >= hi and (hi - lo) / hi > 0.72 and c.g < 0.6 * c.r


static var _liquid := {}   # [texture, colour] -> the picture with its liquid recoloured


## `tex` with only the liquid's pixels recoloured `c` by their brightness (as the shaders' item_tint), cached.
static func liquid_texture(tex: Texture2D, c: Color) -> Texture2D:
	var key := [tex, c]
	if not _liquid.has(key):
		var img := tex.get_image().duplicate() as Image
		img.decompress()
		for y in img.get_height():
			for x in img.get_width():
				var p := img.get_pixel(x, y)
				if is_liquid(p):
					var l := (0.3 * p.r + 0.59 * p.g + 0.11 * p.b) * 2.4
					img.set_pixel(x, y, Color(clampf(c.r * l, 0, 1), clampf(c.g * l, 0, 1), clampf(c.b * l, 0, 1), p.a))
		_liquid[key] = ImageTexture.create_from_image(img)
	return _liquid[key]
