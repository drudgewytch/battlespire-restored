extends RefCounted
## Smarter bots: one bot using one piece of machinery on its way (a bot_links.gd link, or a switch before a shut door),
## with the player's own intents only (move, yaw / pitch, use). Phases:
## - lift: walk to the spot beside its end -> wait for it there (press the caller at this end when it rests at the
##   other end and has one; stand clear, beyond the platform reset's 3 m, when it hasn't) -> board -> send it (the
##   caller at this end, pressed from the platform; a step lift goes by itself) -> ride standing still -> step off at
##   the other end
## - teleport: walk onto the pad (or press it) -> the throw
## - switch: walk to where the switch can be pressed -> press -> on, through the opening door.
## Every phase has a time limit; a link that fails is skipped by this bot for a while (the caller re-plans).

const MonsterMath := preload("res://scripts/monster_math.gd")
const PC := preload("res://scripts/player_constants.gd")

const WAIT_MS := 16000.0
const BOARD_MS := 8000.0
const RIDE_MS := 20000.0
const TELE_MS := 7000.0
const PRESS_MS := 5000.0
const RECALL_MS := 7000.0         # a caller is not pressed again this soon (a second press would send it back)
const CLEAR_M := 3.6              # where to wait for a step lift: past the platform reset's RESET_AWAY
const LEAP_MS := 5000.0           # a drop or jump link: from its start to the landing
const STILL_WAIT_MS := 8000.0     # waiting for a lift that hasn't moved at all this long: give it up
const DOOR_MS := 7000.0           # a hand door: opened and resting open within this, or it is left alone a while
const DOOR_REACH := 1.0           # m from the door where the click is made (inside the use range from the eye)

var L: Dictionary = {}            # the link ({kind: "lift" | "teleport" | "switch", ...})
var bl: RefCounted = null         # bot_links.gd
var phase := "approach"
var since := 0.0                  # ms of play the phase began
var pressed_at := -INF
var presses := 0
var failed := false
var done := false
var _last_pos := Vector3.INF
var _jumped_now := false
var _off_ms := 0.0                # riding: how long the feet have been off the platform (a grace before giving up)
var approach_ms := 0.0           # the walk to where the link is used: 10 s and 1.2 s a metre, then it gives up
var pressing := false             # this frame's intents aim at a button (the brain lets nothing turn the view then)
var _hopped := false              # a jump link: the hop was pressed
var _moved_seen := false          # waiting: the lift was seen moving


func _init(link: Dictionary, links: RefCounted, now: float) -> void:
	L = link
	bl = links
	since = now


var trace: Array = []              # tests: the phases as they went


func _go(p: String, now: float) -> void:
	trace.append("%s@%.1f" % [p, now / 1000.0])
	phase = p
	since = now
	presses = 0
	_moved_seen = false


func _fail() -> void:
	trace.append("FAIL in %s" % phase)
	failed = true
	done = true


