extends RefCounted
## The CharacterMaker's rules as GAME.EXE has them (entry 0x372DE section 2). Pure logic on a class sheet Dictionary
## `cls` with the classes.py record keys: {name, sex, race, face: [hair, eyes, mouth], class_name, level, points,
## wounds, attributes: {str..luck}, skills: [21 base], skills_effective: [21], picks: [12] (-1 empty), advantages:
## {advantages.gd own() keys}, spells: [...], items: [...]} POINTS live in cls["points"] (the global [0x3F5898] while
## the sheet is open).
##
## Code read for these rules (all GAME.EXE):
## - Wounds 0x37FDE (up) / 0x380B6 (down); attributes 0x38B8A (one stone: the click's y picks up or down);
##   skills 0x387A1 (up) / 0x38909 (down), F = [0x3F588C] set by the group's scroll handler (0x38172 50,
##   0x382FC 60, ... 70). Each acts once per 300 ms ([0x421FBC] - [0x3F58A4] >= 0x12C); with [0x16FFCB] & 2 (the
##   right button) it makes 10 single steps.
## - Wounds and skills leave the 10-step loop at the first cap or refusal; a refusal for points shows "You do not
##   have enough points." (0xE8975). The attribute loop never leaves early, and a raise it can't pay or a cap is
##   silent (0x38C88 falls through to the lower test): returned here as "not_enough_silent" / "cap".
## - Lowering an attribute is refused, with a message, when any skill it governs has a base >= its value
##   (0x573A8); a skill rise is refused, with a message, when the skill equals its governing attribute's base
##   (0x3885E; "%s %s." at 0x38872).
## - Advantages 0x39BCC-0x3A929: an option greyed by the exclusion list [0x3F5700] (built at 0x3AF03: a set
##   element bit greys that element in the other three rows; Regenerate SP's greys No regen. and back) ignores the
##   click silently ("excluded"); otherwise a change that costs points needs points >= the cost, else the message.
## Returned keys: "" done; a key of creation.json "strings" (shown); "cap", "excluded", "unpicked",
## "not_enough_silent" (no message in the original).

const Character := preload("res://scripts/character.gd")
const Advantages := preload("res://scripts/advantages.gd")
const Settings := preload("res://scripts/settings.gd")

const START_POINTS := 5000          # code (0x37378); network games use [0xF2217]
const MAGERY_START_PRICE := 300     # code (0x3B273): 1 x INT is bought out of the 5000
const REPEAT_MS := 300              # code (0x37FF5): one step per 300 ms while held
const RIGHT_STEPS := 10             # code (0x3801E): [0x16FFCB] & 2 -> 10 single steps
const ATTR_MIN := 10                # code (0x38CC0)
const ATTR_MAX := 75                # code (0x38C78)
const SKILL_MIN := 5                # code (0x38999)
const SKILL_MAX := 60               # code (0x3883A)
const WOUNDS_MIN := 50              # code (0x38124)
const WOUNDS_MAX := 200             # code (0x3804F)
const GROUP_F := [50, 50, 50, 60, 60, 60, 70, 70, 70, 70, 70, 70]       # code (0x381B7 ...), by pick slot
const PICK_START := [30, 30, 30, 20, 20, 20, 15, 15, 15, 15, 15, 15]    # code (0x386ED / 0x386FF / 0x38708)
const ADV_COST := {"acute_hearing": 200, "absorb": 2500, "rapid": 700, "regen_health": 2000, "regen_sp": 2000,
	"athleticism": 400, "adrenaline": 200, "no_sp_regen": -1000, "no_shield": 300}   # code (0x39D50-0x3A45A)
const ELEMENT_COST := {"resist": 800, "immune": 1600, "low_tol": -800, "crit_weak": -1600}   # code (0x39BCC ...)
const ELEMENT_ROWS := ["resist", "immune", "low_tol", "crit_weak"]
const FORBID_COST := [-400, -800, -600, -400, -1000]   # code (0x3A4CE-0x3A666): bits SB, LB, Blunt, Axe, Missile
const MAGERY := [0x100, 0x180, 0x200, 0x300]           # code (0x3A022 / 0x3A0FA)
const MAGERY_PRICE := [300, 1000, 1800, 2500]          # code: cumulative; steps 700 / 800 / 700
const MAGERY_STEP := [700, 800, 700]
const EXCLUSIVE := {"regen_sp": "no_sp_regen", "no_sp_regen": "regen_sp"}   # code (0x3B0C4 / 0x3B17B)

