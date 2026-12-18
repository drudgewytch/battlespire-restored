extends RefCounted
## Smarter bots: a bot's personality. It changes only how the bot weighs what it does (how keen it is on a fight, the
## range it holds with spells or a bow, how hurt it gets before it runs, how much it wants items and the flag); never
## its character or the rules. Picked per bot at its first spawn, by class fit with a random draw, and shown nowhere in
## play (the harness log's BOTDBG line names it).

const PROFILES := {
	"balanced": {"name": "balanced", "aggression": 1.0, "range_m": 9.0, "retreat_h": 0.25, "item_k": 1.0, "flag_k": 1.0},
	"aggressive": {"name": "aggressive", "aggression": 1.4, "range_m": 6.0, "retreat_h": 0.12, "item_k": 0.7, "flag_k": 0.9},
	"cautious": {"name": "cautious", "aggression": 0.75, "range_m": 11.0, "retreat_h": 0.45, "item_k": 1.4, "flag_k": 0.9},
	"sniper": {"name": "sniper", "aggression": 0.9, "range_m": 14.0, "retreat_h": 0.35, "item_k": 1.0, "flag_k": 0.8},
	"runner": {"name": "runner", "aggression": 0.6, "range_m": 9.0, "retreat_h": 0.3, "item_k": 0.8, "flag_k": 1.6},
}

## Class fit: the profiles a preset class draws from, with weights (any other class: FALLBACK).
const CASTERS := ["Mage", "Sorcerer", "Healer", "Battlemage"]
const ARCHERS := ["Archer", "Ranger"]
const QUICK := ["Acrobat", "Thief", "Burglar", "Nightblade", "Rogue", "Assassin", "Monk"]
const FIGHTERS := ["Warrior", "Knight", "Barbarian", "Spellsword", "Bard"]
const FIT := {
	"caster": {"sniper": 3, "cautious": 3, "balanced": 2, "runner": 1},
	"archer": {"sniper": 4, "cautious": 1, "balanced": 2, "runner": 1},
	"quick": {"runner": 3, "aggressive": 2, "balanced": 2, "cautious": 1},
	"fighter": {"aggressive": 3, "balanced": 3, "runner": 1, "cautious": 1},
}
const FALLBACK := {"balanced": 3, "aggressive": 1, "cautious": 1, "runner": 1, "sniper": 1}


static func fit_of(class_name_: String) -> Dictionary:
	if class_name_ in CASTERS:
		return FIT["caster"]
	if class_name_ in ARCHERS:
		return FIT["archer"]
	if class_name_ in QUICK:
		return FIT["quick"]
	if class_name_ in FIGHTERS:
		return FIT["fighter"]
	return FALLBACK


## A profile name for a bot of this class (a weighted draw by its fit).
static func pick(class_name_: String, rng: RandomNumberGenerator) -> String:
	var fit := fit_of(class_name_)
	var total := 0
	for k: String in fit:
		total += int(fit[k])
	var x := rng.randi_range(1, maxi(total, 1))
	for k: String in fit:
		x -= int(fit[k])
		if x <= 0:
			return k
	return "balanced"


static func get_profile(name: String) -> Dictionary:
	return PROFILES.get(name, PROFILES["balanced"])
