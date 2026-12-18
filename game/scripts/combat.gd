## Combat rules read from GAME.EXE. Integer maths truncating toward zero,
## as the game's C code does. Records come from character.gd.
extends RefCounted

const Character := preload("res://scripts/character.gd")
const Settings := preload("res://scripts/settings.gd")


## Weight slows the swing (swing_time), so the modern ranges give each the damage per second of its blade (mean /
## weight factor): Battle Axe 6-12 (6.7 against the Broad Sword's 6.5), War Axe 7-17 (8.0 = the Claymore; the higher
## top makes its criticals hit harder), Mace 5-10 (6.7 against the Long Sword's 6.5), Staff 3-9 (a staff never hits
## harder than a mace; 5.8). Weights, hands and skills stay; a row a mod changed is left alone.
## Settings.original_weapon_table = the 1997 ranges.
const MODERN_WEAPONS := {5: [6, 12], 6: [7, 17], 7: [5, 10], 13: [3, 9]}
const ORIGINAL_RANGES := {5: [6, 10], 6: [6, 14], 7: [4, 10], 13: [2, 8]}   # the weapon types' ranges


## combat.json's weapon_types with the modern ranges applied (a copy; the original table when original mode is on).
static func weapon_types(raw: Array) -> Array:
	if Settings.original_weapon_table():
		return raw
	var out := raw.duplicate(true)
	for t: int in MODERN_WEAPONS:
		if t < out.size() and out[t] is Dictionary and [int(out[t].get("min", 0)), int(out[t].get("max", 0))] == ORIGINAL_RANGES[t]:
			out[t]["min"] = int(MODERN_WEAPONS[t][0])
			out[t]["max"] = int(MODERN_WEAPONS[t][1])
	return out


## C-style integer division (GDScript's int / int already truncates toward zero).
static func _div(a: int, b: int) -> int:
	return a / b


## Percent chance that `att` hits `def`. power: swing power 0..4 (4 = full).
## `def_ducked`: the defender is the player, fully ducked (special moves, eye at 35): the chance is halved before
## the 5..95 clamp (code 0x4289C).
## `metal`: the weapon's metal bonus to hit (metal_hit_bonus), in points of the chance; 0 in the code's rule.
static func hit_chance(att: Dictionary, def: Dictionary, att_skill: int, def_skill: int, power: int,
		def_ducked := false, metal := 0) -> int:
	var aa: Dictionary = att["attributes"]
	var da: Dictionary = def["attributes"]
	var a := Character.skill(att, att_skill) + _div(aa["luck"] - 50, 5) + _div(_div(aa["agi"], 5) * power, 4)
	var d := Character.skill(def, def_skill) + _div(da["luck"], 10) + _div(da["agi"], 5)
	var c := _div(a - d, 2) + 50
	c -= _div(c * _div(Character.skill(def, Character.DODGING), 5), 100)
	# code (0x4285B): adrenaline rush (ADV 29, player +0x19E) adds 15 when the attacker's health is at or under
	# max x 25/256
	if att.get("adrenaline", false) and int(att.get("wounds_max", 0)) * 25 / 256 >= int(att.get("wounds", 0)):
		c += 15
	c += metal   # beside the rush, a flat term in points of the chance
	if def_ducked:
		c >>= 1   # code (0x428A7): sar 1
	return clampi(c, 5, 95)


## The manual gives each metal a "bonus to hit and damage" (Iron -1, Steel 0, Silver 0, Elven +1, Dwarven +2, Orcish
## +3, Mithril +3, Adamantium +4, Ebony +5, Daedric +6); GAME.EXE adds the material to the damage only (blow_scale,
## 0x42D03). Here the manual's figure is added to the hit chance in points, as the adrenaline rush's flat +15 is (after
## the halving of the skill difference, before the ducked halving and the 5..95 clamp). By the port's material 0-9
## (items.json "materials": Iron, Steel, Silver, Elven, Dwarven, Mithril, Adamantium, Ebony, Orcish, Daedric). Not in a
## deathmatch, team or flag game (pvp_game). Creatures carry no weapon item, so only player and bot weapons have one.
const METAL_HIT := [-1, 0, 0, 1, 2, 3, 4, 5, 3, 6]


