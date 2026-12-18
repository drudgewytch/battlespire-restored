extends RefCounted
## Spells by GAME.EXE's rules: formulas, cost, the element save, the checks before an effect, and each effect's
## handler. Pure logic on plain dictionaries so it can be tested; the world (projectiles, dialogs, summons, traps,
## monster AI) is reached through the requests apply() returns. Addresses are GAME.EXE linear addresses; numbers are
## code unless marked assumed.
##
## A spell is a template from build/spells/spells.json (tools/bsre/spells.py) copied by prepare(), which fills
## "caster", "duration_ms" and "magnitude_value" as the game does when it casts (0x28A1E). Actor records are
## character.gd dictionaries, plus these keys when present: "player": bool; "wounds"/"wounds_max";
## "spell_points"/"spell_points_max"; "attributes"; "skills"; "flags": the active-effect flags (rebuilt every tick by
## active_effects.gd, as 0x28F11 does); "pools": {"resistance", "absorption", "reflection"} (likewise rebuilt every
## tick); "shield": the Shield spell's damage soak (player +0x16E); "confused_until": ms; "rapid_healing",
## "absorb_advantage": advantages (player +0x196, +0x195; character creation); "element_immune", "element_weak",
## "element_low_tolerance", "element_resistant": element bit masks (ELEMENT_MASK bits; code reads them at actor +0x17A
## +0x19, +0x26, +0x25, +0x18).

const Character := preload("res://scripts/character.gd")
const ActiveEffects := preload("res://scripts/active_effects.gd")

# Spell ids, template order (handler = id - 1: code 0x28026, jump table 0x27FAA)
const MONSTER_SUMMONING := 1
const DETECT_SPELL := 2
const DETECT_ENEMY := 3
const DETECT_INVISIBILITY := 4
const INVISIBILITY := 5
const SHADOW := 6
const CHAMELEON := 7
const SLOW_FALL := 8
const CONTINUOUS_DAMAGE := 9
const POISON := 10
const CONFUSION := 11
const VAMPIRIC_DRAIN := 12
const DELAYED_DAMAGE := 13
const DISPEL_MAGIC := 14
const SPELL_REFLECTION := 15
const SPELL_RESISTANCE := 16
const SPELL_ABSORPTION := 17
const CAUSE_DAMAGE := 18
const FIRE_SHIELD := 19
const CURE_POISON := 20
const CURE_HEALTH := 21
const JUMPING := 22
const RUNNING := 23
const ETHEREALNESS := 24
const TELEPORT := 25
const SHIELD := 26
const RESISTANCE := 27
const SLOW := 28
const HASTE := 29
const STRENGTH := 30
const DISPEL_SIGIL := 31

# Active-effect flags (player +0x172; code: the values each handler passes to 0x295A0)
const F_DETECT_SPELL := 0x4
const F_DETECT_ENEMY := 0x8
const F_DETECT_INVISIBILITY := 0x10
const F_INVISIBILITY := 0x20
const F_SHADOW := 0x40
const F_CHAMELEON := 0x80
const F_SLOW_FALL := 0x100
const F_CONTINUOUS_DAMAGE := 0x200
const F_POISON := 0x400
const F_REFLECTION := 0x8000
const F_RESISTANCE_POOL := 0x10000
const F_ABSORPTION := 0x20000
const F_FIRE_SHIELD := 0x80000
const F_JUMPING := 0x400000
const F_RUNNING := 0x800000
const F_ETHEREAL := 0x1000000
const FLAG_SPELLS := {DETECT_SPELL: F_DETECT_SPELL, DETECT_ENEMY: F_DETECT_ENEMY,
	DETECT_INVISIBILITY: F_DETECT_INVISIBILITY, INVISIBILITY: F_INVISIBILITY, SHADOW: F_SHADOW,
	CHAMELEON: F_CHAMELEON, SLOW_FALL: F_SLOW_FALL, FIRE_SHIELD: F_FIRE_SHIELD}

# Elements, deliveries, impact types (template +0x4D, +0x4E, +0x6B)
const FIRE := 0
const ICE := 1
const POISON_ELEMENT := 2
const ELECTRICITY := 3
const MAGICKA := 4
const CASTER := 0
const TOUCH := 1
const AT_RANGE := 2
const AREA_AROUND := 3
const AREA_AT_RANGE := 4
const IMPACT_ANY := 0
const IMPACT_ORGANIC := 1
const IMPACT_ORGANIC_DROP := 2