## The intents for this frame, or {} while the bot just walks its route to the link's start (`at_start` false).
func step(brain: RefCounted, delta: float) -> Dictionary:
	var body: Node3D = brain.body
	var now: float = brain.now
	var here := body.global_position
	pressing = false
	var jumped := _last_pos != Vector3.INF and here.distance_to(_last_pos) > 3.0
	_last_pos = here
	_jumped_now = jumped
	if str(L["kind"]) == "door":
		return _door(brain, delta, now, here)
	if phase == "approach":
		if approach_ms <= 0.0:
			approach_ms = 10000.0 + 12.0 * MonsterMath.dist2d(here, L["from"])
		if now - since > approach_ms:
			trace.append("too long to the start")
			_fail()
			return {}
		if now - since > 1500.0 and brain.pilot.done(body) and MonsterMath.dist2d(here, L["from"]) > 150.0:
			trace.append("the walk ends short of the start")   # no standing there until the time limit
			_fail()
			return {}
		if str(L["kind"]) == "lift" and bl.on_lift(int(L["id"]), here) and bl.lift_at(int(L["id"]), int(L["start"])) == false:
			_go("ride", now)   # it stepped on on the way and the platform set off with it
			return {"move": Vector2.ZERO}
		if MonsterMath.dist2d(here, L["from"]) < 90.0 and absf(here.y - (L["from"] as Vector3).y) < 1.3:
			match str(L["kind"]):
				"lift":
					_go("wait", now)
				"teleport":
					_go("board" if str(L.get("trigger", "step")) == "step" else "press", now)
				"switch":
					_go("press", now)
				"drop", "jump", "cross":
					_go("go", now)
		elif str(L["kind"]) == "teleport" and jumped:
			done = true   # it stepped on the pad on the way
		return {}
	# fallen or knocked away from where this link is used (a lower floor, off a platform): give it up at once and
	# re-plan from here, instead of walking at a spot it can't reach until a time limit
	if not jumped and phase in ["wait", "board", "press"] and (here.y < (L["from"] as Vector3).y - 1.5 or MonsterMath.dist2d(here, L["from"]) > 800.0) \
			and not (str(L["kind"]) == "lift" and bl.on_lift_edge(int(L["id"]), here)):
		trace.append("fell at %s" % phase)
		_fail()
		return {}
	match str(L["kind"]):
		"lift":
			return _lift(brain, delta, now, here)
		"drop", "jump":
			return _leap(brain, delta, now, here)
		"cross":
			return _cross(brain, delta, now, here)
		"teleport":
			if jumped:
				done = true
				return {"move": Vector2.ZERO}
			if now - since > TELE_MS:
				_fail()
				return {}
			if phase == "board":
				return _walk(brain, delta, L["pad"])
			return _press(brain, delta, L["aim"], now, int(L["id"]))
		"switch":
			var wait_open := bool(L.get("wait_open", false))
			if now - since > PRESS_MS + 3000.0 + (9000.0 if wait_open else 0.0):
				_fail()
				return {}
			if bl.switch_done(L):
				done = true
				return {"move": Vector2.ZERO}
			var btn := int(L["switch"]["id"])
			if wait_open:
				# a crossing's part: pressed only while every part the button flips rests at its start (a press
				# flips it: never one already moved or moving), and by one bot (press_claims); then it waits for
				# the part to finish its swing
				var claim: Array = bl.press_claims.get(btn, [-1, -INF])
				var held := float(claim[1]) >= now
				if held or (L["parts"] as Array).any(func(p: int) -> bool: return bl.mach.is_running(p)):
					if int(claim[0]) != int(brain.slot) and held and MonsterMath.dist2d(here, L["switch"]["stand"]) > 20.0:
						return _walk(brain, delta, L["switch"]["stand"])
					return {"move": Vector2.ZERO}
				if not (L["parts"] as Array).all(func(p: int) -> bool: return bl.part_home(p)):
					trace.append("not at its start")
					_fail()
					return {}
			if MonsterMath.dist2d(here, L["switch"]["stand"]) > 20.0:
				return _walk(brain, delta, L["switch"]["stand"])
			var o := _press(brain, delta, L["switch"]["pos"], now, btn)
			if wait_open and bool(o.get("use", false)):
				bl.press_claims[btn] = [int(brain.slot), now + 8000.0]
			return o
	return {}


## A shut hand door just ahead (bot_links.gd hand_door_ahead; started in the "open" phase): wait while it runs
## (opening, or shutting by itself first), else click it with the player's own use (or, an auto door, walk into it:
## the bump opens it); done once it rests open, and the bot walks on. A door that won't open (a once-only door
## already used up, a locked one) fails after a few clicks or DOOR_MS: the brain leaves it for a while.
func _door(brain: RefCounted, delta: float, now: float, here: Vector3) -> Dictionary:
	var id := int(L["door"])
	if bl.mach.is_open(id):
		trace.append("opened@%.1f" % (now / 1000.0))
		done = true
		return {"move": Vector2.ZERO}
	if now - since > DOOR_MS or MonsterMath.dist2d(here, L["from"]) > 250.0:
		trace.append("still shut" if now - since > DOOR_MS else "moved off")
		_fail()
		return {}
	if bl.mach.is_running(id):
		var w := _walk(brain, delta, L["aim"])
		w["move"] = Vector2.ZERO   # facing it, standing clear while it moves
		return w
	if bool(L["touch"]):
		return _walk(brain, delta, L["aim"])
	var bb: AABB = L["aabb"]
	var near := Vector3(clampf(here.x, bb.position.x, bb.end.x), here.y, clampf(here.z, bb.position.z, bb.end.z))
	if Vector2(near.x - here.x, near.z - here.z).length() > DOOR_REACH:
		return _walk(brain, delta, L["aim"])
	return _press(brain, delta, L["aim"], now, id)


