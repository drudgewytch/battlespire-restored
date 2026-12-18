extends Node
## Level-owned, so any player can trigger anything (co-op ready).
##
## Trigger rule (code, 0x4ABA1 -> 0x4AD6E): nothing happens if the object has no controller and no link, or any
## of its controllers is still running. Otherwise, if one of its controllers matches the trigger (16 use,
## 5 step-on, 0 touch), all its controllers start; then, unless it has a 0x95 relay, every linked object is
## force-started (all its controllers start; a target still running is skipped).
## Mover (261): linear from the position at activation by delta over duration (0 = instant); R toggles the
## direction at the end of each run; without R a mover runs once only; C loops (snaps back and runs again).
## Rotator (0x200): the same on rotation. Relay (0x95): after params[1] ms force-starts its links.
## A linked `user` flat is a teleport destination: flat position + its mover delta.

signal teleport(by: Node, to: Vector3)
signal triggered(id: int, kind: int, by: Node)   # every trigger rule run (0x4ABA1), before its controllers

const Settings := preload("res://scripts/settings.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")

const USE := 16
const STEP := 5
const TOUCH := 0
const MOVER := 261
const ROTATOR := 0x200
const RELAY := 0x95

var machines := {}   # object id -> {id, mesh, body, ctrls: [state dicts], links, item_only}
var flats := {}      # flat id -> {pos, machine}
var players: Array = []   # the level's players (for the raised-platform reset)
var others := Callable()  # -> Array: the other bodies the reset waits for too (a session's figures and bot bodies)
var dialog_links := {}    # STRU 104 value -> [object ids] (fired by a conversation's DIALOGLINK)

## Bug fix from the complaints list (not original): a raised-platform puzzle can't be retried if you fall off. A
## step-on platform that has moved up returns to its start after RESET_MS with nobody riding it (on its top) and nobody
## directly under it (in its footprint, below it). Anyone elsewhere, the floor it rose to included, doesn't hold it
## (before, everyone had to be below it and RESET_AWAY metres from it, so Dm1's lifts stayed up while anyone stood on
## the upper floor). The original never resets it. lifts behave as in the original everywhere except multiplayer, so
## the reset runs only where level_viewer.gd lifts_reset() says (the deathmatch and flag maps, map-kit maps: not co-op
## on a campaign level); on a single-player level a raised lift stays up until stepped on again, as in the original (it
## was sending L1's lift down while its rider waited at the top, stranding them).
const RESET_MS := 5000.0
const RESET_AWAY := 3.0
var platform_reset := true   # level_viewer.gd sets it per level; the tests' own rooms keep the reset
var _reset_ms := {}
var no_guess := false   # set while another machine's trigger runs here (net_shared): a throw never guesses its player
var remote_press := false   # set while another machine's trigger runs here (net_shared)
var _button_called := {}   # lift ids a USE object links to: no raised-lift reset


var modkit := false   # a modkit map (the level JSON's "modkit"; level_viewer.gd sets it before setup)
var level_name := ""   # the level file's name (level_viewer.gd sets it before setup)

## Play 6's two-storey lift in its northernmost barracks room (object 78) is a step lift with no step plate in its pit,
## so once it has gone up it can't be called back from below (the level's other step lifts, 72 and 784, have one: 782
## and 74). Modern: stepping into its pit while it is up calls it as such a plate would (a STEP trigger on the lift; it
## waits for the pit to clear before coming down, as any lift called from its pit). Per object, level -> lift ids.
const CALL_BELOW := {"L6": [78]}
## Play 6's keep has a lift to its top floor (INKEEP 3, first interior: id 100003) called by buttons on floors 1 and 2
## only; sent down while someone is on top, nothing brings it back. Modern: walking up to its shaft on the top floor
## calls it (once per approach).
const CALL_ABOVE := {"L6": [100003]}
const ABOVE_REACH := 1.2   # metres outside the shaft's footprint that count as at its edge
var _above := {}   # lift id -> {player instance id: true} at its edge (a call fires on arriving)
var _below := {}   # lift id -> {player instance id: true} standing in its pit (a call fires on stepping in)


## A func_door "auto" ("opens when bumped, no Use needed") was built with the touch opener alone, so Select did nothing
## and in the Bloodpit (played in multiplayer) a door opened only when walked into. It opens on Select too, from the
## usual reach. Maps built since carry both openers (tools/bsre/modkit/compile.py); this mends older builds. An
## original level's touch-only object is left alone.
static func _auto_door_use(ctrls: Array) -> void:
	var types := ctrls.map(func(c: Dictionary) -> int: return int(c["type"]))
	if TOUCH in types and MOVER in types and not USE in types:
		ctrls.push_front({"type": USE, "params": [0, 0, 0, 0, 0, 0], "flags": "", "delta": Vector3.ZERO,
			"angles": [0, 0, 0], "ms": 0.0, "running": false, "t": 0.0, "dir": 1.0, "ran": false,
			"from": Vector3.ZERO, "back": false, "retry_ms": 0.0, "close_ms": 0.0, "close_left": 0.0})


## root: the level's node tree; objects / flats: the level JSON's lists; bodies: LevelCollision "bodies".
func setup(root: Node3D, objects: Array, flat_list: Array, bodies: Dictionary) -> void:
	pvp_magic = false   # a PvP match start sets it again (net_flow.gd)
	for o: Dictionary in objects:
		if o.get("dialog_link") != null:
			dialog_links.get_or_add(int(o["dialog_link"]), []).append(int(o["id"]))
		var m: Variant = o.get("machine")
		if not (m is Dictionary) and (o.has("heal") or o.has("spell_heal")):
			m = {"controllers": [], "links": [], "item_only": false}   # a healing spot: handled here too
		if not (m is Dictionary) or LevelCollision.removed_here(o):
			continue
		var mesh := root.find_child(str(o.get("node", "")), true, false) as Node3D
		var id := int(o["id"])
		var ctrls := []
		for c: Dictionary in m.get("controllers", []):
			ctrls.append({"type": int(c["type"]), "params": c.get("params", []), "flags": str(c.get("flags", "")),
				"delta": _vec(c.get("delta_m")), "angles": c.get("angles", [0, 0, 0]),
				"ms": float(c.get("duration_ms", 0)), "running": false, "t": 0.0, "dir": 1.0, "ran": false,
				"from": Vector3.ZERO, "back": false, "retry_ms": 0.0,
				"close_ms": float(c.get("close_ms", 0)), "close_left": 0.0})
		if modkit:
			for c: Dictionary in ctrls:   # compile.py writes func_rotating's turn with the other sign
				if c["type"] == ROTATOR:
					c["angles"] = [c["angles"][0], -float(c["angles"][1]), c["angles"][2]]
		if modkit and str(o.get("kind", "")) == "door":
			_auto_door_use(ctrls)
		if not Settings.original_machinery():
			_drop_twin_movers(ctrls)
		machines[id] = {"id": id, "mesh": mesh, "body": bodies.get(id), "ctrls": ctrls,
			"links": m.get("links", []), "item_only": bool(m.get("item_only", false)),
			"home": mesh.position if mesh else Vector3.ZERO, "home_rot": mesh.rotation if mesh else Vector3.ZERO,
			"roll": placed_roll(o, mesh), "heal": o.get("heal"), "spell_heal": o.get("spell_heal"), "inert_ms": 0.0, "stage": 0,
			"sound": m.get("sound")}
		var body: Variant = bodies.get(id)
		if body is Node:
			(body as Node).set_meta("machinery", self)
	for f: Dictionary in flat_list:
		# code (0x5A666 looks ids up for any object): a flat with STRU 104 is a DIALOGLINK target with its own
		# controllers and links (L-level scripts' only use)
		# a flat with controllers (flats a DIALOGLINK moves along a chain of movers, one level) is a
		# machine too, linked or not; `user` flats are teleport marks (below) and spawn flats aren't moved
		var fm0: Variant = f.get("machine")
		var moved_flat: bool = fm0 is Dictionary and not (fm0 as Dictionary).get("controllers", []).is_empty() \
			and not str(f.get("file", "")).to_lower() in ["user", "monster1", "monster2"] and not LevelCollision.removed_here(f)
		if (f.get("dialog_link") != null or moved_flat) and f.get("machine") is Dictionary and not machines.has(int(f["id"])):
			var fm: Dictionary = f["machine"]
			var fctrls := []
			for c: Dictionary in fm.get("controllers", []):
				fctrls.append({"type": int(c["type"]), "params": c.get("params", []), "flags": str(c.get("flags", "")),
					"delta": _vec(c.get("delta_m")), "angles": c.get("angles", [0, 0, 0]),
					"ms": float(c.get("duration_ms", 0)), "running": false, "t": 0.0, "dir": 1.0, "ran": false,
					"from": Vector3.ZERO, "back": false, "retry_ms": 0.0})
			# A flat mover whose "delta" lands within 5 m of the flat's own spot when read as a position was written
			# as the target spot; the original adds it as a move (the flat leaves the room it belongs in). Read as a
			# target.
			if not Settings.original_machinery() and f.get("pos") is Array:
				var fpos := _vec(f["pos"])
				for fc: Dictionary in fctrls:
					var dv: Vector3 = fc["delta"]
					if int(fc["type"]) == MOVER and dv.length() > 20.0 and dv.distance_to(fpos) < 5.0:
						fc["delta"] = dv - fpos
			var fid := int(f["id"])
			machines[fid] = {"id": fid, "mesh": null, "body": null, "ctrls": fctrls, "links": fm.get("links", []),
				"item_only": false, "home": Vector3.ZERO, "home_rot": Vector3.ZERO, "heal": null, "spell_heal": null,
				"inert_ms": 0.0, "stage": 0}
			if f.get("dialog_link") != null:
				dialog_links.get_or_add(int(f["dialog_link"]), []).append(fid)
		# code (flag 0x20, 0x2596F): only `user` flats are teleport destinations
		if f.get("machine") is Dictionary and f.get("pos") != null and str(f.get("file", "")).to_lower() == "user":
			var p: Array = f["pos"]
			flats[int(f["id"])] = {"pos": Vector3(p[0], p[1], p[2]), "machine": f["machine"], "file": str(f.get("file", "")),
				"yaw": f.get("yaw")}   # yaw: a modkit destination's facing (the editor's arrow), else null
	if not Settings.original_machinery():
		_start_ambient(objects, flat_list)
	_button_called.clear()
	for id: int in machines:
		if (machines[id]["ctrls"] as Array).any(func(c: Dictionary) -> bool: return int(c["type"]) == USE):
			for t in machines[id]["links"]:
				_button_called[int(t)] = true