const SCHOOL_SKILLS := [11, 9, 8, 13, 12, 10]       # code (0xDA60A): A R D M T I -> skill ids
const DELIVERY_PERCENT := [80, 90, 100, 110, 120]   # code (0xED6A5), by delivery
const MIN_COST := 5                                 # code (0x29806)
const DURATION_UNIT_MS := 5000                      # code (0x28A69)
const ELEMENT_MASK := [2, 4, 0x10, 8, 1]            # code (0xED681): an element's bit in the actor's masks
const SAVE_CHANCE_OTHERS := 30                      # code (0x2AAD3)
## The protective spells and their flag and pool (a creature's own wards: monster.gd ward).
const WARDS := {15: [F_REFLECTION, "reflection"], 16: [F_RESISTANCE_POOL, "resistance"], 17: [F_ABSORPTION, "absorption"]}
const POOL_SCALE := 10                              # code (0x28537): pools hold mag x 10
const DOT_DIVISOR := 5                              # code (0x2827C): -mag/5 health per tick
const DOT_INTERVAL_MS := 1000                       # code (0x282B5)
const MONSTER_CONFUSED_STATE := 14                  # code (0x283D9)
const MONSTER_CONFUSED_LEAD_MS := 3000              # code (0x283CA): its timer is set 3 s short
const TRAP_TRIGGER_RANGE := 120                     # code (0x5B702, report): another actor this close springs it
const AREA_RADIUS := 192                            # code (0x27904): area spells
const HIT_RANGE := 150                              # code (0x2B502): a projectile hits an actor this close
# The handlers' messages to the player (code: shown through 0x1D211 when the target is the player)
const CONFUSED_MSG := "You are confused..."                                 # code (0x283AE, 0xE8BD5)
const HEALED_MSG := "You healed %d. You now have %d out of %d."             # code (0x286DD, 0xE8AAD)
const TRAP_MSG := "You set up a delayed damage spell trap here."            # code (0x284EE, 0xD5A48)
const FLAG_ETHEREAL_MSG := "You cannot turn ethereal while carrying the flag."   # code (0x28795, 0xD5A75)

# precheck() results (code 0x27DAC returns these numbers)
const APPLY := 0
const STOPPED := 1
const REFLECTED := 2

static var _tables: Dictionary = {}


static func tables() -> Dictionary:
	if _tables.is_empty():
		var t: Variant = Data.read_json(Data.build_dir.path_join("spells/spells.json"))
		_tables = t if t is Dictionary else {"templates": [], "creatures": []}
		_spell_defaults(_tables.get("templates", []))
	return _tables


## Not original: a spell's default symbol and element where the data's didn't fit it. Fire Shield shows the flame
## (SYMB19; the data's 18 is the icicles); Poison the skull (SYMB10; the data's 9 is a gold swirl) and is of the poison
## element (the data's 0 made it a fire spell against creatures' resistances).
const SPELL_DEFAULTS := {FIRE_SHIELD: {"name": "Fire Shield", "icon": 19}, POISON: {"name": "Poison", "icon": 10, "element": POISON_ELEMENT}}


static func _spell_defaults(ts: Array) -> void:
	for id: int in SPELL_DEFAULTS:
		var want: Dictionary = SPELL_DEFAULTS[id]
		var t: Variant = ts[id - 1] if ts.size() >= id else null
		if not (t is Dictionary) or str((t as Dictionary).get("name", "")) != str(want["name"]):
			continue
		for k: String in want:
			if k != "name":
				(t as Dictionary)[k] = want[k]


static func templates() -> Array:
	return tables().get("templates", [])


static func template(id: int) -> Dictionary:
	var ts := templates()
	return ts[id - 1] if id >= 1 and id <= ts.size() else {}


## rand(lo, hi) inclusive, as the game's helper (0x1D8A3). Tests pass their own.
static func _roll(lo: int, hi: int) -> int:
	return randi_range(lo, hi)


static func is_player(a: Variant) -> bool:
	return a is Dictionary and bool(a.get("player", false))


# --- formulas (0x28A1E) -----------------------------------------------------------------------------------

## (base + caster level / per x plus) x 5000 ms. A base of 0 leaves the value as it is (0 in a template).
static func duration_ms(t: Dictionary, caster_level: int) -> int:
	var d: Dictionary = t["duration"]
	if int(d["base"]) == 0:
		return int(t.get("duration_ms", 0))
	var per := maxi(int(d["per_levels"]), 1)   # guard: the game would fault on 0; no template has it
	return (int(d["base"]) + caster_level / per * int(d["plus"])) * DURATION_UNIT_MS


