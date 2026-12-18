extends RefCounted
## The automap's rules (GAME.EXE, code unless marked section 2). Pure logic: the screen is automap_screen.gd, the
## reveal hook player.gd.
##
## - The table 0xF1083 (exported to build/automap/automap.json): per map the level or interior file, the map BSI,
##   the world rect (x0, z0, x1, z1), the screen rect (sx0, sy0, sx1, sy1) and an offset (ox, oy).
## - Map choice (0x57ECF): the interior's file while inside one, else the level's; on l3.bs6 a player y above
##   700.0 (XnGine y points down) takes the next record. No record: the automap key does nothing.
## - Masks: one 40 x 30 byte grid per map (1 = explored), kept under the player as kind-0x33 objects keyed by +0x21
##   (0 the level, 1 L2's second map, the interior's door id). The port keeps them in the player record:
##   stats["automap"][key] = PackedByteArray(1200), key "" / "second" / the interior's name. Created on first use
##   (0x57C29), all removed at a level advance and at the start of a load (0x43CFD -> 0x43CAA).
## - Mapping (0x57D76): integer percentages truncated toward zero, so positions move in 1 % steps. The offset is
##   added twice (once into the relative result, again into the screen one); every entry but L1's has (0, 0).
## - Reveal (0x57AC2): the cell of the mapped pixel, its centre clamped to x 1..39 and y 1..29, and the 3 x 3 cells
##   around it, skipping a neighbour past the right or bottom edge (the code checks width - 1 / height - 1).
## - Reveal step (0x57D12): min(x1 - x0, z1 - z0) / 30 - 4, 128 above 158, at least 1. The code takes no absolute
##   value and every entry's z1 is below its z0, so the step is 1 unit on every map: the map reveals at every
##   movement step away from the footstep point.

const Settings := preload("res://scripts/settings.gd")

const GRID := Vector2i(40, 30)
const CELL := 16
const STEP_CAP := 128
const SPLIT_FILE := "l3.bs6"   # code: the string 0xD6A3B
const SPLIT_Y := 700.0         # code: the float 0x442F0000, compared with obj+0x0B
const SECOND := "second"       # the mask key of L2's second map (the original's +0x21 = 1)

static var _meta: Variant = null


static func meta() -> Dictionary:
	if _meta == null:
		var m: Variant = Data.read_json(Data.build_dir.path_join("automap/automap.json"))
		_meta = m if m is Dictionary else {}
	return _meta


static func records() -> Array:
	return meta().get("maps", [])


## The current file's record (0x57ECF): the interior's when `zone` is set, else the level's.
static func map_for(level_file: String, zone: String, y_at: float) -> Dictionary:
	var file := (zone + ".bs6" if zone != "" else level_file).to_lower()
	var recs := records()
	for i in recs.size():
		if str(recs[i]["bs6"]) == file:
			if file == SPLIT_FILE and y_at > SPLIT_Y and i + 1 < recs.size():
				return recs[i + 1]
			return recs[i]
	return {}


## The mask key (0x57F8F / 0x57C29): the interior's name inside one, "second" for L2 below y 700, else "".
static func mask_key(level_file: String, zone: String, y_at: float) -> String:
	if zone != "":
		return zone
	if level_file.to_lower() == SPLIT_FILE and y_at > SPLIT_Y:
		return SECOND
	return ""


## UESP glitch "the automap marker is wrong on levels 4, 5 and others" (the original's bugs,
## Settings.original_map_marker keeps them). Two causes, measured by drawing every level's geometry through the table
## onto its map:
## - the maths: 1 % steps truncated toward zero put the marker up to a whole step (about 5 px on play 4's wide map)
##   up and left of the player, and L1's offset is added twice. Modern: exact, rounded, the offset once.
## - four table entries (0xF1083), all play 5 interiors, that don't fit their pictures: MAP010's x0 and z0 swapped,
##   MAP013's screen x1 524 for the 624 its picture ends at, MAP020's world rect about 3.5 times the cave's size, and
##   MAP025's z0 46194 for 40194. Modern: corrected here (TABLE_FIX: the geometry's extent onto the drawn picture);
##   every other entry fits its picture as it is. Only applied while the entry still holds the bad value.
const TABLE_FIX := {
	"MAP010": {"key": "world", "bad": [47872, 24660, 26020, 47070], "good": [24660, 47872, 26020, 47070]},
	"MAP013": {"key": "screen", "bad": [17, 39, 524, 440], "good": [17, 39, 624, 440]},
	"MAP020": {"key": "world", "bad": [19125, 38093, 34614, 26508], "good": [24131, 32923, 29187, 29606]},
	"MAP025": {"key": "world", "bad": [19740, 46194, 22844, 37089], "good": [19740, 40194, 22844, 37089]},
}