func _lift(brain: RefCounted, delta: float, now: float, here: Vector3) -> Dictionary:
	var id := int(L["id"])
	var a := int(L["start"])
	var b := int(L["end"])
	var lift: Dictionary = bl.lifts[id]
	var running: bool = bl.mach.is_running(id)
	match phase:
		"wait":
			_moved_seen = _moved_seen or running
			if now - since > WAIT_MS or (now - since > STILL_WAIT_MS and not _moved_seen and presses == 0):
				# A lift that hasn't stirred in 8 s (a step lift resting at the other end, with nobody to send it)
				# isn't coming: another way (a drop, the stairs) instead of standing under it for 16 s
				trace.append("not coming")
				_fail()
				return {}
			if bl.lift_at(id, a):
				_go("board", now)
				return {"move": Vector2.ZERO}
			var cl: Dictionary = bl.caller_at(id, a)
			var wait_at: Vector3 = lift["ends"][a].get("wait", L["from"])
			if not bl.lift_at(id, a) and (now - pressed_at < RECALL_MS or running) and bl.near_shaft(id, here):
				return _walk(brain, delta, wait_at)   # coming down (or called): out of its way
			if not running and not cl.is_empty() and now - pressed_at > RECALL_MS and cl.get("spot", Vector3.INF) != Vector3.INF:
				if MonsterMath.dist2d(here, cl["spot"]) > 20.0:
					return _walk(brain, delta, cl["spot"])   # to where the button can be seen and reached
				return _press(brain, delta, cl["pos"], now, int(cl["id"]))
			if lift["step"] and cl.is_empty():
				var c: Vector3 = lift["centre"]
				var away := Vector2(here.x - c.x, here.z - c.z)
				if away.length() < CLEAR_M:
					var to := here + Vector3(away.normalized().x, 0, away.normalized().y) * (CLEAR_M + 0.3 - away.length())
					return _walk(brain, delta, to)
			return {"move": Vector2.ZERO, "yaw_delta": brain.pilot.turn_toward(float(brain.body.yaw), MonsterMath.yaw_to(here, lift["centre"]), delta)}
		"board":
			if now - since > BOARD_MS:
				_fail()
				return {}
			if not bl.lift_at(id, a) and not bl.on_lift_edge(id, here):
				_go("wait", now)   # it left without the bot (another player called it)
				return {"move": Vector2.ZERO}
			var bp: Vector3 = bl.board_point(id, a)
			if bl.on_lift(id, here) and (MonsterMath.dist2d(here, bp) < 40.0 or bl.mach.is_running(id)):
				_go("ride", now)
				pressed_at = -INF
				return {"move": Vector2.ZERO}
			return _walk(brain, delta, bp)
		"ride":
			if now - since > RIDE_MS:
				_fail()
				return {}
			if bl.lift_at(id, b):
				_go("exit", now)
				return {"move": Vector2.ZERO}
			if not bl.on_lift_edge(id, here):
				_off_ms += delta * 1000.0
				if _off_ms < 400.0:
					return _walk(brain, delta, bl.board_point(id, a))   # a frame's lag on a moving floor: back to the middle
				_go("wait", now)
				return {}
			_off_ms = 0.0
			if not bl.on_lift(id, here):
				return _walk(brain, delta, bl.board_point(id, a))   # on its edge as it set off: in to the middle
			if not running and bl.lift_at(id, a):
				var cl: Dictionary = bl.caller_at(id, a)
				if not cl.is_empty():
					if now - pressed_at > 1500.0:
						return _press(brain, delta, cl["pos"], now, int(cl["id"]))
				elif now - since > 2500.0:
					_go("board", now)   # a step lift that didn't start: off and on again
					return _walk(brain, delta, L["from"])
			return {"move": Vector2.ZERO}
		"exit":
			if now - since > BOARD_MS or _jumped_now:
				done = true
				return {}
			var to: Vector3 = L["to"]
			if MonsterMath.dist2d(here, to) < 60.0 or (here.y < float(lift["ends"][b]["y"]) - 1.5):
				done = true
				return {}
			return _walk(brain, delta, to)
	return {}


