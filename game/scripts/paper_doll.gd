extends RefCounted
## The dressed character portrait ("paper doll"). GAME.EXE builds one cached composite (0x564EF) on a 640 x 480 canvas,
## every part at its own BSI offset, colour 0 transparent: body <g><rr>bd001 (bd901 with Childguard on and a female
## character, 0x56554), eyes <g><rr>ey%03d, mouth <g><rr>mt%03d, hair <g><rr>hr%03d only when no Helmet (type 24) is
## worn (0x56EEF), then every worn item with a doll stem (the ready weapon too, not the alternate; 0x5692A),
## stable-sorted by the stem's number (0x56999; capes 500-502 sort among the helmets). The cache is dropped whenever an
## item is put on or lifted off (0x56CD6) and rebuilt by the next draw (0x56C8B), so the art changes in the same frame.
## It is blitted at (10,10) on the inventory (0x4EB6E), (10,30) on the sheet, (5,70) on the face screen; the Command
## Bar face is the composite's (eyes.x - 70, eyes.y - 35, 149, 100) rect, clamped at 0, transparent pixels black, with
## FRAM00 over it at (0,380) (0x567B0-0x56901). Port: an item's stem is kept without its sex letter ("hlmt506") and
## drawn with the wearer's letter. The original writes the creator's letter into the item (0x52CB4), which in single
## player is always the player's own; the port's items can be made before the player exists (world items at level
## load).

const Portrait := preload("res://scripts/portrait.gd")
const Childguard := preload("res://scripts/childguard.gd")
const Items := preload("res://scripts/items.gd")

const BLIT_INVENTORY := Vector2i(10, 10)   # code (0x4EB6E)
const BLIT_SHEET := Vector2i(10, 30)       # code (0x55B8F)
const HUD_FACE := Rect2i(0, 380, 149, 100) # code (0x567B0-0x56901): the Command Bar's face area
const HUD_EYES := Vector2i(70, 35)         # code: source = eyes offset - (70, 35), clamped at 0
const HELMET := 24
const CLOTHES_KINDS := ["armb", "cape", "pnts", "shrt"]   # code (0xEF860, kind = rand(0..3))
const ARMOUR_KINDS := {24: "hlmt", 25: "brst", 26: "pldn", 27: "grev", 28: "boot", 29: "gaun"}

static var _meta: Dictionary = {}
static var _img_cache: Dictionary = {}


static func meta() -> Dictionary:
	if _meta.is_empty():
		var m: Variant = Data.read_json(Data.build_dir.path_join("items/doll/doll.json"))
		_meta = m if m is Dictionary else {}
	return _meta


static func _letter(sex: String) -> String:
	return "f" if sex.to_upper() == "F" else "m"


## The existing variant numbers of a kind for a sex (the archive's own list).
static func variants(sex: String, kind: String) -> Array:
	return (meta().get("variants", {}).get(_letter(sex), {}).get(kind, []) as Array).map(func(v: Variant) -> int: return int(v))


## A stem for a new item (0x52CB4), without its sex letter: weapons "wpns6NN" (NN = type), armour a variant of its
## kind, clothes a variant of kind `digit` (0 arm bands, 1 cape, 2 pants, 3 shirt). The armour value reads the stem's
## last digit mod 4 (0x544A4), the port's `digit`; so an armour variant is picked among those whose last digit is
## `digit` mod 4 (the callers roll the digit rand(0..3); the original rolls the file, rand(0, count - 1)). "" for items
## without a doll stem.
static func new_stem(type: int, digit: int, rng: RandomNumberGenerator = null, sex := "M") -> String:
	if type >= 0 and type <= 14:
		return "wpns%d" % (600 + type)
	var kind := ""
	var nums: Array = []
	if ARMOUR_KINDS.has(type):
		kind = ARMOUR_KINDS[type]
		nums = variants(sex, kind).filter(func(n: int) -> bool: return n % 10 % 4 == posmod(digit, 4))
	elif type == Items.CLOTHES:
		kind = CLOTHES_KINDS[posmod(digit, 4)]
		nums = variants(sex, kind)
	if kind == "" or nums.is_empty():
		return ""
	var i := rng.randi_range(0, nums.size() - 1) if rng != null else 0
	return "%s%03d" % [kind, int(nums[i])]