static var _tables: Dictionary = {}


## build/menus/creation.json (tools/bsre/creation.py); {} when the export is missing.
static func tables() -> Dictionary:
	if _tables.is_empty():
		var t: Variant = Data.read_json(Data.build_dir.path_join("menus/creation.json"))
		_tables = t if t is Dictionary else {}
	return _tables


static func string(key: String) -> String:
	var s: Dictionary = tables().get("strings", {}).get(key, {})
	return str(s.get("text", ""))


## The message for a refusal key ("" for the silent ones). skill_above_attr names the slot's governing attribute.
static func message(key: String, cls := {}, slot := -1) -> String:
	if key == "skill_above_attr" and not cls.is_empty() and slot >= 0:
		var gov := _governing(int(cls["picks"][slot]))
		var names: Array = tables().get("strings", {}).get("attr_names", {}).get("texts", [])
		return string(key) % (str(names[gov]) if gov < names.size() else "")
	return string(key)


## Every cost: trunc(trunc(v x 256 / d) x f / 256) + a (integer division; values are never negative here).
static func fx(v: int, d: int, f: int, a: int) -> int:
	return (v * 256 / d) * f / 256 + a


static func _governing(skill_id: int) -> int:
	var g: Array = Character.skill_tables().get("governing", [])
	return int(g[skill_id]) if skill_id >= 0 and skill_id < g.size() else 0


## NEW CLASS (0x33B6A -> 0x3B273): the record cleared except the identity, POINTS 5000 - 300.
static func new_class(ch: Dictionary) -> Dictionary:
	var attrs := {}
	for a: String in Character.ATTRIBUTES:
		attrs[a] = 50
	var skills := []
	skills.resize(Character.SKILLS.size())
	skills.fill(SKILL_MIN)
	var picks := []
	picks.resize(12)
	picks.fill(-1)
	var adv := Advantages.empty()
	adv["sp_mult"] = MAGERY[0]
	adv["armour_limit"] = 3
	adv["material_limit"] = 10   # +0x1A5 = 9 (Daedric), stored 1-10 as advantages.gd does
	var c := {"class_name": "", "level": 0, "points": START_POINTS - MAGERY_START_PRICE, "wounds": WOUNDS_MIN,
		"attributes": attrs, "skills": skills, "skills_effective": skills.duplicate(), "picks": picks,
		"advantages": adv, "spells": [], "items": []}
	_keep_identity(c, ch)
	return c


static func _keep_identity(c: Dictionary, ch: Dictionary) -> void:
	c["name"] = str(ch.get("name", ""))
	c["sex"] = str(ch.get("sex", "M"))
	c["race"] = int(ch.get("race", 0))
	c["face"] = (ch.get("face", [0, 1, 1]) as Array).duplicate()


## EXISTING class: the record as stored (POINTS from +0x20A) plus the level bonuses it missed (0x373ED); the
## identity typed on the earlier screens is kept (0x339BC saves and restores name, race, sex and face).
static func from_class(rec: Dictionary, ch: Dictionary, play_number: int) -> Dictionary:
	var c := rec.duplicate(true)
	for k: String in ["number", "source", "file"]:
		c.erase(k)
	var attrs := {}
	for a: String in Character.ATTRIBUTES:
		attrs[a] = int(rec.get("attributes", {}).get(a, 50))
	c["attributes"] = attrs
	c["skills"] = (rec.get("skills", []) as Array).map(func(v: Variant) -> int: return int(v))
	c["skills_effective"] = (rec.get("skills_effective", c["skills"]) as Array).map(func(v: Variant) -> int: return int(v))
	c["picks"] = (rec.get("picks", []) as Array).map(func(v: Variant) -> int: return int(v))
	var adv := Advantages.empty()
	for k: String in rec.get("advantages", {}):
		var v: Variant = rec["advantages"][k]
		adv[k] = v if v is bool else int(v)
	c["advantages"] = adv
	c["wounds"] = int(rec.get("wounds", WOUNDS_MIN))
	c["level"] = int(rec.get("level", 1))
	c["points"] = int(rec.get("points", 0)) + missed_level_bonus(int(c["level"]), play_number)
	c["spells"] = (rec.get("spells", []) as Array).duplicate(true)
	if str(rec.get("source", "")) == "install":
		for sp: Variant in c["spells"]:   # a preset's harmful spells start at range
			if sp is Dictionary and (sp as Dictionary).has("id"):
				sp["delivery"] = preload("res://scripts/spells.gd").default_delivery(int(sp["id"]), int(sp.get("delivery", 0)))
	c["items"] = (rec.get("items", []) as Array).duplicate(true)
	_keep_identity(c, ch)
	return c


