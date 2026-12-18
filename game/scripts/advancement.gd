extends RefCounted
## The level-end advance: the character sheet in advance mode, as pure rules. A session is a Dictionary {pool,
## attr_open, rows, player?}; the stats are changed in place. GAME.EXE, code unless marked:
## - 0x268A1 (level end): nothing in multiplayer ([0x3EF358] == 1) or from play number 7 up ([0xDA43A] >= 7,
##   jge 0x26C69, which also skips the class save 0x391D6 and the rest of the advance). Otherwise 0x558DC is called
##   with the bonus 0xED524[play] (0x2697F), then play + 1 (7 -> 8), then the class save 0x391D6 -> 0x3B39C.
## - 0x558DC (open, bonus != 0 sets the mode flag 0x3FC1EE): pool [0x3FBE90] = +0x20A + bonus (0x5592E); Wounds
##   +0x6E := trunc(+0x6E x 0x133 / 256), +0x6A and +0x66 := it (0x5595C); SP current +0x60 := max +0x62 (0x5599B);
##   the 8 base attributes (+0x40, 0x20 bytes) copied to 0x3FB2A4 (0x559B6).
## - 0x55E04 (rows): the picks +0x1A6 in slot order (0xFF skipped) with F 0x32 / 0x3C / 0x46 by slot (0x55EAA-
##   0x55EC8), then skills 0..0x14 in id order that are neither in table 0xEE5AC (3 ids) nor picked, F 0x50
##   (0x55FE5). Each row stores the **effective** value +0x72 (0x3FBD90), the id and F.
## - 0x562D0 (attribute click; up or down by the mouse y [0xEC0C0] against the button's middle): x10 with [0x16FFCB] &
##   2. Up: base < 100 and pool >= fx(v,100,0x32,0x28) (0x56453) -> +1, current := base, pool - cost; a refused raise
##   jumps 0x5637E -> 0x563C1, the lower branch. Down: base > the opening value, else nothing; 0x573A8 (a governed
##   skill with base >= the value) refuses with 0xE8B8D and ends the loop; else -1, pool + fx(v-1,...).
## - 0x57238 (skill up): stop at base >= 100; 0x5734A (base < the governing attribute's base) else the 0xD6A29
##   message; cost fx(v,100,F,10), else 0xE8975; pool - cost, base + 1.
## - 0x57184 (skill down): stops only when base == the stored effective value; refund fx(v-1,100,F,10). The port also
##   stops at base 0 in both modes (the original's record byte wraps below it).
## - 0x55D5E (inside the sheet's redraw, advance mode only, so after every click): SP base +0x64 := trunc(INT +0x44
##   x +0x19A / 256), max +0x62 and current +0x60 := it.
## - 0x55ADC (close): +0x20A := pool.
## "Base" is ActiveEffects.base_skill / base_attribute (timed spells, worn APP bonuses and the race bonus left out).

const CharacterMaker := preload("res://scripts/character_maker.gd")
const Character := preload("res://scripts/character.gd")
const ActiveEffects := preload("res://scripts/active_effects.gd")
const Advantages := preload("res://scripts/advantages.gd")
const Settings := preload("res://scripts/settings.gd")

const EXCLUDED := [0, 2, 7]   # code (table 0xEE5AC): Medical, Lockpicking, Running
const GROUP_F := [50, 50, 50, 60, 60, 60, 70, 70, 70, 70, 70, 70]   # code (0x55EAA-0x55EC8), by pick slot
const OTHER_F := 80          # code (0x55FE5)
const WOUNDS_NUM := 307      # code (0x5595C): 0x133 / 256
const CAP := 100             # code (0x5636C attributes, 0x57292 skills)
const LAST_SHEET_PLAY := 6   # code (0x268BF): nothing from play 7 up


## 0xED524[play] for plays 1-6 (creation.json "level_bonus"), else 0 (0x268A1).
static func bonus(play: int) -> int:
	if play < 1 or play > LAST_SHEET_PLAY:
		return 0
	var t: Array = CharacterMaker.tables().get("level_bonus", [10000, 600, 800, 1100, 1400, 1600, 1900])
	return int(t[play]) if play < t.size() else 0


## The level end opens the sheet (0x268A1): single player, plays 1-6.
static func wants_sheet(play: int, network: bool) -> bool:
	return not network and bonus(play) != 0


## 0x558DC with bonus != 0. Changes the stats (Wounds rise, refills) and returns the session.
static func open(stats: Dictionary, play: int) -> Dictionary:
	var wm := int(stats.get("wounds_max", 0)) * WOUNDS_NUM / 256
	stats["wounds_max"] = wm
	stats["wounds"] = wm
	stats["spell_points"] = int(stats.get("spell_points_max", 0))
	return session(stats, bonus(play))


## The session 0x558DC keeps in both modes, without the advance-only changes (the Wounds rise and the refills): pool =
## the build points + the bonus (0 in normal mode, 0x5592E), the base attributes at opening (0x559B6) and the rows
## (0x55E04, which runs in both modes). The character sheet's normal mode opens with this.
static func session(stats: Dictionary, extra := 0) -> Dictionary:
	var attr_open := {}
	for a: String in Character.ATTRIBUTES:
		attr_open[a] = ActiveEffects.base_attribute(stats, a)
	return {"pool": int(stats.get("build_points", 0)) + extra, "attr_open": attr_open, "rows": build_rows(stats)}


