extends RefCounted
## Magic items by GAME.EXE's rules (records from build/items/magic.json, read from the
## player's install). A magic item is an ordinary item Dictionary with a "magic" key holding its record copy
## (the original copies the 0x233-byte record to item +0xB3):
##   {id, suffix, app: {skill: bonus}, adv: [codes], spells: [a, b, c, d, e] (-1 none), charges, max,
##    drain_ms, effect}

const Items := preload("res://scripts/items.gd")
const Settings := preload("res://scripts/settings.gd")
const CLOTHES := 19
const SLING := 12
const COFFER := 42             # code (0x50703): a world item of type 42 restores what is dropped into it
const CHEST := 18              # ... and becomes type 18 (the Small Chest's)
const DEFAULT_MAX := 10        # code (0x539A2): max 0 becomes 10; the coffer sets charges = max = 10

static var _tables: Dictionary = {}


static func tables() -> Dictionary:
	if _tables.is_empty():
		var t: Variant = Data.read_json(Data.build_dir.path_join("items/magic.json"))
		_tables = t if t is Dictionary else {"records": {}, "pool": [], "artifacts": [], "sp_multipliers": [], "messages": {}}
		_tables["pool"] = (_tables["pool"] as Array).map(func(v: Variant) -> int: return int(v))   # JSON numbers are floats
	return _tables


static func record(id: int) -> Dictionary:
	return tables()["records"].get(str(id), {})


## Copy record `id` into the item (0x524F6 / 0x5261A copy the whole record; max = USES at load, 0x53613).
static func attach(it: Dictionary, id: int) -> Dictionary:
	var r := record(id)
	if r.is_empty():
		return it
	var app := {}
	for k: String in r["app"]:
		app[int(k)] = int(r["app"][k])
	it["magic"] = {"id": int(r["id"]), "suffix": str(r["suffix"]), "app": app, "adv": (r["adv"] as Array).duplicate(),
		"spells": (r["spells"] as Array).map(func(v: Variant) -> int: return int(v)), "charges": int(r["uses"]),
		"max": int(r["uses"]), "drain_ms": 0.0, "effect": null}
	it["id"] = int(r["id"])   # the record id the conversation item rules look for (code 0x2292D)
	return it


## A magic item by id, or a random MG0 record for id -1 (uniform, 0x5250F). The record's ITEM kind picks the
## base (0x524F6): 0 clothes, 1 a random weapon with the Sling re-rolled (0x518CE), 2 a coin flip, 3 a re-roll
## (sigils are made only by their own maker). `material_cap`: Items.material_for's cap (the CharacterMaker's shop).
static func make_by_id(id: int, level: int, rng: RandomNumberGenerator, material_cap := 0) -> Dictionary:
	var pool: Array = tables()["pool"]
	for _guard in 1000:
		var rid := id if id != -1 else (int(pool[rng.randi_range(0, pool.size() - 1)]) if not pool.is_empty() else -1)
		var r := record(rid)
		if r.is_empty():
			return {}
		var kind := int(r["kind"])
		if kind == 3:
			if id != -1:
				return make_on(31, rid, level, rng)   # a sigil asked for by id: the amulet (0x52384)
			continue
		if kind == 2:
			kind = rng.randi_range(0, 1)
		if kind == 0:
			return attach(Items.make(CLOTHES, 0, clothes_digit(rid, rng.randi_range(0, 3))), rid)
		var t := SLING
		while t == SLING:
			t = rng.randi_range(0, 14)
		return attach(Items.make(t, Items.roll_material(level, rng, material_cap), 0), rid)
	return {}


## Template `type` carrying record `id` (0x5261A; a level's STRU 116 (a, b) with a magic record).
static func make_on(type: int, id: int, level: int, rng: RandomNumberGenerator) -> Dictionary:
	var mat := Items.roll_material(level, rng) if (type >= 0 and type <= 14) or type == Items.ARROWS or type in Items.ARMOUR_SLOTS else 0
	var digit := rng.randi_range(0, 3)
	if type == CLOTHES:
		digit = clothes_digit(id, digit)
	return attach(Items.make(type, mat, digit), id)


## The original draws it at random (0xEF860), so a record named for a cape could be made as pants (UESP Glitches /
## Level 2b); a record whose name names a kind gets that kind. MAGIC CAPE keeps the draw.
const CLOTHES_WORDS := {"arm band": 0, "armband": 0, "cape": 1, "pants": 2, "shirt": 3}