## A lift with the same mover twice (Cf1's object 129: +2.87 m in 3 s and in 6 s; its twin 84 has the 6 s one only) ran
## both from the same start. Once a run was cut short (a body under it, a reset) their directions parted, one rose
## while the other sank from the bottom, and the slower one, finishing last, left the platform 2.87 m under the floor.
## Two movers with the same move and flags but different times keep the slower one (as its twin).
## Settings.original_machinery keeps both.
static func _drop_twin_movers(ctrls: Array) -> void:
	for i in range(ctrls.size() - 1, -1, -1):
		var a: Dictionary = ctrls[i]
		if int(a["type"]) != MOVER:
			continue
		for j in ctrls.size():
			var b: Dictionary = ctrls[j]
			if j == i or int(b["type"]) != MOVER or b["delta"] != a["delta"] or b["flags"] != a["flags"]:
				continue
			if float(a["ms"]) < float(b["ms"]):   # same times (L1's instant pair) move as one already: left alone
				ctrls.remove_at(i)
				break


## A looping decoration nothing can start (a "C" controller on an object with no trigger controller and no LINK
## pointing at it, e.g. L5's windmill sails and bells) runs from level load. Code: GAME.EXE only starts controllers
## through 0x4AD6E (a trigger, a link or relay, the STRU 123 levers, a network message) and the loader never sets the
## running bit, so in the original these never move; original mode (Settings.original_machinery) keeps that.
## Untriggered one-shot movers stay put in both modes.
func _start_ambient(objects: Array, flat_list: Array) -> void:
	var linked := {}
	for list: Array in [objects, flat_list]:
		for o: Dictionary in list:
			var m: Variant = o.get("machine")
			if m is Dictionary:
				for t in m.get("links", []):
					linked[int(t)] = true
	for id: int in machines:
		var m: Dictionary = machines[id]
		for c: Dictionary in (m["ctrls"] as Array).filter(_is_bell):
			_hang(m, c)
		if linked.has(id) or m["mesh"] == null:
			continue
		var bell := (m["ctrls"] as Array).filter(_is_bell)
		if not bell.is_empty():
			continue   # hung still above
		var loops := false
		var was_triggered := false
		for c: Dictionary in m["ctrls"]:
			was_triggered = was_triggered or c["type"] in [USE, STEP, TOUCH]
			loops = loops or (c["type"] in [MOVER, ROTATOR] and c["flags"].contains("C"))
		if loops and not was_triggered:
			for c: Dictionary in m["ctrls"]:
				c["ambient"] = true
			_start_all(m, false)   # silent: nothing sounds as the level loads


static func _vec(a: Variant) -> Vector3:
	return Vector3(a[0], a[1], a[2]) if a is Array and a.size() == 3 else Vector3.ZERO


## DIALOGLINK n (code 0x59D62): every object whose STRU 104 is n fires through the trigger rule, as a use
## (cause 0x10). Returns true if anything started.
func dialog_link(n: int, by: Node) -> bool:
	var started := false
	for id: int in dialog_links.get(n, []):
		started = trigger(id, USE, by, false) or started   # fired from afar: no press (port's switch press)
	return started


var gate := Callable()   # (id, by) -> bool: level_scripts.gd, may this trigger run at all
var net_shared: Node = null   # net_shared.gd in a network game (Trigger 18)


## Fire a trigger of `kind` on object `id` (by: the player or actor, may be null). True if anything started.
## press: a use plays the port's switch press (false for a DIALOGLINK, which nobody presses).
## in a network game the own player's trigger goes to every machine (Trigger 18, 0x66499 from 0x4ABA1), which runs
## the same rule; another machine's player can't trigger anything here.
func trigger(id: int, kind: int, by: Node, press := true) -> bool:
	if net_shared != null and net_shared.foreign(by):
		return false
	if gate.is_valid() and not gate.call(id, by):
		return false
	var stage0 := int(machines.get(id, {}).get("stage", 0))
	var r := _trigger_rule(id, kind, by, press)
	if net_shared != null and machines.has(id):
		net_shared.trigger_ran(id, kind, by, press, int(machines[id].get("stage", 0)) != stage0)
	return r


func _trigger_rule(id: int, kind: int, by: Node, press: bool) -> bool:
	var m: Dictionary = machines.get(id, {})
	if m.is_empty():
		return false
	triggered.emit(id, kind, by)
	var healed := false
	if m["heal"] != null or m["spell_heal"] != null:
		if m["inert_ms"] > 0.0:
			return false   # dark and inert: nothing at all happens
		healed = _heal(m, by)   # then its own controllers and links run too
	if m["ctrls"].is_empty() and m["links"].is_empty():
		return healed
	if kind == USE and m["item_only"]:
		return _item_panel(id, m, by)
	if is_running(id):
		return healed
	var step_links := in_step.has(id) and kind == USE
	var keep := []   # links already where this press takes the others
	if step_links:
		if not _links_still(m):
			if press:
				_press(id, m, by)   # the button still goes in
			return healed
		var joined := all_open(in_step[id])
		keep = (m["links"] as Array).filter(func(t: Variant) -> bool: return is_open(int(t)) != joined)
	var started := healed
	var matches := false
	for c: Dictionary in m["ctrls"]:
		matches = matches or c["type"] == kind
	if matches:
		started = _start_all(m, false)   # a use controller itself finishes at once; only real starts count
		if kind == USE and press:
			_press(id, m, by)
	var relay := false
	for c: Dictionary in m["ctrls"]:
		relay = relay or c["type"] == RELAY
	# code (0x4AD6E returns 0 only when a controller matched and there is no relay): links fan out only then,
	# so bumping into a use panel doesn't fire its doors
	if matches and not relay:
		for t in m["links"]:
			if not keep.has(t):
				started = _force_start(int(t), by) or started
		if kind == USE and _links_blocked(m):
			blocked.emit(id, by)
	if matches:
		_start_sound(m, started)   # after the links, so a plate whose gate starts still sounds
	return started


## Settings.original_anchor_count leaves this out: play 1's anchor buttons each start three movers,
## the anchor's halves (2 s) and its pillar by the exit (10 s). A running mover takes no new start, so a second press
## in between turned the halves back and left the pillar going: from then on they were opposites, and a closed anchor
## could show a dark pillar. level_scripts.gd lists those buttons here (button id -> the halves' ids): a press waits
## for all three to stop, and takes all three the same way (an older save out of step is put right). A press from
## another machine (remote_press) is taken when these are about to stop: they have stopped there already. One that
## comes earlier is two players pressing together, and counts once.
const LATE_PRESS_MS := 2500.0
var in_step := {}


func _links_still(m: Dictionary) -> bool:
	var left := 0.0
	for t: Variant in m["links"]:
		for c: Dictionary in machines.get(int(t), {}).get("ctrls", []):
			if float(c.get("retry_ms", 0.0)) > 0.0:
				return false
			if c["running"]:
				left = maxf(left, float(c.get("ms", 0.0)) - float(c["t"]))
	if left <= 0.0:
		return true
	if not remote_press or left > LATE_PRESS_MS:
		return false
	for t: Variant in m["links"]:
		var lm: Dictionary = machines.get(int(t), {})
		for c: Dictionary in lm.get("ctrls", []):
			if c["running"]:
				_step(lm, c, left + 1.0)
				if c["running"]:
					return false
	return true


func all_open(ids: Array) -> bool:
	return not ids.is_empty() and ids.all(func(t: Variant) -> bool: return is_open(int(t)))


## A button's link that was called and can't leave because a body is under it (_step waits at its start).
signal blocked(id: int, by: Node)


func _links_blocked(m: Dictionary) -> bool:
	for t: Variant in m["links"]:
		var lm: Dictionary = machines.get(int(t), {})
		for c: Dictionary in lm.get("ctrls", []):
			if c["type"] == MOVER and c["running"] and c["t"] == 0.0 and lm["mesh"] != null and _waits_for_body(lm, c):
				return true
	return false


func _waits_for_body(m: Dictionary, c: Dictionary) -> bool:
	if c["ms"] <= 0.0:
		return false
	var mesh: Node3D = m["mesh"]
	var parent := mesh.get_parent() as Node3D
	var run: Vector3 = (parent.global_transform.basis if parent else Basis.IDENTITY) * (_local(mesh, c["delta"]) * float(c["dir"]))
	return run.y < -0.01 and not _bodies_under(m, run.y, 0.1).is_empty()


## Fire every object linked from `id` (code 0x4C7BC(obj, 1): e.g. STRU 120 at level load).
func fire_links(id: int, by: Node) -> bool:
	var started := false
	for t in machines.get(id, {}).get("links", []):
		started = _force_start(int(t), by) or started
	return started


## STRU 120 at load (code 0x4C7BC): the object's links' movers and rotators are snapped to their end, not run (no
## sound, no travel). Port bug fix (L1's anchor Q played its 2 s and 10 s runs and sound 114 right after load). Links
## with a relay or a teleport start as a use would.
func snap_links(id: int) -> void:
	for t: Variant in machines.get(id, {}).get("links", []):
		var m: Dictionary = machines.get(int(t), {})
		if m.is_empty() or flats.has(int(t)) or (m["ctrls"] as Array).any(func(c: Dictionary) -> bool: return c["type"] == RELAY):
			_force_start(int(t), null)
			continue
		_start_all(m, false)
		for c: Dictionary in m["ctrls"]:
			var guard := 0
			while c["running"] and guard < 64:
				_step(m, c, maxf(float(c.get("ms", 0.0)), 1000.0))
				guard += 1


