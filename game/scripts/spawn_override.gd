extends RefCounted
## The spawn override (STRU 106 on a monster1 / monster2 flat).
## Loader 0x24A0E keeps {flat id, record}; the spawn pass 0x462B5 looks it up (0x469D8) and applies it
## (0x46738-0x46804). Record (int32): [0] creature type + 1 (0 = "invalid" debug message, no spawn), [1] Spd, [2] Str,
## [3] spell points, [4] health, [5] all 21 skills, [6] AI state, [7] OR'ed into the effect flags (+0x172),
## [8..12] spell ids (1-based, the list ends at the first 0). Each non-zero field replaces the creature table's value.
## Short 28-byte records stop before [7]. A spawn with an override always appears, as the override's creature,
## whatever its talk code (0x463AC-0x4648C).

const MAX_SPELLS := 5


## The record as named fields. `present` false when the spawn has no override; `valid` false for type 0.
static func parse(setting: Variant) -> Dictionary:
	var rec: Array = setting if setting is Array else []
	var at := func(i: int) -> int: return int(rec[i]) if i < rec.size() else 0
	var spells: Array = []
	for i in range(8, 8 + MAX_SPELLS):
		if at.call(i) == 0:
			break   # code (0x4773C): the list ends at the first 0
		spells.append(at.call(i))
	return {"present": not rec.is_empty(), "valid": at.call(0) != 0, "type": at.call(0) - 1,
		"speed": at.call(1), "strength": at.call(2), "spell_points": at.call(3), "health": at.call(4),
		"skill_all": at.call(5), "state": at.call(6), "flags": at.call(7), "spells": spells}


## The creature type a spawn point becomes at level start, or -1 for none: an override's type always (no spawn
## roll; type 0 = none); else a coded spawn's creature always; else the level's chance (`roll(0, 99) < chance`)
## and one of the level's four table entries (`roll(0, 3)`).
static func creature_for(sp: Dictionary, table: Array, chance: int, roll: Callable) -> int:
	var o := parse(sp.get("setting"))
	if o["present"]:
		return int(o["type"]) if o["valid"] else -1
	if sp.get("code") != null:
		return int(sp["creature"]) if sp.get("creature") != null else -1
	if table.size() < 4 or int(roll.call(0, 99)) >= chance:
		return -1
	return int(table[int(roll.call(0, 3))])
