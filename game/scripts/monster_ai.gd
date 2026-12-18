extends RefCounted
## Monster AI as GAME.EXE runs it (addresses there). Each physics frame think() picks a target, runs the current state
## and sets the monster's intents (or, on a node path, moves it directly as the game does). State numbers are the
## game's: 9 idle/decide · 8 chase (steer straight at the target) · 0 melee · 1 go to nearest node · 2 steer to that
## node, then plan a path · 3 follow the path · 13 wait (talkers; never attacks) · 14 pick a random heading · 15 walk
## it for 3 s · 4-6 walk off over the nodes to a far one, then 9 (or 13 after a flight: a player's blow can send a
## creature off, on_hurt). 7 (0x44AEB) is set by no data and no code: it waits like 13. Stealth (rule: bug fixes by
## default; Settings.original_stealth_backstab = the original's, no check): an unaware creature notices a sneaking
## player only through the notice check (_noticed, port design built on the designed but dead 0x40D87 / 0x460A9).
## Awareness is per creature and per player (aware_of). A creature that would attack (_hostile) becomes aware when a
## player in range is not hidden from it or when it targets the player; any creature when attacked or hurt by the
## player, when it starts a conversation with the player, or when a conversation's COMMAND sets its state. Only hostile
## creatures make the check: waiting ones (13, 4-7) pick the player as in v1.5 without becoming aware, so they can be
## backstabbed. must save _aware and _notice_at with the creature (an aware creature stays aware across a save).