## True while any controller of the object is running.
func linked_to(id: int) -> bool:
	return machines.values().any(func(m: Dictionary) -> bool: return (m["links"] as Array).any(func(t: Variant) -> bool: return int(t) == id))


func is_running(id: int) -> bool:
	var m: Dictionary = machines.get(id, {})
	for c: Dictionary in m.get("ctrls", []):
		if c["running"]:
			return true
	return false


## Like is_open, for a rotator too: the first mover or rotator at rest at its far end (an R one after an odd number of
## runs, a one-shot one once run).
func at_far_end(id: int) -> bool:
	var m: Dictionary = machines.get(id, {})
	for c: Dictionary in m.get("ctrls", []):
		if (c["type"] == MOVER or c["type"] == ROTATOR) and not c["running"]:
			return c["dir"] < 0.0 if c["flags"].contains("R") else c["ran"]
	return false


## True when the object's mover rests at its far end (an R mover after an odd number of runs, or a one-shot
## mover that has run).
func is_open(id: int) -> bool:
	var m: Dictionary = machines.get(id, {})
	for c: Dictionary in m.get("ctrls", []):
		if c["type"] == MOVER and not c["running"]:
			return c["dir"] < 0.0 if c["flags"].contains("R") else c["ran"]
	return false


func by_hand_movers() -> Array:
	var out := []
	for id: int in machines:
		var use := false
		var mover := false
		for c: Dictionary in machines[id]["ctrls"]:
			use = use or c["type"] == USE
			mover = mover or (c["type"] == MOVER and c["ms"] > 0.0)
		if use and mover and not machines[id]["item_only"]:
			out.append(id)
	return out


## Saved games (the tree's changed models and the controller tail 0x4C20B): per machine its model's place, turn and
## presence and each controller's run state; the healing spots' rest time and the item panels' stage. A switch's press
## (port) is not saved: its model is saved where it rests.
const CTRL_STATE := ["running", "t", "dir", "ran", "from", "back", "retry_ms", "close_left"]   # back: a mover going home after a reversal


func snapshot() -> Dictionary:
	var out := {}
	for id: int in machines:
		var m: Dictionary = machines[id]
		var e := {"ctrls": m["ctrls"].map(func(c: Dictionary) -> Dictionary:
			var s := {}
			for k: String in CTRL_STATE:
				s[k] = c.get(k, 0.0)   # controllers made elsewhere (flats' stand-ins) may lack the newer fields
			return s), "inert_ms": float(m["inert_ms"]), "stage": int(m["stage"]), "done": bool(m.get("done", false)),
			"item_only": bool(m["item_only"])}
		var mesh: Node3D = m["mesh"]
		if mesh != null:
			e["pos"] = _presses[id]["home"] if _presses.has(id) else mesh.position
			e["rot"] = mesh.rotation
		out[id] = e
	return {"machines": out, "reset_ms": _reset_ms}


func restore(d: Dictionary) -> void:
	for id: int in _presses.keys():
		_end_press(id)
	var saved: Dictionary = d.get("machines", {})
	for id: int in saved:
		if not machines.has(id):
			continue
		var m: Dictionary = machines[id]
		var e: Dictionary = saved[id]
		var cs: Array = e.get("ctrls", [])
		for i in mini(cs.size(), (m["ctrls"] as Array).size()):
			for k: String in CTRL_STATE:
				if (cs[i] as Dictionary).has(k):
					m["ctrls"][i][k] = cs[i][k]
		m["inert_ms"] = float(e.get("inert_ms", 0.0))
		m["stage"] = int(e.get("stage", 0))
		m["item_only"] = bool(e.get("item_only", m["item_only"]))
		if e.get("done", false):
			m["done"] = true
		else:
			m.erase("done")
		if m["mesh"] != null and e.get("pos") is Vector3:
			(m["mesh"] as Node3D).position = e["pos"]
			(m["mesh"] as Node3D).rotation = e.get("rot", (m["mesh"] as Node3D).rotation)
			_right_turned(m)
			if not Settings.original_machinery():
				for c: Dictionary in (m["ctrls"] as Array).filter(_is_bell):
					if not linked_to(id):
						c["running"] = false   # a save from when the port rang it by itself
					_hang(m, c, ring_swing(float(c["t"])) if c["running"] else 0.0)
			_sync_body(m)
		if float(m["inert_ms"]) > 0.0:
			_set_present(m, false)   # a used healing spot rests out of sight
		if m["item_only"]:
			show_panel_stage(id)   # code 0x26577 / 0x26669, the saved stage's texture at load
	_reset_ms = d.get("reset_ms", {})


func mesh_of(id: int) -> Node3D:
	return machines.get(id, {}).get("mesh")


## Put an object back where it started (tests and level reset).
func reset(id: int) -> void:
	var m: Dictionary = machines.get(id, {})
	if m.is_empty():
		return
	for c: Dictionary in m["ctrls"]:
		c["running"] = false
		c["t"] = 0.0
		c["dir"] = 1.0
		c["ran"] = false
		c["back"] = false
		c["retry_ms"] = 0.0
	_end_press(id)
	if m["mesh"]:
		m["mesh"].position = m["home"]
		m["mesh"].rotation = m["home_rot"]
		_sync_body(m)


func _force_start(id: int, by: Node) -> bool:
	if flats.has(id):
		return _teleport(id, by)
	var m: Dictionary = machines.get(id, {})
	if m.is_empty() or is_running(id):
		return false
	return _start_all(m)


## code (0x4BD7E): starting the controllers plays the object's STRU 121 sound at the object (the port plays it once per
## activation; the original asks once per controller, with the same sound). sound = false: the caller plays it
## (_start_sound) once it knows whether the links started anything.
func _start_all(m: Dictionary, sound := true) -> bool:
	var any := false
	for c: Dictionary in m["ctrls"]:
		match c["type"]:
			MOVER, ROTATOR:
				if m["mesh"] == null:
					continue   # its model isn't in the level (missing or multiplayer-only): nothing to move
				if c["ran"] and not c["flags"].contains("R") and not c["flags"].contains("C"):
					continue   # code: without R a mover runs once only
				c["running"] = true
				c["t"] = 0.0
				c["from"] = m["mesh"].position if c["type"] == MOVER else m["mesh"].rotation
				c["back"] = false
				c["retry_ms"] = 0.0
				c["close_left"] = 0.0   # used (or bumped) while open: it shuts now instead of waiting
				any = true
			RELAY:
				if _spent(m) and not Settings.original_machinery():
					continue
				c["running"] = true
				c["t"] = 0.0
				any = true
	if sound:
		_start_sound(m, any)
	return any


## Play 6's trapdoors are pairs whose relays start each other. Stepped on again once open, neither half
## could move any more, so the two relays went round for ever, with the sound each time. An object that has made its
## one run, and whose links have all made theirs, has nothing left to relay.
func _spent(m: Dictionary) -> bool:
	var links: Array = m["links"]
	return _run_out(m) and not links.is_empty() and links.all(func(t: Variant) -> bool: return _run_out(machines.get(int(t), {})))


static func _run_out(m: Dictionary) -> bool:
	var moves := false
	for c: Dictionary in m.get("ctrls", []):
		if c["type"] == MOVER or c["type"] == ROTATOR:
			moves = true
			if not c["ran"] or c["running"] or c["flags"].contains("R") or c["flags"].contains("C"):
				return false
	return moves


## A player loaded in standing on a floor that only sounds (L5's dock) doesn't set it off.
const LOAD_QUIET_MS := 1000.0
var load_quiet_ms := 0.0     # level_viewer.gd sets it as the level starts


## Now an object with something to start (a mover, rotator or relay of its own, or a link) plays it only when something
## did start; one with nothing to start (a room floor that only sounds, a switch with no links) still plays it every
## time.
func _start_sound(m: Dictionary, started: bool) -> void:
	if m.get("sound") == null or int(m["sound"]) <= 0 or m["ctrls"].is_empty() or m["mesh"] == null:
		return
	var work: bool = not (m["links"] as Array).is_empty()
	for c: Dictionary in m["ctrls"]:
		work = work or int(c["type"]) in [MOVER, ROTATOR, RELAY]
	if not work and load_quiet_ms > 0.0 and not Settings.original_machinery():
		return
	if started and not Settings.original_machinery() and (m["ctrls"] as Array).any(_is_bell):
		Sound.play_far(int(m["sound"]), m["mesh"], RING_HEARD)
	elif started or not work or Settings.original_machinery():
		Sound.play(int(m["sound"]), m["mesh"])


## Give flat machine `id` (no model of its own) a stand-in the movers move, carrying `nodes` (the flat's sprite, its
## talker and its coded-flat node) by the same offset. code (0x5A666 / the controllers act on any object): a flat's
## mover moves the flat itself; the port had no model to move, so a DIALOGLINK on a flat did nothing.
func attach_flat(id: int, nodes: Array) -> void:
	var m: Dictionary = machines.get(id, {})
	if m.is_empty() or m["mesh"] != null:
		return
	var proxy := Node3D.new()
	proxy.name = "flat_mover_%d" % id
	add_child(proxy)
	m["mesh"] = proxy
	m["home"] = Vector3.ZERO
	m["home_rot"] = Vector3.ZERO
	var carry := []
	for n: Variant in nodes:
		if n is Node3D and is_instance_valid(n):
			carry.append([n, (n as Node3D).global_position])
	m["carry"] = carry


func _carry(m: Dictionary) -> void:
	if not m.has("carry") or m["mesh"] == null:
		return
	var off: Vector3 = (m["mesh"] as Node3D).position
	for pair: Array in m["carry"]:
		if is_instance_valid(pair[0]):
			(pair[0] as Node3D).global_position = (pair[1] as Vector3) + off