## The metal's bonus to hit for a ready weapon of `material` (-1: bare hands or none), 0 in original mode or PvP.
static func metal_hit_bonus(material: int, pvp: bool) -> int:
	if Settings.original_metal_hit() or pvp or material < 0 or material >= METAL_HIT.size():
		return 0
	return int(METAL_HIT[material])


## The manual says the mace is "especially effective against skeletons"; GAME.EXE has no weapon-against-creature rule.
## A blunt weapon (a weapon type of the Blunt Weapon skill: the Mace and the Staff) does x1.5 to a Skeleton (creature
## type 4), once, after the skill and Strength terms (blow_scale), in every game (the creature is the same in all of
## them).
const BLUNT_SKILL := 18
const SKELETON_TYPE := 4


## True when a blow with a weapon of skill `weapon_skill` on `target` takes the blunt bonus.
static func blunt_on_skeleton(weapon_skill: int, target: Node) -> bool:
	return not Settings.original_blunt_skeleton() and weapon_skill == BLUNT_SKILL and target != null \
		and target.has_method("creature_type") and int(target.creature_type()) == SKELETON_TYPE


## A landed blow `dmg` (after blow_scale) with the blunt bonus when it applies, still within the message clamp.
static func blunt_blow(dmg: int, weapon_skill: int, target: Node) -> int:
	if dmg <= 0 or not blunt_on_skeleton(weapon_skill, target):
		return dmg
	return mini(dmg * 3 / 2, BLOW_CLAMP)


## A deathmatch, team or flag game (net_flow.gd competitive) around `n`; false in single player and co-op.
static func pvp_game(n: Node) -> bool:
	if n == null or not n.is_inside_tree():
		return false
	var nf: Node = n.get_tree().get_first_node_in_group("net_flow")
	return nf != null and bool(nf.competitive())


## A hit roll at or below this is a critical. The player's Luck counts when the player defends.
static func crit_threshold(att: Dictionary, chance: int, defender_is_player: bool) -> int:
	var t := _div(Character.skill(att, Character.CRITICAL_STRIKE), 7) + _div(chance, 20)
	if defender_is_player:
		t += _div(att["attributes"]["luck"] - 50, 5)
	return maxi(t, 1)


## A hit roll at or above this is a fumble.
static func fumble_threshold(chance: int) -> int:
	return mini(100 - _div(100 - chance, 20), 99)


## The blow before the hit's own rules (0x425B4-0x4267F): like melee_damage but not floored at 0, as the code keeps a
## negative value (armour above the blow) into the skill and Strength terms (blow_scale), which raise it to 1.
static func melee_raw(roll_v: int, attacker_is_player: bool, armed: bool, power: int, h2h: int,
		armour: int, shield: int) -> int:
	var dmg := roll_v
	if attacker_is_player:
		dmg = dmg * power / 4 if armed else dmg + _div(h2h, 7)
	else:
		dmg *= 2
	dmg -= mini(shield, dmg)
	return dmg - armour


## Melee damage from a damage roll. Monsters double their roll; the player adds Hand to Hand/7 bare-handed
## or scales by power/4 armed. A magic shield absorbs first, then armour at the hit location. Never negative.
static func melee_damage(roll_v: int, attacker_is_player: bool, armed: bool, power: int, h2h: int,
		armour: int, shield: int) -> int:
	var dmg := roll_v
	if attacker_is_player:
		dmg = dmg * power / 4 if armed else dmg + _div(h2h, 7)
	else:
		dmg *= 2
	dmg -= mini(shield, dmg)
	return maxi(dmg - armour, 0)


