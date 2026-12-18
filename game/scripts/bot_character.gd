extends RefCounted
## A bot's character, made the way a person makes a network character, within the host's points (MULT07):
## - a random preset class from the install (ClassStore, source "install", with a class name)
## - at or above 5000 points: the class as stored (a 5000-point class), its missed level bonuses and the surplus spent
##   with CharacterMaker's own steps
## - below 5000: a new class with the game's points (NetRules.new_class_points), the preset's picks, its bought items
##   while the points last (CreationShop costs), its spells while they last, the rest spent with the steps
## - a random race, sex and face (Portrait.randomize), a neutral name (bot_names.gd);
## then CharacterMaker.finalize and the race bonus, as app.start_network_game does for a person.

const CharacterMaker := preload("res://scripts/character_maker.gd")
const ClassStore := preload("res://scripts/class_store.gd")
const CreationShop := preload("res://scripts/creation_shop.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Portrait := preload("res://scripts/portrait.gd")
const Character := preload("res://scripts/character.gd")
const Items := preload("res://scripts/items.gd")
const BotNames := preload("res://scripts/bot_names.gd")
const PRESET_POINTS := 5000


## The preset classes a bot may take: [{number, class_name}].
static func presets() -> Array:
	var out := []
	for e: Dictionary in ClassStore.entries():
		if str(e.get("source", "")) != "install":
			continue
		var rec := ClassStore.load_class(int(e["number"]))
		if str(rec.get("class_name", "")) != "" and int(rec.get("level", 1)) <= 1:
			out.append({"number": int(e["number"]), "class_name": str(rec["class_name"])})
	return out


## {profile: lobby record fields, carry: {stats, items, caster}, class_name}. `want_class` "" = random; `want_sex`
## "F" / "M" (BotRoster.sex_for: the room's figures half and half), "" = random.
static func make(rng: RandomNumberGenerator, budget: int, play: int, taken_names: Array = [], want_class := "", race_bonus := true,
		want_sex := "") -> Dictionary:
	var roll := rng.randf()   # drawn either way: the rest of a seeded draw stays as it was
	var sex := want_sex if want_sex in ["F", "M"] else ("F" if roll < 0.5 else "M")
	var race := rng.randi_range(0, 5)
	var ch := {"name": BotNames.make(rng, taken_names), "sex": sex, "race": race, "face": Portrait.randomize(sex, race, rng)}
	var list := presets()
	var rec := {}
	if want_class != "":
		for p: Dictionary in list:
			if str(p["class_name"]).to_lower() == want_class.to_lower():
				rec = ClassStore.load_class(int(p["number"]))
	if rec.is_empty() and not list.is_empty():
		rec = ClassStore.load_class(int(list[rng.randi_range(0, list.size() - 1)]["number"]))
	var cls := build_class(rec, ch, budget, play)
	var lists: Dictionary = cls["_lists"]
	cls.erase("_lists")
	var carry := CharacterMaker.finalize(cls, lists, play)
	if race_bonus:   # app.start_network_game adds it for the host's own player
		CharacterMaker.apply_race_bonus(carry["stats"])
		carry["new_game"] = true
	return {"profile": {"name": ch["name"], "sex": sex, "race": race, "face": ch["face"]}, "carry": carry,
		"class_name": str(rec.get("class_name", "")), "points_left": int(cls["points"])}


## The class record within `budget` (its "_lists" the shop lists for finalize).
static func build_class(rec: Dictionary, ch: Dictionary, budget: int, play: int) -> Dictionary:
	var lists := {"equipment": [], "magic": []}
	var cls: Dictionary
	if rec.is_empty():
		cls = CharacterMaker.new_class(ch)
		cls["points"] = NetRules.new_class_points(budget, play)
	elif budget >= PRESET_POINTS:
		cls = CharacterMaker.from_class(rec, ch, play)
		cls["points"] = int(cls["points"]) + budget - PRESET_POINTS
		CreationShop.merge_bought(cls, lists)
	else:
		cls = CharacterMaker.new_class(ch)
		cls["points"] = NetRules.new_class_points(budget, play)
		cls["tier"] = NetRules.tier_of(budget)
		cls["class_name"] = str(rec.get("class_name", ""))
		var picks: Array = rec.get("picks", [])
		for slot in mini(picks.size(), 12):
			if int(picks[slot]) >= 0:
				CharacterMaker.pick(cls, slot, int(picks[slot]))
		var src := rec.duplicate(true)
		CreationShop.merge_bought(src, lists)
		# weapons first, then armour, then the rest, each while the points last
		for page: String in ["equipment", "magic"]:
			var l: Array = lists[page]
			l.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _buy_rank(a) < _buy_rank(b))
			for it: Dictionary in l:
				var c := CreationShop.cost_of(page, it)
				if int(cls["points"]) >= c + 200:
					cls["points"] = int(cls["points"]) - c
				else:
					it["selected"] = false
		for s: Dictionary in rec.get("spells", []):
			if int(cls["points"]) > CreationShop.spell_bp(int(s["id"])) + 300:
				CreationShop.add_spell(cls, int(s["id"]))
	spend(cls)
	cls["_lists"] = lists
	return cls


static func _buy_rank(it: Dictionary) -> int:
	if Items.is_weapon(it):
		return 0
	if int(it.get("type", -1)) == Items.ARROWS:
		return 1
	if int(it.get("type", -1)) in Items.ARMOUR_SLOTS:
		return 2
	return 3


## Spend what is left with the creation sheet's own steps: the picked skills by their group (first picks most), their
## governing attributes when a skill reaches its attribute, and Wounds now and then, until nothing more can be paid.
static func spend(cls: Dictionary) -> void:
	var weights := [4, 4, 4, 2, 2, 2, 1, 1, 1, 1, 1, 1]
	for rnd in 400:
		var paid := false
		for slot in 12:
			for k in weights[slot]:
				if int(cls["picks"][slot]) < 0:
					break
				var r := CharacterMaker.step_skill(cls, slot, true, 1)
				if r == "":
					paid = true
				elif r == "skill_above_attr":
					var id := int(cls["picks"][slot])
					var key: String = Character.ATTRIBUTES[CharacterMaker._governing(id)]
					if CharacterMaker.step_attribute(cls, key, true, 1) == "":
						paid = true
				else:
					break
		if rnd % 3 == 0 and CharacterMaker.step_wounds(cls, true, 1) == "":
			paid = true
		if rnd % 4 == 0:
			for key: String in ["str", "end", "agi", "spd"]:
				if CharacterMaker.step_attribute(cls, key, true, 1) == "":
					paid = true
		if not paid:
			return