## 0x373ED: table 0xED524[i] for i = max(class level, 1) .. play number - 1.
static func missed_level_bonus(class_level: int, play_number: int) -> int:
	var t: Array = tables().get("level_bonus", [10000, 600, 800, 1100, 1400, 1600, 1900])
	var s := 0
	for i in range(maxi(class_level, 1), play_number):
		if i < t.size():
			s += int(t[i])
	return s


## 0x38B8A: up to `times` single steps. Raising: below 75 and affordable, else silent. Lowering: above 10 and no
## governed skill at or above the value (message), refund fx(v - 1).
static func step_attribute(cls: Dictionary, key: String, up: bool, times: int) -> String:
	var res := ""
	var idx := Character.ATTRIBUTES.find(key)
	for _i in times:
		var v := int(cls["attributes"][key])
		if up:
			var cost := fx(v, 100, 80, 40)
			if v >= ATTR_MAX:
				res = "cap"
			elif int(cls["points"]) < cost:
				res = "not_enough_silent"
			else:
				cls["attributes"][key] = v + 1
				cls["points"] = int(cls["points"]) - cost
				res = ""
		else:
			if v <= ATTR_MIN:
				res = "cap"
				continue
			for s in Character.SKILLS.size():
				if _governing(s) == idx and int(cls["skills"][s]) >= v:
					return "attr_below_skill"
			cls["attributes"][key] = v - 1
			cls["points"] = int(cls["points"]) + fx(v - 1, 100, 80, 40)
			res = ""
	return res


## 0x387A1 / 0x38909: the skill in pick slot `slot`; F by the slot's group.
static func step_skill(cls: Dictionary, slot: int, up: bool, times: int) -> String:
	var id := int(cls["picks"][slot])
	if id < 0:
		return "unpicked"
	var f: int = GROUP_F[slot]
	for _i in times:
		var v := int(cls["skills"][id])
		if up:
			if v == SKILL_MAX:
				return "cap"
			var gov := int(cls["attributes"][Character.ATTRIBUTES[_governing(id)]])
			if v == gov or (v > gov and not Settings.original_skill_cap()):
				return "skill_above_attr"   # modern: at or above (see pick)
			var cost := fx(v, 100, f, 10)
			if int(cls["points"]) < cost:
				return "not_enough"
			cls["points"] = int(cls["points"]) - cost
			cls["skills"][id] = v + 1
		else:
			if v == SKILL_MIN:
				return "cap"
			cls["points"] = int(cls["points"]) + fx(v - 1, 100, f, 10)
			cls["skills"][id] = v - 1
	return ""


## 0x37FDE / 0x380B6.
static func step_wounds(cls: Dictionary, up: bool, times: int) -> String:
	for _i in times:
		var w := int(cls["wounds"])
		if up:
			if w >= WOUNDS_MAX:
				return "cap"
			var cost := fx(w, 200, 50, 40)
			if int(cls["points"]) < cost:
				return "not_enough"
			cls["wounds"] = w + 1
			cls["points"] = int(cls["points"]) - cost
		else:
			if w <= WOUNDS_MIN:
				return "cap"
			cls["points"] = int(cls["points"]) + fx(w - 1, 200, 50, 40)
			cls["wounds"] = w - 1
	return ""


## The picker's OKAY (0x38618): free. A replaced skill hands its value to the new one and drops to 5 (0x3866A); an
## empty slot starts the skill at 30 / 20 / 15. The pick does no attribute check, so a replaced skill's value (or the
## slot's start) could land above the new skill's governing attribute, and the rise test (0x3885E) only refuses at
## equality, so such a skill went on rising to 60. Modern: a pick is clamped to its governing attribute's base, and a
## rise is refused at or above it.
static func pick(cls: Dictionary, slot: int, skill_id: int) -> void:
	var old := int(cls["picks"][slot])
	if old >= 0:
		cls["skills"][skill_id] = int(cls["skills"][old])
		cls["skills"][old] = SKILL_MIN
	else:
		cls["skills"][skill_id] = PICK_START[slot]
	cls["picks"][slot] = skill_id
	if not Settings.original_skill_cap():
		var gov := int(cls["attributes"][Character.ATTRIBUTES[_governing(skill_id)]])
		cls["skills"][skill_id] = maxi(mini(int(cls["skills"][skill_id]), gov), SKILL_MIN)