const Combat := preload("res://scripts/combat.gd")
const Character := preload("res://scripts/character.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Items := preload("res://scripts/items.gd")
const MonsterCaster := preload("res://scripts/monster_caster.gd")
const Spells := preload("res://scripts/spells.gd")
const Stealth := preload("res://scripts/stealth.gd")
const Settings := preload("res://scripts/settings.gd")
const CreatureSpecials := preload("res://scripts/creature_specials.gd")
const TalkFlags := preload("res://scripts/talk_flags.gd")
const NodeGraph := preload("res://scripts/node_graph.gd")
const NetCodec := preload("res://scripts/net_codec.gd")

const REACH_PLAYER := 90      # code: melee when distance < 90 units against a player
const REACH_OTHER := 64       # code: < 64 against other actors
const SIGHT := 1024           # code: line of sight needs 3D distance <= 1024
const LOS_HEIGHT := 0.6       # assumed: the game offsets both ray ends by 30 units from positions not yet tied to feet
const ARRIVE_2D := 12         # code: goal reached within 12 units (2D) ...
const ARRIVE_DY := 60         # code: ... and 60 in height
const WAYPOINT := 24          # code: path waypoints count as reached within 24 units
const TURN_SNAP := 64         # code: turn snaps when within 64 angle units (2048 per turn) ...
const TURN_STEP := 128        # code: ... else turns 128 units per frame
const GAME_FPS := 30.0        # code: the game's frame rate is clamped to 8-30; per-frame rates use 30
## Physics frames per creature update.
static var tick_every := 2


## The game frame now: the physics frame / tick_every, so both halves of the creatures share one (as in the original,
## where every creature runs in the same frame).
static func game_frame() -> int:
	return Engine.get_physics_frames() / maxi(tick_every, 1)
const WANDER_MS := 3000       # code: state 15 walks a random heading for 3000 ms
const SWING_CHANCE := 85      # code: rand(0..100) < 85 starts a swing
## GAME.EXE leaves state 0 the moment the target is past the reach (0x4424A -> state 8), so a blow already on its way
## (it lands on attack frame 4, about 460 ms in for a Scamp) never lands on a player stepping back. Modern: a started
## swing keeps going while the target is within 1.5 x the reach and lands (rolls) at frame 4 if it still is; no more
## swings start (the swing checks are unchanged). Settings.original_combat_feel = the original.
const SWING_FOLLOW := 1.5
const SUMMON_HOLD := 1.6      # a summon stays in melee (walking and swinging) until this x reach
const HIT_FRAME := 4          # code: the blow lands on attack frame index >= 4
const PATH_BLOCK := 60         # code: an actor this close to the next path point blocks the path
const BLOCKED_AFTER := 0.3    # assumed: seconds without progress before steering counts as failed
const UNDER_2D := 60          # port: a chase this close (units, 2D) to a target it can't reach is under it ...
const UNDER_MS := 1000.0      # ... and this long there has failed (state 8)
const TALK_RANGE := 512       # code (0x487B5): a waiting talker speaks up within 512 units ...
const TALK_VIEW := 200        # code: ... when within 200 angle units (2048 per turn) of the player's facing
const TALK_CHANCE := 50       # code: rand(1..100) < 50 per check
const ENGAGE_MS := 1000       # port's choice: a chase this long before closing again counts as a new engagement

var m: Node                   # the monster body (monster.gd)
var graph: RefCounted         # node_graph.gd, or null
var activation := 1500        # level units (LEVELS.TXT column; code default 1500)
var rng := RandomNumberGenerator.new()
var state := 9
var target: Node = null
var swings := 0               # for tests: swings started
var attacks_resolved := 0     # for tests: hit rolls made
var path_mode := false        # true while following nodes (moved directly, no collision, as the game)

var _swinging := false
var _landed := false
var _goal := Vector3.ZERO
var _start_node := -1
var _target_node := -1
var _path := PackedInt64Array()
var _path_i := 0
var _last_pos := Vector3.ZERO
var _chase_failed := false   # code: +0x236, set when a chase's steering failed
var _stuck := 0.0
var _under_ms := 0.0         # time chasing (8) right under an unreachable target (UNDER_2D)
## GAME.EXE's chase (8) steers straight at the target whether it sees it or not, so a target that steps round a corner
## pulls it into the wall, where it slides or stalls until the steering counts as failed and a node path is planned.
## Modern: while the target is out of sight the chase steers to the spot it was last seen at (in sight from the
## creature by definition), and on reaching it without sight plans the node path at once (1). "Sight" for this is the
## body's: the sight line and two parallel lines a body radius to either side, 40 units up (the step's wall segment),
## are clear, so a target seen past a corner the body would grind on still counts as out of sight until the creature
## reaches the spot (melee and casting keep the code's sight line).
var _seen_at := Vector3.ZERO
var _seen_valid := false
var _confused_lead := 0.0   # a Confusion spell's walk runs longer than the usual 3 s
var caster: RefCounted       # monster_caster.gd: its spells (0x47645)
var _engaged := false        # closed to melee and not yet broken off (modern closing-growl rule)
var _chase_ms := 0.0         # time in the current chase (state 8)
var _aware := {}             # player instance id -> true: this creature knows of that player (Stealth, the backstab)
var _notice_at := {}         # player instance id -> clock_ms of the last notice roll the player passed
var notice_rolls := 0        # for tests: notice rolls made
## code (+0x226 bits 0x1000 / 0x2000): a stuck detector. 0x1000
## when state 1 finds the target's node in another area (0x443B2), 0x2000 when it starts a node path (0x444E4); every
## successful steering step clears both (0x45CF8, 0x45D29, 0x45DA9, 0x45E0F); both set at the end of an update and the
## state not 14 / 15 -> state 14, the 3 s random walk (0x44E97).
const STUCK_AREA := 0x1000
const STUCK_PATH := 0x2000
var stuck_flags := 0
## Modern, Settings.original_chase off: hurt by a player, the creature hunts that player for ALERT_MS (from the last
## blow) wherever they are: it keeps thinking beyond the activation radius (monster.gd _active) and picks that player
## at any distance (_pick_target). The original thinks only within the radius (0x451D8).
const ALERT_MS := 20000.0
var alert_by: Node = null
var alert_ms := 0.0
## Modern, Settings.original_talk_hostile: after a player's blow the creature refuses Select for TALK_GRUDGE_MS (from
## the last blow) and while it flees (refuses_talk); a timer, so a story talker hit by mistake can be talked to again
## later (talkers whose replies teleport, give items or end the level).
const TALK_GRUDGE_MS := 30000.0
var talk_grudge_ms := 0.0
var _steered := false        # last frame's intents asked the body to steer
var _steer_from := Vector3.ZERO


func _init(monster: Node, node_graph: RefCounted, activation_units: int, seed_value: int) -> void:
	m = monster
	graph = node_graph
	activation = activation_units
	rng.seed = seed_value
	caster = MonsterCaster.new(monster)


func think(delta: float) -> void:
	if _steered and (m.global_position - _steer_from).length() > 0.001:
		stuck_flags = 0   # the steering step the body took after last frame's think succeeded
	_steered = false
	_think(delta)
	if stuck_flags & (STUCK_AREA | STUCK_PATH) == STUCK_AREA | STUCK_PATH and state != 14 and state != 15:
		state = 14
	_steered = m.intents.has("move") and not path_mode
	_steer_from = m.global_position


func _think(delta: float) -> void:
	m.intents = {}
	path_mode = false
	caster.tick(delta)
	talk_grudge_ms = maxf(talk_grudge_ms - delta * 1000.0, 0.0)
	if alert_ms > 0.0:
		alert_ms -= delta * 1000.0
		if alert_ms <= 0.0 or alert_by == null or not is_instance_valid(alert_by) or alert_by.get("dead") == true:
			alert_ms = 0.0
			alert_by = null
	var had: Node = target
	target = _choose_target()
	if target != had:
		_engaged = false
		_seen_valid = false
	if state in WALK_OFF and _special() != 2:
		_engaged = false
		_walk_off(delta)   # needs no target: the walk is to nodes
		return
	if target == null:
		# code (0x44010 -> 0x44107 -> 0x44CAB): with no target the decide handler runs, its idle sound roll (0x44CC3)
		# included, every frame (the port keeps the state; the code sets 9)
		_anim_idle()
		if Settings.original_monster_sounds():
			_idle_roll(delta)
		else:
			_idle_now_and_then(delta)
		return
	var d := MonsterMath.dist3d(m.global_position, target.global_position)
	var in_range := d <= _reach(target)   # code (0x44225 / 0x44240): out of reach only when the distance is over it
	if target.get("team") == m.team and state in [9, 0, 8] and not _ally_cast(state):
		_follow_ally(in_range, delta)   # code (0x441BA): a target of its own team is walked to, never attacked
		return
	if _special() == 2:
		state = 9   # code (0x44123): +0x242 == 2 runs only the decide handler, every frame
	var was := state
	match state:
		9:
			# A creature with +0x242 == 2 turns to its goal point (+0x20E: the world origin from its spawn), which the
			# cast routine sets to the target's place (0x47665) each time it runs
			var sp2: bool = _special() == 2
			var facing := _face(goal if sp2 else target.global_position, delta)
			_anim_idle()
			_idle_roll(delta)
			var sight := _los(target)
			if sp2 and _at_peace():
				if sight:
					goal = target.global_position   # it watches the player, and does nothing else
			elif sp2 and sight and d < 90:   # units (dist3d), was 0.90: never true
				_growl_roll(delta)   # code (0x44D31-0x44D4B): within 90 units it rolls the attack sound, never swings
			elif sight and in_range:
				state = 0
			elif sight and caster.can_cast(true, target):
				# code (0x44D62): a caster in sight stands, turns to the target and casts once facing it; the decide
				# state's idle set stays on (0x44E4B overwrites the cast's selector)
				if facing:
					if sp2:
						goal = target.global_position
					caster.try_cast(target, false)
			elif sight:
				state = 8
			else:
				state = 1
		8:
			var sees := _los(target)
			if in_range and sees and not Settings.original_caster_melee():
				# In reach, a caster fights hand to hand as the decide state already has it (state 9 above); its
				# spells are for range. Settings.original_caster_melee keeps the code's order (0x44B23: the cast
				# first, in reach too)
				state = 0   # falls through to the melee entry after the match (its attack sound); no return
				_under_ms = 0.0
			elif caster.can_cast(sees, target):
				# code (0x44B23): a caster in sight stops chasing, turns to the target and casts once facing it
				_anim_idle()
				if _face(target.global_position, delta):
					caster.try_cast(target)
				return
			else:
				m.sprite.play("walk")
				if in_range and sees:
					state = 0
					_under_ms = 0.0
				elif _to_last_seen(sees and _body_clear(target), delta):
					pass
				else:
					_steer(target.global_position, delta)
					# port bug fix: under a target on a ledge above, out of reach, the chase turns round and round on the
					# spot (it keeps moving, so the steering never counts as blocked); there too it has failed
					var under := MonsterMath.dist2d(m.global_position, target.global_position) < UNDER_2D
					_under_ms = _under_ms + delta * 1000.0 if under else 0.0
					var circling := _under_ms >= UNDER_MS and not Settings.original_chase()
					if circling:
						_under_ms = 0.0
					if _blocked(delta) or circling:
						# code: steering failed -> path search (state 1, flagged) when in the target's node area,
						# else a random-heading walk (14)
						if graph != null and _same_area(target):
							_chase_failed = true
							state = 1
						else:
							state = 14
		0:
			if not in_range and _summon_fight() and d <= _reach(target) * SUMMON_HOLD:
				# A summon on a moving enemy keeps after it and swings as it goes, instead of stopping and walking on
				# every frame (the walk / stand flicker that never swung)
				_steer(target.global_position, delta)
				if not _swinging:
					m.sprite.play("walk")
				_melee(delta, false)
			elif not in_range and _swinging and not _landed and not Settings.original_combat_feel() \
					and d <= _reach(target) * SWING_FOLLOW:
				_face(target.global_position, delta)
				_melee(delta)   # a started swing plays out on a target just past the reach
			elif not in_range and caster.can_cast(_los(target), target):
				_swinging = false
				_anim_idle()
				caster.try_cast(target)   # code (0x4424A): out of reach, a caster casts where it stands
			elif not in_range:
				_swinging = false
				state = 8
			else:
				_face(target.global_position, delta)
				_melee(delta)
		1:
			# code (0x44371-0x44519). In sight, unless a chase just failed: the chase (also when coming from a path
			# whose target changed node)
			if not _chase_failed and _los(target):
				state = 8
			else:
				_plan_path()
		2:
			m.sprite.play("walk")
			if _arrived(_goal):
				_chase_failed = false   # code (0x44584): +0x236 and the tried list cleared
				_tried.clear()
				_target_node = _node_of(target)
				_path = graph.path(_start_node, _target_node)
				_path_i = 0
				if _path.is_empty() and not Settings.original_dead_end():
					# Its node has no route to the target's though both are in one area, so 2 -> 9 -> 1 -> 2 replanned
					# the same node each frame. The node goes on the tried list as a blocked one does (0x1BBC3), so
					# the next plan starts from the next nearest node; the list full -> the random walk (14).
					# Settings.original_dead_end keeps the code's loop
					if not _tried.has(_start_node):
						_tried.append(_start_node)
					state = 9 if _tried.size() < TRIED_MAX else 14
				else:
					state = 3 if _path.size() > 0 else 9
			else:
				_steer(_goal, delta, true)   # code (0x45843): the step goes at the node, so it is never circled
				if _blocked(delta):
					# code (0x4452F-0x44579): the node goes on the tried list (0x1BBC3) and the creature decides
					# again (9), so the next path starts from the next nearest node; the list full -> 14
					if _tried.has(_start_node) or _tried.size() < TRIED_MAX:
						if not _tried.has(_start_node):
							_tried.append(_start_node)
						state = 9
					else:
						state = 14
		3:
			# code (0x445F9-0x44792)
			_chase_failed = false
			_tried.clear()
			var now_node := _node_of(target)
			if now_node != _target_node:
				# the target moved to another node: a new path in the same area, else decide
				state = 1 if now_node >= 0 and graph.areas[now_node] == graph.areas[_target_node] else 9
			elif in_range and _los(target):
				state = 0
			elif _path_i >= _path.size():
				state = 9
			elif _follow_path(delta) and state == 3 and _los(target):
				# code (0x44703-0x4474A): the path is left for the chase only on reaching a waypoint (0x1B266 sets
				# 0x16BF20) with the target in sight, so a creature whose chase failed at a corner walks on round it
				Sound.monster_sound(m, 1, false)   # code (0x44735): leaving the path to chase, rand() <= 2000
				state = 8
		13, 7:
			# 13 waits (talkers). 7 (steer, then follow the path: 0x44AEB) is written by no code and no script or
			# spawn, so it isn't built: a creature put in it waits as 13.
			_face(target.global_position, delta)
			_anim_idle()
			if state == 13:
				_maybe_talk(target)
		14:
			# code (0x44847): a random heading, then the walk timed from the shared stamp (+0x256 = now, 0x4487F).
			m.yaw = rng.randi_range(0, 2047) * TAU / 2048.0
			caster.last_ms = caster.clock_ms
			if not Spells.original_effects():
				caster.last_ms -= _confused_lead
			_confused_lead = 0.0
			state = 15
		15:
			m.sprite.play("walk")
			m.intents = {"move": Vector2(0, 1)}
			if _blocked(delta):
				m.yaw = rng.randi_range(0, 2047) * TAU / 2048.0
			if caster.clock_ms - caster.last_ms > WANDER_MS:   # code (0x44892): now - stamp > 3000
				state = 9
		_:
			state = 9
	if _special() == 2:
		state = 9   # its decisions never reach another handler: it faces its target (and may cast), never chases or swings
	if state == 0 and was != 0:
		# code: closing to melee plays the attack sound: always from a chase or path (0x446C6 / 0x44C8F), on
		# rand() <= 2000 from the decide state (0x44D4B). Modern (Settings.original_monster_sounds): once per
		# engagement. A creature following the walking player at the edge of its reach flips 0 -> 8 -> 0 every
		# few frames (GAME.EXE too: reach < 90 in, > 90 out, no hysteresis), and each re-entry would growl.
		if not _engaged or _chase_ms >= ENGAGE_MS or Settings.original_monster_sounds():
			Sound.monster_sound(m, 1, was != 9)
		_engaged = true
	elif state == 8:
		_chase_ms = 0.0 if was != 8 else _chase_ms + delta * 1000.0
	elif state != 0:
		_engaged = false   # broke off (decide, path, wander, wait): the next closing is a new engagement
	if state != 8:
		_seen_valid = false   # a later chase starts from what it sees then


## Modern: the body's way straight to `t` is clear: two lines a body radius either side of the centre one, at the
## height of the step's wall segment (monster.gd BODY_SEGMENT_UP).
func _body_clear(t: Node) -> bool:
	if Settings.original_chase():
		return true
	var to: Vector3 = (t as Node3D).global_position - m.global_position
	to.y = 0.0
	if to.length() < 0.001:
		return true
	var side: Vector3 = Vector3(-to.z, 0.0, to.x).normalized() * float(m.sphere_radius())
	var up := Vector3(0, float(m.BODY_SEGMENT_UP), 0)
	var space: PhysicsDirectSpaceState3D = m.get_world_3d().direct_space_state
	for s: Vector3 in [side, -side]:
		_ray_q.from = m.global_position + up + s
		_ray_q.to = (t as Node3D).global_position + up + s
		if not space.intersect_ray(_ray_q).is_empty():
			return false
	return true


## Modern: the chase out of sight. True when it handled this frame: steering to where the target was last seen, or,
## arrived there still without sight, handing over to the node path (state 1). False: the code's chase (in sight,
## nothing seen yet, or original mode).
func _to_last_seen(sees: bool, delta: float) -> bool:
	if Settings.original_chase():
		return false
	if sees:
		_seen_at = target.global_position
		_seen_valid = true
		return false
	if not _seen_valid:
		return false
	if MonsterMath.dist2d(m.global_position, _seen_at) <= WAYPOINT:
		_seen_valid = false
		_chase_failed = false
		state = 1
		return true
	_steer(_seen_at, delta, true)
	if _blocked(delta):
		_seen_valid = false   # held short of it (another creature, a ledge): the code's failed chase
		_chase_failed = graph != null and _same_area(target)
		state = 1 if _chase_failed else 14
	return true


## State 1 out of sight or after a failed chase (code 0x4439D-0x44519): the target in another area -> the chase, or 9
## after a failed one; the creature's node (0x1A660: not on the tried list) the target's own -> the chase, or the
## random walk (14) after a failed one; else that node is steered to (2).
func _plan_path() -> void:
	_start_node = _node_of(m) if graph != null else -1
	if _start_node >= 0 and _tried.has(_start_node):
		_start_node = _nearest_untried()
	if _start_node < 0 and (Settings.original_chase() or not alerted()):
		state = 9
	elif _start_node < 0 or not _same_area(target):
		# a creature hurt by a player where the level has no path nodes (play 4's great hall) decided again and again
		# without a step; hunting that player it goes straight at them, as for one in another area below
		# code (0x4439D): no path can reach a target in another area: chase directly, or idle if a chase just failed
		stuck_flags |= STUCK_AREA   # code (0x443B2)
		if _chase_failed:
			_tried.clear()
			fled = false
		state = 9 if _chase_failed else 8
		_chase_failed = false
	elif _start_node == _node_of(target):
		# code (0x44480-0x444D5): it stands at the target's node: a straight chase, or after a failed one the random
		# walk, which takes it off the corner the chase was held on
		if _chase_failed:
			_tried.clear()
			fled = false
		state = 14 if _chase_failed else 8
		_chase_failed = false
	else:
		stuck_flags |= STUCK_PATH   # code (0x444E4): a node path starts
		_goal = graph.positions[_start_node]
		state = 2


## code (0x487B5): a waiting talker (state 13, a spawn with a talk code: 0x4697B) not yet marked (+0x13 bit 0x40),
## within 512 units of the player, faced by the player within 200 angle units and in line of sight, speaks up when
## the player's weapon could take a swing request (0x495C4) and no spell is ready ([0x16BFA4]); otherwise it checks
## again next frame. Then rand(1..100) < 50 starts the conversation itself (0x584C6); else it puts one of seven
## greetings (table 0xE82D1, rand 0-6, the creature's name for %s) on the message line. Either way it is marked:
## once per creature. In network play (0xF219F) it never greets.
func _maybe_talk(t: Node) -> void:
	if m.talked or m.talk_code == "" or m.conversation == null or not _is_player(t) or t.get("team") == m.team:
		return
	var coop: Node = m.get_tree().get_first_node_in_group("net_coop") if m.get("net_world") != null else null
	if t.is_in_group("net_remote") and coop == null:
		return   # another machine's player (talk in network play is off, 0x58056; modern co-op asks it)
	if MonsterMath.dist3d(m.global_position, t.global_position) > TALK_RANGE:
		return
	var facing: Vector3 = -t.global_basis.z
	var to_me: Vector3 = m.global_position - t.global_position
	var ang := absf(angle_difference(atan2(facing.x, facing.z), atan2(to_me.x, to_me.z)))
	if ang > TALK_VIEW * TAU / 2048.0 or not _los(t):
		return
	var combat: Variant = t.get("combat")
	if combat != null and combat.has_method("swing_ready") and not combat.swing_ready():
		return   # 0x495C4: mid-swing
	var t_caster: Variant = t.get("caster")
	if t_caster != null and t_caster.get("readied") is Dictionary and not (t_caster.readied as Dictionary).is_empty():
		return   # [0x16BFA4]: a spell is ready
	if rng.randi_range(1, 100) >= TALK_CHANCE:
		if coop != null or not m.conversation.has_method("greeting") or m.conversation.screen_open(t):
			return   # network play never greets; the port's screens and a dead player hide it
		var line: String = m.conversation.greeting(str(m.creature.get("name", "")), rng)
		if line == "" or not t.has_signal("message"):
			return
		m.talked = true
		# A greeting alone leaves it unaware of the player (no conversation engaged it), so a backstab stays open; the
		# conversation below still engages it
		var eng: Variant = m.conversation.get("engine")
		if not Settings.original_talk_greet() and eng != null and eng.has_method("narration_only") \
				and eng.narration_only(m.talk_code, str(t.sex()) if t.has_method("sex") else "B"):
			return   # Modern: every opening is a refusal (a narration line), so it never offers to talk
		t.message.emit(line)
		return
	if coop != null:
		if coop.invite(m, t):   # through the host's talk lock, to whichever machine's player it is
			m.talked = true
			make_aware(t)
		return
	if not m.conversation.can_start(t):
		return
	m.talked = true   # code: marked before the conversation opens
	make_aware(t)     # engaged: no backstab on a creature talking to the player
	m.conversation.start(m, t)


## The Confusion spell (0x283D9): state 14, its walk timer set 3 s short of the duration, so the random walk
## lasts the spell's duration.
func confuse(duration_ms: int) -> void:
	_swinging = false
	state = 14
	_confused_lead = -float(duration_ms - WANDER_MS)


## A stun cancels a swing in progress: if its blow hasn't landed it never will (code).
func cancel_swing() -> void:
	_swinging = false
	_landed = false


## Settings.original_victor_attack: the +0x242 == 2 creature and a player who hasn't hit it.
func _at_peace() -> bool:
	return _special() == 2 and not bool(m.stats.get("player_struck", false)) and not Settings.original_victor_attack()


## Hurt by `by`: a waiting monster (state 13) turns hostile (code: 13 -> 9). One caster kind (actor +0x24E ==
## 12, the creature table's index 12) turns itself invisible below 20% health (max x 51/256) and goes to
## state 14 (0x43FEE).
const INVISIBLE_KIND := 12
const FLEE_BELOW := 20               # code (0x433E0): health x 100 / the attacker's
const INVISIBLE_BELOW := 51          # code: / 256


func on_hurt(by: Node) -> void:
	if by != null:
		m.talk_struck()
	make_aware(by)   # hit or swung at (on_attacked): it knows of the attacker
	var by_player: bool = by != null and is_instance_valid(by) and by.get("stats") is Dictionary \
			and (by.stats as Dictionary).get("player", false)
	if by_player and by.get("team") != m.team and by.get_instance_id() != int(m.get_meta("summoner", 0)):
		alert_by = by   # it hunts the player who hurt it (modern)
		alert_ms = ALERT_MS
	if by_player and not Settings.original_talk_hostile():
		m.talked = true                    # it never greets or opens a conversation itself after a blow
		talk_grudge_ms = TALK_GRUDGE_MS    # and refuses Select for a while (refuses_talk)
	# code (0x43345-0x4336F): only a player's blow (the local player, or a remote one, kind 0x43) does the rest
	if by_player:
		if _special() == 2:
			m.stats["player_struck"] = true   # saved with it
		if state in [13, 7]:
			state = 9   # code (0x43372): 13 -> 9; 7 is never set by the game (no data or code writes it) and waits
		# code (0x4338B-0x433AE): a creature walking off (4, 5, 6) keeps going; else the flight (0x433B0-0x4340E):
		# its health x 100 / the attacker's (100 when that is 0) under 20 and rand(0..100) < its Intelligence (+0x24)
		# -> state 4 with +0x2DE set, so the walk off ends waiting (13)
		if not state in WALK_OFF:
			var theirs := int((by.stats as Dictionary).get("wounds", 0))
			var ratio: int = int(m.stats.get("wounds", 0)) * 100 / theirs if theirs != 0 else 100
			if ratio < FLEE_BELOW and rng.randi_range(0, 100) < int(m.stats["attributes"].get("int", 0)):
				_swinging = false
				state = 4
				fled = true
	var st: Dictionary = m.stats
	if m.creature_type() == INVISIBLE_KIND and not int(st.get("flags", 0)) & Spells.F_INVISIBILITY \
			and int(st.get("wounds", 0)) > 0 and int(st["wounds"]) < int(st.get("wounds_max", 0)) * INVISIBLE_BELOW / 256:
		st["flags"] = int(st.get("flags", 0)) | Spells.F_INVISIBILITY
		_swinging = false
		state = 14


## Swung at, hit or miss (code 0x42746, the melee resolver 0x4241F): a waiting creature (13) turns to 9 whoever
## swung; it knows of the attacker.
func on_swung(by: Node) -> void:
	m.talk_struck()
	make_aware(by)
	if state in [13, 7]:
		state = 9


## Melee reach (code): 90 units against a player, 64 against any other actor. A creature's step (cbody, monster.gd
## `body_move`) closes to 40 units of another actor's feet as in the code (0x2B502), so the code's 64 holds.
func _reach(t: Node) -> int:
	if _is_player(t):
		return REACH_PLAYER
	if t.has_method("sphere_radius") and not Settings.original_actor_spacing():
		# Modern: creatures keep their bodies' radii apart (monster.gd _actor_at), so the reach starts there
		var apart := int((float(m.sphere_radius()) + float(t.sphere_radius())) * 100.0)
		return REACH_OTHER + maxi(apart - ORIGINAL_TOUCH, 0)
	if t is CharacterBody3D and (t as CharacterBody3D).collision_layer & 4 == 0:
		# a bot or remote player: its own move is physics, so the creature stops at the two bodies' radii (port rule)
		var r: Variant = t.get("body_radius")
		var touch := int((float(m.body_radius) + (float(r) if r is float else 0.0)) * 100.0)
		return REACH_OTHER + maxi(touch - ORIGINAL_TOUCH, 0)
	return REACH_OTHER


const ORIGINAL_TOUCH := 40   # code (0x2B502): a move ending within 40 units of another actor is refused


static func _is_player(t: Node) -> bool:
	var ts: Variant = t.get("stats")
	return ts is Dictionary and bool(ts.get("player", false))


## Actors given a target this physics frame (code: 0x45377 resets every target to -1 each frame; 0x48476 sets the
## picker's and, mutually, 0x486CE the chosen actor's). Shared by every creature, cleared on a new game frame.
static var _claims := {}
static var _claims_frame := -1


static func claims() -> Dictionary:
	var f := game_frame()
	if f != _claims_frame:
		_claims.clear()
		_claims_frame = f
	return _claims


## This frame's target (0x483FF runs 0x48476 for each creature still without one): a creature already given one
## this frame by another's pick keeps it; otherwise it picks, and the chosen actor, if it has no target yet this
## frame, is given this creature (0x486CE). With no candidate, a creature on a player's team targets the nearest
## such player (0x4853A), else none.
func _choose_target() -> Node:
	var cl := claims()
	var me := m.get_instance_id()
	if focus != null:
		if _focus_ok():
			cl[me] = true
			return focus
		focus = null   # dead, gone, hidden or out of its range: free again
	if not _summon_fight() and cl.has(me) and target != null and is_instance_valid(target) and not bool(target.get("dead")) and not _cloaked(target) \
			and not NetCodec.shield_hidden(target):
		return target
	var t := _pick_target()
	if t != null and _summon_fight() and target != null and target != t and is_instance_valid(target) \
			and not bool(target.get("dead")) and target.get("team") != m.team and m.targets.has(target) \
			and MonsterMath.dist3d(m.global_position, target.global_position) \
				<= MonsterMath.dist3d(m.global_position, t.global_position) + 100:
		t = target   # a summon keeps its enemy unless another is a step (100 units) nearer
	if t == null:
		t = _ally_player()
		if t != null:
			cl[me] = true
		return t
	cl[me] = true
	var tid := t.get_instance_id()
	if not _aware.has(tid) and _hostile():
		_aware[tid] = true   # targeted to attack: it knows of it from now on (Stealth; unused for creatures)
	if not cl.has(tid):
		cl[tid] = true
		var tai: Variant = t.get("ai")
		if tai != null:
			tai.target = m
	return t


## The one its summoner struck (level_viewer.gd note_strike); kept while alive, in sight (not invisible, cloaked or
## shielded) and within its activation radius.
var focus: Node = null


func _focus_ok() -> bool:
	if not is_instance_valid(focus) or bool(focus.get("dead")) or not focus.is_inside_tree() or focus.get("team") == m.team:
		return false
	var ts: Variant = focus.get("stats")
	if ts is Dictionary and Spells.unseen(ts, m.stats):
		return false
	if NetCodec.shield_hidden(focus):
		return false
	return MonsterMath.dist3d(m.global_position, focus.global_position) <= activation


## A target cloaked by Chameleon / Shadow is dropped even when it claimed this creature first.
func _cloaked(t: Node) -> bool:
	var ts: Variant = t.get("stats")
	return ts is Dictionary and Stealth.cloaked(ts) and Spells.unseen(ts, m.stats)


## The candidate (m.targets: the level's actors of other teams) to go for (0x48476 sorted by 0x48231): one with no
## target yet this frame first, then the nearer in 100-unit steps (3D approximation, 0x45F99); within a step the list
## order (the comparator's later tie rules on the summoned flag and the player type never swap, and the +0x246 key is
## not decoded: skipped, a assumed). Only actors within the activation radius count. Stealth: a sneaking player this
## creature is not yet aware of counts only once the notice check passes (_noticed). In the original sneaking changes
## nothing here (activation 0x451D8 is distance only, and the one test of the hidden flag, 0x460A9 from 0x44CEB,
## returns +-30, both read as true); Settings.original_stealth_backstab keeps that.
func _pick_target() -> Node:
	var cl := claims()
	var best: Node = null
	var best_key := 1 << 30
	# perf: read once (nothing in the loop moves this creature, changes its team or its state)
	var at: Vector3 = m.global_position
	var my_team: Variant = m.team
	var hostile := _hostile()
	var summon := _summon_fight()
	var summoner: int = int(m.get_meta("summoner", 0))
	for t in m.targets:   # untyped: a freed creature can still be listed until the next refresh
		if not is_instance_valid(t) or t.get("team") == my_team or t.get("dead") == true:
			continue
		if summoner != 0 and t.get_instance_id() == summoner:
			continue   # a deathmatch summon on its own side never turns on its summoner
		if not t.is_inside_tree() or not t.is_physics_processing():
			continue
		var hid: Variant = t.get("_hidden_ms")
		if hid is float and hid > 0.0:
			continue   # TELEPORT_n: gone for now
		var ts: Variant = t.get("stats")
		if ts is Dictionary and Spells.unseen(ts, m.stats):
			continue   # invisible, or cloaked by Chameleon / Shadow (stealth.gd)
		if NetCodec.shield_hidden(t):
			continue   # under a respawn shield (net_codec.gd)
		var d := MonsterMath.dist3d(at, t.global_position)
		if d > activation and not (t == alert_by and alerted()):
			continue
		var tid: int = t.get_instance_id()
		if ts is Dictionary and ts.get("player", false) and hostile and not _aware.has(tid):
			# Stealth: a hostile creature notices a sneaking player only through the check; any player in range that
			# is not hidden makes it aware, chosen as its target or not (no backstab on a busy creature). A waiting
			# creature picks the player as in v1.5 without becoming aware (it can still be backstabbed).
			if not _noticed(t):
				continue
			_aware[tid] = true
		var key := (1 << 24 if cl.has(tid) and not summon else 0) + d / 100   # a summon takes the nearest
		if key < best_key:
			best = t
			best_key = key
	return best


# --- Stealth (rule: bug fixes by default) ---------------------------------------------------------------------------
## The original's design, decoded but never reached: at each 5 s tick
## 0x40D87 sets the hidden flag = sneaking and (not moved in the window, or rand(1..100) < Stealth), and 0x460A9 has a
## creature see its target anyway when the target is within 300/2048 of its heading and in its line of sight
## (+0x226 & 4, set by 0x4870C). The port runs that per creature and adds what the manual names (port design):
## illumination, worn armour and the creature's level as perception, and the distance. Port design: awareness is not
## shared (a creature that notices does not alert the others by noise or call).
const NOTICE_MS := 5000      # code design: the hidden flag is rolled at the 5 s tick (0x40C9A -> 0x40D87); per creature here
const VIEW := 300            # code design (0x4610C): in view within 300 of 2048 angle units of the creature's heading
const NOTICE_STEP := 50      # port design: +1 to hide per 50 units beyond melee reach
const PERCEPTION := 5        # port design: -5 per creature level (+0x176, as in the backstab's 0x42A3D)
const HIDE_CAP := 95         # port design (the backstab's cap, 0x42A60)


## A creature that would attack (Stealth applies): not waiting (13: talkers, which start their conversations from
## their side, 0x487BA), not walking off (4-6) and not in the unbuilt state 7, which waits too. Waiting creatures
## target the player exactly as in v1.5. Port design.
func _hostile() -> bool:
	return not (state in [13, 4, 5, 6, 7])


## True once this creature knows of `t` (noticed it, targeted it, or was attacked or hurt by it). Shared by the
## notice check and the backstab (player_combat.gd backstab_applies): an unaware creature is the one place both read.
func aware_of(t: Node) -> bool:
	return t != null and _aware.has(t.get_instance_id())


## Hunting the player who hurt it (modern only).
func alerted() -> bool:
	return alert_ms > 0.0 and alert_by != null and is_instance_valid(alert_by) and not Settings.original_chase()


## Modern; Settings.original_talk_hostile: the original talks whatever, 0x4D005: Select is refused while the creature
## is angry from a player's blow (TALK_GRUDGE_MS) or fleeing after one (+0x2DE). and while it hunts a player it knows
## of (a hostile scamp attacking was talked to; in co-op it then hit its speaker out of the conversation).
func refuses_talk() -> bool:
	return not _at_peace() and not Settings.original_talk_hostile() and (talk_grudge_ms > 0.0 or fled or hunting_player())


## The manual says the odds of impressing someone in conversation follow the player's Personality; GAME.EXE's scripts
## have no rolls. The refusals a Personality roll can talk round (player.gd talk_round): angry from a blow or hunting a
## player. A fleeing creature always refuses.
func refusal_rollable() -> bool:
	return refuses_talk() and not fled


## Chasing (8, or along the nodes 1-3) or fighting (0) a player it knows of; idle (9) and wandering (14, 15) aren't.
func hunting_player() -> bool:
	return state in [0, 1, 2, 3, 8] and target != null and is_instance_valid(target) and _is_player(target) and aware_of(target) \
			and target.get("team") != m.team


func make_aware(t: Node) -> void:
	if t != null and is_instance_valid(t):
		_aware[t.get_instance_id()] = true


## port design: the percent chance a sneaking player stays hidden from one roll: the player's Stealth (code design:
## rand(1..100) < Stealth, 0x40DAC), +1 per 50 units beyond melee reach, - the shade level at the player (0-31, the
## lantern included when lit), - half the worn armour's weight in kg, - 5 x the creature's level; 0..95.
static func hide_chance(stealth: int, d_units: float, shade: int, armour_kg: int, level: int) -> int:
	var c := stealth + int(maxf(d_units - REACH_PLAYER, 0.0)) / NOTICE_STEP - shade - armour_kg / 2 - PERCEPTION * level
	return clampi(c, 0, HIDE_CAP)


func hide_chance_for(p: Node) -> int:
	return hide_chance(Character.skill(p.stats, Character.STEALTH), MonsterMath.dist3d(m.global_position, p.global_position),
		int(p.illumination()), int(p.worn_armour_kg()), caster.caster_level())


## code design (0x4610C): `t` within VIEW of this creature's heading.
func in_view(t: Node) -> bool:
	var off := wrapf(MonsterMath.yaw_to(m.global_position, t.global_position) - m.yaw, -PI, PI)
	return absf(off) * 2048.0 / TAU < VIEW


## The notice check for an unaware creature and player `t` (port design). Not sneaking, or faster than half
## the walking speed (player.gd stealthy), or in original mode: noticed, as today (no roll). Otherwise one roll per
## NOTICE_MS on this creature's clock (its think tick; nothing runs per frame beyond the clock compare); between rolls
## the player stays hidden. A roll: in view and in sight = noticed (code design 0x46175); the player not moved in this
## 5 s window nor the last = hidden (code design 0x40DA3; the port reads the window mid-way, so the previous one counts
## too); else hidden when rand(1..100) < hide_chance (0x40DAC's compare).
func _noticed(t: Node) -> bool:
	if Spells.original_stealth() or not t.has_method("stealthy") or not t.stealthy():
		return true
	var id := t.get_instance_id()
	var last: Variant = _notice_at.get(id)
	if last != null and caster.clock_ms - float(last) < NOTICE_MS:
		return false
	notice_rolls += 1
	var seen := false
	if in_view(t) and _los(t):
		seen = true
	elif int(t.get("moved_steps")) > 0 or int(t.get("moved_last_window")) > 0:
		seen = rng.randi_range(1, 100) >= hide_chance_for(t)
	if seen:
		_notice_at.erase(id)
		make_aware(t)
	else:
		_notice_at[id] = caster.clock_ms
	return seen


## code (0x4853A): no candidate, and this creature is on a player's team: it targets that player (the nearest, for
## co-op).
func _ally_player() -> Node:
	var best: Node = null
	var best_d := 1 << 30
	for t in m.players:
		if not is_instance_valid(t) or t.get("team") != m.team or t.get("dead") == true or not t.is_inside_tree():
			continue
		var d := MonsterMath.dist3d(m.global_position, t.global_position)
		if d < best_d:
			best = t
			best_d = d
	return best


## Original mode only (Settings.original_ally_casters): the decide (9, 0x44D62) and chase (8, 0x44B23) states cast at
## the target with no team test, so an allied caster in sight casts at the player it targets (0x4853A). The melee
## state (0, 0x441BA) tests the team first and never casts at an ally. The port's default (the bug fix) follows.
func _ally_cast(st: int) -> bool:
	return st in [9, 8] and Settings.original_ally_casters() and caster.can_cast(_los(target))


## code (0x441BA-0x4420A, melee state 0): a target of the creature's own team is not attacked; its position becomes
## the goal and the creature walks there (it follows the player). Port: it stops at melee reach rather than pressing
## into the player, and chases (8) until then; never casts at it (monster_caster.gd guards too).
func _follow_ally(in_range: bool, delta: float) -> void:
	_swinging = false
	if in_range:
		state = 0
		_face(target.global_position, delta)
		_anim_idle()
		return
	state = 8
	m.sprite.play("walk")
	_steer(target.global_position, delta)
	if _blocked(delta) and graph != null and _same_area(target):
		state = 1   # the path states lead back here once it is in sight


## A summoned creature goes for the nearest enemy, ignoring whether another creature already fights it, and fights a
## moving one (state 0's SUMMON_HOLD).
func _summon_fight() -> bool:
	return m.is_in_group("summons") and not Settings.original_summon_fight()


## code +0x242 (monster.gd `special`), read once (perf: the dynamic lookup ran twice per use, several times a frame).
func _special() -> int:
	var s: Variant = m.get("special")
	return int(s) if s != null else 0


## One ray query reused by _los and _floor_under (perf: they ran every frame for every awake creature, each making a
## new query object). Same mask (world) and defaults as PhysicsRayQueryParameters3D.create(from, to, 1).
var _ray_q := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1)


