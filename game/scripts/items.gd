extends RefCounted
## Items by GAME.EXE's rules (tables from build/items/items.json, read from the
## player's install). An item instance is a Dictionary:
##   {type, name, material, condition, max_condition, weight_half, qty, flags, digit}

const ARMOUR_SLOTS := [24, 26, 25, 27, 29, 28]   # code (0xEFD56): helmet, pauldrons, cuirass, greaves, gauntlets, boots
const CLOTHES := 19
const ARROWS := 22
const LOCATION_WEIGHTS := [10, 20, 40, 15, 10, 5]   # code (0xEF1AC): head, arms, chest, legs, hands, feet (%)

static var _tables: Dictionary = {}
static var _next_uid := 1   # every item instance is distinct (Godot compares dictionaries by content)


## A fresh instance id: without it two identical items (two Iron short swords) compare equal and moving one
## can move or delete the other.
static func uid() -> int:
	_next_uid += 1
	return _next_uid


## Each network player's new items take uids from its own range (net_shared.gd).
static func next_uid() -> int:
	return _next_uid


static func set_next_uid(n: int) -> void:
	_next_uid = n


static func tables() -> Dictionary:
	if _tables.is_empty():
		var t: Variant = Data.read_json(Data.build_dir.path_join("items/items.json"))
		_tables = t if t is Dictionary else {"templates": [], "materials": [], "material_thresholds": []}
	return _tables


## Material 0-9 (Iron..Daedric): the first i with roll + (level - 4) x 8 <= threshold[i] (code, 0x51634). With a
## cap ([0x16C284], non-zero: 5 while the CharacterMaker builds its shop, 0x3B638) a material above it wraps to
## i mod (cap + 1) (0x516C3).
static func material_for(roll: int, level: int, cap := 0) -> int:
	var th: Array = tables()["material_thresholds"]
	var m := maxi(th.size() - 1, 0)
	for i in th.size():
		if roll + (level - 4) * 8 <= int(th[i]):
			m = i
			break
	if cap != 0 and m > cap:
		m = m % (cap + 1)
	return m


static func roll_material(level: int, rng: RandomNumberGenerator, cap := 0) -> int:
	return material_for(rng.randi_range(1, 100), level, cap)


## A plain item of template `type` with a material and an armour-image digit (code 0x521AB): the template
## copied, max condition = template max x (material + 1), starting full.
static func make(type: int, material: int, digit: int) -> Dictionary:
	var tpl: Array = tables()["templates"]
	var t: Dictionary = tpl[type] if type >= 0 and type < tpl.size() else {"name": "?", "max_condition": 1, "weight_half": 0, "flags": 0, "type": type}
	var mx := int(t["max_condition"]) * (material + 1)
	var it := {"type": int(t.get("type", type)), "name": str(t["name"]), "material": material, "condition": mx,
		"max_condition": mx, "weight_half": int(t["weight_half"]), "qty": 1, "flags": int(t["flags"]), "digit": digit,
		"uid": uid()}
	# code (0x52CB4): the doll stem (paper_doll.gd); armour and clothes take its BSI's NAME text as their name
	var stem := PaperDoll.new_stem(int(it["type"]), digit, _stem_rng, player_sex)
	if stem != "":
		it["stem"] = stem
		var nm := PaperDoll.stem_name(player_sex, stem)
		if nm != "" and not (int(it["type"]) >= 0 and int(it["type"]) <= 14):
			it["name"] = nm
	return it


const PaperDoll := preload("res://scripts/paper_doll.gd")
static var player_sex := "M"   # the player's sex when an item is made (0x52CB4 reads player +0x226 bit 0x08)
static var _stem_rng := RandomNumberGenerator.new()


## Armour value of a piece (code 0x544A4): L = material - 1, halved if > 1; (image digit mod 4) + 2 + (L - 1),
## at least 1.
static func armour_value(material: int, digit: int) -> int:
	var l := material - 1
	if l > 1:
		l /= 2
	return maxi((digit % 4) + 2 + (l - 1), 1)


## The struck location for a roll 0-99 (weighted table, code 0xEF1AC).
static func hit_location(roll: int) -> int:
	var acc := 0
	for i in LOCATION_WEIGHTS.size():
		acc += LOCATION_WEIGHTS[i]
		if roll < acc:
			return i
	return LOCATION_WEIGHTS.size() - 1


## Saves from older builds can hold level potions that lost their kind (item_from gave them an "id" instead): each such potion
## under `v` gets it back.
static func mend_potions(v: Variant) -> void:
	if v is Dictionary:
		var t: Variant = v.get("type")
		if (t is int or t is float) and int(t) == 15 and v.has("condition") and not v.has("potion") and not v.has("magic"):
			var id: Variant = v.get("id")
			if (id is int or id is float) and int(id) >= 1 and int(id) <= 40:
				v["potion"] = 21 if int(id) == 14 else int(id)
				v.erase("id")
		for x: Variant in v.values():
			mend_potions(x)
	elif v is Array:
		for x: Variant in v:
			mend_potions(x)


static func is_weapon(item: Dictionary) -> bool:
	return int(item["type"]) >= 0 and int(item["type"]) <= 14   # placeholders (-1) aren't weapons
