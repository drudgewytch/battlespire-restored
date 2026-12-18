extends RefCounted
## PVP ITEMS (not original): the original deathmatch and flag maps have no placed items (only "stuff" markers that may
## roll a sack or chest) and one or two healing gems, so casters ran dry of spell points and archers of arrows. In a
## deathmatch, team or flag game on one of them the port adds a few of its own:
## - loose items at fixed spots (map knowledge): spell-point and Cure Health potions, arrows, a bow on a high perch
## - on the larger maps a spell-point gem more, a copy of the map's own gem (level_machinery.gd add_spot). The spots
##   are the port's design (game/data/pvp_extras.json, chosen from the walk mesh by the walls, away from spawns,
##   teleports, lifts, doors and flags). Items come back like the level's own (net_shared.gd ITEM RESPAWN); a chest's
##   after CHEST_RESPAWN_MS, rolled again. The host's Settings.original_pvp_items = none. Single player and co-op never
##   have them.

const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const RandomLoot := preload("res://scripts/random_loot.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Settings := preload("res://scripts/settings.gd")
const Spells := preload("res://scripts/spells.gd")

## Dm1-4, Cf1, Cf2, Dm5-7 (LEVELS.TXT rows D and C; Dm5-7 = patch 1.5's loose dmog, dmka, dmzr, converted since 126)
const MAPS := ["L9", "L10", "L11", "DMNN", "DMKK", "DMSC", "DMOG", "DMKA", "DMZR"]
const DATA := "res://data/pvp_extras.json"
const GEM_IDS := 800000            # the added gems' machine ids (above every level object and flat id)
const SP_POTION := 40              # potion kinds (RandomLoot.potion): spell points, Cure Health
const HEAL_POTION := 21
## A chest's item comes back later than a plain one (NetRules.item_respawn_ms: 20 / 30 s) and rolled again: it may be
## something great, so it is worth a detour but not a camp.
const CHEST_RESPAWN_MS := 45000.0
const GREAT_LEVEL := 10            # material rolls for the great items (Items.material_for: Ebony and up are common)
## Every quiver the extras place or roll holds twice as many.
const QUIVER_K := 2
const ORDINARY_MIN := 1            # a chest's ordinary items besides its great one
const ORDINARY_MAX := 3

static var _data: Variant = null


## The extras are on: a deathmatch, team or flag game (NetRules.competitive) on an original map, the host's rule modern.
static func on(settings: Dictionary) -> bool:
	return NetRules.competitive(int(settings.get("type", NetRules.Type.COOP)), str(settings.get("letter", "N"))) \
		and str(settings.get("map", "")).begins_with("orig:") \
		and not bool(settings.get("original_pvp_items", Settings.original_pvp_items()))


## A map's own chests of random rolls are PvP chests in any deathmatch, team or flag game, the map kit's (Blood Pit)
## too, not only on the original maps `on` covers. The host's original_pvp_items = none.
static func chests_on(settings: Dictionary) -> bool:
	return NetRules.competitive(int(settings.get("type", NetRules.Type.COOP)), str(settings.get("letter", "N"))) \
		and not bool(settings.get("original_pvp_items", Settings.original_pvp_items()))


## A map's own chest of random rolls (a map kit container, contents random:<kind>: Blood Pit's LGCHESTs) rolled as a
## PvP chest: one great item and one to three ordinary ones, rolled again as they come back. Returns the holder ids.
static func roll_map_chests(lv: Node, rng: RandomNumberGenerator) -> Array:
	var wi: Node = lv.get("world_items")
	var out := []
	if wi == null:
		return out
	var play := int(lv.play_number())
	for hid: int in wi.holders.keys():
		var h: Dictionary = wi.holders[hid]
		if bool(h.get("random_only", false)) and not bool(h.get("pvp_chest", false)):
			h["items"] = roll_chest(rng, play)
			h["pvp_chest"] = true
			out.append(hid)
	return out


## MAPS this build has converted (a build converted by an older version has no Dm5-7): the tests and the survey walk these.
static func maps_in_build() -> Array:
	return MAPS.filter(func(f: String) -> bool: return FileAccess.file_exists(Data.levels_dir().path_join(f + ".glb")))


static func entry(file: String) -> Dictionary:
	if _data == null:
		var t: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA)) if FileAccess.file_exists(DATA) else null
		_data = t if t is Dictionary else {}
	return (_data as Dictionary).get(file.to_upper(), {})