func _los(t: Node) -> bool:
	if MonsterMath.dist3d(m.global_position, t.global_position) > SIGHT:
		return false
	var up := Vector3(0, LOS_HEIGHT, 0)
	_ray_q.from = m.global_position + up
	_ray_q.to = t.global_position + up
	return m.get_world_3d().direct_space_state.intersect_ray(_ray_q).is_empty()


## Turn towards `p` at the game's rate: snap within 64 angle units, else 128 units per (30 Hz) frame.
## True when this frame's turn ends facing it (code 0x456E1: the heading reaches the goal's).
func _face(p: Vector3, delta: float) -> bool:
	var diff := wrapf(MonsterMath.yaw_to(m.global_position, p) - m.yaw, -PI, PI)
	var units := diff * 2048.0 / TAU
	if absf(units) <= TURN_SNAP:
		m.intents["yaw_delta"] = diff
		return true
	m.intents["yaw_delta"] = signf(diff) * minf(absf(diff), TURN_STEP * GAME_FPS * delta * TAU / 2048.0)
	return false


# --- 4-6: walking off over the node network (GAME.EXE 0x44797 / 0x448EE / 0x44A7C) ---------------------------------
## The talk command COMMAND c_4 and a hurt creature's flight (0x43401, on_hurt) set state 4: 4 (0x44797): the nearest
## node in the creature's area that isn't on its tried list (0x1A660) becomes the goal -> 5; none -> 9. 5 (0x448EE):
## steer to it. Reached: the tried list is cleared and a random node of the area 1000-10000 units away (else 500-10000,
## 0x1A554; 3D approximation from the creature) is picked, the path there planned (0x1B6F6) -> 6; none -> 9. Blocked:
## the goal node goes on the tried list (11 places, 0x1BBC3) -> 4 for the next nearest; the list full -> 14 (the random
## walk). 6 (0x44A7C): follow the path (0x1B266, as state 3: no level collision); at its end 13 after a flight (+0x2DE,
## cleared), else 9. Port: a path lost to another actor in the way (0x2B502) ends the walk the same way (assumed). Kept
## on purpose: GAME.EXE's end test (0x16BF20, also set at each waypoint) may end the walk at the second node; the port
## walks the whole path to the far node, so a creature sent off visibly leaves.
const WALK_OFF := [4, 5, 6]
const FAR_MIN := 1000         # code (0x44958): units
const FAR_MIN_RETRY := 500    # code (0x449AE)
const FAR_MAX := 10000        # code (0x44958 / 0x449AE)
const TRIED_MAX := 11         # code: the list at +0x2C4 holds 11 node words
var fled := false             # code +0x2DE: walking off after a hurt (then it waits in 13)
var _tried: Array[int] = []   # code +0x2C4: nodes this walk could not reach
var _walk_node := -1          # code +0x23A: the walk's node (the goal of 5, then the far node)