## A linked `user` flat: put the triggering player at the flat plus its mover delta (code, 0x2596F).
func _teleport(id: int, by: Node) -> bool:
	var f: Dictionary = flats[id]
	if by == null and no_guess:
		return false   # another player's trigger whose figure isn't here; their machine throws them
	if by == null:
		by = _nearest_player(f["pos"])   # a relay has no triggering player: take the nearest (assumed)
	if by == null:
		return false
	teleport_ms = 0.0
	for c: Dictionary in f["machine"].get("controllers", []):
		if int(c["type"]) == MOVER:
			teleport_ms = float(c.get("duration_ms", 0))
	var to := teleport_target(id)
	if teleport_ms <= 0.0 and not modkit and not Settings.original_teleport_spot():
		to = _mend_spot(to)
	teleport_yaw = f.get("yaw")
	if teleport_yaw == null and not modkit:
		teleport_yaw = arrival_yaw(to)   # away from the pad it lands by (modern)
	teleport.emit(by, to)
	return true


## A teleport spot over a long drop or a burning floor, beside a floor at its own height, lands on that floor. L8's
## tree (7wpole 170 -> relay 157 -> flat 317) put the player 0.9 m off its fallen trunk, whose top is at the flat's
## height, over the lava 4.4 m below (the only such spot on any level; L6 1005 and DMOG 85 / 86 are short drops onto a
## safe floor and stay).
const MEND_SPOT_M := 1.2      # how far out the floor beside the spot is looked for
const MEND_SPOT_UP := 0.32    # a floor this far over the spot (the arrival's reach, walker.gd ARRIVE_ABOVE) ...
const MEND_SPOT_DOWN := 0.6   # ... or this far under it counts as the spot's own
const MEND_DROP_M := 2.0      # a drop up to this onto a floor that doesn't burn is left alone


func _mend_spot(to: Vector3) -> Vector3:
	if not is_inside_tree():
		return to
	var space: PhysicsDirectSpaceState3D = get_viewport().get_world_3d().direct_space_state
	var floor_at := func(at: Vector3) -> Variant:
		var h: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0, MEND_SPOT_UP, 0), at - Vector3(0, MEND_SPOT_DOWN, 0), 1))
		if h.is_empty() or (h["normal"] as Vector3).y < 0.7 or LevelCollision.is_hazard(h["collider"], int(h["shape"])):
			return null
		return h["position"]
	var below: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(to + Vector3(0, MEND_SPOT_UP, 0), to - Vector3(0, 30.0, 0), 1))
	if not below.is_empty() and ((below["position"] as Vector3).y >= to.y - MEND_SPOT_DOWN
			or ((below["position"] as Vector3).y >= to.y - MEND_DROP_M and not LevelCollision.is_hazard(below["collider"], int(below["shape"])))):
		return to   # a floor of its own, or a short drop onto a safe one (L6 and DMOG's arrivals over the floor)
	for ring in range(1, int(MEND_SPOT_M * 10.0) + 1):
		var r := ring * 0.1
		for k in 16:
			var a := k * TAU / 16.0
			var at: Variant = floor_at.call(to + Vector3(cos(a) * r, 0, sin(a) * r))
			if at != null:
				return Vector3((at as Vector3).x, to.y, (at as Vector3).z)
	return to


## Where teleport flat `id` puts the player: the flat plus its mover delta (as _teleport).
func teleport_target(id: int) -> Vector3:
	var f: Dictionary = flats.get(id, {})
	if f.is_empty():
		return Vector3.ZERO
	var delta := Vector3.ZERO
	for c: Dictionary in f["machine"].get("controllers", []):
		if int(c["type"]) == MOVER:
			delta = _vec(c.get("delta_m"))
	return f["pos"] + delta


## The modern arrival faces away from the teleporter pad it lands by (a model whose links go to a teleport flat), into
## the room, as interiors.gd's arrival_yaw does for doors. Settings.original_entry_facing keeps the heading.
const ARRIVE_PAD_M := 3.0      # a pad this far out (horizontally) from the landing spot counts
const ARRIVE_PAD_UP_M := 2.0   # ... and its middle this far above or below it (the stacked chambers are 2.6 m apart)


## The middle of the teleporter pad nearest landing spot `at` within ARRIVE_PAD_M / ARRIVE_PAD_UP_M, or null.
func pad_near(at: Vector3) -> Variant:
	var best: Variant = null
	for id: int in machines:
		var m: Dictionary = machines[id]
		if m["mesh"] == null or not (m["links"] as Array).any(func(t: Variant) -> bool: return flats.has(int(t))):
			continue
		var mesh: Node3D = m["mesh"]
		var mid: Vector3 = mesh.global_transform * _visual_aabb(mesh).get_center()
		var flat := Vector2(mid.x - at.x, mid.z - at.z).length()
		if flat > ARRIVE_PAD_M or absf(mid.y - at.y) > ARRIVE_PAD_UP_M:
			continue
		if best == null or flat < Vector2((best as Vector3).x - at.x, (best as Vector3).z - at.z).length():
			best = mid
	return best


## The modern facing on landing at `at` from a teleport (Godot yaw), or null to keep the heading (the original's rule,
## no pad by it, or standing on its middle).
func arrival_yaw(at: Vector3) -> Variant:
	if Settings.original_entry_facing():
		return null
	var pad: Variant = pad_near(at)
	if pad == null:
		return null
	var away: Vector3 = at - (pad as Vector3)
	if Vector2(away.x, away.z).length() < 0.05:
		return null
	return atan2(-away.x, -away.z)   # Godot yaw 0 faces -z


## The running teleport's flat mover duration (ms; the code ignores it, 0x4B5E9 puts the player there at once). Only
## Cf1's catapult flats have one with a long way to go (2000 ms over ~68 m): level_viewer.gd throws the player along an
## arc for them (modern).
var teleport_ms := 0.0
## The running teleport's destination facing (a modkit map's `angle`; the original flats carry none): a yaw, or null.
var teleport_yaw: Variant = null


func _physics_process(delta: float) -> void:
	load_quiet_ms = maxf(load_quiet_ms - delta * 1000.0, 0.0)
	for id: int in machines:
		var m: Dictionary = machines[id]
		if m["inert_ms"] > 0.0:
			m["inert_ms"] = maxf(m["inert_ms"] - delta * 1000.0, 0.0)
			if m["inert_ms"] == 0.0:
				_set_present(m, true)
		for c: Dictionary in m["ctrls"]:
			if c["running"]:
				_step(m, c, delta * 1000.0)
	_retries(delta * 1000.0)
	_auto_closes(delta * 1000.0)
	_platform_resets(delta * 1000.0)
	_calls_from_below()
	_calls_from_above()
	_step_presses(delta * 1000.0)
	_step_spot_pushes(delta)


## Movers waiting to try a run a body under them sent back (RETRY_MS): started again once the wait is over.
func _retries(ms: float) -> void:
	for id: int in machines:
		var m: Dictionary = machines[id]
		for c: Dictionary in m["ctrls"]:
			if float(c.get("retry_ms", 0.0)) <= 0.0:
				continue
			c["retry_ms"] = maxf(float(c["retry_ms"]) - ms, 0.0)
			if c["retry_ms"] == 0.0 and not is_running(id) and m["mesh"] != null:
				# this mover only (not the object's relays, whose links already fired), from where it rests
				if m.get("sound") != null and int(m["sound"]) > 0:
					Sound.play(int(m["sound"]), m["mesh"])
				c["running"] = true
				c["t"] = 0.0
				c["from"] = (m["mesh"] as Node3D).position
				c["back"] = false


## (a modkit door's close_after, not original): an opened door runs home by itself once its wait is over, as if used
## again (a body under it sends it back up, as any mover).
func _auto_closes(ms: float) -> void:
	for id: int in machines:
		var m: Dictionary = machines[id]
		for c: Dictionary in m["ctrls"]:
			if float(c.get("close_left", 0.0)) <= 0.0:
				continue
			c["close_left"] = maxf(float(c["close_left"]) - ms, 0.0)
			if c["close_left"] == 0.0 and not is_running(id) and m["mesh"] != null:
				if m.get("sound") != null and int(m["sound"]) > 0:
					Sound.play(int(m["sound"]), m["mesh"])
				c["running"] = true
				c["t"] = 0.0
				c["from"] = (m["mesh"] as Node3D).position
				c["back"] = false


## CALL_BELOW: a player stepping onto the floor in a raised lift's footprint, below where it rests (+0.5 m), calls it.
func _calls_from_below() -> void:
	if Settings.original_lift_call() or not CALL_BELOW.has(level_name):
		return
	for id: int in CALL_BELOW[level_name]:
		var m: Dictionary = machines.get(id, {})
		var mesh: Node3D = m.get("mesh")
		if m.is_empty() or not (mesh is VisualInstance3D) or not mesh.is_inside_tree():
			continue
		var parent := mesh.get_parent() as Node3D
		var home_y: float = (parent.global_transform * m["home"]).y if parent else m["home"].y
		var foot := (mesh as VisualInstance3D).global_transform * (mesh as VisualInstance3D).get_aabb()
		var rest_top := foot.end.y - (mesh.global_position.y - home_y)
		var raised := mesh.global_position.y > home_y + 0.5
		var now := {}
		for p: Node in players:
			if not is_instance_valid(p) or not (p is Node3D):
				continue
			var pp: Vector3 = (p as Node3D).global_position
			var on_floor: bool = p.is_on_floor() if p is CharacterBody3D else true
			if on_floor and pp.x > foot.position.x and pp.x < foot.end.x and pp.z > foot.position.z and pp.z < foot.end.z \
					and pp.y < rest_top + 0.5 and pp.y < foot.position.y - 1.0:
				now[p.get_instance_id()] = true
				if raised and not is_running(id) and not (_below.get(id, {}) as Dictionary).has(p.get_instance_id()):
					trigger(id, STEP, p)
		_below[id] = now


