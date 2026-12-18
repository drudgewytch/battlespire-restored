## Character and creature records as the combat rules read them.
## Both use one shape, as in the game (creatures share the player's object layout):
##   {"name", "attributes": {str,int,wil,agi,end,per,spd,luck}, "skills": {skill id: value},
##    "wounds", "wounds_max", "attack": [min, max, skill id] (creatures only)}
extends RefCounted

const ActiveEffects := preload("res://scripts/active_effects.gd")

## Skill ids in GAME.EXE order (code: skill slots at +0x72 + 12 x id).
const SKILLS := ["Medical", "Jumping", "Lockpicking", "Stealth", "Swimming", "Backstabbing", "Dodging",
	"Running", "Destruction", "Restoration", "Illusion", "Alteration", "Thaumaturgy", "Mysticism",
	"Short Blade", "Long Blade", "Hand to Hand", "Axe", "Blunt Weapon", "Missile", "Critical Strike"]
const ATTRIBUTES := ["str", "int", "wil", "agi", "end", "per", "spd", "luck"]
const STEALTH := 3
const DODGING := 6
const HAND_TO_HAND := 16
const CRITICAL_STRIKE := 20


## A player character from a JSON sheet (data/character_test.json); skills are keyed by name there.
static func load_file(path: String) -> Dictionary:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var skills := {}
	for id in SKILLS.size():
		skills[id] = int(d.get("skills", {}).get(SKILLS[id], 0))
	var attrs := {}
	for a in ATTRIBUTES:
		attrs[a] = int(d["attributes"][a])
	return {"name": d.get("name", ""), "sex": str(d.get("sex", "M")), "attributes": attrs, "skills": skills, "player": true,
		"wounds": int(d.get("wounds", 0)), "wounds_max": int(d.get("wounds_max", 0)),
		"spell_points": int(d.get("spell_points", 0)), "spell_points_max": int(d.get("spell_points_max", 0)),
		"weapon_type": int(d.get("equipped_weapon_type", -1)), "inventory": d.get("inventory", []),
		"spells": d.get("spells", [])}


## A creature from its table record: attributes in sheet order; one value for every skill
## (code: record +0x48 fills all skill slots); health; attack [min, max, skill id].
static func creature(d: Dictionary) -> Dictionary:
	var attrs := {}
	for i in ATTRIBUTES.size():
		attrs[ATTRIBUTES[i]] = int(d["attributes"][i])
	var skills := {}
	for id in SKILLS.size():
		skills[id] = int(d.get("skill_all", 0))
	var hp := int(d.get("health", 0))
	return {"name": d.get("name", ""), "attributes": attrs, "skills": skills, "player": false,
		"wounds": hp, "wounds_max": hp, "attack": d.get("attack", [0, 0, HAND_TO_HAND])}


static func skill(c: Dictionary, id: int) -> int:
	return int(c["skills"].get(id, 0))


## Weapon type -> skill id (code: weapon type table). Types 11-14 not confirmed.
const WEAPON_SKILL := [14, 14, 15, 15, 15, 17, 17, 18, 19, 19, 19]


## The skill a character defends with: the current weapon's, or Hand to Hand when none is ready;
## a creature uses its attack skill.
static func defence_skill(c: Dictionary) -> int:
	if not c.get("player", false):
		return int(c.get("attack", [0, 0, HAND_TO_HAND])[2])
	var w := int(c.get("weapon_type", -1))
	return WEAPON_SKILL[w] if w >= 0 and w < WEAPON_SKILL.size() else HAND_TO_HAND


## Armour at the struck location. Locations and worn armour arrive with items (3c): 0 for now.
static func armour(_c: Dictionary) -> int:
	return 0



# --- skills improving with use (GAME.EXE 0x1E4FB, 0x1E3DF) ----------------
# The per-skill threshold factors (0xED4E3) and governing attributes (0xE8B39) are read from the player's GAME.EXE
# at conversion time (build/weapons/combat.json "skills"). Primary / Major / Minor play no part in the code; the port
# tilts them mildly (group_threshold).
const XP_CAP := 20000             # code (0x1E551): experience counters clamp at 0..20000
const SKILL_CAP := 95             # code (0x1E48E): no advance at 95 or more
const SKILL_UP_MSG := "%s skill has increased..."   # code (0xD12AB, through 0xE8419); no sound; the export wins (skill_up_message)

static var _skill_tables := {}
static var _skill_loaded := false