## rand(min..max) + level number / per x rand(minPlus..maxPlus); the plus roll is made first. Min 0 = none.
## The level number is the level being played (0xDA43A, L1 = 1), not the caster's level.
static func magnitude(t: Dictionary, level_number: int, roll: Callable = _roll) -> int:
	var m: Dictionary = t["magnitude"]
	if int(m["min"]) == 0:
		return int(t.get("magnitude_value", 0))
	var per := maxi(int(m["per_levels"]), 1)
	var plus: int = level_number / per * int(roll.call(int(m["min_plus"]), int(m["max_plus"])))
	return int(roll.call(int(m["min"]), int(m["max"]))) + plus


## A cast copy of a template: caster, duration and magnitude filled. caster_level: the player's +0x176 (0 in
## single player: never set there) or a creature's record +0x6C (report).
static func prepare(t: Dictionary, caster: Variant, caster_level: int, level_number: int,
		roll: Callable = _roll) -> Dictionary:
	var s := t.duplicate(true)
	s["caster"] = caster
	s["duration_ms"] = duration_ms(t, caster_level)
	s["magnitude_value"] = magnitude(t, level_number, roll)
	return s


# --- cost (0x29791) ---------------------------------------------------------------------------------------

static func school_skill(t: Dictionary) -> int:
	return SCHOOL_SKILLS[int(t["school"])]


## max(5, base x (110 - school skill) / 100 x delivery% / 100), each division truncating.
static func cost(t: Dictionary, skill_value: int) -> int:
	var c := int(t["base_cost"]) * (110 - skill_value) / 100
	c = c * int(DELIVERY_PERCENT[int(t["delivery"])]) / 100
	return maxi(c, MIN_COST)


static func cost_for(t: Dictionary, caster: Dictionary) -> int:
	return cost(t, Character.skill(caster, school_skill(t)))


# --- element save (0x2AA5D) -------------------------------------------------------------------------------

static func resist_flag(element: int) -> int:
	return 1 << (27 + element)   # code (0xED686, 0x28811): the Resistance spell's flag per element


static func _mask(a: Dictionary, key: String, element: int) -> bool:
	return int(a.get(key, 0)) & int(ELEMENT_MASK[element]) != 0


## The save chance: player (Wil - 50) / 2 + 40, anyone else 30; halved for low tolerance, x1.5 for increased
## resistance, plus a modifier (0 from the damage code), clamped 5-95.
static func save_chance(element: int, target: Dictionary, modifier: int = 0) -> int:
	var chance := SAVE_CHANCE_OTHERS
	if is_player(target):
		chance = (int(target["attributes"]["wil"]) - 50) / 2 + 40
	if _mask(target, "element_low_tolerance", element):
		chance >>= 1
	if _mask(target, "element_resistant", element):
		chance += chance >> 1
	return clampi(chance + modifier, 5, 95)


## Percent of the damage that lands. An active Resistance or an immunity: 0; a critical weakness: 100.
## Roll 1-100: above the chance full, below chance - 20 none, between 5 x (chance - roll).
static func save_percent(element: int, target: Dictionary, roll: int, modifier: int = 0) -> int:
	if int(target.get("flags", 0)) & resist_flag(element):
		return 0
	if _mask(target, "element_immune", element):
		return 0
	if _mask(target, "element_weak", element):
		return 100
	var chance := save_chance(element, target, modifier)
	if roll > chance:
		return 100
	if chance - 20 > roll:
		return 0
	return 5 * (chance - roll)


## Spell damage as the damage routine (0x42E2F) takes it: the element save, then the wounds. Returns the damage
## dealt. The world passes its own hurt callable (ctx "hurt") to add death, blood and AI reactions.
static func hurt(target: Dictionary, amount: int, element: int, roll: Callable = _roll) -> int:
	if amount <= 0:
		return 0
	amount = amount * save_percent(element, target, int(roll.call(1, 100))) / 100
	if amount <= 0:
		return 0
	target["wounds"] = int(target.get("wounds", 0)) - amount
	return amount


# --- before an effect (0x27DAC) ---------------------------------------------------------------------------

static func _pools(a: Dictionary) -> Dictionary:
	if not a.has("pools"):
		a["pools"] = {"resistance": 0, "absorption": 0, "reflection": 0}
	return a["pools"]


