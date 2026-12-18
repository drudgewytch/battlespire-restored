extends RefCounted
## Timed spell effects on the player, as GAME.EXE keeps them: one effect object per spell (type 0x42, made by
## 0x295A0) holding flags, attribute and skill bonuses, damage over time and pool sizes. Every frame (0x28F11)
## the game resets the player's flags and pools to 0 and attributes and skills to their base values, then adds
## each effect back (0x293EF). tick() does the same; bonuses are tracked as applied deltas so changes made to
## the base meanwhile (training) are kept and an ended effect leaves the exact old values.
## Only the player gets these: the handlers ignore timed spells on anyone else (code, 0x27F4C).
##
## An entry: {"name", "id", "icon", "flags", "expires" (ms), "attributes": {key: delta}, "skills": {id: delta}, "dot"
## (health per interval, negative), "dot_last", "dot_interval", "pools": {name: size}} A permanent entry ("permanent":
## true, "expires": -1: duration -1, never expires, 0x453E0) is the race bonus (0x3BA58): tick(), clear() (death,
## Dispel) and remove_flagged() keep it. A level change keeps every effect.

const ATTRIBUTE_FLOOR := 10   # code (0x292A6): attributes never drop below 10

var list: Array = []
var _applied := {"attributes": {}, "skills": {}}


## The effects on an actor record, created on first use (kept in the record under "effects").
static func of(stats: Dictionary) -> RefCounted:
	if not stats.has("effects"):
		stats["effects"] = load("res://scripts/active_effects.gd").new()
	return stats["effects"]


## Start an effect, or renew the one of the same spell (0x295A0 looks for an effect of the same name and ORs the flags
## in; the caller then rewrites the bonuses, so they don't stack). The returned entry is the caller's to fill.
## **Original behaviour (bug fixed in the port):** 0x295A0 means to add the new duration on to the old, but its name
## test (0x2967F) compares with the shared text buffer 0x1111C4, which it never fills, so a re-cast makes a second
## effect instead: a flag effect lasts as the longer of the two, while bonuses (Strength, Haste) add up. Adding
## durations on let a buff be chained up without end. The port renews: the effect lasts until the later of its old end
## and the new cast's (now + duration); bonuses still don't stack. One rule in both modes (the original's double
## bonuses are its bug, the length of a flag effect is the same).
func add(spell: Dictionary, flags: int, now: int) -> Dictionary:
	var dur := int(spell.get("duration_ms", 0))
	for e: Dictionary in list:
		if e["name"] == spell.get("name", ""):
			e["expires"] = maxi(int(e["expires"]), now + dur)
			e["flags"] = int(e["flags"]) | flags
			return e
	var e := {"name": spell.get("name", ""), "id": int(spell.get("id", 0)), "icon": int(spell.get("icon", 0)),
		"flags": flags, "expires": now + dur, "attributes": {}, "skills": {}, "dot": 0, "dot_last": now,
		"dot_interval": 1000, "pools": {}}
	list.append(e)
	return e


## A permanent effect (duration -1): the race bonus.
func add_permanent(name: String, attributes: Dictionary, skills: Dictionary) -> Dictionary:
	var e := {"name": name, "id": 0, "icon": 0, "flags": 0, "expires": -1, "permanent": true, "attributes": attributes,
		"skills": skills, "dot": 0, "dot_last": 0, "dot_interval": 1000, "pools": {}}
	list.append(e)
	return e


## Move every timed entry's times by `by_ms` (the advance: the next level's clock, Player.shift_clock).
func shift(by_ms: int) -> void:
	for e: Dictionary in list:
		if not bool(e.get("permanent", false)):
			e["expires"] = int(e["expires"]) + by_ms
			e["dot_last"] = int(e.get("dot_last", 0)) + by_ms


func remove(entry: Dictionary) -> void:
	for i in list.size():
		if is_same(list[i], entry):
			list.remove_at(i)
			return


## Cure Poison (0x28626): every effect carrying one of these flags goes.
func remove_flagged(mask: int) -> void:
	list = list.filter(func(e: Dictionary) -> bool: return bool(e.get("permanent", false)) or int(e["flags"]) & mask == 0)


## End everything (Dispel all, death, a personal save's record) and take the bonuses off; permanent entries stay.
func clear(stats: Dictionary) -> void:
	list = list.filter(func(e: Dictionary) -> bool: return bool(e.get("permanent", false)))
	tick(stats, 0)