## A drop (walk off the edge) or a jump (a hop at the edge, at walking speed) to the link's landing.
func _leap(brain: RefCounted, delta: float, now: float, here: Vector3) -> Dictionary:
	var body: CharacterBody3D = brain.body
	var to: Vector3 = L["to"]
	if now - since > LEAP_MS:
		_fail()
		return {}
	if body.is_on_floor():
		if absf(here.y - to.y) < 0.6 and MonsterMath.dist2d(here, to) < 150.0:
			done = true
			return {"move": Vector2.ZERO}
		if here.y < minf(to.y, (L["from"] as Vector3).y) - 0.8:
			trace.append("landed short")
			_fail()
			return {}
	var out := _walk(brain, delta, to)
	var mv: Vector2 = out["move"]
	out["move"] = mv.normalized() if mv.length() > 0.05 else mv   # full walking speed over the edge
	if str(L["kind"]) == "jump" and not _hopped and body.is_on_floor() and MonsterMath.dist2d(here, L["edge"]) < 35.0:
		out["jump"] = true   # pressed this frame, released the next: a hop that carries the walk (player.gd)
		_hopped = true
		trace.append("hop@%.1f" % (now / 1000.0))
	return out


## A crossing (bot_links.gd "cross"): the straight walk over the lowered decks and through the open gates to its far
## end; given up when a part leaves its place (someone pressed its button) or it takes too long.
func _cross(brain: RefCounted, delta: float, now: float, here: Vector3) -> Dictionary:
	var to: Vector3 = L["to"]
	if not bl.link_ready(L):
		trace.append("a part moved")
		_fail()
		return {}
	if now - since > 4000.0 + 600.0 * (L["from"] as Vector3).distance_to(to):
		_fail()
		return {}
	if MonsterMath.dist2d(here, to) < 36.0 and absf(here.y - to.y) < 1.0:
		done = true
		return {"move": Vector2.ZERO}
	return _walk(brain, delta, to)


## Walk straight toward `to` (short hops on and off platforms: no route), turning as it goes.
func _walk(brain: RefCounted, delta: float, to: Vector3) -> Dictionary:
	var body: Node3D = brain.body
	var want := MonsterMath.yaw_to(body.global_position, to)
	var dy: float = brain.pilot.turn_toward(float(body.yaw), want, delta)
	var rel := wrapf(want - (float(body.yaw) + dy), -PI, PI)
	var mv := Vector2(-sin(rel), cos(rel))
	var d := MonsterMath.dist2d(body.global_position, to) / 100.0
	if d < 0.6:
		mv *= maxf(d / 0.6, 0.25)
	return {"move": mv, "yaw_delta": dy, "pitch_delta": clampf(-float(body.get("pitch")), -0.05, 0.05)}


## The crosshair is on object `obj` within the use range (what a person sees before clicking; -1: anything).
static func on_crosshair(body: Node3D, obj: int) -> bool:
	if obj < 0:
		return true
	var cam: Camera3D = body.get("cam")
	if cam == null:
		return true
	var from := cam.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from - cam.global_basis.z * PC.USE_RANGE, 0xFFFFFFFF, [(body as CollisionObject3D).get_rid()])
	var hit: Dictionary = body.get_world_3d().direct_space_state.intersect_ray(q)
	var c: Object = hit.get("collider")
	return c != null and c.has_meta("object_id") and int(c.get_meta("object_id")) == obj


## Face an object and click it when the crosshair is on it within the use range (the player's own use, player.gd
## use_target); walk closer first when it is out of reach.
func _press(brain: RefCounted, delta: float, at: Vector3, now: float, obj := -1) -> Dictionary:
	pressing = true
	var body: Node3D = brain.body
	var eye := body.global_position + Vector3(0, PC.EYE_HEIGHT, 0)
	var want_yaw := MonsterMath.yaw_to(body.global_position, at)
	var flat := Vector2(at.x - eye.x, at.z - eye.z).length()
	var want_pitch := atan2(at.y - eye.y, maxf(flat, 0.05))
	var out := {}
	var dy: float = brain.pilot.turn_toward(float(body.yaw), want_yaw, delta)
	out["yaw_delta"] = dy
	var turn: float = brain.pilot.turn_rate * delta
	out["pitch_delta"] = clampf(want_pitch - float(body.get("pitch")), -turn, turn)
	out["move"] = Vector2.ZERO
	if absf(wrapf(want_yaw - float(body.yaw) - dy, -PI, PI)) < 0.06 and absf(want_pitch - float(body.get("pitch"))) < 0.08 \
			and now - pressed_at > 600.0 and on_crosshair(body, obj):
		out["use"] = true
		pressed_at = now
		presses += 1
		if presses > 4:
			_fail()
	if now - since > PRESS_MS * 2.0 and phase in ["press"]:
		_fail()
	return out