## An ethereal player is immune to spells (0x278D7).
static func can_affect(target: Dictionary, _spell: Dictionary) -> bool:
	return not (is_player(target) and int(target.get("flags", 0)) & F_ETHEREAL)


## The resistance pool negates, the absorption pool (or the advantage, on a roll at or under Wil) turns the
## spell into spell points, the reflection pool turns it back (the target becomes its caster and "reflected"
## is set for the projectile to reverse). Each pool pays the spell's cost. The caster's own spell is never
## absorbed or reflected. Quirks kept: absorbing past the maximum still pays the pool but lets the spell land;
## the advantage never pays the pool.
static func precheck(target: Dictionary, spell: Dictionary, roll: Callable = _roll) -> int:
	var flags := int(target.get("flags", 0))
	var pools := _pools(target)
	var c := int(spell.get("cost", 0))
	var own := is_same(spell.get("caster"), target)
	if flags & F_RESISTANCE_POOL and c <= int(pools["resistance"]):
		pools["resistance"] = int(pools["resistance"]) - c
		return STOPPED
	var adv := bool(target.get("absorb_advantage", false))
	if (flags & F_ABSORPTION or adv) and not own:
		var absorb := adv and int(roll.call(1, 100)) <= int(target["attributes"]["wil"])
		if absorb or c <= int(pools["absorption"]):
			if not adv:
				pools["absorption"] = int(pools["absorption"]) - c
			var sp := int(target.get("spell_points", 0))
			if sp + c <= int(target.get("spell_points_max", 0)):
				target["spell_points"] = sp + c
				return STOPPED
			return APPLY
	if flags & F_REFLECTION and c <= int(pools["reflection"]) and not own:
		pools["reflection"] = int(pools["reflection"]) - c
		spell["caster"] = target
		spell["reflected"] = true
		return REFLECTED
	return APPLY


# --- effects (0x27F4C, jump table 0x27FAA) ----------------------------------------------------------------