## CALL_ABOVE: a player on the floor at a lowered lift's raised height, at the edge of its shaft, calls it up.
func _calls_from_above() -> void:
	if Settings.original_lift_call() or not CALL_ABOVE.has(level_name):
		return
	for id: int in CALL_ABOVE[level_name]:
		var m: Dictionary = machines.get(id, {})
		var mesh: Node3D = m.get("mesh")
		if m.is_empty() or not (mesh is VisualInstance3D) or not mesh.is_inside_tree():
			continue
		var travel := 0.0
		for c: Dictionary in m.get("ctrls", []):
			if c["type"] == MOVER:
				travel = absf((c["delta"] as Vector3).y)
		var parent := mesh.get_parent() as Node3D
		var home_y: float = (parent.global_transform * m["home"]).y if parent else m["home"].y
		var foot := (mesh as VisualInstance3D).global_transform * (mesh as VisualInstance3D).get_aabb()
		var lowered := mesh.global_position.y < home_y + travel - 0.5
		var top := foot.position.y - (mesh.global_position.y - home_y) + travel   # the floor it serves on top (its model's base raised; INKEEP 3's model is its whole shaft)
		var now := {}
		for p: Node in players:
			if not is_instance_valid(p) or not (p is Node3D):
				continue
			var pp: Vector3 = (p as Node3D).global_position
			var on_floor: bool = p.is_on_floor() if p is CharacterBody3D else true
			var dx := maxf(maxf(foot.position.x - pp.x, pp.x - foot.end.x), 0.0)
			var dz := maxf(maxf(foot.position.z - pp.z, pp.z - foot.end.z), 0.0)
			if on_floor and travel > 0.0 and absf(pp.y - top) < 0.6 and dx + dz > 0.0 and maxf(dx, dz) <= ABOVE_REACH:
				now[p.get_instance_id()] = true
				if lowered and not is_running(id) and not (_above.get(id, {}) as Dictionary).has(p.get_instance_id()):
					trigger(id, STEP, p)
		_above[id] = now


func _platform_resets(ms: float) -> void:
	if not platform_reset:
		_reset_ms.clear()
		return
	for id: int in machines:
		var m: Dictionary = machines[id]
		var mesh: Node3D = m["mesh"]
		if mesh == null or is_running(id) or mesh.position.is_equal_approx(m["home"]):
			_reset_ms.erase(id)
			continue
		var step_mover := [false, false]
		for c: Dictionary in m["ctrls"]:
			step_mover[0] = step_mover[0] or c["type"] == STEP
			step_mover[1] = step_mover[1] or c["type"] == MOVER
		if not (step_mover[0] and step_mover[1]):
			continue
		var parent := mesh.get_parent() as Node3D
		var home_y: float = (parent.global_transform * m["home"]).y if parent else m["home"].y
		if mesh.global_position.y <= home_y + 0.01:
			_reset_ms.erase(id)
			continue   # only raised platforms (a lift that went down stays down)
		var top := mesh.global_position.y
		if mesh is VisualInstance3D:
			top = ((mesh as VisualInstance3D).global_transform * (mesh as VisualInstance3D).get_aabb()).end.y
		var watched: Array = players
		if others.is_valid():
			watched = players + others.call()
		var away := not watched.is_empty()
		# One fallen into the shaft under the raised platform (below where it rests) doesn't hold it up: it couldn't
		# climb out and the platform waited for it to leave, for ever. It comes down and lifts them out.
		var foot := AABB(mesh.global_position, Vector3.ZERO)
		if mesh is VisualInstance3D:
			foot = (mesh as VisualInstance3D).global_transform * (mesh as VisualInstance3D).get_aabb()
		var rest_top := top - (mesh.global_position.y - home_y)
		var in_shaft: Array = []
		for p: Node in watched:
			if not is_instance_valid(p):
				continue
			var pp: Vector3 = p.global_position
			if not (pp.x > foot.position.x - 0.2 and pp.x < foot.end.x + 0.2 and pp.z > foot.position.z - 0.2 \
					and pp.z < foot.end.z + 0.2):
				continue   # not on it or under it: doesn't count
			if pp.y < rest_top - 0.3:
				in_shaft.append(p)
				continue
			away = away and not (pp.y > top - 0.3 and pp.y < top + 0.6) and pp.y >= top   # a rider; under it
		for b: Object in _bodies_under(m, home_y - mesh.global_position.y, 0.3):
			# any other body under it (a creature too) holds it; one in the shaft, or its own figure (a host's bot is
			# also drawn as a network figure, excepted from its collisions), doesn't
			var shaft := in_shaft.has(b)
			for sp: Node in in_shaft:
				shaft = shaft or (sp is PhysicsBody3D and (sp as PhysicsBody3D).get_collision_exceptions().has(b))
			away = away and shaft
		if _button_called.has(id) and in_shaft.is_empty():
			away = false   # a lift a button calls is left to its button; it only comes down for one in its shaft
		if not away:
			_reset_ms.erase(id)
			continue
		_reset_ms[id] = _reset_ms.get(id, 0.0) + ms
		if _reset_ms[id] >= RESET_MS:
			_reset_ms.erase(id)
			reset(id)
			for p: Node3D in in_shaft:
				var to := Vector3(clampf(p.global_position.x, foot.position.x + 0.3, foot.end.x - 0.3), rest_top + 0.05,
					clampf(p.global_position.z, foot.position.z + 0.3, foot.end.z - 0.3))
				if p.has_method("spawn_at"):
					p.spawn_at(to)
				else:
					p.global_position = to


func _step(m: Dictionary, c: Dictionary, ms: float) -> void:
	if c["type"] == RELAY:
		c["t"] += ms
		var wait: float = float(c["params"][1]) if c["params"].size() > 1 else 0.0
		if c["t"] >= wait:
			c["running"] = false
			for t in m["links"]:
				_force_start(int(t), null)
		return
	var mesh: Node3D = m["mesh"]
	if mesh == null:
		c["running"] = false
		return
	var bell := _is_bell(c)
	if bell and not Settings.original_machinery():
		_step_ring(m, c, ms)
		return
	var t_next: float = c["t"] + ms
	var f := 1.0 if c["ms"] <= 0.0 else minf(t_next / c["ms"], 1.0)
	if c["type"] == MOVER:
		var local_delta: Vector3 = _local(mesh, c["delta"]) * float(c["dir"])
		var target: Vector3 = c["from"] + local_delta * f
		# Bug fix (not original: GAME.EXE's movers never test for bodies): a mover doesn't step into a body it would
		# trap. A gliding one coming down onto a player, bot or creature under it goes back the way it came, as a
		# safety-reversing door (it used to wait over the body for ever, a lift pinning a player under it on Dm1).
		# Once per run: blocked on the way back too, or an instant or looping mover, it waits that tick. A body in the
		# way to the side (a sliding panel meeting a creature beside it) is not pinned: the mover waits there and goes
		# on once it has gone. A body only touching its side as it moves past (a door rising beside a creature pressed
		# against it) is not in the way at all. One that meets a body once it is on its way goes back, as above.
		if c["t"] == 0.0 and _waits_for_body(m, c):
			return
		var body: Variant = m["body"]
		# An instant mover (0 ms) jumps, so only its landing spot is tested, not the whole sweep (the last level's
		# beam, 10 m down in one frame, waited while any creature stood anywhere under it)
		if body is PhysicsBody3D:
			var parent := mesh.get_parent() as Node3D
			var world_step := (parent.global_transform.basis if parent else Basis.IDENTITY) * (target - mesh.position)
			var hit := KinematicCollision3D.new()
			var from_xf: Transform3D = (body as PhysicsBody3D).global_transform
			var motion := world_step
			if c["ms"] <= 0.0:
				from_xf = from_xf.translated(world_step)
				motion = Vector3.ZERO
			if (body as PhysicsBody3D).test_move(from_xf, motion, hit, 0.001, false, 4):
				var way := _in_way(hit, motion)
				if way != WAY_CLEAR:
					if way == WAY_UNDER and reversing and c["ms"] > 0.0 and not c["back"] and not c["flags"].contains("C"):
						_reverse(c, local_delta)
					return
		mesh.position = target
	elif bell and float(c["angles"][1]) != 0.0:
		mesh.rotation = (Basis.from_euler(c["from"]) * Basis(Vector3.UP, float(c["angles"][1]) * TAU / 2048.0 * f * float(c["dir"]))).get_euler()
	else:
		mesh.rotation = turned(c["from"], c["angles"], f * float(c["dir"]), float(m.get("roll", 0.0)))
	_sync_body(m)
	c["t"] = t_next
	if f < 1.0:
		return
	c["ran"] = true
	if c["flags"].contains("C"):
		c["t"] = 0.0   # code: loops, snapping back to the start
		if c["type"] == MOVER:
			mesh.position = c["from"]
		else:
			mesh.rotation = c["from"]
		_sync_body(m)
		return
	c["running"] = false
	if c["flags"].contains("R"):
		c["dir"] = -c["dir"]   # code: the next run goes back (after a reversal: the blocked way again)
		if float(c.get("close_ms", 0.0)) > 0.0 and c["dir"] < 0.0 and not c["back"]:
			c["close_left"] = float(c["close_ms"])   # an opened modkit door shuts itself after its wait
	elif c["back"]:
		c["dir"] = -c["dir"]   # a one-shot mover sent back home hasn't made its run: the next start tries again
		c["ran"] = false
	if c["back"]:
		c["retry_ms"] = RETRY_MS   # it tries the blocked run again by itself (_retries)
	c["back"] = false


## A mover sent back by a body under it tries that run again by itself after RETRY_MS, as a safety-reversing door
## closes again: a step lift on Dm1 called down onto a bot in its pit went back up and stayed there, since nobody at
## the top steps on it again (only the raised-platform reset brought it down). A body still under it sends it back
## again; one that has gone lets it finish.
const RETRY_MS := 2000.0
static var reversing := true   # tests: false compares with the mover that only waits for a body under it
static var reversals := 0      # tests: mover reversals since the count was cleared


const WAY_CLEAR := 0   # _in_way: nothing in the way (riders, bodies the step only runs alongside)
const WAY_SIDE := 1    # a body in the way, not under the mover: it waits
const WAY_UNDER := 2   # a body under a mover coming down onto it: it goes back (_reverse)


