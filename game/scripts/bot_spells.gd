extends RefCounted
## Smarter bots: which harmful spell a bot casts, weighed as a person in its place would:
## - damage per spell point first (Vampiric Drain counts its heal too), the bigger hit on a tie
## - not past MAX_CAST_M: the missile flies 9 m/s (spell_projectile.gd), a person closes in first
## - the element by what it saw its own spells do to this enemy (`seen`, filled by `note` from the wound it saw land
##   or not): an element seen doing nothing is changed on the spellbook bar (Spells.cycle_element, as a person
##   does), and an enemy every element did nothing to (absorbed, reflected, resisted) gets no more spells.
## The bot never reads an enemy's resistances, pools or flags.

const Spells := preload("res://scripts/spells.gd")

const MAX_CAST_M := 22.0
const ELEMENTS := 5
const DEAD_RATIO := 0.25          # an element whose hits did under this share of the expected damage "did nothing"
const MIN_TRIES := 2
const UNTRIED := 0.65             # the share an element not seen yet is expected to do (the player's own save, Wil 50)
const PROOF_TRIES := 6            # this many hits on an enemy over two or more elements, all for nothing: spell-proof


## Expected damage of a book copy (Spells.magnitude's mean) on play number `level`.
static func expected_damage(t: Dictionary, level: int) -> float:
	var m: Dictionary = t.get("magnitude", {})
	if int(m.get("min", 0)) == 0:
		return float(t.get("magnitude_value", 0))
	var per := maxi(int(m.get("per_levels", 1)), 1)
	return (float(m["min"]) + float(m["max"])) * 0.5 + float(level / per) * (float(m["min_plus"]) + float(m["max_plus"])) * 0.5


## The harmful At Range spells of a caster's book: [{id, cost, dmg, element, heal}].
static func attacks(caster: RefCounted, _stats: Dictionary) -> Array:
	var out := []
	for id: int in caster.book:
		var t: Dictionary = caster.book[id]
		if int(t.get("delivery", 0)) != Spells.AT_RANGE or not (int(t.get("delivery_rule", 0)) & Spells.RULE_HARMFUL):
			continue
		var dmg := expected_damage(t, int(caster.level_number))
		if dmg <= 0.0:
			continue   # Confusion, Slow: no wound (not weighed as attacks)
		out.append({"id": id, "cost": int(caster.make_spell(id).get("cost", 9999)), "dmg": dmg,
			"element": int(t.get("element", 0)), "heal": id == Spells.VAMPIRIC_DRAIN})
	return out


## What one seen hit of `element` did: `expected` damage, `dealt` the wound seen.
static func note(seen: Dictionary, element: int, expected: float, dealt: int) -> void:
	var e: Array = seen.get_or_add(element, [0, 0.0, 0.0])
	e[0] = int(e[0]) + 1
	e[1] = float(e[1]) + float(dealt)
	e[2] = float(e[2]) + maxf(expected, 1.0)


## The share of the expected damage `element` did on this enemy (UNTRIED when not seen often enough).
static func ratio(seen: Dictionary, element: int) -> float:
	var e: Array = seen.get(element, [0, 0.0, 0.0])
	if int(e[0]) < MIN_TRIES:
		return UNTRIED if int(e[0]) == 0 else maxf(float(e[1]) / float(e[2]), UNTRIED)
	return float(e[1]) / float(e[2])


static func spell_proof(seen: Dictionary) -> bool:
	var tries := 0
	var dealt := 0.0
	for e: Array in seen.values():
		tries += int(e[0])
		dealt += float(e[1])
	return tries >= PROOF_TRIES and seen.size() >= 2 and dealt <= 0.0


## The element to cast: the book's own unless it was seen doing nothing, then the best of the others.
static func element_for(current: int, seen: Dictionary) -> int:
	if ratio(seen, current) >= DEAD_RATIO:
		return current
	var best := current
	var best_r := ratio(seen, current)
	for k in ELEMENTS:
		var e := (current + k) % ELEMENTS
		var r := ratio(seen, e)
		if r > best_r + 0.01:
			best = e
			best_r = r
	return best


## The spell to cast now: {id, element} or {} (melee, a bow, or close in). `reserve`: spell points kept back.
static func choose(list: Array, sp: int, reserve: int, dist_m: float, seen: Dictionary) -> Dictionary:
	if dist_m > MAX_CAST_M or spell_proof(seen):
		return {}
	var best: Dictionary = {}
	var best_v := -INF
	for a: Dictionary in list:
		if int(a["cost"]) > sp - reserve:
			continue
		var el := element_for(int(a["element"]), seen)
		var r := ratio(seen, el)
		if r < DEAD_RATIO:
			continue
		var dmg := float(a["dmg"]) * (1.5 if bool(a.get("heal", false)) else 1.0) * r
		var v := dmg / float(maxi(int(a["cost"]), 1)) + dmg * 0.0001   # per point, the bigger hit on a tie
		if v > best_v:
			best_v = v
			best = {"id": int(a["id"]), "element": el, "cost": int(a["cost"]), "dmg": float(a["dmg"])}
	return best