## The level's extra items and chests into world_items (every machine at load: a client's are replaced by the host's
## item table). Returns the holder ids.
static func add_items(lv: Node, rng: RandomNumberGenerator) -> Array:
	var wi: Node = lv.get("world_items")
	var out := []
	if wi == null:
		return out
	var play := int(lv.play_number())
	for e: Dictionary in entry(str(lv.get("level_name"))).get("items", []):
		var p: Array = e["pos"]
		var at := Vector3(p[0], p[1], p[2])
		var kind := str(e["kind"])
		var id := -1
		if kind == "chest":
			var list := roll_chest(rng, play)
			id = wi.place_extra(at, list, float(e.get("yaw", 0.0)), int(e.get("model", 18)))
			wi.holders[id]["pvp_chest"] = true
		else:
			var it := make(e, rng, play)
			if it.is_empty():
				continue
			id = wi.place_extra(at, [it], float(e.get("yaw", 0.0)))
		out.append(id)
	return out


## A fixed spot's item: {"kind": "potion", "potion": 40} / {"kind": "arrows", "qty": n} / {"kind": "bow", "type": 8}.
static func make(e: Dictionary, rng: RandomNumberGenerator, play: int) -> Dictionary:
	match str(e["kind"]):
		"potion":
			var it := Items.make(RandomLoot.POTION, 0, 0)
			it["potion"] = int(e.get("potion", SP_POTION))
			return it
		"arrows":
			var a := Items.make(Items.ARROWS, Items.roll_material(play, rng), 0)
			a["qty"] = int(e.get("qty", 12)) * QUIVER_K
			return a
		"bow":
			return Items.make(int(e.get("type", 8)), Items.roll_material(play, rng), 0)
	return {}


## The added spell-point gems: copies of the level's own (its model, body and rest time), on every machine at load so
## the machine ids agree for the network's triggers. Returns the ids.
static func add_gems(lv: Node) -> Array:
	var out := []
	var mach: Node = lv.get("machinery")
	if mach == null:
		return out
	var k := 0
	for g: Dictionary in entry(str(lv.get("level_name"))).get("gems", []):
		var p: Array = g["pos"]
		var id := GEM_IDS + k
		k += 1
		if mach.add_spot(id, int(g["from"]), Vector3(p[0], p[1], p[2])):
			out.append(id)
	return out


# --- the chests' roll -------------------------------------------------------------------------------------------------
## One item of a chest (weights of 100): ordinary loot 64, something great 36, a quarter of it (9) for each kind of
## character.
const TABLE := [
	[16, "ordinary", "sp_potion"], [16, "ordinary", "heal_potion"], [14, "ordinary", "arrows"],
	[10, "ordinary", "weapon"], [8, "ordinary", "armour"],
	[3, "melee", "blade"], [2, "melee", "axe"], [2, "melee", "blunt"], [2, "melee", "fighter_armour"],
	[5, "archer", "bow"], [2, "archer", "fine_arrows"], [2, "archer", "archer_armour"],
	[4, "caster", "attack_scroll"], [2, "caster", "travel_scroll"], [1, "caster", "staff"], [2, "caster", "school_clothes"],
	[3, "stealth", "short_blade"], [2, "stealth", "invisibility_scroll"], [2, "stealth", "stealth_clothes"],
	[2, "stealth", "travel_scroll"]]
const FIGHT_SKILLS := [6, 15, 17, 18, 20]       # Dodging, Long Blade, Axe, Blunt Weapon, Critical Strike (character.gd)
const MISSILE_SKILLS := [19]
const SCHOOL_SKILLS := [8, 9, 10, 11, 12, 13]   # Destruction .. Mysticism
const SNEAK_SKILLS := [3, 5, 14]                # Stealth, Backstabbing, Short Blade
const ATTACK_SPELLS := [Spells.CAUSE_DAMAGE, Spells.VAMPIRIC_DRAIN, Spells.CONTINUOUS_DAMAGE, Spells.POISON]
const TRAVEL_SPELLS := [Spells.JUMPING, Spells.SLOW_FALL, Spells.TELEPORT]