## 0x3B8BE: skill ids in order, without table 0xEE5AC (Medical, Lockpicking, Running) and the picks.
static func picker_choices(cls: Dictionary) -> Array[int]:
	var out: Array[int] = []
	var order: Array = tables().get("picker_order", [])
	for v: Variant in order:
		if not (cls["picks"] as Array).has(int(v)):
			out.append(int(v))
	return out


## Pay `cost` (negative = gain). A positive cost needs points >= cost.
static func _pay(cls: Dictionary, cost: int) -> String:
	if cost > 0 and int(cls["points"]) < cost:
		return "not_enough"
	cls["points"] = int(cls["points"]) - cost
	return ""


static func _excluded(adv: Dictionary, row: String, element: int) -> bool:
	for other: String in ELEMENT_ROWS:
		if other != row and int(adv[other]) & (1 << element):
			return true
	return false


## One advantage change. Fields:
##   the ADV_COST flags (value: on/off); "resist"/"immune"/"low_tol"/"crit_weak" (value on/off, `element` = the
##   bit, 0 Magic 1 Fire 2 Cold 3 Shock 4 Poison, names 0xE895D); "forbidden" (value on/off, `element` = bit 0-4);
##   "magery" (value = target index 0-3), "armour_limit" (target 0-3), "material_limit" (target 1-10): these
##   step one notch at a time toward the target and stop at the first refusal.
## A request that is already the state does nothing.
static func set_advantage(cls: Dictionary, field: String, value: Variant, element := -1) -> String:
	var adv: Dictionary = cls["advantages"]
	if ADV_COST.has(field):
		var on := bool(value)
		if bool(adv[field]) == on:
			return ""
		if EXCLUSIVE.has(field) and bool(adv[EXCLUSIVE[field]]):
			return "excluded"
		var r := _pay(cls, int(ADV_COST[field]) if on else -int(ADV_COST[field]))
		if r == "":
			adv[field] = on
		return r
	if ELEMENT_COST.has(field):
		var bit := 1 << element
		var on := bool(value)
		if (int(adv[field]) & bit != 0) == on:
			return ""
		if _excluded(adv, field, element):
			return "excluded"
		var r := _pay(cls, int(ELEMENT_COST[field]) if on else -int(ELEMENT_COST[field]))
		if r == "":
			adv[field] = int(adv[field]) ^ bit
		return r
	if field == "forbidden":
		var bit := 1 << element
		var on := bool(value)
		if (int(adv["forbidden"]) & bit != 0) == on:
			return ""
		var r := _pay(cls, int(FORBID_COST[element]) if on else -int(FORBID_COST[element]))
		if r == "":
			adv["forbidden"] = int(adv["forbidden"]) ^ bit
		return r
	if field == "magery":
		var target := int(value)
		if target < 0 or target >= MAGERY.size():
			return "cap"
		var cur := MAGERY.find(int(adv["sp_mult"]))
		if cur < 0:
			return "cap"   # a value not in the table (a hand-edited file): no price to step from
		while cur != target:
			var nxt := cur + (1 if target > cur else -1)
			var r := _pay(cls, MAGERY_PRICE[nxt] - MAGERY_PRICE[cur])
			if r != "":
				return r
			adv["sp_mult"] = MAGERY[nxt]
			cur = nxt
		return ""
	if field == "armour_limit" or field == "material_limit":
		var table: Array = tables().get("armour_table" if field == "armour_limit" else "material_table", [])
		var base := 0 if field == "armour_limit" else 1   # material_limit is stored 1-10 (+0x1A5 + 1)
		var target := int(value) - base
		if target < 0 or target >= table.size():
			return "cap"
		var cur := int(adv[field]) - base
		if cur < 0 or cur >= table.size():
			return "cap"
		while cur != target:
			var nxt := cur + (1 if target > cur else -1)
			var r := _pay(cls, int(table[nxt]) - int(table[cur]))
			if r != "":
				return r
			adv[field] = nxt + base
			cur = nxt
		return ""
	return "cap"


## DONE (0x3923A, then 0x3B969): negative points, an empty class name, an empty pick, in that order.
static func done_check(cls: Dictionary) -> String:
	if int(cls["points"]) < 0:
		return "neg_points"
	if str(cls.get("class_name", "")) == "":
		return "need_name"
	if (cls["picks"] as Array).has(-1):
		return "twelve_skills"
	return ""