func _walk_off(delta: float) -> void:
	match state:
		4:
			_anim_idle()
			_walk_node = _nearest_untried() if graph != null else -1
			if _walk_node < 0:
				state = 9
			else:
				_goal = graph.positions[_walk_node]
				state = 5
		5:
			m.sprite.play("walk")
			if _arrived(_goal):
				_tried.clear()
				var far := _nodes_between(FAR_MIN, FAR_MAX)
				if far.is_empty():
					far = _nodes_between(FAR_MIN_RETRY, FAR_MAX)
				if far.is_empty():
					state = 9
					return
				var to: int = far[rng.randi_range(0, far.size() - 1)]
				_path = graph.path(_walk_node, to)
				_path_i = 0
				_walk_node = to
				state = 6
			else:
				_steer(_goal, delta, true)
				if _blocked(delta):
					if _tried.has(_walk_node) or _tried.size() < TRIED_MAX:
						if not _tried.has(_walk_node):
							_tried.append(_walk_node)
						state = 4
					else:
						state = 14
		6:
			_tried.clear()
			_follow_path(delta)
			if state != 6:
				state = 13 if fled else 9
				fled = false


## The area of the creature's own node (-1: any).
func _walk_area() -> int:
	var n := _node_of(m)
	return graph.areas[n] if n >= 0 else -1


