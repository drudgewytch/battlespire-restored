extends RefCounted
## The CharacterMaker's shop: EQUIPMENT, MAGIC ITEMS and the spell book. Pure logic on the class sheet
## (character_maker.gd).
##
## Lists (0x3B62A, built when the sheet opens, 0x3731E): the play number is set to 8 and the material cap
## [0x16C284] to 5 for every roll, then restored (0x3B772 / 0x3B77A).
## - MAGIC ITEMS [0x3F58A8]: 10 potions of the kind table in order (0x51F5C(i)), then the 12 records of word table
##   0xEE594 through 0x524F6 (MagicItems.make_by_id).
## - EQUIPMENT [0x3F58B0]: 5 clothes (0x520CC); weapon types 0-14 (0x51A0A: the Sling re-rolled as rand(0..14) until it
##   isn't 12); arrows (0x51A0A(22): qty rand(4..8) x (8 / 2 + 1)); a container (0x5200F: type rand(16..18)); armour
##   types 24-29 (0x51CA9, image digit rand(0..3) as RandomLoot's armour). An item's "selected" key is object flag
##   0x10: selecting pays the cost, deselecting refunds it. Spells: CHOOSE SPELL lists the templates in order without
##   id 31, icons >= 200 and known ids (0x2A3AC); a spell costs template base x 8 BP (0x396C1); DELETE refunds that for
##   any spell (0x395FA); CANCEL refunds and removes what this CHOOSE SPELL visit added ([0x3F589C], 0x39809).

const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const RandomLoot := preload("res://scripts/random_loot.gd")
const Spells := preload("res://scripts/spells.gd")
const CharacterMaker := preload("res://scripts/character_maker.gd")

const SHOP_LEVEL := 8          # code (0x3B64A): [0xDA43A] = 8 while the lists are built
const MATERIAL_CAP := 5        # code (0x3B638): [0x16C284] = 5 (Mithril) while the lists are built
const SLING := 12
const POTION := 15
const CLOTHES := 19
const ARROWS := 22
const NO_CHOOSE_ID := 31       # code (0x2A3AC): Dispel Sigil is never offered
const NO_CHOOSE_ICON := 200    # code (0x2A3AC): icons >= 200 are left out
const BP_PER_COST := 8         # code (0x396C1)


static func _plain(t: int, rng: RandomNumberGenerator, digit := 0) -> Dictionary:
	var it := Items.make(t, Items.roll_material(SHOP_LEVEL, rng, MATERIAL_CAP), digit)
	it["selected"] = false
	return it


## 0x3B62A: {"equipment": 28 items, "magic": 22 items}, each with "selected" = false.
static func build_lists(rng: RandomNumberGenerator) -> Dictionary:
	var magic := []
	var kinds: Array = RandomLoot.tables().get("potion_kinds", [])
	for i in mini(10, kinds.size()):
		var p := Items.make(POTION, 0, 0)
		p["potion"] = int(kinds[i])
		p["selected"] = false
		magic.append(p)
	var eq := []
	for _i in 5:
		var c := Items.make(CLOTHES, 0, rng.randi_range(0, 3))
		c["selected"] = false
		eq.append(c)
	for t in 15:
		var wt := t
		while wt == SLING:
			wt = rng.randi_range(0, 14)
		eq.append(_plain(wt, rng))
	var arrows := _plain(ARROWS, rng)
	arrows["qty"] = rng.randi_range(4, 8) * (SHOP_LEVEL / 2 + 1)
	eq.append(arrows)
	var box := Items.make(rng.randi_range(16, 18), 0, 0)
	box["selected"] = false
	eq.append(box)
	for t in range(24, 30):
		var a := Items.make(t, Items.roll_material(SHOP_LEVEL, rng, MATERIAL_CAP), rng.randi_range(0, 3))
		a["selected"] = false
		eq.append(a)
	for id: Variant in CharacterMaker.tables().get("magic_ids", []):
		var m := MagicItems.make_by_id(int(id), SHOP_LEVEL, rng, MATERIAL_CAP)
		if not m.is_empty():
			m["selected"] = false
			magic.append(m)
	return {"equipment": eq, "magic": magic}


## 0x398D9: clothing 0; sack and chests 10; else (max condition / 5, or 10 when 0) + material x 50.
static func equipment_cost(it: Dictionary) -> int:
	var t := int(it["type"])
	if t == CLOTHES:
		return 0
	if t >= 16 and t <= 18:
		return 10
	var c := int(it.get("max_condition", 0)) / 5
	if c == 0:
		c = 10
	return c + int(it.get("material", 0)) * 50


## 0x39AEF: a potion 60; a weapon or armour (0x54522) 500 + material x 50; anything else 500.
static func magic_cost(it: Dictionary) -> int:
	var t := int(it["type"])
	if t == POTION:
		return 60
	if (t >= 0 and t <= 14) or Items.ARMOUR_SLOTS.has(t):
		return 500 + int(it.get("material", 0)) * 50
	return 500


static func cost_of(page: String, it: Dictionary) -> int:
	return magic_cost(it) if page == "magic" else equipment_cost(it)


