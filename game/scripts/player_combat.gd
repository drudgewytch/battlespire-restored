extends RefCounted
## The player's melee attack as GAME.EXE runs it (tables from build/weapons/combat.json, read from the player's
## GAME.EXE). Armed: a right-mouse drag picks a sector -> swing type, hit-chance argument, damage argument and
## swing-time base. The swing runs wind-up (state 4, 75 ms) -> swing state (the type, swing-time ms) -> recover (state
## 6, 75 ms) -> idle; the hit test runs once at 75 ms + swing time / 2. Bare-handed: the fist sprite (PUNCH0, 6 frames
## x 85 ms) starts at once; the hit test runs at the first frame index > 4 (425 ms); it ends at 510 ms. Hit test: every
## actor within 90 units (3D approximation), inside +-200/2048 of the player's heading when further than 10 units, and
## in line of sight; each gets a hit roll (one swing can hit several). Backstab (rule: bug fixes by default;
## Settings.original_stealth_backstab = the original's, never): a swing at a creature unaware of the player
## (monster_ai.gd aware_of) from behind it is a backstab attempt (backstab_applies).

const Spells := preload("res://scripts/spells.gd")
const Combat := preload("res://scripts/combat.gd")
const Character := preload("res://scripts/character.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Settings := preload("res://scripts/settings.gd")
const CreatureSpecials := preload("res://scripts/creature_specials.gd")
const BotStats := preload("res://scripts/bot_stats.gd")
const Items := preload("res://scripts/items.gd")

const WIND_UP := 75.0      # code
const RECOVER := 75.0      # code
const REACH := 90          # code: units, every weapon and fists
const CLOSE := 10          # code: no angle test within 10 units
const ARC := 200           # code: 2048ths of a turn either side of the heading
const PUNCH_FRAME_MS := 85.0   # PUNCH0.BSI frame timing (code default 80)
const PUNCH_HIT_FRAME := 5     # code: first frame index > 4
const PUNCH_FRAMES := 6
const LOS_HEIGHT := 0.6        # assumed (same as the monsters')
const BARE_MIN := 2            # Hand to hand damage shows as H2H/7 + 2 to + 4 (code: display)
const BARE_MAX := 4
const IDLE_MS := 110.0         # code: view state 0's record (0xEF360); the standing idle pose restarts every 110 ms
const BOB_MS := 1000.0         # code: view state 1's (0xEF3AC), the idle pose while moving
const WALL_STATES := [12, 13, 14]   # code (0x48B06): the melee weapon drawn back from a wall within 90 units

var p: Node                    # player body
var tables: Dictionary = {}    # combat.json
var rng := RandomNumberGenerator.new()
var weapon_type := -1          # -1 = bare hands (the game's type 15)
var state := 0                 # weapon view state: 0 idle, 4 wind-up, 5/7-11 swing type, 6 recover
var punching := false
var elapsed_ms := 0.0          # since the swing (or punch) started
var swing_ms := 0.0            # this swing's swing-state duration
var hit_arg := 0               # hit-chance argument (the Agi/5 term x n/4)
var dmg_arg := 4               # damage argument (x n/4, armed)
var swing_drag := Vector2.ZERO # the last swing's mouse drag: modern knocks the struck creature along it
var resolved := 0              # for tests: hit rolls made
var hits := 0                  # for tests: hits landed
var last_chance := 0           # for tests: the last hit roll's chance (its metal bonus in it)
var blows := 0                 # tests, the bot harness: swings that reached their hit test
var whiffs := 0                # of those, ones with no one in reach, arc and line
var crits := 0                 # for tests: criticals landed
var hit_at_ms := -1.0          # for tests: when the last hit test ran, ms after the swing started
var _hit_done := true
var world_items: Node = null   # where a knocked-away weapon lands
var _stumble_ms := 0.0         # code: a fumble roll under 50 stumbles the player for 2000 ms
var missile: RefCounted = null  # missile.gd: bows and the crossbow
var ready_delay_ms := 0.0       # code [0x3F81CC] (0x49738): the ready delay after a key changes weapon
var switch_phase := 0           # 3 lowering, 2 raising, 0 none (the switch key between two weapons)


var _swap_cb := Callable()
var _raise_ms := 1000.0
var _switch_k := 1.0            # the share of the lower and raise records a switch takes (player.gd bow_switch_k)
## HOLSTER and SPRINT put the weapon away with the switch's lower (state 3), sped up to PUT_AWAY_MS, and no raise
## after it (the weapon stays away until drawn: begin_raise). the first-person lower stays; the figure the others see
## doesn't show it as a swing (net_codec.gd state_word).
const PUT_AWAY_MS := 400.0
var _put_away := false


func begin_put_away() -> void:
	begin_lower(Callable())
	_put_away = true


## The weapon is being lowered to be put away (blows, readying and drawing wait for it).
func putting_away() -> bool:
	return switch_phase == 3 and _put_away


## The switch key between two weapons (0x48BE6, non-bow): state 3 "lower" (its record's 1000 ms), then the swap,
## then state 2 "raise" (begin_raise). `k`: the share of both records it takes (PVP BOWS, player.gd bow_switch_k).
func begin_lower(swap: Callable, k := 1.0) -> void:
	_swap_cb = swap
	_switch_k = k
	switch_phase = 3
	state = 3
	_swing_on = false
	_queued = false
	elapsed_ms = 0.0
	_hit_done = true


## State 2 "raise" (0x48C9F sets it after every swap): its record's 1000 ms plus whatever ready delay is pending,
## which the melee view machine adds to the state's duration and clears at its end (0x48EE2, 0x49058, 0x490AD).
func begin_raise(k := 1.0) -> void:
	_put_away = false
	switch_phase = 2
	state = 2
	elapsed_ms = 0.0
	_hit_done = true
	_raise_ms = _view_ms(2) * k + ready_delay_ms
	ready_delay_ms = 0.0


## This lower's length: the put-away's quick one, else the record's 1000 ms by the switch's share.
func _lower_ms() -> float:
	return PUT_AWAY_MS if _put_away else _view_ms(3) * _switch_k


func _view_ms(k: int) -> float:
	var v: Array = tables.get("view_states", [])
	return float(v[k]["duration"]) if k < v.size() else 1000.0


func _init(player: Node) -> void:
	p = player
	rng.randomize()
	var t: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
	tables = t if t is Dictionary else {}
	if tables.has("weapon_types"):
		tables["weapon_types"] = Combat.weapon_types(tables["weapon_types"])   # modern ranges
	missile = load("res://scripts/missile.gd").new(self)


## A swing, punch or weapon switch in progress. The idle poses (0, and 12-14 by a wall) are not busy. a death mid-swing
## leaves the weapon at rest. The swing stops with the death (player.gd: no blow lands after it) and the view used to
## hold the swing's frame while the player fell (a network game's death fall).
func drop_swing() -> void:
	state = 0
	elapsed_ms = 0.0
	_queued = false
	_swing_on = false
	punching = false
	switch_phase = 0


func busy() -> bool:
	return punching or _swing_on or switch_phase != 0


## code (0x495C4): the weapon could take a swing request now: bare hands (+0x260 == 0), a bow type (0x4A878), the
## weapon view in state 0, 1 or 6 (as the request 0x49521), or a wall within 90 units ahead ([0x16C028]). A waiting
## talker greets only then (0x487B5).
func swing_ready() -> bool:
	if weapon_type < 0 or missile.is_bow(weapon_type) or state in [0, 1, 6]:
		return true
	return not tables.is_empty() and missile.melee_wall_ahead(p)


## GAME.EXE doesn't start a swing at once. The request (0x49521: view state 0, 1 or 6 only) writes the swing's
## duration and type into the records and queues the wind-up ([0x3F81C0] := 5, 0x495B0), which starts when the current
## idle record ends (0x48FD3): state 1 (moving) ends at once (0x49592 sets its stamp to 1); state 0 (standing) runs out
## its 110 ms; a request during the recover (6) waits for it, then for the idle record that follows (0x48FAB). Moving
## turns state 0 into 1 (0x48E96). The port had started swings at once, also from the recover, so swings came up to
## half again as fast as the original's (about 380 ms a swing against 560).
var _swing_on := false
var _queued := false
var _idle_ms := 0.0
var _idle_moving := false      # the idle record is state 1 (moving), else 0
var _pose_ms := 0.0            # time into a wall pose (12-14)
var _last_pos := Vector3.INF
var moving := false            # code [0x16FFAE] (0x407A6): the position changed this frame
## (waves 1-2), modern: walking stops -> the walk bob (state 1) ends after STILL_MS without moving instead of
## playing out its 1000 ms record, and the weapon view eases from where the bob was back to the rest pose over
## SETTLE_MS (settle_from / settle_left). ORIGINAL COMBAT FEEL keeps the record running out (0x49014).
const STILL_MS := 40.0
const SETTLE_MS := 180.0
var settle_from := 0.0         # the bob's elapsed ms when it ended
var settle_left := 0.0         # ms of the ease still to go
var _still_ms := 0.0


## Ready a weapon type (-1 = bare hands). The defence skill follows the readied weapon.
func ready_weapon(type: int) -> void:
	weapon_type = type
	state = 0
	switch_phase = 0
	_put_away = false
	_swing_on = false
	_queued = false
	_pose_ms = 0.0
	punching = false
	_hit_done = true
	if not p.stats.is_empty():
		p.stats["weapon_type"] = type


func weapon_skill() -> int:
	if weapon_type < 0:
		return Character.HAND_TO_HAND
	return int(_weapon()["skill"]) if not _weapon().is_empty() else Character.HAND_TO_HAND


## A swing request: a drag vector (already past the threshold) or Vector2.ZERO for a click.
func start(drag: Vector2) -> void:
	if _stumble_ms > 0.0 or (ready_delay_ms > 0.0 and not missile.is_bow(weapon_type)):
		return   # stumbling after a fumble (the 2000 ms ready delay, 0x42B00 -> 0x49738)
	if int(p.stats.get("flags", 0)) & 0x1000000:
		return   # code: an ethereal player can't swing (Spells.F_ETHEREAL)
	if switch_phase != 0:
		return   # no swing or shot while the weapon is being switched
	if missile.is_bow(weapon_type):
		if drag == Vector2.ZERO and not (cast_hand_up() and not Settings.original_combat_feel()):
			missile.try_fire()   # code (0x49C25): a new right-button press; a bow never swings (0x48ADB)
		return
	if weapon_type < 0:
		if punching:
			return
		if drag != Vector2.ZERO and not tables.is_empty():
			# code (0x412ED / 0x41300): the sector routine sets both arguments, punches included (0x49881 passes the
			# damage argument for every local-player attack); a click keeps the last ones
			hit_arg = int(tables["sectors"]["hit"][Combat.swing_sector(drag)])
			dmg_arg = int(tables["sectors"]["damage"][Combat.swing_sector(drag)])
			swing_drag = drag
		punching = true
		_note_engaged()
		Sound.play(Sound.swing_id(-1), p)   # code (0x49506): bare-handed swing, 418
		_begin()
		return
	var at_wall := state in WALL_STATES and not Settings.original_combat_feel()   # modern: a wall doesn't block swings
	if drag == Vector2.ZERO or tables.is_empty() or not (state in [0, 1, 6] or at_wall):
		return
	var sector := Combat.swing_sector(drag)
	swing_drag = drag
	var sec: Dictionary = tables["sectors"]
	hit_arg = int(sec["hit"][sector])
	dmg_arg = int(sec["damage"][sector])
	var w := _weapon()
	var a: Dictionary = p.stats["attributes"]
	_swing_type = int(sec["type"][sector])
	swing_ms = Combat.swing_time(int(w["weight"]), Character.skill(p.stats, int(w["skill"])), int(a["str"]),
		int(a["spd"]), int(sec["base"][_swing_type]))
	if not _queued:
		Sound.play(Sound.swing_id(weapon_type), p)   # code (0x49567): by weapon type (table 0xEF840), once a queue
	_queued = true
	if at_wall or (state in [0, 1] and (_idle_moving or moving)):
		_launch()   # code (0x49592): the moving idle record ends at once


var _swing_type := 7


## The cast hand is up: a spell ready or its cast animation playing (spell_caster.gd hand_visible).
func cast_hand_up() -> bool:
	var c: Variant = p.get("caster") if p != null else null
	return c != null and (c as Object).has_method("hand_visible") and c.hand_visible()


func _begin() -> void:
	elapsed_ms = 0.0
	_hit_done = false


## The queued wind-up starts (0x48FD3: state := [0x3F81C0] - 1 = 4).
func _launch() -> void:
	_queued = false
	_swing_on = true
	state = 4
	_begin()
	_note_engaged()


## The idle records between swings (0, 1) and the wall poses (12 -> 14, held while the wall is there, -> 13), with the
## queued swing (see _swing_on).
func _idle_step(delta: float) -> void:
	var dt := delta * 1000.0
	var wall: bool = weapon_type >= 0 and not tables.is_empty() and missile.melee_wall_ahead(p)
	match state:
		12:
			_pose_ms += dt
			if _pose_ms >= _view_ms(12):
				state = 14
				_pose_ms = 0.0
			return
		14:
			_pose_ms = minf(_pose_ms + dt, _view_ms(14))
			if _pose_ms >= _view_ms(14) and not wall:
				state = 13   # code (0x48F16): the hold ends once the wall is gone
				_pose_ms = 0.0
			return
		13:
			_pose_ms += dt
			if _pose_ms >= _view_ms(13):
				state = 0
				_pose_ms = 0.0
				_idle_ms = 0.0
				if _queued and ready_delay_ms <= 0.0:
					_launch()   # code: 13's next is 101, which takes the queued swing
			return
	settle_left = maxf(settle_left - dt, 0.0)
	_still_ms = 0.0 if moving else _still_ms + dt
	if _idle_moving and _still_ms >= STILL_MS and not Settings.original_combat_feel():
		settle_from = _idle_ms
		settle_left = SETTLE_MS
		_idle_moving = false
		_idle_ms = 0.0
	if moving and not _idle_moving:
		_idle_moving = true   # code (0x48E96)
		_idle_ms = 0.0
		settle_left = 0.0
	state = 1 if _idle_moving else 0   # the moving idle record is state 1, the walk bob
	if _queued and ready_delay_ms <= 0.0 and wall and not Settings.original_combat_feel():
		_launch()
		return
	if wall:
		state = 12   # code (0x48AE7): a wall within 90 units in state 0 or 1
		_pose_ms = 0.0
		return
	_idle_ms += dt
	if _idle_ms >= (BOB_MS if _idle_moving else IDLE_MS):
		if _queued and ready_delay_ms <= 0.0:
			_launch()
			return
		_idle_ms = 0.0
		_idle_moving = moving   # code (0x49014): the next idle record by the moving flag
		state = 1 if _idle_moving else 0


func update(delta: float) -> void:
	_stumble_ms = maxf(_stumble_ms - delta * 1000.0, 0.0)
	var here: Vector3 = p.global_position if p is Node3D and (p as Node3D).is_inside_tree() else Vector3.ZERO
	moving = _last_pos != Vector3.INF and Vector2(here.x - _last_pos.x, here.z - _last_pos.z).length() > 0.0001
	_last_pos = here
	if switch_phase != 0:
		elapsed_ms += delta * 1000.0
		if switch_phase == 3 and elapsed_ms >= _lower_ms():
			if _swap_cb.is_valid():
				_swap_cb.call()
			if _put_away:
				_put_away = false   # lowered and away (hidden while holstered): no raise
				switch_phase = 0
				state = 0
			else:
				begin_raise(_switch_k)
		elif switch_phase == 2 and elapsed_ms >= _raise_ms:
			switch_phase = 0
			state = 0
		return
	if not missile.is_bow(weapon_type) and ready_delay_ms > 0.0:
		ready_delay_ms = maxf(ready_delay_ms - delta * 1000.0, 0.0)
	if missile.is_bow(weapon_type):
		if ready_delay_ms > 0.0:
			ready_delay_ms = maxf(ready_delay_ms - delta * 1000.0, 0.0)   # code (0x49AA0): the bow waits, hidden
			return
		if cast_hand_up() and not Settings.original_combat_feel():
			missile.hold_for_cast()   # down while casting, raised again after
			return
		missile.update(delta)
		return
	if not busy():
		_idle_step(delta)
		return
	elapsed_ms += delta * 1000.0
	if punching:
		if not _hit_done and elapsed_ms >= PUNCH_HIT_FRAME * PUNCH_FRAME_MS:
			_hit_test()
		if elapsed_ms >= PUNCH_FRAMES * PUNCH_FRAME_MS:
			punching = false
		return
	if not _hit_done and elapsed_ms >= WIND_UP + swing_ms / 2.0:
		_hit_test()
	if elapsed_ms < WIND_UP:
		state = 4
	elif elapsed_ms < WIND_UP + swing_ms:
		state = _swing_type
	elif elapsed_ms < WIND_UP + swing_ms + RECOVER:
		state = 6
	else:
		state = 0
		_swing_on = false
		_idle_ms = 0.0   # code (0x48FAB): the recover's next, state 0, starts its record
		_idle_moving = false


## Time into the current view state (for weapon_view.gd), in ms.
func state_elapsed() -> float:
	if state in WALL_STATES:
		return _pose_ms
	if not busy():
		return _idle_ms   # the idle records (0 standing, 1 the walk bob) play out too
	if switch_phase == 2:
		return elapsed_ms * _view_ms(2) / maxf(_raise_ms, 1.0)
	if switch_phase == 3:
		return elapsed_ms * _view_ms(3) / maxf(_lower_ms(), 1.0)
	if elapsed_ms < WIND_UP:
		return elapsed_ms
	if elapsed_ms < WIND_UP + swing_ms:
		return elapsed_ms - WIND_UP
	return elapsed_ms - WIND_UP - swing_ms


func punch_frame() -> int:
	return mini(int(elapsed_ms / PUNCH_FRAME_MS), PUNCH_FRAMES - 1) if punching else 0


## A blow against someone stepping back: the same rule as a creature's swing (monster_ai.gd SWING_FOLLOW). The actors in reach and in the arc when the swing starts
## keep a reach of 1.5 x 90 units at the blow, so one stepping back can't always slip it; the to-hit roll is the
## original's. Anyone else needs the plain 90. Settings.original_combat_feel = the plain reach for all.
const SWING_FOLLOW := 1.5
var _engaged: Array = []       # instance ids in reach at the swing's start


func _in_swing(a: Node, reach: float) -> bool:
	if a == p or a.get("dead") == true or a.get("stats") == null or (a.stats as Dictionary).is_empty():
		return false
	var d := MonsterMath.dist3d(p.global_position, a.global_position)
	if d > reach:
		return false
	if d > CLOSE:
		var off := wrapf(MonsterMath.yaw_to(p.global_position, a.global_position) - p.yaw, -PI, PI)
		if absf(off) * 2048.0 / TAU >= ARC:
			return false
	return true


func _note_engaged() -> void:
	_engaged.clear()
	if Settings.original_combat_feel() or not (p is Node3D) or not (p as Node3D).is_inside_tree():
		return
	for a: Node in p.get_tree().get_nodes_in_group("actors"):
		if _in_swing(a, REACH):
			_engaged.append(a.get_instance_id())


func _hit_test() -> void:
	_hit_done = true
	hit_at_ms = elapsed_ms
	blows += 1
	var any := false
	for a: Node in p.get_tree().get_nodes_in_group("actors"):
		if a == p or a.get("dead") == true or a.get("stats") == null or (a.stats as Dictionary).is_empty():
			continue
		var reach := REACH * SWING_FOLLOW if _engaged.has(a.get_instance_id()) else float(REACH)
		var d := MonsterMath.dist3d(p.global_position, a.global_position)
		if d > reach:
			continue
		if d > CLOSE:
			var off := wrapf(MonsterMath.yaw_to(p.global_position, a.global_position) - p.yaw, -PI, PI)
			if absf(off) * 2048.0 / TAU >= ARC:
				continue
		var up := Vector3(0, LOS_HEIGHT, 0)
		var q := PhysicsRayQueryParameters3D.create(p.global_position + up, a.global_position + up, 1)
		if not p.get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			continue
		any = true
		_resolve(a, backstab_applies(a))   # decided before the resolve: the swing itself makes the creature aware
	if not any:
		whiffs += 1
	# code (0x498C9): then the coded flats (the final rule, level_scripts.gd)
	var ls: Variant = p.get("level_scripts")
	if ls != null and is_instance_valid(ls):
		var ints: Variant = p.get_parent().get("interiors") if p.get_parent() else null
		if ints != null and is_instance_valid(ints) and ints.has_method("apply_coded"):
			ints.apply_coded()   # the CODED FLATS option may have changed since the last door
		var coded: Array = p.get_tree().get_nodes_in_group("coded_flats")
		if not coded.is_empty():
			ls.final_check(p, coded)


const BACKSTAB_MESSAGE := "You backstab!"   # Port: a landed backstab says so
## Port: the backstab's guaranteed blow is at most this much (the toughest ordinary creature's health, Daedra Count's
## 300): everything ordinary still falls to one, the near-unbeatable creatures a level is built round (2000) don't.
## Original mode never backstabs (backstab_applies).
const BACKSTAB_FLOOR_CAP := 300


## The guaranteed blow of a backstab: `pct` percent of the target's maximum health, at most BACKSTAB_FLOOR_CAP.
static func backstab_floor(wounds_max: int, pct: int) -> int:
	return mini(wounds_max * pct / 100, BACKSTAB_FLOOR_CAP)


## The backstab flag for a swing at `a` (port): a creature not aware of the player (monster_ai.gd aware_of, the same
## test as the Stealth check), with the player behind it. Never in original mode: every caller of 0x4241F in GAME.EXE
## pushes 0 (the creature's blow 0x4757E, the player's 0x4989C, the others' 0x498B8).
func backstab_applies(a: Node) -> bool:
	if Spells.original_stealth() or a.get("team") == p.get("team"):
		return false   # never on the player's own side (summons, allies): a swing that catches one is no backstab
	var ai: Variant = a.get("ai")
	if ai == null or not (ai as Object).has_method("aware_of"):
		# (not original): a player or bot has no awareness to test, so in PvP the blow is a backstab when the attacker
		# strikes from behind while sneaking or invisible
		var unseen: bool = bool(p.get("sneak")) or bool(int(p.stats.get("flags", 0)) & Spells.F_INVISIBILITY)
		return unseen and a.get("yaw") != null and from_behind(a.global_position, float(a.get("yaw")), p.global_position)
	if ai.aware_of(p):
		return false
	return from_behind(a.global_position, float(a.get("yaw")), p.global_position)


## assumed (the original's from-behind test is not decoded: its callers never ask): the attacker is within +-90 degrees
## of the target's back, i.e. the target's facing. (attacker - target) < 0. Yaw 0 faces -z (monster_math.gd yaw_to).
static func from_behind(target_pos: Vector3, target_yaw: float, attacker_pos: Vector3) -> bool:
	var facing := Vector2(-sin(target_yaw), -cos(target_yaw))
	return facing.dot(Vector2(attacker_pos.x - target_pos.x, attacker_pos.z - target_pos.z)) < 0.0


## backstab: the resolve's stack argument (0x4241F [ebp+8]); _hit_test passes backstab_applies (the original's callers
## all pass 0).
func _resolve(a: Node, backstab := false) -> void:
	if a.has_method("on_attacked"):
		a.on_attacked(p)   # code: a swing at a waiting monster turns it hostile
	Character.train(p.stats, weapon_skill())   # code (0x424CB): every attack resolved, before the roll
	# The ready weapon's metal adds to the hit chance (Combat.METAL_HIT)
	var inv0: Variant = p.get("inventory")
	var w0: Variant = (inv0 as Object).get("weapon") if inv0 != null and weapon_type >= 0 else null
	var metal := Combat.metal_hit_bonus(int((w0 as Dictionary).get("material", -1)) if w0 is Dictionary else -1, Combat.pvp_game(p))
	var chance := Combat.hit_chance(p.stats, a.stats, weapon_skill(), Character.defence_skill(a.stats), hit_arg, false, metal)
	resolved += 1
	last_chance = chance
	var roll := rng.randi_range(0, 100)
	var floor_pct := backstab_percent(a) if backstab else 0   # code [ebp-0x30], 0 unless a backstab (0x4243D)
	if weapon_type >= 0 and roll >= Combat.fumble_threshold(chance):
		Sound.play(Sound.miss_id(a), a)   # code (0x42AC0, assumed: the fumble path plays the miss sound)
		fumble_effect(rng.randi_range(0, 99))   # code: a second roll decides the fumble's effect
		return
	if roll > chance:
		Sound.play(Sound.miss_id(a), a)   # code (0x42B80): a miss, by the target's flag
		return
	Character.train(p.stats, Character.CRITICAL_STRIKE)   # code (0x429A3): every hit, not only criticals
	var dmg: int
	var w_max := BARE_MAX
	var arg := dmg_arg   # code (0x49881): the sector's damage argument, punches too (it only scales a critical)
	# the target's armour at a weighted hit location, as a creature's blow on a player does (monster_ai
	# _resolve_hit); creatures carry none. The port had read 0 for everyone, so armour did nothing against players'
	# and bots' blows in deathmatch.
	var loc := Items.hit_location(rng.randi_range(0, 99))
	var armour: int = int(a.armour_at(loc)) if a.has_method("armour_at") else Character.armour(a.stats)
	if weapon_type < 0:
		dmg = Combat.melee_raw(rng.randi_range(BARE_MIN, BARE_MAX), true, false, 4,
			Character.skill(p.stats, Character.HAND_TO_HAND), armour, 0)
	else:
		var w := _weapon()
		w_max = int(w["max"])
		dmg = Combat.melee_raw(rng.randi_range(int(w["min"]), int(w["max"])), true, true, dmg_arg, 0, armour, 0)
	var ls: Variant = p.get("level_scripts")
	var inv: Variant = p.get("inventory")
	var play := int(ls.play) if ls != null else 1
	var weapon: Variant = inv.weapon if inv != null and weapon_type >= 0 else null
	var zeroed := CreatureSpecials.type_rule_applies(play, a) and CreatureSpecials.player_blow(play, a, weapon, dmg) == 0
	dmg = CreatureSpecials.player_blow(play, a, weapon, dmg)   # 0x426BF
	# code (0x42C18-0x42CF9): the local player's critical, else a strong hit (roll <= chance / 5) doubles the knockback
	var double_knock := Combat.strong_hit(roll, chance)
	if roll <= Combat.crit_threshold(p.stats, chance, false):
		var kind := Combat.crit_kind(rng.randi_range(0, 99))
		double_knock = kind == Combat.CRIT_REELING
		if kind == Combat.CRIT_STUN:
			# code: 0x42C93 writes +0x284 on any target, a remote player's copy too, but only the creature
			# swing check reads it (0x47600-0x47632); U2UAttack (0x6625F: slot, damage, knock, element) doesn't
			# carry it and the player's swing gate (0x495C4) has no such check, so a stunned player or bot
			# swings on as normal (the message still shows)
			if "stun_swings" in a:
				a.stun_swings = Combat.CRIT_STUN_SWINGS
		else:
			dmg = Combat.crit_damage(w_max, arg)
		crits += 1
		if a.has_method("heavy_hit"):
			a.heavy_hit()   # the struck player's view jolts (a figure carries it to its owner)
		var lines: Array = CreatureSpecials.flow().get("crit_messages", [])
		if kind < lines.size() and str(lines[kind]) != "":
			p.message.emit(str(lines[kind]))
	var material := int((weapon as Dictionary).get("material", 0)) if weapon is Dictionary else -1
	dmg = Combat.blow_scale(dmg, Character.skill(p.stats, weapon_skill()), int(p.stats["attributes"]["str"]), zeroed, material)
	if not zeroed and weapon_type >= 0:
		dmg = Combat.blunt_blow(dmg, weapon_skill(), a)   # a mace or staff on a Skeleton
	if zeroed:
		var said := str(CreatureSpecials.flow().get("zero_message", ""))
		if said != "":
			p.message.emit(said)   # code (0x42D5B-0x42D78): the zeroed blow's line, the local player only
	# code (0x42D93-0x42DB7): the blow is at least [ebp-0x30] percent of the target's maximum health (+0x6A); a zeroed
	# blow is zeroed again after it (0x42DDC), so the backstab floor never lifts it
	if not zeroed:
		dmg = maxi(dmg, backstab_floor(int(a.stats.get("wounds_max", 0)), floor_pct))
	if dmg > 0 and a.has_method("pvp_soak") and a != p:
		dmg = a.pvp_soak(dmg)   # a player or bot here meets the blow with its Shield (PvP); a figure's owner does
	if floor_pct > 0 and dmg > 0:
		p.message.emit(BACKSTAB_MESSAGE)   # Port: the backstab says so (the original never applies one)
	hits += 1
	Sound.play(Sound.hit_id(p), a)   # code (0x42BB9): the blow lands, by weapon type
	if p.has_method("break_invisibility"):
		p.break_invisibility()
	if dmg <= 0:
		pass   # code (0x42E46): a blow of 0 or less does nothing at all (no hurt sound, no hostility)
	elif a.has_method("push"):
		BotStats.source = "backstab" if floor_pct > 0 else "melee"   # 8-bots: the balance harness's counts
		if "hit_dir" in a:
			a.hit_dir = Combat.swing_knock_dir(p.global_basis, swing_drag)   # modern: knocked along the swing
		a.take_damage(dmg, p, double_knock)   # a creature: the knockback flag (0x42DBA: knock = damage x [0x3F7F80])
	else:
		BotStats.source = "backstab" if floor_pct > 0 else "melee"
		a.take_damage(dmg, p)
	if dmg > 0 and a.has_method("struck_at"):
		a.struck_at(loc)   # the struck piece wears, as under a creature's blow (monster_ai _resolve_hit)
	if dmg > 0 and a.has_method("fire_shield_burn"):
		a.fire_shield_burn(dmg, p)   # a body here with its Fire Shield up burns the attacker (PvP)
	if weapon_type >= 0:
		weapon_wear_on_hit()


## The backstab attempt (0x42A28-0x42A91), hit or miss: Backstabbing +1 (0x42A38), then rand() % 100 <= the chance
## (Character.backstab_chance) gives 100, otherwise the chance itself: the percent of the target's maximum health the
## blow does at least (a successful backstab kills).
func backstab_percent(a: Node) -> int:
	Character.train(p.stats, Character.BACKSTABBING)
	var def: Dictionary = a.stats
	var ai: Variant = a.get("ai")
	if ai != null and ai.get("caster") != null:   # a creature's +0x176 = its record +0x6C (0x46C10)
		def = def.duplicate()
		def["caster_level"] = int(ai.caster.caster_level())
	var att: Dictionary = p.stats
	if not Spells.original_stealth() and p.has_method("character_level"):
		# port fix (bug fixed by default): the player's +0x176 is 0 in single player (only network code writes it),
		# so 10 x (0 - creature level) made a backstab on anything above level 1-2 nearly hopeless; the attacker's
		# level is the character's own (+0x29F, player.gd character_level). Original mode keeps +0x176.
		att = att.duplicate()
		att["caster_level"] = int(p.character_level())
	var chance := Character.backstab_chance(att, def)
	return 100 if rng.randi_range(0, 99) <= chance else chance


func _weapon() -> Dictionary:
	var types: Array = tables.get("weapon_types", [])
	return types[weapon_type] if weapon_type >= 0 and weapon_type < types.size() else {}


## The ready weapon wears rand(1..4) one hit in three (code); destroyed, the player goes bare-handed.
## Returns true if it wore this hit.
func weapon_wear_on_hit() -> bool:
	var inv: RefCounted = p.get("inventory")
	if inv == null or inv.weapon == null or rng.randi_range(1, 3) != 1:
		return false
	var msg: String = inv.wear(inv.weapon, rng.randi_range(1, 4))
	if msg != "":
		ready_weapon(-1)
		p.message.emit(msg)
	return true


## A fumble's effect from its second roll 0-99 (code, 0x5134A): under 50 stumble 2000 ms; 50-89 the weapon
## loses a tenth of its maximum ("Your weapon is damaged."); 90+ it is knocked to the floor ("Your weapon is
## knocked from your hand!") and the player is bare-handed.
func fumble_effect(roll2: int) -> void:
	var inv: RefCounted = p.get("inventory")
	if roll2 < 50:
		ready_delay_ms = 2000.0   # code (0x42B00): 0x49738(2000), the ready delay
		if p.has_method("cam_stagger"):
			p.cam_stagger(ready_delay_ms)   # the view staggers while off balance
		# Port gap: its line (pointer 0xE82C5, shown at 0x42AF6), read from GAME.EXE (level_flow.json); without it the
		# two seconds without swings looked like a freeze
		var said := str(CreatureSpecials.flow().get("stumble_message", ""))
		if said != "":
			p.message.emit(said)
		return
	if inv == null or inv.weapon == null:
		return
	var w: Dictionary = inv.weapon
	if roll2 < 90:
		p.message.emit("Your weapon is damaged.")
		var msg: String = inv.wear(w, int(w["max_condition"]) / 10)
		if msg != "":
			ready_weapon(-1)
			p.message.emit(msg)
		return
	if world_items == null:
		return   # nowhere to drop it: keep it rather than lose it
	inv.remove(w)
	ready_weapon(-1)
	p.message.emit("Your weapon is knocked from your hand!")
	world_items.drop_item(p.global_position, w)