# --- DONE: the class becomes the player (0x37508), and the race bonus (0x3BA58) ---------------------------------

const RACE_EFFECT_NAME := "#"   # code (0xD62C6): the name 0x3BA58 passes to 0x295A0 (flags 0, icon 0)
# code (jump table 0x3BA6E): skill id -> bonus per race (Redguard, Breton, Nord, High Elf, Dark Elf, Wood Elf)
const RACE_BONUS := [
	{15: 10, 14: 10, 19: 10, 17: 5, 18: 5, 20: 5},
	{8: 10, 13: 10, 10: 10, 11: 5, 12: 5, 9: 5},
	{17: 10, 18: 10, 20: 10, 15: 5, 14: 5, 19: 5},
	{15: 10, 14: 10, 13: 5, 11: 5, 12: 5, 9: 5, 19: 5},
	{11: 10, 12: 10, 9: 10, 8: 5, 13: 5, 10: 5},
	{19: 15, 1: 15, 6: 15},
]


## DONE (0x37508): {"stats", "items", "caster"} for the player record play reads.
## - stats: identity, class name, picks, build_points (+0x20A = POINTS left), class_level (+0x29F = play number);
##   attributes and the 21 skills := base (0x28F11); health = max = Wounds; SP current = max = base = trunc(INT base x
##   magery / 256); advantages_own (element masks cleared in original mode: no gameplay code reads the character's own
##   element bytes); class_snapshot (the 0x38-byte copy at +0x1B2,: the class's own advantages as chosen,
##   element bytes kept, and `points`, the POINTS left, which the CharacterMaker's global [0x3F5898] keeps; the class
##   auto-save writes it back in original mode).
## - items: the selected shop entries (MAGIC ITEMS first, then EQUIPMENT, in list order, as 0x21F95 moves them),
##   marked "bought" (object flag 0x10 stays set: only CharacterMaker code clears it, 0x399B6 / 0x39AE4), and the
##   class's own items that weren't bought; nothing worn.
## - caster: the book (the class's spells, element / delivery / impact as stored), no hot keys.
static func finalize(cls: Dictionary, lists: Dictionary, play_number: int) -> Dictionary:
	const Spells := preload("res://scripts/spells.gd")
	const CreationShop := preload("res://scripts/creation_shop.gd")
	var attrs := {}
	for a: String in Character.ATTRIBUTES:
		attrs[a] = int(cls["attributes"][a])
	var skills := {}
	for id in Character.SKILLS.size():
		skills[id] = int(cls["skills"][id])
	var adv: Dictionary = (cls["advantages"] as Dictionary).duplicate()
	if Settings.original_creation_elements():
		for k: String in ELEMENT_ROWS:
			adv[k] = 0
	var sp := int(cls["attributes"]["int"]) * int(adv["sp_mult"]) / 256
	var st := {"name": str(cls.get("name", "")), "sex": str(cls.get("sex", "M")), "race": int(cls.get("race", 0)),
		"face": (cls.get("face", [0, 1, 1]) as Array).duplicate(), "class_name": str(cls.get("class_name", "")),
		"picks": (cls["picks"] as Array).duplicate(), "build_points": int(cls["points"]), "class_level": play_number,
		"player": true, "attributes": attrs, "skills": skills, "wounds": int(cls["wounds"]),
		"wounds_max": int(cls["wounds"]), "spell_points": sp, "spell_points_max": sp, "spell_points_base": sp,
		"advantages_own": adv, "weapon_type": -1, "inventory": [], "spells": [],
		"class_snapshot": {"class_name": str(cls.get("class_name", "")),
			"advantages": (cls["advantages"] as Dictionary).duplicate(), "picks": (cls["picks"] as Array).duplicate(),
			"points": int(cls["points"])}}
	Advantages.write_stats(st, adv)
	var items := []
	for page: String in ["magic", "equipment"]:
		for it: Dictionary in lists.get(page, []):
			if bool(it.get("selected", false)):
				var x := it.duplicate(true)
				x.erase("selected")
				x["bought"] = true
				items.append(x)
	for it: Dictionary in cls.get("items", []):
		if not bool(it.get("bought", false)):
			items.append(CreationShop.from_class_item(it) if not it.has("uid") else it.duplicate(true))
	var book := {}
	for s: Dictionary in cls.get("spells", []):
		var t := Spells.template(int(s["id"]))
		if t.is_empty():
			continue
		var b := t.duplicate(true)
		for k: String in ["element", "delivery", "impact"]:
			if s.has(k):
				b[k] = int(s[k])
		book[int(s["id"])] = b
	var keys := []
	keys.resize(8)
	return {"stats": st, "items": items,
		"caster": {"book": book, "hot_keys": [0, 0, 0, 0, 0, 0, 0, 0], "item_keys": keys}}