## The item's stem ("" for none): its own, or one derived from its type and digit for items made without one.
static func stem_of(it: Dictionary) -> String:
	if it.has("stem"):
		return str(it["stem"])
	return new_stem(int(it.get("type", -1)), int(it.get("digit", 0)))


## The NAME text of a stem's BSI for a sex ("" when none): an armour or clothes item's name (0x52CB4).
static func stem_name(sex: String, stem: String) -> String:
	return str(meta().get("names", {}).get((_letter(sex) + stem).to_upper(), ""))


## The doll's sort key: the stem's number (code 0x56999: atoi(stem + 5) on the lettered stem).
static func stem_key(stem: String) -> int:
	return int(stem.substr(4))


## The worn items in the inventory's order (0x5692A): worn armour, clothes and the ready weapon; not the alternate
## weapon, not arrows; only those with a stem.
static func worn_items(inventory: RefCounted) -> Array:
	var out := []
	if inventory == null:
		return out
	for it: Dictionary in inventory.items:
		var on: bool = is_same(it, inventory.weapon) or inventory.worn.values().any(func(w: Variant) -> bool: return is_same(w, it))
		if on and stem_of(it) != "":
			out.append(it)
	return out


static func wears_helmet(inventory: RefCounted) -> bool:
	return inventory != null and inventory.worn.get(HELMET) != null


## The layer file names in draw order (upper case BSI names). `stems` in the inventory's order.
static func layers(sex: String, race: int, face: Array, stems: Array, helmet: bool, clothed := false) -> Array:
	var out := [Portrait.file_name(sex, race, "body", 901 if clothed and _letter(sex) == "f" else 1)]
	out.append(Portrait.file_name(sex, race, "eyes", int(face[1]) if face.size() > 1 else 0))
	out.append(Portrait.file_name(sex, race, "mouth", int(face[2]) if face.size() > 2 else 0))
	if not helmet:
		out.append(Portrait.file_name(sex, race, "hair", int(face[0]) if face.size() > 0 else 0))
	var sorted := stems.filter(func(s: Variant) -> bool: return str(s) != "")
	# a stable sort (the original's bubble sort swaps only on a strictly greater key)
	for i in sorted.size():
		for j in sorted.size() - 1 - i:
			if stem_key(str(sorted[j])) > stem_key(str(sorted[j + 1])):
				var t: Variant = sorted[j]
				sorted[j] = sorted[j + 1]
				sorted[j + 1] = t
	for s: Variant in sorted:
		out.append((_letter(sex) + str(s)).to_upper())
	return out


static func _entry(name: String) -> Dictionary:
	var e: Array = meta().get("images", {}).get(name, [])
	return e[0] if not e.is_empty() else Portrait.entry(name)


static func _dir(name: String) -> String:
	return "items/doll" if meta().get("images", {}).has(name) else "menus/faces"


## A layer's rect in doll coordinates (its BSI offset and size); Rect2i() when the art is missing.
static func rect_of(name: String) -> Rect2i:
	var e := _entry(name)
	if e.is_empty():
		return Rect2i()
	return Rect2i(int(e["offset"][0]), int(e["offset"][1]), int(e["size"][0]), int(e["size"][1]))


static func image_of(name: String) -> Image:
	if not _img_cache.has(name):
		var e := _entry(name)
		var img: Image = null
		if not e.is_empty():
			img = Image.load_from_file(Data.build_dir.path_join(_dir(name)).path_join(str(e["frames"][0])))
			if img != null:
				img.convert(Image.FORMAT_RGBA8)
		_img_cache[name] = img
	return _img_cache[name]


