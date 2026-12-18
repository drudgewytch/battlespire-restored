extends RefCounted
## The character's body and face (build/menus/faces/ from tools/bsre/creation.py export_faces). Files
## %c%sbd001 (bd901 = the clothed body, the Childguard), %c%shr%03d, %c%sey%03d, %c%smt%03d in BSI.BSA: letter m / f,
## race code rd br no hi dk wd. Each part's BSI offset is its draw position; the body's offset puts it on the inventory
## screen's empty left side (CHAR12), so the doll coordinates here are 640 x 480 screen coordinates.
## - The FACE screen's lists are the files in archive order (the original's file search, 0x3321E); the screen starts
##   on the first of each (0x32BC7); the arrows wrap through the list (0x32C60 / 0x32CC7); RANDOMIZE FACE picks
##   each part's index with rand(0, count - 1) (0x32EC7). The record keeps the file number (+0x23E/+0x23F/+0x240).

const RACE_CODES := ["rd", "br", "no", "hi", "dk", "wd"]   # code (0xF103B)
const PARTS := ["hair", "eyes", "mouth"]
const PART_CODES := {"hair": "HR", "eyes": "EY", "mouth": "MT"}

static var _meta: Dictionary = {}
static var _img_cache: Dictionary = {}


static func meta() -> Dictionary:
	if _meta.is_empty():
		var m: Variant = Data.read_json(Data.build_dir.path_join("menus/faces/faces.json"))
		_meta = m if m is Dictionary else {}
	return _meta


static func _sx(sex: String) -> String:
	return "f" if sex.to_upper() == "F" else "m"


static func _rc(race: int) -> String:
	return RACE_CODES[clampi(race, 0, 5)]


## The part numbers in the original's list order.
static func parts(sex: String, race: int, part: String) -> Array:
	var e: Dictionary = meta().get(_sx(sex), {}).get(_rc(race), {})
	return (e.get(part, []) as Array).map(func(v: Variant) -> int: return int(v))


static func counts(sex: String, race: int) -> Dictionary:
	var out := {}
	for p: String in PARTS:
		out[p] = parts(sex, race, p).size()
	return out


static func default_face(sex: String, race: int) -> Array:
	var out := []
	for p: String in PARTS:
		var l := parts(sex, race, p)
		out.append(l[0] if not l.is_empty() else 0)
	return out


## The next part number `step` places along the list, wrapping (0x32C60 / 0x32CC7).
static func cycle(sex: String, race: int, part: String, value: int, step: int) -> int:
	var l := parts(sex, race, part)
	if l.is_empty():
		return value
	var i := l.find(value)
	if i < 0:
		i = 0
	return int(l[posmod(i + step, l.size())])


## RANDOMIZE FACE (0x32EC7): a uniform index per part.
static func randomize(sex: String, race: int, rng: RandomNumberGenerator) -> Array:
	var out := []
	for p: String in PARTS:
		var l := parts(sex, race, p)
		out.append(int(l[rng.randi_range(0, l.size() - 1)]) if not l.is_empty() else 0)
	return out


static func file_name(sex: String, race: int, part: String, n: int) -> String:
	var code: String = "BD" if part == "body" else PART_CODES[part]
	return "%s%s%s%03d" % [_sx(sex).to_upper(), _rc(race).to_upper(), code, n]


static func entry(name: String) -> Dictionary:
	var e: Array = meta().get("images", {}).get(name, [])
	return e[0] if not e.is_empty() else {}


## The part's offset and size (doll = screen coordinates); Rect2() when missing.
static func rect_of(name: String) -> Rect2:
	var e := entry(name)
	if e.is_empty():
		return Rect2()
	return Rect2(e["offset"][0], e["offset"][1], e["size"][0], e["size"][1])


static func _image(name: String) -> Image:
	if not _img_cache.has(name):
		var e := entry(name)
		var img: Image = null
		if not e.is_empty():
			img = Image.load_from_file(Data.build_dir.path_join("menus/faces").path_join(str(e["frames"][0])))
			if img != null:
				img.convert(Image.FORMAT_RGBA8)
		_img_cache[name] = img
	return _img_cache[name]


## The body with the eyes, mouth and hair drawn at their offsets, on a canvas whose (0, 0) is the screen's: the image
## spans (0, 0) to the bottom-right of the body and parts. Null when the art isn't exported. The hair goes on last, as
## both of the original's composers draw it (the doll 0x564EE and the chat room's face 0x356ED: body, eyes, mouth,
## hair), so the eye and mouth pictures' square of skin stays under the hair.
static func compose(sex: String, race: int, face: Array, clothed := false) -> Image:
	var layers := [file_name(sex, race, "body", 901 if clothed and _sx(sex) == "f" else 1)]
	for i: int in [1, 2, 0]:   # face = [hair, eyes, mouth]; drawn eyes, mouth, hair
		layers.append(file_name(sex, race, PARTS[i], int(face[i]) if i < face.size() else 0))
	var size := Vector2i.ZERO
	for n: String in layers:
		var r := rect_of(n)
		size = Vector2i(maxi(size.x, int(r.end.x)), maxi(size.y, int(r.end.y)))
	if size == Vector2i.ZERO or _image(layers[0]) == null:
		return null
	var out := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	for n: String in layers:
		var img := _image(n)
		if img != null:
			out.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(rect_of(n).position))
	return out


## The Command Bar portrait (0x564EE): the doll is composed into a 640 x 480 buffer cleared to 0 (black, 0x56543), then
## FRAM00's 149 x 100 rows (its header: at (0, 380), the same picture as PANEL frame 0) are copied opaque from the doll
## at (eyes.x - 70, eyes.y - 35), each clamped at 0 (0x567C4-0x56810), and FRAM00 is drawn over them. Worn equipment on
## the doll (the callback 0x5692A) waits with the inventory's layers.
const HUD_RECT := Rect2(0, 380, 149, 100)
const HUD_EYES_BACK := Vector2i(70, 35)


## The portrait's 149 x 100 picture, opaque, black where the doll has nothing. Null when the art isn't exported.
static func hud_face(sex: String, race: int, face: Array, clothed := false) -> Image:
	var doll := compose(sex, race, face, clothed)
	if doll == null:
		return null
	var eyes := rect_of(file_name(sex, race, "eyes", int(face[1]) if face.size() > 1 else 1))
	var src := Vector2i(maxi(int(eyes.position.x) - HUD_EYES_BACK.x, 0), maxi(int(eyes.position.y) - HUD_EYES_BACK.y, 0))
	var out := Image.create(int(HUD_RECT.size.x), int(HUD_RECT.size.y), false, Image.FORMAT_RGBA8)
	out.fill(Color.BLACK)
	out.blend_rect(doll, Rect2i(src, Vector2i(HUD_RECT.size)), Vector2i.ZERO)
	return out