## What a mover's test step (`hit`, up to 4 contacts; `motion` ZERO for an instant mover's landing spot) meets. A
## body resting on top (the contact faces down onto the mover) is a rider: kept going, it is carried (the original's
## movers carry what stands on them). A contact the step runs alongside or away from (Godot reports a body touching
## the mover's side within the margin even for a move parallel to it) is not in the way.
func _in_way(hit: KinematicCollision3D, motion: Vector3) -> int:
	var way := WAY_CLEAR
	var dir := motion.normalized() if motion != Vector3.ZERO else Vector3.ZERO
	for k in hit.get_collision_count():
		var n := hit.get_normal(k)
		if n.y <= -0.5:
			continue   # a rider
		if dir != Vector3.ZERO and dir.dot(n) > -0.1:
			continue   # alongside or moving away
		way = maxi(way, WAY_UNDER if n.y > 0.5 else WAY_SIDE)
	return way


## The players, bots and creatures directly under machine `m`'s model: in its footprint (shrunk 5 cm), between its
## underside and `drop` metres below it (negative), less `margin` at the bottom (a body in a shaft below where it rests
## isn't under it: the platform reset lifts that one out).
func _bodies_under(m: Dictionary, drop: float, margin: float) -> Array:
	var mesh: Node3D = m["mesh"]
	var body: Variant = m["body"]
	if not (mesh is VisualInstance3D) or not (body is CollisionObject3D) or not mesh.is_inside_tree() or drop > -margin - 0.02:
		return []
	var bb: AABB = (mesh as VisualInstance3D).global_transform * (mesh as VisualInstance3D).get_aabb()
	var size := Vector3(maxf(bb.size.x - 0.1, 0.05), -drop - margin - 0.02, maxf(bb.size.z - 0.1, 0.05))
	var box := BoxShape3D.new()
	box.size = size
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.transform = Transform3D(Basis(), Vector3(bb.get_center().x, bb.position.y - 0.02 - size.y / 2.0, bb.get_center().z))
	q.collision_mask = (body as CollisionObject3D).collision_mask
	q.exclude = [(body as CollisionObject3D).get_rid()]
	return (mesh as Node3D).get_world_3d().direct_space_state.intersect_shape(q, 8).map(
		func(h: Dictionary) -> Object: return h.get("collider"))


## A gliding mover blocked mid-run turns round: from where it is, back to the start of this run over the time it has
## taken so far. `local_delta`: this run's full move in the mesh's parent space.
func _reverse(c: Dictionary, local_delta: Vector3) -> void:
	c["from"] = c["from"] + local_delta   # the far end: the run back is from there toward the old start
	c["dir"] = -c["dir"]
	c["t"] = maxf(c["ms"] - c["t"], 0.0)
	c["back"] = true
	reversals += 1


## A rotator's pose `f` of the way through its turn `a` (XnGine units, 2048 a turn) from the Euler rotation `from`.
## XnGine (x, y, z) -> Godot (x, -y, -z) as positions (a half turn about x), so a turn about z flips its sign. The
## object's matrix is Rz(a2). Rx(a0). Ry(-a1) (tools/bsre/level.py rotation), so a turn about y keeps its own sign, and
## is about the model's own y axis: a full turn (2047: play 2's and play 6's wheels, placed on their side) spins about
## the hub. The bell tower's bell (BELLIN 5, a quarter turn about y) has its own rule (_hang). By the same order a turn
## about x comes after the object's own yaw and before its roll, and one about z comes last, about the level's z. The
## port turned them about the model's own axes, which only differs on an object placed at an angle: play 2's one coffin
## set crosswise (186) stood its lid on end; play 4's spikes and two wheels, play 5's hatch 300 and play 6's doors 151
## / 152 went the wrong way too. `roll`: the placement's third angle (placed_roll).
static func turned(from: Vector3, a: Array, f: float, roll := 0.0) -> Vector3:
	var rot: Vector3 = Vector3(float(a[0]), float(a[1]), -float(a[2])) * TAU / 2048.0 * f
	if float(a[0]) == 0.0 and float(a[2]) == 0.0 and absi(int(a[1])) >= 2047:
		return (Basis.from_euler(from) * Basis(Vector3.UP, rot.y)).get_euler()
	if rot.y == 0.0 and (from.y != 0.0 or roll != 0.0):
		return (Basis(Vector3.BACK, rot.z) * Basis(Vector3.RIGHT.rotated(Vector3.BACK, roll), rot.x) * Basis.from_euler(from)).get_euler()
	return from + rot


## The third angle an object was placed with (about z, in Godot's sense): the converter keeps the level's angles with
## the model (the glTF node's extras). Without them it is read back from the pose.
static func placed_roll(o: Dictionary, mesh: Node3D) -> float:
	if mesh == null:
		return 0.0
	var ex: Variant = mesh.get_meta("extras", {})
	var angs: Variant = (ex as Dictionary).get("angs", o.get("angs")) if ex is Dictionary else o.get("angs")
	if angs is Array and (angs as Array).size() == 3:
		return -float(angs[2]) * TAU / 2048.0
	return mesh.basis.orthonormalized().get_euler(EULER_ORDER_ZXY).z


## A save from before the turns were put right holds the old wrong pose: an object with one rotator stands where its
## runs so far have put it.
func _right_turned(m: Dictionary) -> void:
	var rs: Array = (m["ctrls"] as Array).filter(func(c: Dictionary) -> bool: return c["type"] == ROTATOR)
	if rs.size() != 1 or str(rs[0]["flags"]).contains("C"):
		return
	var c: Dictionary = rs[0]
	var away: bool = float(c["dir"]) < 0.0 or (bool(c["ran"]) and not str(c["flags"]).contains("R"))
	var rest: Vector3 = turned(m["home_rot"], c["angles"], 1.0, float(m["roll"])) if away else m["home_rot"]
	if c["running"]:
		c["from"] = rest
	else:
		(m["mesh"] as Node3D).rotation = rest


## The bells ("RC" rotators of less than a full turn: L5's 31 and 94, and the bell tower's BELLIN 5, the only ones). Modern mode:
## - they hang still, mouth down (the BELL model lies on its side at angle 0). L5's two are started by nothing, as in
##   the original
## - BELLIN 5, LINKed from the bell rope, rings when it is pulled: its STRU 121 sound, heard from the tower's foot (it
##   hangs about 8.3 m over the player's ears, past the usual 768 units, so a pull was silent), and a swing either side
##   of hanging that dies away over RING_MS. Its data swings it 45 degrees either side of that about the model's own y
##   axis (the matrix Rz. Rx. Ry; in Godot with the angle's own sign, level.py godot_rotation), for ever. Original mode
##   runs the data, about the right axis.
const RING_DEG := 45.0
const RING_SWING_MS := 2500.0
const RING_MS := 10000.0
const RING_HEARD := 3000     # units, fading evenly


func _is_bell(c: Dictionary) -> bool:
	# (INTEMP3's spinning crystals are RC too, a full turn: they spin)
	return not modkit and c["type"] == ROTATOR and c["flags"].contains("R") and c["flags"].contains("C") \
		and (c["angles"] as Array).all(func(a: Variant) -> bool: return absi(int(a)) < 2047)


## The swing (a share of RING_DEG, signed) `t_ms` into a ring: a sine dying away over RING_MS, then still.
static func ring_swing(t_ms: float) -> float:
	if t_ms >= RING_MS:
		return 0.0
	var fade := 1.0 - t_ms / RING_MS
	return sin(TAU * t_ms / RING_SWING_MS) * fade * fade


## Bell `m`'s pose, `swing` (-1 to 1) of RING_DEG from hanging.
func _hang(m: Dictionary, c: Dictionary, swing := 0.0) -> void:
	var mesh: Node3D = m["mesh"]
	if mesh == null:
		return
	var a: Array = c["angles"]
	var off := deg_to_rad(RING_DEG) * swing
	if float(a[1]) != 0.0:
		mesh.rotation = (Basis.from_euler(m["home_rot"]) * Basis(Vector3.UP, float(a[1]) * TAU / 4096.0 + off)).get_euler()
	else:
		var axis := Vector3(float(a[0]), -float(a[1]), -float(a[2])).sign()
		mesh.rotation = m["home_rot"] * (Vector3.ONE - axis.abs()) + axis * (TAU / 4.0 + off)
	_sync_body(m)


func _step_ring(m: Dictionary, c: Dictionary, ms: float) -> void:
	c["t"] = float(c["t"]) + ms
	if float(c["t"]) >= RING_MS:
		c["running"] = false
		c["t"] = 0.0
		c["ran"] = true
	_hang(m, c, ring_swing(float(c["t"])))


## A world-space delta in the mesh's parent space.
static func _local(mesh: Node3D, world: Vector3) -> Vector3:
	var parent := mesh.get_parent() as Node3D
	return parent.global_transform.basis.inverse() * world if parent else world


func _sync_body(m: Dictionary) -> void:
	_carry(m)
	var body: Variant = m["body"]
	if body is Node3D and m["mesh"]:
		(body as Node3D).global_transform = (m["mesh"] as Node3D).global_transform


func _nearest_player(at: Vector3) -> Node:
	var best: Node = null
	var bd := INF
	for p: Node in players:
		if is_instance_valid(p) and p.global_position.distance_to(at) < bd:
			bd = p.global_position.distance_to(at)
			best = p
	return best


## Healing spots (code, 0x4D64C): health (STRU 110) or spell points (111) change by value % of the maximum,
## clamped to 0..max; then the object is invisible and inert for 60 s. Checked against the code (bug list item 6):
## - the 60 s: the load (0x24AF0 / 0x24B58) zeroes the counter +0x21 and sets flag bit 4 (+0x14, 0x24AFA / 0x24B62)
##   on every STRU 110/111 object, and nothing clears bit 4; so every use sets +0x21 = now + 60000 (0x4D7E3-0x4D7F6),
##   and while now < +0x21 the object isn't drawn (0x3D802) and doesn't collide (0x2CDA9), so it can't be stepped on,
##   touched or used.
## - the permanent hide (+0x14 bit 2, 0x4D735 / 0x4D7D9) needs the counter to reach 0 after its decrement on a
##   negative change; the counter starts at 0 and is a timestamp after the first use, so a heal spot never gets it.
## - a negative change is written straight to the wounds (no hurt cry; 0x43996 starts the red flash), and knocks
##   the player back from the spot: 0x439B8(player, F 300, heading spot -> player, v 30) at 0x4D7FF-0x4D834.
const SPOT_INERT_MS := 60000.0
static var pvp_magic := false
const PVP_GEM_SP := 50
const PVP_GEM_MS := 60000.0
const SPOT_KNOCK_UNITS := 300.0   # as sigils.gd / level_scripts.gd: F 300 read as a 3 m push (assumed)
const SPOT_KNOCK_SPEED := 6.0     # m/s (assumed, as sigils.gd)
## A harmful spot also shows a magicka spell impact at the player (the impact sprite EXPL04 and its sound 413, the
## original's own) and says one line to the player who touched it.
const WARD_SOUND := 413
const WARD_ELEMENT := 4   # Spells.MAGICKA
const WARD_LINE := "A protective spell strikes you."
const WARD_AT := 0.9      # m above the feet, as the teleport sparkle