## The message for skill k (0x1E3DF): the format the pointer 0xE8419 names (0xD12AB; combat.json "advance_msg") with
## the skill name 0xE34E9[k] (creation.json "skill_names"), both read from the player's GAME.EXE; the constants are
## the fallback when an export is missing.
static func skill_up_message(k: int) -> String:
	var fmt := str(skill_tables().get("advance_msg", ""))
	if not fmt.contains("%s"):
		fmt = SKILL_UP_MSG
	var names := skill_names()
	return fmt % (str(names[k]) if k >= 0 and k < names.size() else "")


static var _skill_names: Array = []


## The skill names 0xE34E9 (build/menus/creation.json, the export), else SKILLS.
static func skill_names() -> Array:
	if _skill_names.is_empty():
		var c: Variant = Data.read_json(Data.build_dir.path_join("menus/creation.json"))
		var t: Variant = c.get("strings", {}).get("skill_names", {}).get("texts", []) if c is Dictionary else []
		_skill_names = t if t is Array and (t as Array).size() == SKILLS.size() else SKILLS.duplicate()
	return _skill_names


static func skill_tables() -> Dictionary:
	if not _skill_loaded:
		_skill_loaded = true
		var c: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
		var t: Variant = c.get("skills", {}) if c is Dictionary else {}
		_skill_tables = t if t is Dictionary else {}
	return _skill_tables


## code (0x1E576): trunc(1 + value x factor x 2 / 5).
static func threshold(value: int, id: int) -> int:
	var f: Array = skill_tables().get("factor", [])
	if id < 0 or id >= f.size():
		return XP_CAP + 1   # tables missing (build not refreshed): never advances
	return int(1.0 + float(value * int(f[id])) * 2.0 / 5.0)


## code (0x1E4FB): n experience to a skill, the player's only (creatures never train), clamped 0..20000.
static func train(stats: Dictionary, id: int, n := 1) -> void:
	if not stats.get("player", false):
		return
	if not stats.has("skill_xp"):
		stats["skill_xp"] = {}
	var xp: Dictionary = stats["skill_xp"]
	xp[id] = clampi(int(xp.get(id, 0)) + n, 0, XP_CAP)


## Bug fix (the manual: primary skills "can be improved most easily"): the experience a skill needs scales mildly by
## its group in the class's picks (slots 0-2 primary, 3-5 major, 6-11 minor; unpicked as minor). The code ignores the
## groups (0x1E3DF); that stays behind the hidden original_skill_groups switch.
const GROUP_XP := [0.85, 1.0, 1.15]   # primary, major, minor: a mild tilt


static func group_threshold(stats: Dictionary, value: int, id: int) -> int:
	var t := threshold(value, id)
	if preload("res://scripts/settings.gd").original_skill_groups() or t > XP_CAP:
		return t
	var slot := (stats.get("picks", []) as Array).find(id)
	var g := 2 if slot < 0 or slot >= 6 else (0 if slot < 3 else 1)
	return maxi(1, roundi(float(t) * float(GROUP_XP[g])))


## code (0x1E3DF, from the main loop): for each skill whose experience reached the threshold of its base value, the
## experience empties; then, below 95 and below the base of its governing attribute (0x5734A), the base rises by 1
## and "%s skill has increased..." is shown. "Base" leaves out timed spell and worn-item bonuses (active_effects.gd).
## Returns the messages.
static func advance(stats: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var xp: Variant = stats.get("skill_xp")
	if not (xp is Dictionary) or (xp as Dictionary).is_empty():
		return out
	var gov: Array = skill_tables().get("governing", [])
	for id: Variant in xp:
		var k := int(id)
		var v := ActiveEffects.base_skill(stats, k)
		if int(xp[id]) < group_threshold(stats, v, k):
			continue
		xp[id] = 0
		if k < gov.size() and v < SKILL_CAP and v < 100 and v < ActiveEffects.base_attribute(stats, ATTRIBUTES[int(gov[k])]):
			stats["skills"][k] = int(stats["skills"].get(k, 0)) + 1
			out.append(skill_up_message(k))
	return out


# --- the backstab (GAME.EXE 0x4241F, its stack argument) -------------------
const BACKSTABBING := 5
const BACKSTAB_CAP := 95          # code (0x42A60)


## code (0x42A3D-0x42A66): (attacker +0x176 - defender +0x176) x 10 + the attacker's effective Backstabbing (+0xAE),
## at most 95. +0x176 is the caster level ("caster_level"): a creature's record +0x6C, the player's 0 in single
## player (spell_caster.gd). No lower bound in the code.
static func backstab_chance(att: Dictionary, def: Dictionary) -> int:
	var c := (int(att.get("caster_level", 0)) - int(def.get("caster_level", 0))) * 10 + skill(att, BACKSTABBING)
	return mini(c, BACKSTAB_CAP)
