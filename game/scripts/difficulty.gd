extends RefCounted
## DIFFICULTY (complaints list: "combat harder than other series games"). GAME.EXE has no difficulty at all, so NORMAL
## is the original and changes nothing. Single player, and modern co-op at the host's choice (level); other network
## games keep the original rules for every player. EASY: creatures' blows and spells on the player x0.5, the player's
## on creatures x1.5; HARD: x1.5 and x0.75. Rounded, at least 1 for a blow that did damage. Damage from the level
## (lava, falls, traps: no creature behind it) isn't scaled.

const Settings := preload("res://scripts/settings.gd")
const SpellCaster := preload("res://scripts/spell_caster.gd")
const NetRules := preload("res://scripts/net_rules.gd")

const TAKEN := {"easy": 0.5, "normal": 1.0, "hard": 1.5}
const DEALT := {"easy": 1.5, "normal": 1.0, "hard": 0.75}


## A modern co-op game plays at the host's DIFFICULTY, for everyone (net.settings "difficulty", multi_front.gd);
## deathmatch, team and flag games and original co-op stay NORMAL.
static func level() -> String:
	if not SpellCaster.network_game:
		return Settings.difficulty()
	var net: Node = (Engine.get_main_loop() as SceneTree).root.get_node_or_null("Net") if Engine.get_main_loop() is SceneTree else null
	if net == null or not (net.get("settings") is Dictionary):
		return "normal"
	var st: Dictionary = net.settings
	if int(st.get("type", -1)) != NetRules.Type.COOP or bool(st.get("original_coop", true)):
		return "normal"
	var d := str(st.get("difficulty", "normal"))
	return d if TAKEN.has(d) else "normal"


static func applies() -> bool:
	return level() != "normal"


static func _scale(n: int, f: float) -> int:
	if n <= 0 or is_equal_approx(f, 1.0):
		return n
	return maxi(1, roundi(n * f))


## Damage a creature does to the player.
static func taken(n: int) -> int:
	return _scale(n, float(TAKEN[level()])) if applies() else n


## Damage the player does to a creature.
static func dealt(n: int) -> int:
	return _scale(n, float(DEALT[level()])) if applies() else n


## True for a creature (monster.gd), false for a player or nothing.
static func is_creature(n: Node) -> bool:
	return n != null and is_instance_valid(n) and n.get("creature") is Dictionary and n.get("ai") != null


## True for a player body (player.gd).
static func is_player(n: Node) -> bool:
	return n != null and is_instance_valid(n) and n.has_method("toggle_fullscreen")