## The rest of a landed melee blow (0x42B91-0x42E18), after the damage roll, shield, armour and the creature
## specials. Everything here is code; integer steps truncate toward zero as the game's C does.
## Critical hit (0x42C18-0x42CEB), the local player's blows only: r = rand() % 100;
##   r < 60   damage := weapon max x damage arg / 4, x 3 (0x42C50-0x42C7B; `lea eax, [eax+eax*2]`), line 0 (0xE8475);
##   r < 90   the target skips its next two swing checks (+0x284 := 2, 0x42C93; read at 0x47603), line 1 (0xE8479);
##   else     the same damage and the knockback doubled ([0x3F7F80] := 2, 0x42CD7), line 2 (0xE847D).
## Any other hit (a creature's, or the player's without a critical): a hit roll at or under chance / 5 doubles the
## knockback (0x42CED-0x42CF9; [ebp-0x3C] from 0x428F9).
const CRIT_TELLING := 0
const CRIT_STUN := 1
const CRIT_REELING := 2
const CRIT_STUN_SWINGS := 2


static func crit_kind(r: int) -> int:
	return CRIT_TELLING if r < 60 else (CRIT_STUN if r < 90 else CRIT_REELING)


static func crit_damage(weapon_max: int, dmg_arg: int) -> int:
	return _div(weapon_max * dmg_arg, 4) * 3


## True when a hit roll doubles the knockback (not used by a critical, which decides that itself).
static func strong_hit(roll_v: int, chance: int) -> bool:
	return roll_v <= _div(chance, 5)


## The skill and Strength terms (0x42D03-0x42D90), for every melee hit by anyone: damage x (skill / 100)^2 x 2.5
## (doubles 100.0 at 0xD64D7 and 2.5 at 0xD64DF; the factor is kept as a float, the product chopped by 0x755A0), plus
## (Str - 50) / 10, at least 1; a blow zeroed by the play 5 weapon rule is 0 again (0x42D5B); then an armed attacker
## adds its weapon's material (item +0x33, 1-10, minus 1: the port's material 0-9). `skill` is the attacker's skill of
## the weapon (a creature's: its one skill value, record +0x48), `strength` its Str (+0x20).
static func blow_scale(dmg: int, skill: int, strength: int, zeroed: bool, material: int) -> int:
	var f := _f32(_f32(skill / 100.0) * _f32(skill / 100.0) * 2.5)
	var d := int(dmg * f) + _div(strength - 50, 10)
	if d <= 0:
		d = 1
	if zeroed:
		d = 0
	if material >= 0:
		d += material
	# code (0x42DD7 -> 0x65123): damage (and knock) are clamped to -127..127 for the network message, single player
	# too; the 1,000,000 kills of the creature specials become 127 (still more than their targets' health)
	return 0 if zeroed else clampi(d, -BLOW_CLAMP, BLOW_CLAMP)


const BLOW_CLAMP := 127


## A value rounded to single precision, as the game stores the factor (fstp dword at 0x42D16 / 0x42D25).
static func _f32(x: float) -> float:
	return PackedFloat32Array([x])[0]


static func swing_time(weight: int, skill: int, strength: int, speed: int, base: int) -> int:
	var w := 1.0 + 0.5 * pow(weight / 30.0, 2.0)
	var s := 1.0 - 0.5 * pow((skill + _div(strength, 5) + _div(speed, 5)) / 140.0, 3.0)
	return int(w * s * base * 62.5)


## rand(lo, hi), inclusive, as the game's helper.
static func roll(rng: RandomNumberGenerator, lo: int, hi: int) -> int:
	return lo + int(rng.randi() % (hi - lo + 1))


## A held right-mouse drag (mouse movement summed over the last 8 polls) starts a swing once
## |dx| + |dy| - min/2 >= 100 (code). Screen y grows downwards.
static func swing_ready(drag: Vector2) -> bool:
	var ax := absf(drag.x)
	var ay := absf(drag.y)
	return ax + ay - minf(ax, ay) / 2.0 >= 100.0


