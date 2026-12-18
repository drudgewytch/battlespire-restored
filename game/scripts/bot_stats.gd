extends RefCounted
## What kind of blow is landing right now, for the balance harness's damage-by-source counts. The sources set it just
## before their take_damage (player_combat.gd melee / backstab, arrow_projectile.gd arrows, spell_projectile.gd spells
## by school); a victim's hurt handler reads it and clears it. Nothing in play reads it.

const SCHOOLS := ["alteration", "restoration", "destruction", "mysticism", "thaumaturgy", "illusion"]
static var source := ""


static func spell_source(s: Dictionary) -> String:
	var k := int(s.get("school", -1))
	return "spell:" + (SCHOOLS[k] if k >= 0 and k < SCHOOLS.size() else "other")


## The source of the blow being dealt (and clear it): "other" when no source said (a hazard, a creature's own blow).
static func take() -> String:
	var s := source
	source = ""
	return s if s != "" else "other"