## Apply a prepared spell to a target. ctx: {"now": ms, "roll": Callable(lo, hi), "player": the player's record
## (Vampiric Drain, Shield and the rapid-healing check always use the player's), "hurt": optional
## Callable(target, amount, element) -> dealt, "carrying_flag": bool}. Returns {"id", and what happened:
## "damage", "healed", "refused", "message" (for the player's message line), or "request" for the world: "summon", "confuse_monster", "trap",
## "dispel_menu", "teleport_dialog", "dispel_sigil"}.
static func apply(spell: Dictionary, target: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var id := int(spell["id"])
	var mag := int(spell.get("magnitude_value", 0))
	var dur := int(spell.get("duration_ms", 0))
	var element := int(spell.get("element", 0))
	var now := int(ctx.get("now", 0))
	var roll: Callable = ctx.get("roll", _roll)
	var player: Dictionary = ctx.get("player", target if is_player(target) else {})
	var on_player := is_player(target)
	var out := {"id": id}
	match id:
		MONSTER_SUMMONING:
			# one of the level's four creatures (0xE80A1), on the caster's team, gone after the duration
			out["request"] = "summon"
			out["duration_ms"] = dur
			out["by_player"] = is_player(spell.get("caster"))
		DETECT_SPELL, DETECT_ENEMY, DETECT_INVISIBILITY, INVISIBILITY, SHADOW, CHAMELEON, SLOW_FALL, FIRE_SHIELD:
			if on_player:
				_timed(spell, target, FLAG_SPELLS[id], now)   # a re-cast renews (ActiveEffects.add):
				# Fire Shield too (the 12-08 PvP cap of 2 casts' worth only limited the old adding on)
		CONTINUOUS_DAMAGE, POISON:
			if on_player:
				var e := _timed(spell, target, F_CONTINUOUS_DAMAGE if id == CONTINUOUS_DAMAGE else F_POISON, now)
				e["dot"] = -(mag / DOT_DIVISOR)
				e["dot_last"] = now
				e["dot_interval"] = DOT_INTERVAL_MS
				e["dot_by"] = int(ctx.get("by_id", 0))   # the caster gets the kill (player.gd)
			elif bool(ctx.get("lasting", false)):
				out["request"] = "lasting_damage"
				out["damage"] = lasting_total(id, mag, save_percent(POISON_ELEMENT if id == POISON else element, target, int(roll.call(1, 100))))
			else:
				out["damage"] = _hurt(ctx, target, mag, element, roll)
		CONFUSION:
			if on_player:
				target["confused_until"] = now + dur
				out["message"] = CONFUSED_MSG
			else:
				out["request"] = "confuse_monster"
				out["ai_state"] = MONSTER_CONFUSED_STATE
				out["until"] = now + dur - MONSTER_CONFUSED_LEAD_MS
		VAMPIRIC_DRAIN:
			var attr := drain_attribute(spell, ctx)
			if attr != "":
				out.merge(_drain_attribute(target, player, attr, mag, element, now, roll))
				return out
			# quirk kept: it heals the player, whoever cast it, then hurts the target
			if not player.is_empty():
				out["healed"] = _heal(player, mag)
			out["damage"] = _hurt(ctx, target, mag, element, roll)
		DELAYED_DAMAGE:
			# a trap at the target's feet; it goes off as an area around itself (0x28491 sets delivery 3)
			var trap := spell.duplicate()
			trap["delivery"] = AREA_AROUND
			out["request"] = "trap"
			out["spell"] = trap
			out["trigger_range"] = TRAP_TRIGGER_RANGE
			if on_player:
				out["message"] = TRAP_MSG
		DISPEL_MAGIC:
			out["request"] = "dispel_menu"   # 0x2AD30: pick an active effect or a nearby trap to remove
		SPELL_REFLECTION, SPELL_RESISTANCE, SPELL_ABSORPTION:
			if on_player:
				var flag: int = {SPELL_REFLECTION: F_REFLECTION, SPELL_RESISTANCE: F_RESISTANCE_POOL,
					SPELL_ABSORPTION: F_ABSORPTION}[id]
				var pool: String = {SPELL_REFLECTION: "reflection", SPELL_RESISTANCE: "resistance",
					SPELL_ABSORPTION: "absorption"}[id]
				_timed(spell, target, flag, now)["pools"] = {pool: mag * POOL_SCALE}
		CAUSE_DAMAGE:
			out["damage"] = _hurt(ctx, target, mag, element, roll)
		CURE_POISON:
			if on_player:
				ActiveEffects.of(target).remove_flagged(F_POISON)   # Continuous Damage stays
		CURE_HEALTH:
			# the player's advantage, whoever the target; from another player, the healer's or the patient's own (once)
			if bool(player.get("rapid_healing", false)) or on_player and bool(target.get("rapid_healing", false)):
				mag *= 2
			out["healed"] = _heal(target, mag)
			if on_player:   # the magnitude (doubled or not), then the wounds now and their maximum
				out["message"] = HEALED_MSG % [mag, int(target.get("wounds", 0)), int(target.get("wounds_max", 0))]
		JUMPING, RUNNING:
			if on_player:
				var skill_id := 1 if id == JUMPING else 7   # code: effect +0xA4 / +0xEC = skill slots 1 / 7
				_timed(spell, target, F_JUMPING if id == JUMPING else F_RUNNING, now)["skills"] = {skill_id: mag}
		ETHEREALNESS:
			if on_player:
				if bool(ctx.get("carrying_flag", false)):
					out["refused"] = true
					out["message"] = FLAG_ETHEREAL_MSG
				else:
					_timed(spell, target, F_ETHEREAL, now)
			else:
				out["request"] = "teleport_dialog"   # quirk kept: the original's switch falls into Teleport
		TELEPORT:
			out["request"] = "teleport_dialog"   # 0x2B1FC: drop an anchor or return to it
		SHIELD:
			# cast on another player (Touch, At range): theirs, not the caster's
			var holder: Dictionary = target if on_player or player.is_empty() else player
			var was := int(holder.get("shield", 0))
			var cap := int(ctx.get("shield_cap", 0))
			holder["shield"] = was + mag if cap <= 0 else mini(was + mag, maxi(was, cap * mag))
		RESISTANCE:
			if on_player:
				_timed(spell, target, resist_flag(element), now)
		SLOW, HASTE, STRENGTH:
			if on_player:
				var attr := "str" if id == STRENGTH else "spd"   # code: effect +0x20 / +0x68 = attributes 0 / 6
				_timed(spell, target, 0, now)["attributes"] = {attr: -mag if id == SLOW else mag}
			elif id == SLOW and bool(ctx.get("lasting", false)):
				out["request"] = "lasting_slow"
				out["amount"] = mag
				out["duration_ms"] = dur
		DISPEL_SIGIL:
			out["request"] = "dispel_sigil"
	return out


# --- Vampiric Drain on an attribute ----------------------------------------------------------------------------
## The manual says the caster drains Wounds or Attribute Points from a target and transfers them to him or herself,
## gaining up to his or her normal maximum; GAME.EXE's handler (0x28026 table, entry 12) drains Wounds only. The book's
## copy of the spell carries "drain": "" (Wounds, the default) or an attribute key, chosen on the spellbook bar
## (spellbook_bar.gd, the Dur. box: the spell has no duration). Cost unchanged. In a deathmatch, team or flag game (ctx
## "pvp", spell_projectile.gd) it drains Wounds as before.
## - the points: the magnitude after the element save, never taking the target below ATTRIBUTE_FLOOR (10)
## - the target: a player loses them as a timed effect (as Slow takes Speed), back after DRAIN_ATTRIBUTE_MS; a creature
##   (no timed effects in the code, 0x27F4C) keeps the loss, as it keeps its wounds
## - the caster (the player, as for Wounds): up to the points taken, never above the attribute's normal value (its
##   base with the race bonus, no spell effects); a timed effect that ends with the earliest spell loss it made up.
const DRAIN_ATTRIBUTE_MS := 30000   # assumed: the template has no duration; Slow's at level 1 is 30 s
const DRAIN_CHOICES := ["", "str", "int", "wil", "agi", "end", "per", "spd", "luck"]   # "" = Wounds


## The attribute a cast drains ("" = Wounds).
static func drain_attribute(spell: Dictionary, ctx: Dictionary = {}) -> String:
	var a := str(spell.get("drain", ""))
	if int(spell.get("id", 0)) != VAMPIRIC_DRAIN or not (a in Character.ATTRIBUTES) or bool(ctx.get("pvp", false)) \
			or preload("res://scripts/settings.gd").original_vampiric_drain():
		return ""
	return a


## The spellbook bar's choice: on Vampiric Drain, not in original mode.
static func drain_choice_open(s: Dictionary) -> bool:
	return int(s.get("id", 0)) == VAMPIRIC_DRAIN and not preload("res://scripts/settings.gd").original_vampiric_drain()


## Step the book copy's choice (Wounds, then the eight attributes); `step` -1 goes back one.
static func cycle_drain(s: Dictionary, step := 1) -> String:
	var i := maxi(DRAIN_CHOICES.find(str(s.get("drain", ""))), 0)
	s["drain"] = DRAIN_CHOICES[posmod(i + signi(step if step != 0 else 1), DRAIN_CHOICES.size())]
	return str(s["drain"])


## An attribute's normal value: without the timed spell effects (the base with the permanent race bonus).
static func normal_attribute(a: Dictionary, key: String) -> int:
	var v := ActiveEffects.base_attribute(a, key)
	var fx: Variant = a.get("effects")
	if fx != null:
		for e: Dictionary in fx.list:
			if bool(e.get("permanent", false)):
				v += int(e["attributes"].get(key, 0))
	return v


static func _drain_attribute(target: Dictionary, player: Dictionary, attr: String, mag: int, element: int, now: int,
		roll: Callable) -> Dictionary:
	var amount := mag * save_percent(element, target, int(roll.call(1, 100))) / 100
	var attrs: Dictionary = target.get("attributes", {})
	var cur := int(attrs.get(attr, 0))
	var taken := clampi(amount, 0, maxi(cur - ActiveEffects.ATTRIBUTE_FLOOR, 0))
	var gain := 0
	if taken > 0:
		if is_player(target):
			_drain_entry(target, attr, -taken, now + DRAIN_ATTRIBUTE_MS)
		else:
			attrs[attr] = cur - taken
	if taken > 0 and not player.is_empty():
		var have := int(player.get("attributes", {}).get(attr, 0))
		gain = clampi(normal_attribute(player, attr) - have, 0, taken)
		if gain > 0:
			_drain_entry(player, attr, gain, _loss_ends(player, attr, now))
	return {"drained": taken, "gained": gain, "drain": attr}


## A timed entry holding one attribute change (its own entry, so it never renews another's time).
static func _drain_entry(a: Dictionary, attr: String, delta: int, expires: int) -> void:
	var e: Dictionary = ActiveEffects.of(a).add_permanent(template(VAMPIRIC_DRAIN).get("name", "Vampiric Drain"), {attr: delta}, {})
	e.erase("permanent")
	e["id"] = VAMPIRIC_DRAIN
	e["icon"] = int(template(VAMPIRIC_DRAIN).get("icon", 0))
	e["expires"] = expires


## When the earliest timed loss of `attr` on `a` ends (what a gain makes up for); a fallback of the drain's own length.
static func _loss_ends(a: Dictionary, attr: String, now: int) -> int:
	var at := now + DRAIN_ATTRIBUTE_MS
	var fx: Variant = a.get("effects")
	if fx != null:
		var first := -1
		for e: Dictionary in fx.list:
			if not bool(e.get("permanent", false)) and int(e["attributes"].get(attr, 0)) < 0:
				first = int(e["expires"]) if first < 0 else mini(first, int(e["expires"]))
		if first >= 0:
			at = first
	return at


## Not original (the manual: "periodic damage until it expires or the target dies"): a player's Continuous Damage, Poison and
## Slow last on a creature (monster.gd spell_damage_over_time, spell_slow; ctx "lasting", spell_projectile.gd). GAME.EXE
## gives creatures one hit of the magnitude and no Slow (0x27F4C); original effects mode keeps that.
## id: [seconds, total damage as a percent of the magnitude]. The numbers are the port's.
const LASTING := {CONTINUOUS_DAMAGE: [5, 250], POISON: [15, 300]}


static func lasting_total(id: int, mag: int, percent: int) -> int:
	return mag * int(LASTING[id][1]) / 100 * percent / 100


static func _timed(spell: Dictionary, target: Dictionary, flags: int, now: int) -> Dictionary:
	return ActiveEffects.of(target).add(spell, flags, now)


static func _heal(a: Dictionary, amount: int) -> int:
	var before := int(a.get("wounds", 0))
	a["wounds"] = mini(before + amount, int(a.get("wounds_max", before + amount)))
	return int(a["wounds"]) - before


static func _hurt(ctx: Dictionary, target: Dictionary, amount: int, element: int, roll: Callable) -> int:
	if ctx.has("hurt"):
		return int((ctx["hurt"] as Callable).call(target, amount, element))
	return hurt(target, amount, element, roll)


# --- helpers for the world --------------------------------------------------------------------------------

## The Shield spell's soak against a weapon hit (0x42621): a smaller hit is taken whole, a bigger one uses
## the shield up. Returns the damage left.
static func shield_absorb(a: Dictionary, damage: int) -> int:
	var s := int(a.get("shield", 0))
	if s == 0:
		return damage
	if s > damage:
		a["shield"] = s - damage
		return 0
	a["shield"] = 0
	return damage - s


## Damage a Fire Shield sends back to the attacker (0x4384E): half the hit, nothing under 2.
static func fire_shield_return(target: Dictionary, damage: int) -> int:
	if not int(target.get("flags", 0)) & F_FIRE_SHIELD:
		return 0
	var back := damage >> 1
	return back if back >= 2 else 0


## Monster Summoning's creature: one of the level's four (0xE80A1 + level x 4 + rand(0..3)).
static func summon_creature(level_row: Array, roll: Callable = _roll) -> int:
	return int(level_row[int(roll.call(0, 3))])


# --- the spellbook bar's edits (SPMENU hotspot handlers) ------------------------------------- Each changes the
# book's copy in place and returns the new value. The cost follows (cost_for reads the copy).

const ICON_COUNT := 27        # code (0x29A73): SYMB00-26
const RULE_FIXED := 0         # template +0x21: 0 the delivery can't change, bit 0 harmful (never caster only)
const RULE_HARMFUL := 1


## The icon (0x29A36): the byte goes up by one, then mod 27. Port: `step` -1 (a right click) goes back one.
static func cycle_icon(s: Dictionary, step := 1) -> int:
	if step < 0:
		s["icon"] = posmod(int(s.get("icon", 0)) - 1, ICON_COUNT)
	else:
		s["icon"] = ((int(s.get("icon", 0)) + 1) & 0xFF) % ICON_COUNT
	return int(s["icon"])


## The delivery (0x29A8C): unchanged for rule 0; else (d + 1) mod 5, and a harmful spell that lands on caster
## only goes on to touch.
static func cycle_delivery(s: Dictionary, step := 1) -> int:
	var rule := int(s.get("delivery_rule", RULE_FIXED))
	if rule == RULE_FIXED:
		return int(s["delivery"])
	var d := posmod(int(s["delivery"]) + signi(step if step != 0 else 1), 5)   # -1 steps back the same way
	if rule & RULE_HARMFUL and d == CASTER:
		d = TOUCH if step >= 0 else 4
	s["delivery"] = d
	return d


## "By default, offensive spells should be set to single target range." A harmful spell (rule bit 0) that a new
## character or a purchase would get on touch (the templates' and the preset classes' delivery) starts at range
## instead; the spellbook bar still cycles it. Settings.original_combat_feel = the stored delivery.
static func default_delivery(id: int, delivery: int) -> int:
	if preload("res://scripts/settings.gd").original_combat_feel() or delivery != TOUCH:
		return delivery
	return AT_RANGE if int(template(id).get("delivery_rule", RULE_FIXED)) & RULE_HARMFUL else delivery


## The element (0x29B07): mod 5.
static func cycle_element(s: Dictionary, step := 1) -> int:
	s["element"] = posmod(int(s.get("element", 0)) + signi(step if step != 0 else 1), 5)
	return int(s["element"])


## The Det. field (0x29B85): Any, Organic, Organic Drop.
static func cycle_impact(s: Dictionary, step := 1) -> int:
	s["impact"] = posmod(int(s.get("impact", 0)) + signi(step if step != 0 else 1), 3)
	return int(s["impact"])



# --- the effects' consumers -----------------------------------------------------------------------------------------

const SIGHT := 1024                  # code: a monster's line of sight reaches 1024 units (monster_ai.gd)
const RUNNING_SKILL := 7             # code: the effect's skill block adds to Running
const RUNNING_DEFAULT := 50          # assumed: the Running template's magnitude is 0, so its bonus would be 0
const RUNNING_CAP := 2.0             # at most twice the speed
const SLOW_FALL_CAP := 60.0          # code (0x3FBC2): units/s
const SLOW_FALL_MSG := "Slowfalling active."   # code (0xE82ED)
static var viewer_flags := 0         # the local player's effect flags, for the renderers (Detect Spell, Detect
                                     # Invisibility); set by player.gd every frame
static var original_effects_override: Variant = null   # tests: true/false instead of the setting


static func original_effects() -> bool:
	if original_effects_override != null:
		return bool(original_effects_override)
	return bool(game_rules.get("original_spell_effects", load("res://scripts/settings.gd").original_spell_effects()))


## The stealth rules of a network game are the host's as it was created, for everyone and to its end
## (net_world.gd fills this from the game's settings; empty = single player, or a host that didn't say: this player's own).
const GAME_RULES := ["original_spell_effects", "original_stealth_backstab"]
static var game_rules := {}


static func set_game_rules(settings: Dictionary) -> void:
	game_rules = {}
	for k: String in GAME_RULES:
		if settings.get(k) is bool:
			game_rules[k] = settings[k]


## BACKSTAB (sneaking and backstabs) in force now.
static func original_stealth() -> bool:
	return bool(game_rules.get("original_stealth_backstab", load("res://scripts/settings.gd").original_stealth_backstab()))


## True when monsters can't target this actor:
## - Invisibility: an invisible creature always (0x46139: creatures have no Detect Invisibility); an invisible player
##   unless in original mode (GAME.EXE ignores it, 0x460A9)
## - Chameleon / Shadow (stealth.gd): cloaked now (its "cloak" mask, never set in original mode), unless the creature
##   looking (`viewer`, its stats) carries Detect Invisibility.
static func unseen(a: Dictionary, viewer: Dictionary = {}) -> bool:
	if int(a.get("cloak", 0)) != 0 and not original_effects() and not int(viewer.get("flags", 0)) & F_DETECT_INVISIBILITY:
		return true
	if not int(a.get("flags", 0)) & F_INVISIBILITY:
		return false
	return not is_player(a) or not original_effects()


## The launch speed factor from the Jumping spell: its template's magnitude is 0, so it added nothing to the skill;
## the manual says it "jumps at twice normal ability". Upward and forward speed x sqrt 2 = twice the height and twice
## the distance. 1 in original mode or without it.
const JUMPING_FACTOR := 1.41421356


static func jumping_factor(a: Dictionary) -> float:
	return JUMPING_FACTOR if int(a.get("flags", 0)) & F_JUMPING and not original_effects() else 1.0


## The walk speed factor from Running: 1 + bonus/100, capped at 2; 1 in original mode or without it.
static func running_factor(a: Dictionary) -> float:
	if not int(a.get("flags", 0)) & F_RUNNING or original_effects():
		return 1.0
	var bonus := 0
	if a.has("effects"):
		for e: Dictionary in a["effects"].list:
			bonus += int(e.get("skills", {}).get(RUNNING_SKILL, 0))
	if bonus <= 0:
		bonus = RUNNING_DEFAULT
	return minf(1.0 + bonus / 100.0, RUNNING_CAP)