## [archetype, label] of a roll of 1..100 (TABLE order).
static func pick(r: int) -> Array:
	var acc := 0
	for row: Array in TABLE:
		acc += int(row[0])
		if r <= acc:
			return [row[1], row[2]]
	return ["ordinary", "sp_potion"]


static func roll_item(rng: RandomNumberGenerator, play: int) -> Dictionary:
	var it := make_label(str(pick(rng.randi_range(1, 100))[1]), rng, play)
	return it if not it.is_empty() else make_label("sp_potion", rng, play)


## A chest's contents, the great item first.
static func roll_chest(rng: RandomNumberGenerator, play: int) -> Array:
	var list := [roll_great(rng, play)]
	for i in rng.randi_range(ORDINARY_MIN, ORDINARY_MAX):
		list.append(roll_ordinary(rng, play))
	return list


## One of TABLE's great rows (the four kinds of character's), by their weights. A roll whose item can't be made here
## (no magic record for it in this build) is tried again; at worst fine arrows.
static func roll_great(rng: RandomNumberGenerator, play: int) -> Dictionary:
	for k in 8:
		var it := make_label(_pick_in(rng, false), rng, play)
		if not it.is_empty() and is_great(it):
			return it
	return make_label("fine_arrows", rng, play)


## One of TABLE's ordinary rows, by their weights.
static func roll_ordinary(rng: RandomNumberGenerator, play: int) -> Dictionary:
	var it := make_label(_pick_in(rng, true), rng, play)
	return it if not it.is_empty() and not is_great(it) else make_label("sp_potion", rng, play)


## A chest's taken item comes back rolled again, of the same grade.
static func respawn_roll(taken: Dictionary, rng: RandomNumberGenerator, play: int) -> Dictionary:
	return roll_great(rng, play) if is_great(taken) else roll_ordinary(rng, play)


## A label from TABLE's ordinary rows (`ordinary`) or its great ones, by their weights.
static func _pick_in(rng: RandomNumberGenerator, ordinary: bool) -> String:
	var rows := TABLE.filter(func(row: Array) -> bool: return (str(row[1]) == "ordinary") == ordinary)
	var total := 0
	for row: Array in rows:
		total += int(row[0])
	var r := rng.randi_range(1, total)
	for row: Array in rows:
		r -= int(row[0])
		if r <= 0:
			return str(row[2])
	return str(rows[-1][2])


## A great item (a magic weapon or piece, fine arrows, a spell scroll), as against the ordinary loot.
static func is_great(it: Dictionary) -> bool:
	return not it.is_empty() and archetype_of(it) != "ordinary"


static func make_label(label: String, rng: RandomNumberGenerator, play: int) -> Dictionary:
	match label:
		"sp_potion", "heal_potion":
			var p := Items.make(RandomLoot.POTION, 0, 0)
			p["potion"] = SP_POTION if label == "sp_potion" else HEAL_POTION
			return p
		"arrows", "fine_arrows":
			var a := Items.make(Items.ARROWS, Items.roll_material(GREAT_LEVEL if label == "fine_arrows" else play, rng), 0)
			a["qty"] = (rng.randi_range(30, 40) if label == "fine_arrows" else rng.randi_range(10, 20)) * QUIVER_K
			return a
		"weapon":
			var w := RandomLoot.weapon(play, rng, true)
			if int(w.get("type", -1)) == Items.ARROWS:
				w["qty"] = int(w.get("qty", 1)) * QUIVER_K
			return w
		"armour":
			return Items.make(rng.randi_range(24, 29), Items.roll_material(play, rng), rng.randi_range(0, 3))
		"blade":
			return _magic_weapon([2, 3, 4], rng)
		"axe":
			return _magic_weapon([5, 6], rng)
		"blunt":
			return _magic_weapon([7], rng)
		"bow":
			return _magic_weapon([8, 9, 10], rng)
		"staff":
			return _magic_weapon([13], rng)
		"short_blade":
			return _magic_weapon([0, 1], rng)
		"fighter_armour":
			return _skill_piece(FIGHT_SKILLS, Items.ARMOUR_SLOTS, rng)
		"archer_armour":
			return _skill_piece(MISSILE_SKILLS, Items.ARMOUR_SLOTS, rng)
		"school_clothes":
			return _skill_piece(SCHOOL_SKILLS, [Items.CLOTHES], rng)
		"stealth_clothes":
			return _skill_piece(SNEAK_SKILLS, [Items.CLOTHES], rng)
		"attack_scroll":
			return _scroll(ATTACK_SPELLS, rng)
		"travel_scroll":
			return _scroll(TRAVEL_SPELLS, rng)
		"invisibility_scroll":
			return _scroll([Spells.INVISIBILITY], rng)
	return {}