## One frame: drop ended effects (code 0x453E9-0x453F8: once the expiry is below the clock, `jb`), rebuild flags, pools
## and bonuses, and run damage over time (more than an interval since the last tick, 0x29530). Returns the health lost.
## **Original behaviour (bug fixed in the port, bug batch 1):** the expiry is set (0x29643) and tested (0x453F2) on
## [0x16BF9C], the copy of the master clock [0x421FBC] that the 200 Hz timer handler refreshes every 5 ms
## (0x1C770-0x1C77C). The 3D render swaps the master clock for clock mod 100000 (0x3D3A6-0x3D3BC) and restores it after
## (0x3D456-0x3D463), so for up to 5 ms after a frame [0x16BF9C] can hold the reduced value. The port keeps one game
## clock, so an effect runs its full duration. No original mode: the early end is a timing race with no fixed length to
## copy. the instance id of the caster whose Poison or Continuous Damage ticked last (0 = none), so the kill is theirs
## (player.gd _spell_effects).
var last_dot_by := 0


func tick(stats: Dictionary, now: int) -> int:
	list = list.filter(func(e: Dictionary) -> bool: return bool(e.get("permanent", false)) or now <= int(e["expires"]))
	var flags := 0
	var attrs := {}
	var skills := {}
	var pools := {"resistance": 0, "absorption": 0, "reflection": 0}
	var dot := 0
	for e: Dictionary in list:
		flags |= int(e["flags"])
		for k: Variant in e["attributes"]:
			attrs[k] = int(attrs.get(k, 0)) + int(e["attributes"][k])
		for k: Variant in e["skills"]:
			skills[k] = int(skills.get(k, 0)) + int(e["skills"][k])
		for k: Variant in e["pools"]:
			pools[k] = int(pools.get(k, 0)) + int(e["pools"][k])
		if int(e["dot"]) != 0 and now - int(e["dot_last"]) > int(e["dot_interval"]):
			e["dot_last"] = now
			dot += int(e["dot"])
			if int(e.get("dot_by", 0)) != 0:
				last_dot_by = int(e["dot_by"])
	stats["flags"] = flags
	stats["pools"] = pools
	_bonus(stats, "attributes", attrs, ATTRIBUTE_FLOOR)
	_bonus(stats, "skills", skills, -1000000000)   # skills have no floor
	if dot != 0:
		stats["wounds"] = int(stats.get("wounds", 0)) + dot
	if stats.has("wounds_max"):
		stats["wounds"] = mini(int(stats.get("wounds", 0)), int(stats["wounds_max"]))
	return -dot


func _bonus(stats: Dictionary, key: String, delta: Dictionary, floor_value: int) -> void:
	if not stats.has(key):
		stats[key] = {}
	var vals: Dictionary = stats[key]
	var applied: Dictionary = _applied[key]
	var keys := applied.keys()
	for k: Variant in delta:
		if not keys.has(k):
			keys.append(k)
	for k: Variant in keys:
		var base := int(vals.get(k, 0)) - int(applied.get(k, 0))
		var v := base + int(delta.get(k, 0))
		if delta.has(k):
			v = maxi(v, floor_value)
		vals[k] = v
		if v != base:
			applied[k] = v - base
		else:
			applied.erase(k)



## Saved games: the entries with their absolute expiry times (the player's game clock is saved with them, as the
## original saves the clock at SAVEVARS +0x41F) and the applied deltas, so the stats' current values and the deltas
## stay consistent without a second application.
func snapshot() -> Dictionary:
	return {"list": list, "applied": _applied}


func restore(d: Dictionary) -> void:
	list = d.get("list", [])
	var a: Variant = d.get("applied")
	_applied = a if a is Dictionary and a.has("attributes") and a.has("skills") else {"attributes": {}, "skills": {}}


## An attribute without the timed bonuses (the record's base, +0x40.., which 0x28F5E copies over the current value
## every frame before the effects are added back).
static func base_attribute(stats: Dictionary, key: String) -> int:
	var v := int(stats.get("attributes", {}).get(key, 0))
	var fx: Variant = stats.get("effects")
	if fx != null:
		v -= int(fx._applied["attributes"].get(key, 0))
	return v


## A skill without the timed spell bonuses and the worn items' (APP) bonuses: the skill slot's base (+0x7A).
static func base_skill(stats: Dictionary, id: int) -> int:
	var v := int(stats.get("skills", {}).get(id, 0))
	var fx: Variant = stats.get("effects")
	if fx != null:
		v -= int(fx._applied["skills"].get(id, 0))
	return v - int(stats.get("app_applied", {}).get(id, 0))