static func clothes_digit(id: int, drawn: int) -> int:
	if Settings.original_magic_cape():
		return drawn
	var nm := str(record(id).get("suffix", "")).to_lower()
	for w: String in CLOTHES_WORDS:
		if RegEx.create_from_string("\\b%s\\b" % w).search(nm) != null:
			return int(CLOTHES_WORDS[w])
	return drawn


static func is_magic(it: Variant) -> bool:
	return it is Dictionary and (it as Dictionary).get("magic") is Dictionary


## One of the 13 (template type, record id) pairs at 0xEF874 (0x5459A).
static func is_artifact(it: Variant) -> bool:
	if not is_magic(it):
		return false
	var t := int(it["type"])
	var id := int(it["magic"]["id"])
	for p: Array in tables()["artifacts"]:
		if int(p[0]) == t and int(p[1]) == id:
			return true
	return false


## Spend a charge (0x539A2(obj, flag)): max 0 becomes 10; an artifact at <= 0 just returns; any other item at
## <= 0 comes off, "%s vaporizes..." and is gone; else condition x charges/max when lower (compounding, kept),
## and under 1 the wear destruction (0x51230). Returns the message ("" if none). The caller re-syncs the weapon.
static func spend_charge(inv: RefCounted, it: Dictionary, _flag: int) -> String:
	if not is_magic(it):
		return ""
	var m: Dictionary = it["magic"]
	m["charges"] = int(m["charges"]) - 1
	if int(m["max"]) == 0:
		m["max"] = DEFAULT_MAX
	if int(m["charges"]) <= 0:
		if is_artifact(it):
			return ""
		var said := message("vaporizes") % display_name(it)
		if inv != null:
			inv.remove(it)
		return said
	var pct := int(m["charges"]) * 100 / int(m["max"])
	var cond := int(it["condition"]) * pct / 100
	if cond < int(it["condition"]):
		it["condition"] = cond
	if int(it["condition"]) < 1 and inv != null:
		return inv.wear(it, int(it["condition"]) + 1)
	return ""


## An item dropped into a holder (0x506CF): a coffer (type 42) restores any item's condition, gives a magic item
## charges = max = 10, says both lines and becomes a chest (type 18). Returns the messages.
static func coffer_drop(holder: Dictionary, it: Dictionary) -> Array:
	if int(holder.get("type", -1)) != COFFER:
		return []
	it["condition"] = int(it["max_condition"])
	holder["type"] = CHEST
	if is_magic(it):
		it["magic"]["charges"] = DEFAULT_MAX
		it["magic"]["max"] = DEFAULT_MAX
	return [message("restored"), message("coffer_reverts")]


## Label line 1 of a magic item (0x4F37D): weapons and armour "material base suffix" (0xD681B), arrows
## "%+d material base suffix" (0xD683C), others "base suffix" (0xD685C). No charge count.
static func display_name(it: Dictionary) -> String:
	var t := int(it.get("type", -1))
	var mats: Array = Items.tables().get("materials", [])
	var mat := int(it.get("material", 0))
	var mat_name: String = str(mats[mat]) if mat >= 0 and mat < mats.size() else ""
	var base := str(it.get("name", "")).replace("\"", "")   # code (0x4F3C0): quotes stripped
	var suffix := str((it["magic"] as Dictionary).get("suffix", "")) if is_magic(it) else ""   # a network item may lack it
	if t == Items.ARROWS:
		return ("%+d %s %s %s" % [mat - 1, mat_name, base, suffix]).strip_edges()
	if (t >= 0 and t <= 14) or t in Items.ARMOUR_SLOTS:
		return ("%s %s %s" % [mat_name, base, suffix]).strip_edges()
	return ("%s %s" % [base, suffix]).strip_edges()


## " (n)" after the name on label line 1 for a magic item with a spell (its charges change), unless original mode
## (Settings.original_item_display(): GAME.EXE never shows them). Port assumed on the form: the potion count's " (%d)".
## An artifact with no charges left shows none.
static func charges_text(it: Dictionary) -> String:
	if not is_magic(it) or Settings.original_item_display():
		return ""
	var m: Dictionary = it["magic"]
	if int(m["spells"][0]) < 0 and int(m["spells"][1]) < 0:
		return ""
	if int(m["charges"]) < 0 or (int(m["charges"]) == 0 and is_artifact(it)):
		return ""
	return " (%d)" % int(m["charges"])


static func message(key: String) -> String:
	return str(tables()["messages"].get(key, ""))