## The composite: {image (from doll (0, 0) to the furthest opaque layer edge; null without the art), eyes (the eye
## BSI's offset, for the Command Bar face), layers (names), rects ([name, Rect2i] per drawn worn item, bottom
## first, for the hit test)}. A missing layer is skipped (the original stops with "Error opening the file"; only
## the Sling has no doll art).
static func compose(sex: String, race: int, face: Array, stems: Array, helmet: bool, clothed := false) -> Dictionary:
	var names := layers(sex, race, face, stems, helmet, clothed)
	var size := Vector2i.ZERO
	for n: String in names:
		var r := rect_of(n)
		if r.size != Vector2i.ZERO:
			size = Vector2i(maxi(size.x, r.end.x), maxi(size.y, r.end.y))
	var eyes := rect_of(names[1]).position
	var out := {"image": null, "eyes": eyes, "layers": names, "rects": []}
	if size == Vector2i.ZERO or image_of(names[0]) == null:
		return out
	var img := Image.create(mini(size.x, 640), mini(size.y, 480), false, Image.FORMAT_RGBA8)
	var face_layers := 4 if not helmet else 3
	for i in names.size():
		var src := image_of(names[i])
		if src == null:
			continue
		var at := rect_of(names[i]).position
		img.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), at)
		if i >= face_layers:
			out["rects"].append([names[i], Rect2i(at, src.get_size())])
	out["image"] = img
	return out


## The composite for a character record and its inventory (Childguard picks the body: Childguard.clothed_body()).
static func for_character(stats: Dictionary, inventory: RefCounted) -> Dictionary:
	var face: Array = stats.get("face", [])
	var stems := worn_items(inventory).map(func(it: Dictionary) -> String: return stem_of(it))
	return compose(str(stats.get("sex", "M")), int(stats.get("race", 0)), face, stems, wears_helmet(inventory),
		Childguard.clothed_body())


## What decides the composite (rebuild only when it changes).
static func signature(stats: Dictionary, inventory: RefCounted) -> Array:
	return [str(stats.get("sex", "M")), int(stats.get("race", 0)), (stats.get("face", []) as Array).duplicate(),
		worn_items(inventory).map(func(it: Dictionary) -> String: return stem_of(it)), wears_helmet(inventory),
		Childguard.clothed_body()]


## The Command Bar face's source rect in the composite (0x567B0): the eyes' offset - (70, 35), clamped at 0.
static func hud_source(eyes: Vector2i) -> Rect2i:
	return Rect2i(maxi(0, eyes.x - HUD_EYES.x), maxi(0, eyes.y - HUD_EYES.y), HUD_FACE.size.x, HUD_FACE.size.y)


## The Command Bar face: 149 x 100 from the composite, transparent pixels black (copied raw into PANEL).
static func hud_face(doll: Dictionary) -> Image:
	var img: Image = doll.get("image")
	var out := Image.create(HUD_FACE.size.x, HUD_FACE.size.y, false, Image.FORMAT_RGBA8)
	out.fill(Color.BLACK)
	if img == null:
		return out
	var src := hud_source(doll["eyes"])
	var part := src.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if part.size.x > 0 and part.size.y > 0:
		out.blend_rect(img, part, part.position - src.position)
	return out


## The topmost drawn worn item under a doll point with an opaque pixel (0x56CFA), as its layer name, or "".
static func layer_at(doll: Dictionary, p: Vector2i) -> String:
	var rects: Array = doll.get("rects", [])
	for i in range(rects.size() - 1, -1, -1):
		var r: Rect2i = rects[i][1]
		if r.has_point(p):
			var src := image_of(str(rects[i][0]))
			if src != null and src.get_pixelv(p - r.position).a > 0.5:
				return str(rects[i][0])
	return ""