func _ward_feedback(by: Node) -> void:
	if Settings.original_machinery() or not (by is Node3D) or not (by as Node).is_inside_tree():
		return
	var at: Vector3 = (by as Node3D).global_position + Vector3(0, WARD_AT, 0)
	preload("res://scripts/spell_projectile.gd").Impact.spawn((by as Node).get_parent(), at, WARD_ELEMENT)
	Sound.play_at(WARD_SOUND, at)
	if by.has_signal("message") and not by.is_in_group("net_remote") and by.get("bot") != true:
		by.message.emit(WARD_LINE)
var _spot_pushes := {}            # player instance id -> {who, dir, left (m)}


## PVP ITEMS (pvp_extras.gd): a copy of healing spot `from` (its model, body, controllers and heal) as machine `id`,
## its lowest drawn point at `floor_at`. Every machine adds it at load, so the ids agree.
func add_spot(id: int, from: int, floor_at: Vector3) -> bool:
	var t: Dictionary = machines.get(from, {})
	if machines.has(id) or t.is_empty() or t["mesh"] == null or (t["heal"] == null and t["spell_heal"] == null):
		return false
	var src := t["mesh"] as Node3D
	var mesh := src.duplicate() as Node3D
	mesh.name = "%s_pvp%d" % [src.name, id]
	src.get_parent().add_child(mesh)
	var box := AABB()
	var first := true
	for vi: Node in [src] + src.find_children("*", "VisualInstance3D", true, false):
		if vi is VisualInstance3D:
			var b: AABB = (vi as VisualInstance3D).global_transform * (vi as VisualInstance3D).get_aabb()
			box = b if first else box.merge(b)
			first = false
	var bottom := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	mesh.global_position = src.global_position + (floor_at - bottom)
	var body: Variant = null
	for c: Node in mesh.get_children():
		if c is CollisionObject3D:
			body = c
			c.set_meta("object_id", id)
			c.set_meta("machinery", self)
	var m: Dictionary = t.duplicate(true)
	m["id"] = id
	m["mesh"] = mesh
	m["body"] = body
	m["home"] = mesh.position
	m["home_rot"] = mesh.rotation
	m["inert_ms"] = 0.0
	machines[id] = m
	_set_present(m, true)
	return true


func _heal(m: Dictionary, by: Node) -> bool:
	if m["inert_ms"] > 0.0 or by == null or by.get("stats") == null or (by.stats as Dictionary).is_empty():
		return false
	var st: Dictionary = by.stats
	var hurt := false
	_say_full(m, by, st)
	if m["heal"] != null:
		var change := int(st["wounds_max"]) * int(m["heal"]) / 100
		hurt = change < 0
		if hurt and by.has_method("take_damage") and by.has_signal("hurt"):
			by.take_damage(-change, null, false)   # the player: the flash and the death check, no cry
		else:
			st["wounds"] = clampi(int(st["wounds"]) + change, 0, int(st["wounds_max"]))
	var pvp_gem := pvp_magic and m["spell_heal"] != null and int(m["spell_heal"]) > 0
	if m["spell_heal"] != null:
		var mx := int(st.get("spell_points_max", 0))
		var pct := mini(int(m["spell_heal"]), PVP_GEM_SP) if pvp_gem else int(m["spell_heal"])
		var sp_change := mx * pct / 100
		st["spell_points"] = clampi(int(st.get("spell_points", 0)) + sp_change, 0, mx)
		if sp_change < 0:
			if not hurt and by.has_signal("hurt"):
				by.hurt.emit(0, null)   # code (0x43996 after either branch): the red flash, no damage
			hurt = true
	m["inert_ms"] = PVP_GEM_MS if pvp_gem else SPOT_INERT_MS
	if hurt:
		_ward_feedback(by)
	if hurt and by is CharacterBody3D and m["mesh"] != null and not bool(by.get("dead")):
		var from: Vector3 = (m["mesh"] as Node3D).global_position
		var dir := Vector3(by.global_position.x - from.x, 0, by.global_position.z - from.z)
		_spot_pushes[by.get_instance_id()] = {"who": by, "left": SPOT_KNOCK_UNITS / 100.0,
			"dir": dir.normalized() if dir.length() > 0.001 else (by as Node3D).global_basis.z}
	_set_present(m, false)
	return true


## Port; not original: a healing gem used with nothing to restore still goes dark for 60 s, as in the original, but
## says why nothing happened (the maintainer took Cf1's gems by the flags for teleporters that did nothing). The own
## player only (every machine runs the trigger, net_shared.gd).
const FULL_HEALTH := "You are already at full health."
const FULL_SPELL_POINTS := "You already have all your spell points."


func _say_full(m: Dictionary, by: Node, st: Dictionary) -> void:
	if Settings.original_machinery() or not by.has_signal("message") or by.is_in_group("net_remote") or by.get("bot") == true:
		return
	if m["heal"] != null and int(m["heal"]) > 0 and int(st.get("wounds", 0)) >= int(st.get("wounds_max", 0)):
		by.message.emit(FULL_HEALTH)
	elif m["spell_heal"] != null and int(m["spell_heal"]) > 0 and int(st.get("spell_points", 0)) >= int(st.get("spell_points_max", 0)):
		by.message.emit(FULL_SPELL_POINTS)


func _step_spot_pushes(delta: float) -> void:
	for k: int in _spot_pushes.keys():
		var p: Dictionary = _spot_pushes[k]
		var who: Variant = p["who"]
		if not is_instance_valid(who) or not (who as Node).is_inside_tree() or bool((who as Node).get("dead")):
			_spot_pushes.erase(k)
			continue
		var step := minf(SPOT_KNOCK_SPEED * delta, float(p["left"]))
		(who as CharacterBody3D).move_and_collide(p["dir"] * step)
		p["left"] = float(p["left"]) - step
		if float(p["left"]) <= 0.0:
			_spot_pushes.erase(k)


func _set_present(m: Dictionary, on: bool) -> void:
	if m["mesh"]:
		(m["mesh"] as Node3D).visible = on
	var body: Variant = m["body"]
	if body is CollisionObject3D:
		(body as CollisionObject3D).collision_layer = 1 if on else 0


## An item-only panel (code, STRU 103; L1's at 0x3E578): each use with the item consumes one and advances
## the panel; at the last stage its use trigger fires (controllers and links). Other levels' hard-coded
## panels use other items: set per level by level_scripts.gd (L1: item type 36).
## Uses needed = the play's panel texture count - 1: the level setup (0x2648F-0x2666E) stores the count in
## [0x16BF24] (play 1: 6 at 0x26528, play 2: 5 at 0x2658E) and each use (0x3E4C7) steps to the next texture; the
## done flag [0x16FFB8] is set when the texture reaches the last one (0x3E448 / 0x3E4C7). level_scripts.gd sets
## panel_stages per play from level_flow.json's panel_counts (bsre.flow); PANEL_STAGES is play 1's, the default.
const PANEL_STAGES := 5
var panel_stages := PANEL_STAGES
var panel_item := 36


func _item_panel(id: int, m: Dictionary, by: Node) -> bool:
	var inv: RefCounted = by.get("inventory") if by else null
	if inv == null or m.get("done", false):
		return false
	var item: Variant = null
	for it: Dictionary in inv.items:
		if int(it["type"]) == panel_item:
			item = it
			break
	if item == null or m.get("done", false):
		return false   # code: nothing happens, no message (and nothing more once complete)
	inv.remove(item)
	return panel_step(id, by)


## One stage of an item-only panel (the item already taken); at the last its use trigger fires. another machine
## applies a remote user's step through this (Trigger 18 with the step).
func panel_step(id: int, by: Node) -> bool:
	var m: Dictionary = machines.get(id, {})
	if m.is_empty() or m.get("done", false):
		return false
	m["stage"] += 1
	show_panel_stage(id)
	if m["stage"] < panel_stages:
		return true
	m["item_only"] = false
	var fired := _trigger_rule(id, USE, by, true)
	m["item_only"] = true
	m["done"] = true
	return fired


## This play's panel textures in order (level_flow.json panel_textures, read from GAME.EXE; level_scripts.gd sets
## them), [] for none. Code: the level setup loads the play's table (0x2648F-0x2666E); each use puts the next texture
## on the panel object's face that has the current one (0x3E4C7), and a load puts entry [stage] there (0x26577 /
## 0x26669 -> 0x3E448). Stage k shows texture k.
var panel_textures: Array = []
var lighting: Node = null   # level_lighting.gd (level_viewer.gd sets it): makes the swapped texture's material


## Show machine `id`'s panel stage: its surface wearing one of the panel textures gets the stage's. False when
## nothing shows it (no table, no such surface, or the texture's data missing).
func show_panel_stage(id: int) -> bool:
	var m: Dictionary = machines.get(id, {})
	if m.is_empty() or panel_textures.is_empty() or m["mesh"] == null:
		return false
	var lit: Node = lighting
	if lit == null and is_inside_tree():
		lit = get_tree().get_first_node_in_group("level_lighting")
	var names := panel_textures.map(func(n: Variant) -> String: return str(n).to_upper())
	var want: String = names[clampi(int(m["stage"]), 0, names.size() - 1)]
	var shown := false
	var list: Array = [m["mesh"]] if m["mesh"] is MeshInstance3D else []
	list.append_array((m["mesh"] as Node).find_children("*", "MeshInstance3D", true, false))
	for mi: MeshInstance3D in list:
		for k in mi.mesh.get_surface_count() if mi.mesh else 0:
			var cur := mi.get_surface_override_material(k)
			var bsi := str(cur.get_meta("bsi", "")).to_upper() if cur != null else ""
			if not names.has(bsi):
				continue
			if bsi == want:
				shown = true
			elif lit != null and lit.has_method("retexture"):
				shown = lit.retexture(mi, k, want) or shown
	return shown


