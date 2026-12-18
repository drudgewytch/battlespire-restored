extends RefCounted
## Per-level creature specials (GAME.EXE, code). Keyed on the play
## number and the spawn's own talk code (STRU 108), like level_scripts.gd's tables:
## - spawn (0x465DD-0x466A2): on play 5 creature type 10 gets the spell-reflection flag (+0x173 bit 0x80) with a
##   pool of 1,000,000; talk code "MA2" (any play) sets +0x242 = 1; else on play 5 talk code "DS2" sets +0x242 = 2,
##   the same reflection, and the level remembers that creature ([0x16C238], the rope's, level_scripts.gd).
##   Codes compare case-insensitively (0x870A9).
## - AI (0x44123): +0x242 == 2 runs only the decide handler (monster_ai.gd).

const Spells := preload("res://scripts/spells.gd")

const PLAY := 5
const REFLECTING_TYPE := 10
const POOL := 1000000
const KILL := 1000000
const KILLER_CODE := "MA2"
const ROPE_CODE := "DS2"
const WEAPON_TYPE := 14
const WEAPON_ID := 0x1398

static var _flow: Variant = null


## build/levels/level_flow.json (bsre.flow), {} without it.
static func flow() -> Dictionary:
	if _flow == null:
		var j: Variant = Data.read_json(Data.levels_dir().path_join("level_flow.json"))
		_flow = j if j is Dictionary else {}
	return _flow


## At spawn. `code` is the spawn's own talk code ("" for none). True when this is the rope's creature.
static func apply_spawn(m: Node, play: int, code: String) -> bool:
	var st: Dictionary = m.stats
	if play == PLAY and m.creature_type() == REFLECTING_TYPE:
		_reflect(st)
	var c := code.to_upper().left(3)   # code (0x4661B / 0x46656): the first 3 characters
	if c == KILLER_CODE:
		m.special = 1
	elif play == PLAY and c == ROPE_CODE:
		m.special = 2
		_reflect(st)
		return true
	return false


static func _reflect(st: Dictionary) -> void:
	st["flags"] = int(st.get("flags", 0)) | Spells.F_REFLECTION
	Spells._pools(st)["reflection"] = POOL


## A blow (damage `dmg` after armour) on `target` by an attacker whose ready weapon item is `weapon` (null bare-handed
## or a creature). Returns the damage the type 10 rule leaves.
static func player_blow(play: int, target: Node, weapon: Variant, dmg: int) -> int:
	if not type_rule_applies(play, target):
		return dmg
	var w: Dictionary = weapon if weapon is Dictionary else {}
	return KILL if int(w.get("type", -1)) == WEAPON_TYPE and int(w.get("id", -1)) == WEAPON_ID else 0


static func type_rule_applies(play: int, target: Node) -> bool:
	return play == PLAY and target.has_method("creature_type") and target.creature_type() == REFLECTING_TYPE


## A blow by `attacker` (damage `dmg`): +0x242 == 1 makes it 1,000,000 while the talk flag is 0. `flags` is the
## session's talk_flags.gd.
static func attacker_blow(attacker: Node, flags: RefCounted, dmg: int) -> int:
	if int(attacker.get("special") if attacker.get("special") != null else 0) != 1 or flags == null:
		return dmg
	var name := str(flow().get("armor_flag", ""))
	if name == "" or int(flags.get_flag(name, -1)) != 0:
		return dmg
	return KILL