## code (0x1A660): the game's nearest node (graph.nearest's cells and score) in the creature's area, not tried.
func _nearest_untried() -> int:
	var p: Vector3 = m.global_position
	var area := _walk_area()
	var c := Vector2i(floori(p.x / NodeGraph.CELL), floori(p.z / NodeGraph.CELL))
	var best := -1
	var best_score := INF
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for i: int in graph.grid.get(c + Vector2i(dx, dz), []):
				if _tried.has(i) or (area >= 0 and graph.areas[i] != area):
					continue
				var n: Vector3 = graph.positions[i]
				var score := float(MonsterMath.dist2d(p, n)) + 8.0 * absf(p.y - n.y) * 100.0
				if score < best_score:
					best_score = score
					best = i
	return best


## code (0x1A554): the nodes of the creature's area within lo..hi units of it (3D approximation).
func _nodes_between(lo: int, hi: int) -> Array:
	var area := _walk_area()
	var out := []
	for i in graph.size():
		if area >= 0 and graph.areas[i] != area:
			continue
		var d := MonsterMath.dist3d(m.global_position, graph.positions[i])
		if d >= lo and d <= hi:
			out.append(i)
	return out


## Turn towards `p` and step. code (0x45843): the step goes along the angle from the creature to its goal (0x1E711 ->
## 0x1B975), not along the heading, and ends on the goal when it is within the step. The port steps along the heading,
## which at the turn rate circles a point 20-35 units out, outside the 12-unit arrival; so for the walk-off's node
## (`at_goal`: state 5) the step goes at the goal as in the code (a creature sent to a node went round it for ever).
## State 2's node is stepped at the same way. The chase (8) and the random walk (15) still step along the heading
## (port: the target moves, and the walk's goal is its heading).
func _steer(p: Vector3, delta: float, at_goal := false) -> void:
	_face(p, delta)
	m.intents["move"] = Vector2(0, 1)
	if at_goal:
		m.intents["toward"] = p