## The drag's direction sector 0-15 (code): angle = acos(dy/len) in 2048ths of a turn, mirrored to
## 2047 - angle when dx <= 0; sector = angle >> 7, so sector 0 = mouse moving down.
static func swing_sector(drag: Vector2) -> int:
	var l := drag.length()
	if l <= 0.0:
		return 0
	var angle := int(acos(clampf(drag.y / l, -1.0, 1.0)) * 1024.0 / PI)
	if drag.x <= 0.0:
		angle = 2047 - angle
	return clampi(angle >> 7, 0, 15)


## : in modern a creature the player strikes is knocked hard along the swing: a sideways drag (screen right = the
## player's right) sends it sideways and on, an up or down drag straight ahead; a click with no drag along the facing.
## Original: along the facing (the code), at the code's distance.
const KNOCK_AHEAD := 0.35        # every swing carries the creature at least this much forward


static func swing_knock_dir(b: Basis, drag: Vector2) -> Vector3:
	var fwd := -b.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.001 else Vector3(0, 0, -1)
	if drag.length() < 0.001:
		return fwd
	var right := b.x
	right.y = 0.0
	right = right.normalized() if right.length() > 0.001 else Vector3(1, 0, 0)
	var d := drag.normalized()
	return (right * d.x + fwd * maxf(KNOCK_AHEAD, absf(d.y))).normalized()


## The code's push (Monster._stunned_step): the speed falls from kb x 0.15 m/s to 0 over 5 kb ms, so it grows with
## about the square of kb. Modern (a hard knock, but not across the room on a crit or a light creature) spreads kb
## 15-64 evenly over KNOCK_MIN_M-KNOCK_MAX_M instead; the push is faster, its time (the stun) stays the code's.
const KNOCK_MIN_M := 0.6
const KNOCK_MAX_M := 1.8
const _KNOCK_FPS := 30.0        # MonsterAI.GAME_FPS (not preloaded here: monster_ai.gd preloads this script)
const _KNOCK_RATE := 0.15       # Monster.PUSH_RATE / 100: m/s per kb


## How far a push of `kb` (times `power`) carries a creature: the sum of its 30 Hz steps over the 5 kb ms stun.
static func knock_distance(kb: int, power := 1.0) -> float:
	if kb <= 0:
		return 0.0
	var len_ms := 5.0 * kb
	var frame_ms := 1000.0 / _KNOCK_FPS
	var d := 0.0
	var t := 0.0
	while t < len_ms - 0.001:
		d += (1.0 - t / len_ms) * kb * _KNOCK_RATE / _KNOCK_FPS
		t += frame_ms
	return d * power


## The factor on the code's push distance for a knockback of `kb`: 1 in original.
static func knock_power(kb: int) -> float:
	if Settings.original_combat_feel() or kb <= 0:
		return 1.0
	var want := lerpf(KNOCK_MIN_M, KNOCK_MAX_M, clampf((kb - 15) / 49.0, 0.0, 1.0))
	return want / knock_distance(kb)


## Knockback from a landed, non-lethal hit (code, 0x439B8), integer maths truncating like the game:
## F = min(30 d K, 400), v = 3 d K, M = mass / 4 (K = 2 on a critical); r = (F - M) 256 / (F + M);
## t = v r / 256; kb = (F / M)(v - t), at most 64, and 0 below 15. Mass 0 (ghosts): never.
static func knockback(damage: int, critical: bool, mass: int) -> int:
	var k := 2 if critical else 1
	if damage <= 0:
		return 0
	return knockback_force(30 * damage * k, 3 * damage * k, mass)


## The push itself (0x439B8(actor, F, heading, v); F clamped to 400 there). The lunge's contact calls it with
## F 200, v 20 (0x40450).
static func knockback_force(f: int, v: int, mass: int) -> int:
	var m := mass / 4
	if f <= 0 or m <= 0:
		return 0
	f = mini(f, 400)
	var r := (f - m) * 256 / (f + m)
	var t := v * r / 256
	var kb := mini((f / m) * (v - t), 64)
	return kb if kb >= 15 else 0