## The class auto-save's record (0x3B39C writes the player's object subtree through 0x2FB80; the class file keys):
## - identity, class name (+0x17A, the "%s (%d)" label 0xD6298 formats this field), picks, advantages (the class's own,
##   from class_snapshot when finalize made one, else advantages_own)
## - attributes (+0x40) and skills (+0x7A) at their base: timed spells, worn items' APP bonuses and the race bonus left
##   out (ActiveEffects.base_*); skills_effective = the live values (+0x72 as it stands at the save)
## - wounds = wounds_max (+0x6E, the Wounds the level-end sheet raised)
## - level = class_level (ClassStore.save writes the play number)
## - spells: the book's ids with element / delivery / impact as stored; items: everything carried (worn too; a
##   container's contents follow it, the record has no nesting), each with its "bought" flag (0x10) as carried.
static func class_from_player(stats: Dictionary, inventory: RefCounted, caster: RefCounted) -> Dictionary:
	const ActiveEffects := preload("res://scripts/active_effects.gd")
	var attrs := {}
	for a: String in Character.ATTRIBUTES:
		attrs[a] = ActiveEffects.base_attribute(stats, a)
	var skills := []
	var eff := []
	for id in Character.SKILLS.size():
		skills.append(ActiveEffects.base_skill(stats, id))
		eff.append(int(stats.get("skills", {}).get(id, 0)))
	var snap: Dictionary = stats.get("class_snapshot", {})
	var adv: Dictionary = snap.get("advantages", stats.get("advantages_own", Advantages.empty()))
	var points := int(stats.get("build_points", 0))
	if Settings.original_level_points():
		points = int(snap.get("points", 0))
	var spells := []
	var book: Variant = caster.get("book") if caster != null else null
	if book is Dictionary:
		for id: Variant in book:
			var b: Dictionary = book[id]
			spells.append({"id": int(id), "name": str(b.get("name", "")), "element": int(b.get("element", 0)),
				"delivery": int(b.get("delivery", 0)), "impact": int(b.get("impact", 0))})
	var picks := (stats.get("picks", []) as Array).map(func(v: Variant) -> int: return int(v))
	while picks.size() < 12:
		picks.append(-1)   # a character not made by the CharacterMaker (developer paths): empty picks (0xFF)
	var items := []
	if inventory != null:
		var stack: Array = (inventory.get("items") as Array).duplicate()
		while not stack.is_empty():
			var it: Dictionary = stack.pop_front()
			var x := it.duplicate(true)
			x.erase("contents")
			x["bought"] = bool(it.get("bought", false))
			items.append(x)
			var inner: Array = []
			for c: Variant in it.get("contents", []):
				if c is Dictionary:
					inner.append(c)
			stack = inner + stack
	return {"name": str(stats.get("name", "")), "sex": str(stats.get("sex", "M")), "race": int(stats.get("race", 0)),
		"face": (stats.get("face", [0, 1, 1]) as Array).duplicate(), "class_name": str(stats.get("class_name", "")),
		"level": int(stats.get("class_level", 1)), "points": points, "wounds": int(stats.get("wounds_max", WOUNDS_MIN)),
		"attributes": attrs, "skills": skills, "skills_effective": eff,
		"picks": picks.slice(0, 12), "advantages": adv.duplicate(), "spells": spells, "items": items}


## 0x3BA58 (at game start when not loading a save, 0x12AD3): one permanent effect (duration -1, flags 0) adding the
## race's skill bonuses to the effective skills; the base is untouched, so creation costs and caps never see it. Flags
## 0 keep it off the Dispel Magic list (0x2AC65 lists effects with flags) and away from Cure Poison.
static func apply_race_bonus(stats: Dictionary) -> void:
	const ActiveEffects := preload("res://scripts/active_effects.gd")
	var race := int(stats.get("race", 0))
	if race < 0 or race >= RACE_BONUS.size():
		return
	var efx: RefCounted = ActiveEffects.of(stats)
	efx.add_permanent(RACE_EFFECT_NAME, {}, (RACE_BONUS[race] as Dictionary).duplicate())
	efx.tick(stats, 0)