func _arrived(p: Vector3) -> bool:
	return MonsterMath.dist2d(m.global_position, p) <= ARRIVE_2D and absf(m.global_position.y - p.y) * 100.0 <= ARRIVE_DY


## True once the body has made almost no progress for BLOCKED_AFTER seconds while trying to move.
func _blocked(delta: float) -> bool:
	var moved: float = (m.global_position - _last_pos).length()
	_last_pos = m.global_position
	_stuck = _stuck + delta if moved < 0.3 * m.walk_speed * delta else 0.0
	if _stuck >= BLOCKED_AFTER:
		_stuck = 0.0
		return true
	return false


## Path speed = (Spd + 50) units/s; the game interpolates without level collision (code, 0x1B6C2).
## True when this step reached a waypoint other than the path's first (the node the creature set out from: 0x1B266
## heads for point index + 1 from the start) and last (code: 0x16BF20 set to the next index).
func _follow_path(delta: float) -> bool:
	if _path_i >= _path.size():
		state = 9
		return false
	m.sprite.play("walk")
	path_mode = true
	var wp: Vector3 = graph.positions[_path[_path_i]]
	if MonsterMath.dist2d(m.global_position, wp) <= WAYPOINT:
		_path_i += 1
		return _path_i >= 2 and _path_i < _path.size()
	m.yaw = MonsterMath.yaw_to(m.global_position, wp)
	m.rotation.y = m.yaw   # walker._walk is skipped on paths; the sprite's facing reads this transform
	var speed: float = (m.stats["attributes"]["spd"] + 50) / 100.0
	var step: Vector3 = wp - m.global_position
	var next: Vector3 = m.global_position + step.normalized() * minf(step.length(), speed * delta)
	next = _floor_under(next)   # code: floor snap (0x45E32); straight lines between nodes cut under stairs
	if _actor_near(next, wp):
		state = 9   # code: the path is lost when another actor is in the way (0x2B502, 60 units)
		return false
	m.global_position = next
	return false