## Switch press (not original; Settings.original_switch_press). Code: the activation (0x4BD7E) plays the object's STRU
## 121 sound (0x4BDA4) and, for a use controller (type 16, below 0x105), returns at once (0x4BF01): only movers (0x105)
## and rotators (0x200) are set up, so a switch never moves in GAME.EXE. The port's switch (a use controller and links,
## nothing of its own that moves or heals, button-sized) sinks into the wall it is mounted on (press_vector), whatever
## side it is used from, by PRESS_DEPTH of its depth (at most PRESS_MAX_M): in over PRESS_IN_MS (ease-out), held
## PRESS_HOLD_MS, back over PRESS_OUT_MS (ease-in), ending exactly where it started. It springs back after every use:
## switches are momentary in the data (the trigger rule 0x4ABA1 keeps no used state; panels can be used again and
## again). Only the visual moves: its collision body stays put (top_level for the press), and the press touches no
## controller, link or timing.
const PRESS_DEPTH := 0.35
const PRESS_MAX_M := 0.04
const PRESS_MAX_SIZE_M := 0.5   # bigger "switches" (statues, mirrors, bridges, teleporter pads) don't press
const PRESS_IN_MS := 80.0
const PRESS_HOLD_MS := 120.0
const PRESS_OUT_MS := 150.0
var _presses := {}   # object id -> {mesh, body, body_xf, home, offset, t}


## True while a switch's press is playing.
func is_pressing(id: int) -> bool:
	return _presses.has(id)


func _press(id: int, m: Dictionary, _by: Node) -> void:
	if _presses.has(id) or Settings.original_switch_press():
		return
	var local := press_vector(id)
	if local == Vector3.ZERO:
		return
	var mesh: Node3D = m["mesh"]
	var depth := (mesh.global_basis * local).length()
	var offset: Vector3 = mesh.basis * local * (minf(depth * PRESS_DEPTH, PRESS_MAX_M) / depth)
	var body: Variant = m["body"]
	var body_xf := Transform3D.IDENTITY
	if body is Node3D and (body as Node).get_parent() == mesh:
		body_xf = (body as Node3D).transform
		(body as Node3D).top_level = true   # keeps its global transform while the mesh moves
	else:
		body = null
	_presses[id] = {"mesh": mesh, "body": body, "body_xf": body_xf, "home": mesh.position, "offset": offset, "t": 0.0}


## Where a switch sinks, in its own space: into the wall it is mounted on, whatever side it is used from (a press seen
## from the side slid along the wall). Its axis is its front's: the faces of its distinct texture (the surface with the
## fewest triangles: the skull on 1PANEL, the plate on 1DOORPAN), when they all face along one local axis; otherwise
## any axis. Of the candidate directions, it sinks along the one whose short ray from its centre meets the level
## nearest (the wall behind it); the vector's length is its depth on that axis. ZERO when it doesn't press: not a
## pressable switch, too big, flat, or free-standing (nothing within MOUNT_GAP_M behind it). Kept once found (a ZERO is
## looked for again at the next use).
const MOUNT_REACH_M := 0.25   # how far past each face the rays look
const MOUNT_GAP_M := 0.1      # a wall further than this behind it: free-standing


func press_vector(id: int) -> Vector3:
	var m: Dictionary = machines.get(id, {})
	if m.is_empty():
		return Vector3.ZERO
	if not m.has("press_local"):
		var v := _mount_vector(m)
		if v == Vector3.ZERO:
			return v
		m["press_local"] = v
	return m["press_local"]


## True for a switch that may press: a use controller and links, nothing of its own that moves or heals it, no
## side over PRESS_MAX_SIZE_M. Whether it has a wall to sink into is press_vector's question.
func is_press_candidate(id: int) -> bool:
	var m: Dictionary = machines.get(id, {})
	var mesh: Node3D = m.get("mesh")
	if mesh == null or not mesh.is_inside_tree() or m["links"].is_empty() or m["heal"] != null or m["spell_heal"] != null:
		return false
	var use := false
	for c: Dictionary in m["ctrls"]:
		if c["type"] in [MOVER, ROTATOR]:
			return false   # the data moves it: never fight its own animation
		use = use or c["type"] == USE
	var aabb := _visual_aabb(mesh)
	for i in 3:
		if (mesh.global_basis[i] * aabb.size[i]).length() > PRESS_MAX_SIZE_M:
			return false
	return use


func _mount_vector(m: Dictionary) -> Vector3:
	if not is_press_candidate(int(m["id"])):
		return Vector3.ZERO
	var mesh: Node3D = m["mesh"]
	var aabb := _visual_aabb(mesh)
	var axes := [0, 1, 2]
	var front := front_axis(mesh)
	if front >= 0:
		axes = [front]
	var space := mesh.get_world_3d().direct_space_state
	var centre := mesh.global_transform * aabb.get_center()
	var exclude: Array[RID] = []
	if m["body"] is CollisionObject3D:
		exclude.append((m["body"] as CollisionObject3D).get_rid())
	var best := MOUNT_GAP_M
	var out := Vector3.ZERO
	for i: int in axes:
		for s: float in [-1.0, 1.0]:
			var axis := Vector3.ZERO
			axis[i] = s
			var half := (mesh.global_basis * axis * aabb.size[i] / 2.0).length()
			var dir := (mesh.global_basis * axis).normalized()
			var q := PhysicsRayQueryParameters3D.create(centre, centre + dir * (half + MOUNT_REACH_M), 1, exclude)
			var hit := space.intersect_ray(q)
			if hit.is_empty() or (hit["normal"] as Vector3).dot(dir) > -0.5:
				continue   # nothing there, or not a surface facing the switch
			var gap := centre.distance_to(hit["position"]) - half
			if gap < best:
				best = gap
				out = axis * aabb.size[i]
	if (mesh.global_basis * out).length() <= 0.001:
		return Vector3.ZERO   # free-standing or flat: nothing to sink into
	return out


## The local axis (0 x, 1 y, 2 z) its distinct texture's faces all face along, or -1: none, not one axis, or too
## small a patch to be its front (under half of the model's side on that axis: the skulls on the fourth deathmatch
## level have a small plate underneath, and hang on a wall to one side).
static func front_axis(mesh: Node3D) -> int:
	var mi := mesh as MeshInstance3D
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() < 2:
		return -1
	var fewest := -1
	var count := 1 << 30
	var arrays := []
	for k in mi.mesh.get_surface_count():
		var arr: Array = mi.mesh.surface_get_arrays(k)
		arrays.append(arr)
		var n: int = (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() if arr[Mesh.ARRAY_INDEX] != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		if n < count:
			count = n
			fewest = k
	var vs: PackedVector3Array = arrays[fewest][Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[fewest][Mesh.ARRAY_INDEX] if arrays[fewest][Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(vs.size()))
	var axis := -1
	var area := {1.0: 0.0, -1.0: 0.0}
	for t in range(0, idx.size() - 2, 3):
		var cross := (vs[idx[t + 1]] - vs[idx[t]]).cross(vs[idx[t + 2]] - vs[idx[t]])
		var nrm := cross.normalized()
		var a := nrm.abs().max_axis_index()
		if absf(nrm[a]) < 0.9 or (axis >= 0 and a != axis):
			return -1   # slanted, or faces on more than one axis
		axis = a
		area[signf(nrm[a])] += cross.length() / 2.0
	if axis < 0:
		return -1
	var size := mi.get_aabb().size
	var side := size[(axis + 1) % 3] * size[(axis + 2) % 3]
	return axis if side > 0.0 and maxf(area[1.0], area[-1.0]) >= side * 0.5 else -1


func _step_presses(ms: float) -> void:
	for id: int in _presses.keys():
		var p: Dictionary = _presses[id]
		if not is_instance_valid(p["mesh"]):
			_presses.erase(id)
			continue
		p["t"] += ms
		var t: float = p["t"]
		var f := 0.0
		if t < PRESS_IN_MS:
			var u := t / PRESS_IN_MS
			f = 1.0 - (1.0 - u) * (1.0 - u)   # ease-out
		elif t < PRESS_IN_MS + PRESS_HOLD_MS:
			f = 1.0
		elif t < PRESS_IN_MS + PRESS_HOLD_MS + PRESS_OUT_MS:
			var u := (t - PRESS_IN_MS - PRESS_HOLD_MS) / PRESS_OUT_MS
			f = 1.0 - u * u   # ease-in
		else:
			_end_press(id)
			continue
		(p["mesh"] as Node3D).position = p["home"] + p["offset"] * f


## Put a pressed switch back exactly where it was (end of the press, reset, original mode).
func _end_press(id: int) -> void:
	var p: Dictionary = _presses.get(id, {})
	if p.is_empty():
		return
	_presses.erase(id)
	if not is_instance_valid(p["mesh"]):
		return
	(p["mesh"] as Node3D).position = p["home"]
	if p["body"] != null and is_instance_valid(p["body"]):
		(p["body"] as Node3D).top_level = false
		(p["body"] as Node3D).transform = p["body_xf"]


## The visual bounds in the node's own space (a mesh, or the union of its mesh children).
static func _visual_aabb(n: Node3D) -> AABB:
	if n is VisualInstance3D:
		return (n as VisualInstance3D).get_aabb()
	var out := AABB()
	var first := true
	for v: VisualInstance3D in n.find_children("*", "VisualInstance3D", true, false):
		var box: AABB = (n.global_transform.affine_inverse() * v.global_transform) * v.get_aabb()
		out = box if first else out.merge(box)
		first = false
	return out