## The record as the modern mapping reads it (TABLE_FIX applied); the original's (unchanged) in original mode.
static func fixed(rec: Dictionary) -> Dictionary:
	if Settings.original_map_marker() or not TABLE_FIX.has(str(rec.get("bsi", ""))):
		return rec
	var f: Dictionary = TABLE_FIX[str(rec["bsi"])]
	var cur: Array = rec.get(f["key"], [])
	if cur.size() != 4 or Array(cur.map(func(v: Variant) -> int: return int(v))) != f["bad"]:
		return rec
	var out := rec.duplicate(true)
	out[f["key"]] = (f["good"] as Array).duplicate()
	return out


## World units -> the map pixel (0x57D76). Original: C integer arithmetic; modern: exact (see TABLE_FIX).
static func to_map(rec: Dictionary, x: int, z: int) -> Vector2i:
	if not Settings.original_map_marker():
		var r := fixed(rec)
		var fw: Array = r["world"]
		var fs: Array = r["screen"]
		var fo: Array = r["offset"]
		var fu := float(x - int(fw[0])) / float(int(fw[2]) - int(fw[0])) if int(fw[2]) != int(fw[0]) else 0.0
		var fv := 1.0 - (float(z - int(fw[3])) / float(int(fw[1]) - int(fw[3])) if int(fw[1]) != int(fw[3]) else 0.0)
		return Vector2i(roundi(int(fs[0]) + (int(fs[2]) - int(fs[0])) * fu + int(fo[0])),
			roundi(int(fs[1]) + (int(fs[3]) - int(fs[1])) * fv + int(fo[1])))
	var w: Array = rec["world"]
	var s: Array = rec["screen"]
	var o: Array = rec["offset"]
	var ww := int(w[2]) - int(w[0])
	var wh := int(w[1]) - int(w[3])
	var u := (x - int(w[0])) * 100 / ww if ww != 0 else 0
	var v := 100 - ((z - int(w[3])) * 100 / wh if wh != 0 else 0)
	var rx := (int(s[2]) - int(s[0])) * u / 100 + int(o[0])
	var ry := (int(s[3]) - int(s[1])) * v / 100 + int(o[1])
	return Vector2i(rx + int(s[0]) + int(o[0]), ry + int(s[1]) + int(o[1]))


## The distance from the footstep point that reveals (0x57D12).
static func reveal_step(rec: Dictionary) -> int:
	var w: Array = rec["world"]
	var m := mini(int(w[2]) - int(w[0]), int(w[3]) - int(w[1])) / 30
	m = STEP_CAP if m > 158 else m - 4
	return maxi(m, 1)


## Mark the 3 x 3 cells around the map pixel p (0x57AC2).
static func reveal(mask: PackedByteArray, p: Vector2i) -> void:
	if mask.size() < GRID.x * GRID.y:
		return
	var cx := clampi(p.x / CELL, 1, GRID.x - 1)
	var cy := clampi(p.y / CELL, 1, GRID.y - 1)
	for dy in [-1, 0, 1]:
		var y: int = cy + dy
		if y >= GRID.y:
			continue
		for dx in [-1, 0, 1]:
			var x: int = cx + dx
			if x < GRID.x:
				mask[y * GRID.x + x] = 1


## The mask for a key, created on first use (0x57C29). PackedByteArray is a value type: write it back after a
## change (reveal_at does).
static func mask_of(stats: Dictionary, key: String) -> PackedByteArray:
	if not (stats.get("automap") is Dictionary):
		stats["automap"] = {}
	var all: Dictionary = stats["automap"]
	if not all.has(key):
		var m := PackedByteArray()
		m.resize(GRID.x * GRID.y)
		all[key] = m
	return all[key]


## Reveal at a map pixel in the stats' mask for `key`.
static func reveal_at(stats: Dictionary, key: String, p: Vector2i) -> void:
	var m := mask_of(stats, key)
	reveal(m, p)
	stats["automap"][key] = m


## Every mask removed (0x43CAA): a level advance, and the start of a load.
static func clear(stats: Dictionary) -> void:
	stats.erase("automap")


## The port's metres to level units (x, z): the exporter wrote (x, -y, -z) x 0.01.
static func units(pos: Vector3) -> Vector2i:
	return Vector2i(roundi(pos.x * 100.0), roundi(-pos.z * 100.0))


## The level y (XnGine, pointing down) of a port position.
static func y_units(pos: Vector3) -> float:
	return -pos.y * 100.0