## 0x55E04: the picks in slot order (F by slot), then the other skills in id order but the 3 excluded ids (F 80).
static func build_rows(stats: Dictionary) -> Array:
	var rows := []
	var picks: Array = stats.get("picks", [])
	for i in mini(picks.size(), GROUP_F.size()):
		var id := int(picks[i])
		if id >= 0 and id < Character.SKILLS.size():
			rows.append(_row(stats, id, GROUP_F[i]))
	for id in Character.SKILLS.size():
		if id in EXCLUDED or picks.has(id):
			continue
		rows.append(_row(stats, id, OTHER_F))
	return rows


## open_base: the fixed floor; open_value: the effective value the original stores (0x3FBD90).
static func _row(stats: Dictionary, id: int, f: int) -> Dictionary:
	return {"skill": id, "f": f, "open_base": ActiveEffects.base_skill(stats, id),
		"open_value": int(stats.get("skills", {}).get(id, 0))}


static func _governing(id: int) -> String:
	var g: Array = Character.skill_tables().get("governing", [])
	return Character.ATTRIBUTES[int(g[id])] if id < g.size() else Character.ATTRIBUTES[0]


static func _attr_cost(v: int) -> int:
	return CharacterMaker.fx(v, 100, 50, 40)   # code (0x56453)


## A base change keeps the timed / race deltas on top (active_effects.gd tracks them as applied deltas).
static func _add_attribute(stats: Dictionary, key: String, d: int) -> void:
	stats["attributes"][key] = int(stats["attributes"][key]) + d


static func _add_skill(stats: Dictionary, id: int, d: int) -> void:
	stats["skills"][id] = int(stats["skills"].get(id, 0)) + d


## 0x562D0: up to `times` single steps; "" or the refusal's string key ("attr_below_skill"; the rest are silent).
static func step_attribute(s: Dictionary, stats: Dictionary, key: String, up: bool, times: int) -> String:
	var original := Settings.original_advance_steps()
	for _i in times:
		var v := ActiveEffects.base_attribute(stats, key)
		if up:
			var cost := _attr_cost(v)
			if v < CAP and int(s["pool"]) >= cost:
				_add_attribute(stats, key, 1)
				s["pool"] = int(s["pool"]) - cost
				recompute_sp(stats, s.get("player"))
				continue
			if not original:
				return ""   # a refused raise does nothing
			# original: the raise path falls into the lower branch (0x5637E -> 0x563C1) and the loop goes on
		if v <= int(s["attr_open"][key]):
			if original:
				continue   # 0x563DE: nothing, and the loop goes on
			return ""
		var idx := Character.ATTRIBUTES.find(key)
		var g: Array = Character.skill_tables().get("governing", [])
		for id in Character.SKILLS.size():
			if id < g.size() and int(g[id]) == idx and ActiveEffects.base_skill(stats, id) >= v:
				return "attr_below_skill"   # 0x573A8 -> 0xE8B8D, ends the loop
		_add_attribute(stats, key, -1)
		s["pool"] = int(s["pool"]) + _attr_cost(v - 1)
		recompute_sp(stats, s.get("player"))
	return ""


## 0x57238 (up) / 0x57184 (down) on list row `row`.
static func step_skill(s: Dictionary, stats: Dictionary, row: int, up: bool, times: int) -> String:
	var r: Dictionary = s["rows"][row]
	var id := int(r["skill"])
	var f := int(r["f"])
	for _i in times:
		var v := ActiveEffects.base_skill(stats, id)
		if up:
			if v >= CAP:
				return ""
			if v >= ActiveEffects.base_attribute(stats, _governing(id)):
				return "skill_above_attr"
			var cost := CharacterMaker.fx(v, 100, f, 10)
			if int(s["pool"]) < cost:
				return "not_enough"
			s["pool"] = int(s["pool"]) - cost
			_add_skill(stats, id, 1)
		else:
			if v <= 0:
				# port, both modes: a base never goes below 0. The original's down loop (0x57184) stops only on an
				# exact match with the stored effective value (0x571DA), so a boosted skill at 0 goes on lowering
				# (10 points per right click) and its record byte wraps
				return ""
			if Settings.original_advance_steps():
				if v == int(r["open_value"]):   # 0x571DA: only an exact match stops it (original)
					return ""
			elif v <= int(r["open_base"]):
				return ""
			s["pool"] = int(s["pool"]) + CharacterMaker.fx(v - 1, 100, f, 10)
			_add_skill(stats, id, -1)
	return ""


## 0x55D5E: SP base = max = current = trunc(INT base x own multiplier / 256); then, with the player given, its
## worn-item scaling (player._rebuild_worn) is re-applied from the new base, and current := that max (0x55D5E reads the
## live multiplier +0x19A, so the current value equals the scaled max there).
static func recompute_sp(stats: Dictionary, player: Variant = null) -> void:
	var sp := ActiveEffects.base_attribute(stats, "int") * int(Advantages.own(stats).get("sp_mult", 0x100)) / 256
	stats["spell_points_base"] = sp
	stats["spell_points_max"] = sp
	stats["spell_points"] = sp
	stats["sp_scaled"] = false
	if player is Object and is_instance_valid(player) and (player as Object).has_method("_rebuild_worn"):
		(player as Object).call("_rebuild_worn")
		stats["spell_points"] = int(stats.get("spell_points_max", 0))


## 0x55ADC: the pool left goes back to the build points. With Settings.original_level_points() the class save later
## overwrites it with the stale creation value, as the original does.
static func close(s: Dictionary, stats: Dictionary) -> void:
	stats["build_points"] = int(s["pool"])