## Another living actor within 60 units (3D approximation) of `p` or `q` (code, 0x2B502). Path-following
## ignores walls and doors, as in the original (0x1B266); only actors block it.
func _actor_near(p: Vector3, q: Vector3) -> bool:
	for a: Node in m.get_tree().get_nodes_in_group("actors"):
		if a == m or a.dead:
			continue
		var at: Vector3 = a.global_position
		if absf(at.x - p.x) > 1.0 and absf(at.x - q.x) > 1.0:
			continue   # cheap reject: 60 units is well under a metre on either axis
		if MonsterMath.dist3d(p, at) <= PATH_BLOCK or MonsterMath.dist3d(q, at) <= PATH_BLOCK:
			return true
	return false


## A creature a talk turns hostile (dialogue_actions.gd MONSTERATTACK) attacks a steady TALK_BEAT_MS after it acts (the
## talk closed: single player runs again), not after the code's random wait: its first swing check comes due then, and
## its first cast then skips the chance roll. Original keeps the code's wait.
const TALK_BEAT_MS := 500.0
func attack_now() -> void:
	if Settings.original_caster_melee():
		return
	caster.last_ms = caster.clock_ms - float((100 - int(m.stats["attributes"]["spd"])) * 5) + TALK_BEAT_MS
	caster.sure_next = true
	caster.sure_at = caster.clock_ms + TALK_BEAT_MS


func _melee(_delta: float, idle := true) -> void:
	if not _swinging:
		if idle:
			_anim_idle()
		# A creature that closes after chasing longer than that checks on its first melee frame.
		if caster.clock_ms - caster.last_ms > (100 - m.stats["attributes"]["spd"]) * 5:
			caster.last_ms = caster.clock_ms
			if rng.randi_range(0, 100) < SWING_CHANCE and _stun_skip():
				_swinging = true
				_landed = false
				swings += 1
				# code (0x44311, state 0 in reach): the attack sound on rand() <= 2000. Rolled at each swing start
				# (whether the original rolls per frame or per swing isn't decoded; per frame at 6% would growl
				# several times a second)
				Sound.monster_sound(m, 1, false)
				m.sprite.play("attack", false)
		return
	if not _landed and (m.sprite.frame_index >= HIT_FRAME or m.sprite.frame_count() <= HIT_FRAME):
		_landed = true
		_resolve_hit(target)
	if m.sprite.finished or m.sprite.frame_count() == 0:
		_swinging = false


## code (0x47600-0x47632): a swing check that passes still skips the swing while the creature's +0x284 (set to 2 by
## the player's stunning critical, 0x42C93) is 1-2, counting it down; 3 or more resets it. True = swing.
func _stun_skip() -> bool:
	var n := int(m.get("stun_swings") if m.get("stun_swings") != null else 0)
	if n == 0:
		return true
	m.stun_swings = n - 1 if n < 3 else 0
	return false


