extends RefCounted
## Random loot as GAME.EXE rolls it (0x53CBA; tables read from the player's GAME.EXE into
## build/items/magic.json "loot"). A row is 17 chances; slot i makes an item when rand(1..100) < chance. On a level
## whose record letter is C or D every chance gains 50, and slots 3-5 and 9-11 another 30 (0x53D10).
##   0-2 clothes (0x520CC); 3-5 a weapon (0x51701: rand(0..14), the Sling re-rolled; arrows instead when rand(0..100)
##   < 16, or < 50 on a C/D level; arrows number rand(4..8) x (level/2 + 1)); 6-8 armour (0x51B81: rand(24..29));
##   9-11 a potion (0x51DC0: rand(0..100) < 30 Cure Health, < 60 spell points, else kind table[rand(0..9)]);
##   12-14 a spell scroll when rand() % 100 < 8 (0x54AE4: 10000 + spell table[rand(0..23)]), else a random MG0 magic
##   item (0x524F6(-1), charges = max = USES); 15-16 a sigil amulet by the level's cumulative table (0x53E16),
##   never in network games.
## Rows 0-7: containers by level number (0x526B1 at "stuff" markers); 8 + creature type: creatures (0x466FE).

const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")

const SLING := 12
const ARROWS := 22
const POTION := 15
const SCROLL := 21
const SIGIL_AMULET := 31
const CREATURE_ROW := 8


static func tables() -> Dictionary:
	return MagicItems.tables().get("loot", {})


static func row(k: int) -> Array:
	var rows: Array = tables().get("rows", [])
	return rows[k] if k >= 0 and k < rows.size() else []


static func roll(chances: Array, level: int, rng: RandomNumberGenerator, level_cd := false, network := false) -> Array:
	var out := []
	for i in chances.size():
		var chance := int(chances[i])
		if level_cd:
			chance += 50
			if (i >= 3 and i <= 5) or (i >= 9 and i <= 11):
				chance += 30
		if rng.randi_range(1, 100) >= chance:
			continue
		var it := make_slot(i, level, rng, level_cd, network)
		if not it.is_empty():
			out.append(it)
	return out


static func make_slot(i: int, level: int, rng: RandomNumberGenerator, level_cd: bool, network: bool) -> Dictionary:
	if i < 3:
		return Items.make(Items.CLOTHES, 0, rng.randi_range(0, 3))
	if i < 6:
		return weapon(level, rng, level_cd)
	if i < 9:
		return Items.make(rng.randi_range(24, 29), Items.roll_material(level, rng), rng.randi_range(0, 3))
	if i < 12:
		return potion(rng)
	if i < 15:
		if rng.randi_range(0, 99) < 8:
			return scroll(rng)
		return MagicItems.make_by_id(-1, level, rng)
	if network:
		return {}
	var lv: Array = tables().get("sigils", [])
	if level < 0 or level >= lv.size() or (lv[level] as Array).is_empty():
		return {}
	var r := rng.randi_range(1, 100)
	var id := 0
	for pr: Array in lv[level]:
		id = int(pr[1])
		if int(pr[0]) >= r:
			break
	var sg := MagicItems.attach(Items.make(SIGIL_AMULET, 0, 0), id)
	sg["id"] = id
	return sg


## 0x51701: a random weapon (the Sling re-rolled) or arrows.
static func weapon(level: int, rng: RandomNumberGenerator, level_cd := false) -> Dictionary:
	var t := SLING
	while t == SLING:
		t = rng.randi_range(0, 14)
	if rng.randi_range(0, 100) < 16:
		t = ARROWS
	if level_cd and rng.randi_range(0, 100) < 50:
		t = ARROWS
	if t == ARROWS:
		return arrows(level, rng)
	return Items.make(t, Items.roll_material(level, rng), 0)


## 0x51701's arrows: rand(4..8) x (level / 2 + 1).
static func arrows(level: int, rng: RandomNumberGenerator) -> Dictionary:
	var it := Items.make(ARROWS, Items.roll_material(level, rng), 0)
	it["qty"] = rng.randi_range(4, 8) * (level / 2 + 1)
	return it


## 0x54AE4: a spell scroll, 10000 + the scroll table's spell (rand(0..23)).
static func scroll(rng: RandomNumberGenerator) -> Dictionary:
	var spells: Array = tables().get("scroll_spells", [])
	var sc := Items.make(SCROLL, 0, 0)
	sc["id"] = 10000 + (int(spells[rng.randi_range(0, spells.size() - 1)]) if not spells.is_empty() else 1)
	return sc


## 0x51DC0: a potion.
static func potion(rng: RandomNumberGenerator) -> Dictionary:
	var kinds: Array = tables().get("potion_kinds", [21])
	var k := int(kinds[rng.randi_range(0, kinds.size() - 1)])
	var r := rng.randi_range(0, 100)
	var it := Items.make(POTION, 0, 0)
	it["potion"] = 21 if r < 30 else (40 if r < 60 else k)
	return it