## The pool's records that may sit on a weapon (ITEM kind 1, or 2: either) with a Cause Damage use spell of strength
## 4 or more.
static func attack_records() -> Array:
	var out := []
	for rid: int in MagicItems.tables()["pool"]:
		var r := MagicItems.record(rid)
		var sp: Array = r.get("spells", [])
		if int(r.get("kind", -1)) in [1, 2] and sp.size() >= 4 and int(sp[1]) == Spells.CAUSE_DAMAGE and int(sp[3]) >= 4:
			out.append(rid)
	return out


## The pool's records (kind 0 or 2: clothes or either) giving +15 or more to one of `skills`.
static func skill_records(skills: Array) -> Array:
	var out := []
	for rid: int in MagicItems.tables()["pool"]:
		var r := MagicItems.record(rid)
		if not int(r.get("kind", -1)) in [0, 2]:
			continue
		for k: Variant in (r.get("app", {}) as Dictionary):
			if int(k) in skills and int(r["app"][k]) >= 15:
				out.append(rid)
				break
	return out


static func _magic_weapon(types: Array, rng: RandomNumberGenerator) -> Dictionary:
	var recs := attack_records()
	var t := int(types[rng.randi_range(0, types.size() - 1)])
	if recs.is_empty():
		return Items.make(t, Items.roll_material(GREAT_LEVEL, rng), 0)
	return MagicItems.make_on(t, int(recs[rng.randi_range(0, recs.size() - 1)]), GREAT_LEVEL, rng)


static func _skill_piece(skills: Array, types: Array, rng: RandomNumberGenerator) -> Dictionary:
	var recs := skill_records(skills)
	var t := int(types[rng.randi_range(0, types.size() - 1)])
	if recs.is_empty():
		return {}
	return MagicItems.make_on(t, int(recs[rng.randi_range(0, recs.size() - 1)]), GREAT_LEVEL, rng)


static func _scroll(spells: Array, rng: RandomNumberGenerator) -> Dictionary:
	var allowed: Array = RandomLoot.tables().get("scroll_spells", [])
	var list := spells.filter(func(s: int) -> bool: return allowed.is_empty() or allowed.has(s) or allowed.has(float(s)))
	if list.is_empty():
		return {}
	var sc := Items.make(RandomLoot.SCROLL, 0, 0)
	sc["id"] = 10000 + int(list[rng.randi_range(0, list.size() - 1)])
	return sc


## The archetype a rolled item serves ("ordinary" for the common loot), for tests and the report.
static func archetype_of(it: Dictionary) -> String:
	var t := int(it.get("type", -1))
	if t == RandomLoot.SCROLL and int(it.get("id", 0)) >= 10000:
		var s := int(it["id"]) - 10000
		if s in ATTACK_SPELLS:
			return "caster"
		if s == Spells.INVISIBILITY:
			return "stealth"
		return "travel" if s in TRAVEL_SPELLS else "ordinary"
	if not MagicItems.is_magic(it):
		return "archer" if t == Items.ARROWS and int(it.get("qty", 0)) >= 30 * QUIVER_K else "ordinary"
	if t in [8, 9, 10]:
		return "archer"
	if t == 13:
		return "caster"
	if t in [0, 1]:
		return "stealth"
	if t in [2, 3, 4, 5, 6, 7]:
		return "melee"
	for k: Variant in (it["magic"]["app"] as Dictionary):
		if int(k) in MISSILE_SKILLS:
			return "archer"
		if int(k) in SCHOOL_SKILLS:
			return "caster"
		if int(k) in SNEAK_SKILLS:
			return "stealth"
		if int(k) in FIGHT_SKILLS:
			return "melee"
	return "ordinary"