func _resolve_hit(t: Node) -> void:
	var ts: Dictionary = t.get("stats") if t.get("stats") != null else {}
	if ts.is_empty():
		return
	if Spells.is_player(ts) and int(ts.get("flags", 0)) & Spells.F_ETHEREAL:
		return   # code (0x2C2BF and the melee path): a blow on an ethereal player does nothing
	Character.train(ts, Character.DODGING)   # code (0x4284B): every attack on the player, hit or miss (players only)
	var attack: Array = m.stats["attack"]
	var ducked: bool = Spells.is_player(ts) and t.has_method("ducked") and t.ducked()   # code (0x4289C)
	var chance := Combat.hit_chance(m.stats, ts, int(attack[2]), Character.defence_skill(ts), 4, ducked)  # code: power 4
	attacks_resolved += 1
	var roll := rng.randi_range(0, 100)
	if roll > chance:
		Sound.play(Sound.miss_id(t), t)   # code (0x42B80): a miss, by the target's flag
	else:
		Sound.play(Sound.hit_id(m), t)   # code (0x42BB9): the blow lands, by the creature's type
		Stealth.reveal(m.stats)   # a landed blow reveals a Chameleon / Shadow creature for 3 s
		var loc := Items.hit_location(rng.randi_range(0, 99))   # code: weighted hit location
		var armour: int = t.armour_at(loc) if t.has_method("armour_at") else Character.armour(ts)
		# code (0x42621): the doubled blow is soaked by the target's Shield first (worn down by what it takes; a
		# blow it takes whole does nothing more), then armour at the hit location
		var raw := Combat.melee_damage(rng.randi_range(int(attack[0]), int(attack[1])), false, true, 4, 0, 0, 0)
		var soaked := int(ts.get("shield", 0)) > raw   # code (0x42633-0x42652): the whole blow -> no rules below
		var after_shield := Spells.shield_absorb(ts, raw)
		var dmg := 0   # a soaked blow: nothing more (0x42652 returns before 0x42E2F; the port still reports a 0)
		var double_knock := false
		if not soaked:
			dmg = after_shield - armour   # not floored (0x4267F): blow_scale raises it to at least 1
			var lsn: Variant = m.get_tree().get_first_node_in_group("level_scripts") if m.is_inside_tree() else null
			var play: int = int(lsn.play) if lsn != null else 1
			var zeroed := CreatureSpecials.type_rule_applies(play, t)   # a creature never holds the weapon: always 0
			dmg = CreatureSpecials.player_blow(play, t, null, dmg)   # code (0x426BF): a creature has no such weapon
			dmg = CreatureSpecials.attacker_blow(m, TalkFlags.session(), dmg)   # code (0x42710): +0x242 == 1
			# code (0x42CED-0x42CF9): no critical for a creature; a roll at or under chance / 5 doubles the knockback.
			# Then the skill and Strength terms for every blow (0x42D03-0x42D52, Combat.blow_scale; no weapon item)
			double_knock = Combat.strong_hit(roll, chance)
			dmg = Combat.blow_scale(dmg, Character.skill(m.stats, int(attack[2])), int(m.stats["attributes"]["str"]), zeroed, -1)
		if dmg <= 0:
			pass   # code (0x42652 soaked, 0x42E46 zeroed): nothing at all (no hurt, no flash, no cry)
		elif t.has_method("push"):
			t.take_damage(dmg, m, double_knock)   # a creature target: the knockback flag (0x42DBA)
		else:
			if double_knock and t.has_method("heavy_hit"):
				t.heavy_hit()   # a creature's strong hit jolts the player's view (it has no critical)
			t.take_damage(dmg, m)
		# code (0x4384E, 0x47583): a Fire Shield on the target sends half the blow back at the creature (no source;
		# assumed: not when the blow kills, as the kill path looks to leave before 0x4384E)
		var back := Spells.fire_shield_return(ts, dmg)
		if back > 0 and not bool(t.get("dead")):
			m.take_damage(back, null)
		if t.has_method("struck_at"):
			t.struck_at(loc)


func _anim_idle() -> void:
	if m.sprite.anim == "attack" and not m.sprite.finished and not _swinging:
		return   # a cast's attack animation plays out
	m.sprite.play("special", true, true)   # code: the 's' set played back and forth is idle


## The floor under `p` (a ray from 1 m above, 3 m down; world only), or `p` if there is none.
func _floor_under(p: Vector3) -> Vector3:
	_ray_q.from = p + Vector3(0, 1.0, 0)
	_ray_q.to = p - Vector3(0, 2.0, 0)
	var hit: Dictionary = m.get_world_3d().direct_space_state.intersect_ray(_ray_q)
	return Vector3(p.x, (hit["position"] as Vector3).y + 0.01, p.z) if not hit.is_empty() else p


func _same_area(t: Node) -> bool:
	if graph == null:
		return true
	var a: int = _node_of(m)
	var b: int = _node_of(t)
	return a >= 0 and b >= 0 and graph.areas[a] == graph.areas[b]


## An actor's current node, worked out once per physics frame (code: each actor's node is updated every
## frame, 0x44F7F) and shared by every monster that asks.
static var _node_cache := {}
static var _node_frame := -1


func _node_of(a: Node) -> int:
	var f := Engine.get_physics_frames()
	if f != _node_frame:
		_node_cache.clear()
		_node_frame = f
	var id := a.get_instance_id()
	if not _node_cache.has(id):
		if Settings.original_chase() or not a.is_inside_tree():
			_node_cache[id] = graph.nearest(a.global_position)
		else:   # a node it can see
			var ex: Array = [(a as CollisionObject3D).get_rid()] if a is CollisionObject3D else []
			_node_cache[id] = graph.nearest_visible(a.global_position, (a as Node3D).get_world_3d().direct_space_state, ex)
	return _node_cache[id]


## code (0x44CC3, state 9 via the jump table at 0x4414F): the idle sound on rand() <= 2000 per decision. The
## original decides once per game frame (30 Hz); physics runs at 60, so the roll is paced to 30 a second.
var _idle_acc := 0.0
var goal := Vector3.ZERO   # code +0x20E: the decide handler's goal point (read by the +0x242 == 2 creature)
var _growl_acc := 0.0


## code (0x44D4B): within 90 units of a seen target the decide handler plays the attack sound on rand() <= 2000 per
## (30 Hz) decision (the +0x242 == 2 creature, which stays in that handler).
func _growl_roll(delta: float) -> void:
	_growl_acc += delta
	while _growl_acc >= 1.0 / GAME_FPS:
		_growl_acc -= 1.0 / GAME_FPS
		Sound.monster_sound(m, 1, false)


## The roll below is almost two sounds a second. GAME.EXE's creatures see an invisible player (0x460A9) and those out
## of the activation radius don't run, so it was never heard there for long; one awake with nobody it can see
## (invisible, sneaking) was. Modern: one idle sound every IDLE_GAP_S seconds each, the first sooner.
## Settings.original_monster_sounds keeps the roll.
const IDLE_GAP_S := [8.0, 15.0]
var _idle_wait := -1.0


func _idle_now_and_then(delta: float) -> void:
	if _idle_wait < 0.0:
		_idle_wait = Sound.rng.randf_range(0.0, IDLE_GAP_S[1])
	_idle_wait -= delta
	if _idle_wait <= 0.0:
		_idle_wait = Sound.rng.randf_range(IDLE_GAP_S[0], IDLE_GAP_S[1])
		Sound.monster_sound(m, 0, true)


func _idle_roll(delta: float) -> void:
	_idle_acc += delta
	while _idle_acc >= 1.0 / GAME_FPS:
		_idle_acc -= 1.0 / GAME_FPS
		Sound.monster_sound(m, 0, false)