## SELECT / DESELECT (0x39872 / 0x39970, 0x39A37 / 0x39A9E): "" or "not_enough". Already in that state: nothing.
static func select(cls: Dictionary, lists: Dictionary, page: String, i: int, on: bool) -> String:
	var l: Array = lists[page]
	if i < 0 or i >= l.size():
		return "cap"
	var it: Dictionary = l[i]
	if bool(it.get("selected", false)) == on:
		return ""
	var cost := cost_of(page, it)
	if on:
		if int(cls["points"]) < cost:
			return "not_enough"
		cls["points"] = int(cls["points"]) - cost
	else:
		cls["points"] = int(cls["points"]) + cost
	it["selected"] = on
	return ""


## 0x3BDC3: an existing class's bought items (flag 0x10) leave the class and join the end of their list, selected
## (a magic record or a potion: MAGIC ITEMS; else EQUIPMENT), so they can be sold back.
static func merge_bought(cls: Dictionary, lists: Dictionary) -> void:
	var keep := []
	for it: Dictionary in cls.get("items", []):
		if not bool(it.get("bought", false)):
			keep.append(it)
			continue
		var x := from_class_item(it)
		x["selected"] = true
		var magic := MagicItems.is_magic(x) or int(x["type"]) == POTION
		(lists["magic"] if magic else lists["equipment"]).append(x)
	cls["items"] = keep


## A class-file item (classes.py shape) as an items.gd instance (magic record re-attached by id).
static func from_class_item(src: Dictionary) -> Dictionary:
	var it := {}
	for k: String in ["type", "name", "material", "condition", "max_condition", "weight_half", "qty", "flags", "digit"]:
		it[k] = src[k] if k == "name" else int(src.get(k, 0))
	if src.has("potion"):
		it["potion"] = int(src["potion"])
	it["uid"] = Items.uid()
	if int(src.get("magic_id", 0)) != 0:
		MagicItems.attach(it, int(src["magic_id"]))
		if it.get("magic") is Dictionary:
			it["magic"]["charges"] = int(src.get("charges", it["magic"]["charges"]))
			it["magic"]["max"] = int(src.get("max", it["magic"]["max"]))
	return it


static func _known(cls: Dictionary) -> Array:
	return (cls.get("spells", []) as Array).map(func(s: Dictionary) -> int: return int(s["id"]))


## 0x2A3AC: template order, without id 31, icons >= 200 and the spells already in the book.
static func spell_choices(cls: Dictionary) -> Array[int]:
	var known := _known(cls)
	var out: Array[int] = []
	for t: Dictionary in Spells.templates():
		var id := int(t["id"])
		if id == NO_CHOOSE_ID or int(t["icon"]) >= NO_CHOOSE_ICON or known.has(id):
			continue
		out.append(id)
	return out


static func spell_bp(id: int) -> int:
	return int(Spells.template(id).get("base_cost", 0)) * BP_PER_COST


## A new CHOOSE SPELL visit (ADD, 0x39485 clears the session total).
static func start_choose(cls: Dictionary) -> void:
	cls["spell_session"] = []


## OKAY (0x396AA): the template copy joins the book; "not_enough" when the points can't pay.
static func add_spell(cls: Dictionary, id: int) -> String:
	if _known(cls).has(id):
		return ""
	var t := Spells.template(id)
	if t.is_empty():
		return "cap"
	var bp := spell_bp(id)
	if int(cls["points"]) < bp:
		return "not_enough"
	cls["points"] = int(cls["points"]) - bp
	(cls["spells"] as Array).append({"id": id, "name": str(t["name"]), "element": int(t["element"]),
		"delivery": Spells.default_delivery(id, int(t["delivery"])), "impact": int(t["impact"])})
	if not cls.has("spell_session"):
		cls["spell_session"] = []
	(cls["spell_session"] as Array).append(id)
	return ""


## DELETE (0x395FA): refunds base x 8 for any spell, preset ones too.
static func delete_spell(cls: Dictionary, id: int) -> void:
	var l: Array = cls["spells"]
	for k in l.size():
		if int(l[k]["id"]) == id:
			l.remove_at(k)
			cls["points"] = int(cls["points"]) + spell_bp(id)
			(cls.get("spell_session", []) as Array).erase(id)
			return


## CANCEL in CHOOSE SPELL (0x39809): refund the visit's total and remove those spells.
static func cancel_added(cls: Dictionary) -> void:
	for id: Variant in (cls.get("spell_session", []) as Array).duplicate():
		delete_spell(cls, int(id))
	cls["spell_session"] = []


## The learned list's number: the spell-point cost at the sheet's effective skill of the school.
static func learned_sp(cls: Dictionary, id: int) -> int:
	var t := Spells.template(id).duplicate()
	if t.is_empty():
		return 0
	for s: Dictionary in cls.get("spells", []):
		if int(s["id"]) == id:
			t["delivery"] = int(s.get("delivery", t["delivery"]))
	var eff: Array = cls.get("skills_effective", [])
	var sk := Spells.school_skill(t)
	return Spells.cost(t, int(eff[sk]) if sk < eff.size() else 5)
