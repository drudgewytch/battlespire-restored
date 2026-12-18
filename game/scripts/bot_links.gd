extends RefCounted
## Smarter bots: the level machinery a bot uses to get about, as a person does. Built once per level from
## level_machinery.gd (the movers' bodies and deltas, their use / step controllers, the links to teleport flats) beside
## the walk navigation (bot_nav.gd), then used by its plan():
## - lift: a mover that rises or sinks (|dy| >= MIN_RISE, little sideways) with a platform a body stands on
##   (footprint >= MIN_FOOT both ways). Two one-way links (low -> high, high -> low) between the walkable spots
##   beside its two ends. Called by its own step controller (stand on it) or by the use objects linked to it
##   (buttons; the one at the bot's end, pressed from the floor or from the platform). The bot waits for it at its
##   end, boards, rides, and steps off when it rests at the other end.
## - teleport: an object whose step, touch or use controller links a teleport flat (a pad; Cf1's catapults, which the
##   port runs as a teleport to the flat plus its mover delta): one way, from the pad to the destination.
## - door: a mover with no use controller of its own whose use objects (switches) open it; plan() puts "press the
##   switch" before a route that crosses it while it is shut.
## - hand door: a mover a person opens itself, by its own use controller (a click) or touch controller (a bump; the
##   modkit's "auto"). Routes go through it (the walk mesh leaves door bodies out); hand_door_ahead() finds one shut
##   just ahead on a route and the bot opens it there (bot_ride.gd "door"), waits for it and walks on.
## - drop / jump: a ledge's edge to a floor of another island a person gets to on foot: a drop of 0.6-3.5 m (walk off:
##   at most a few points of fall damage), or a gap of 0.9-2.4 m to a floor at about the same height (a hop at walking
##   speed carries about 2.5 m). Found along the walk mesh's outer edges. Islands: the parts of the walk mesh joined
##   only by links; plan() picks the cheapest chain of links between the start's island and the goal's and returns the
##   first.

const BotBody := preload("res://scripts/bot_body.gd")
const PC := preload("res://scripts/player_constants.gd")
const LevelMachinery := preload("res://scripts/level_machinery.gd")

const MIN_RISE := 0.5
const MIN_FOOT := 0.9
const WALK_MPS := 3.0             # cost: a second of waiting or riding counts as this many metres
const LIFT_WAIT_M := 8.0          # cost: a lift's average wait to call it
const TELEPORT_M := 2.0
const NODE_FLOOR_M := 1.5          # on_nodes: a path node this near across marks a floor the network covers
const EXIT_DY := 0.6              # a step off a resting platform: at most the player's step up or a short drop
const SHAFT_CLEAR := 0.5          # a lift caller's standing spot: this far outside the platform's footprint (a body's width)
const STICKY := 0.2              # another way must be this much cheaper to replace the current one
const SWITCH_REACH := 1.5         # m from the switch where the bot stands to press it (inside USE_RANGE from the eye)
const DROP_DY := Vector2(0.6, 3.5)    # a drop link's fall (m)
const JUMP_GAP := Vector2(0.9, 2.4)   # a jump link's gap across (m)
const JUMP_DY := 0.25                 # a jump link's landing at most this much higher (a hop barely rises: Jump)
const LEAP_STEP := 1.0                # m between the samples along an edge
const LEAP_APART := 3.0               # m between two leap links of the same pair of islands
const LEAP_MAX := 6                   # leap links per pair of islands and kind
const LEAP_FAILS := 2                 # a drop or jump that failed this often (any bot) isn't used again this level

var level: Node = null
var nav: RefCounted = null
var mach: Node = null
var lifts := {}                   # mover id -> {id, ends: [{y, exit}], top_off, centre, half, callers: [{id, pos, end}], step, ms}
var links: Array = []             # one-way: {i, kind, id, from, to, cost_m, ...}
var doors := {}                   # door id -> {id, aabb (shut), switches: [{id, pos, stand}]}
var hand_doors := {}              # door id -> {id, aabb (shut), touch (opened by a bump, not a click)}
const DOOR_AHEAD_M := 1.4         # hand_door_ahead(): how far along the route ahead a shut door is opened from
var islands: Array = []           # representative points (INF: a pad's own island, off the walk mesh)
var pads := {}                    # teleport pad id -> its top (a lift may land on one: Cf1's catapults)
var pad_box := {}                 # teleport pad id -> its body's AABB
var _virt := {}                   # pad id -> its island
var offmesh: Array = []           # [point, island]: floors off the walk mesh a teleport lands on or leaves from (Dm1's pit)
const OFFMESH_M := 6.0
var _isl_cache := {}


func _init(lv: Node, nv: RefCounted) -> void:
	level = lv
	nav = nv


func build() -> void:
	mach = level.get("machinery")
	if mach == null or not nav.map_rid.is_valid():
		return
	var callers := {}             # target id -> [caller ids]
	for id: int in mach.machines:
		var m: Dictionary = mach.machines[id]
		if _has(m, mach.USE):
			for t: Variant in m["links"]:
				(callers.get_or_add(int(t), []) as Array).append(id)
	for id: int in mach.machines:
		var m: Dictionary = mach.machines[id]
		if (_has(m, mach.STEP) or _has(m, mach.TOUCH)) and m["body"] is CollisionObject3D \
				and (m["links"] as Array).any(func(t: Variant) -> bool: return mach.flats.has(int(t))):
			var pb := body_aabb(m["body"])
			pads[id] = Vector3(pb.get_center().x, pb.end.y, pb.get_center().z)
			pad_box[id] = pb
	for id: int in mach.machines:
		var m: Dictionary = mach.machines[id]
		var lift := _lift(id, m, callers.get(id, []))
		if not lift.is_empty():
			lifts[id] = lift
			continue
		var door := _door(id, m, callers.get(id, []))
		if not door.is_empty():
			doors[id] = door
		var hd := _hand_door(id, m)
		if not hd.is_empty():
			hand_doors[id] = hd
	for id: int in mach.machines:
		_teleports(id, mach.machines[id])
	for id: int in lifts:
		var L: Dictionary = lifts[id]
		var e0: Dictionary = L["ends"][0]
		var e1: Dictionary = L["ends"][1]
		var ride := float(L["ms"]) / 1000.0 * WALK_MPS
		for pair: Array in [[0, 1], [1, 0]]:
			if L["ends"][pair[0]].has("pad"):
				continue   # off a pad only by its throw
			links.append({"kind": "lift", "id": id, "start": pair[0], "end": pair[1], "from": L["ends"][pair[0]]["exit"],
				"to": L["ends"][pair[1]]["exit"], "cost_m": LIFT_WAIT_M + ride + absf(float(e1["y"]) - float(e0["y"])),
				"pad_to": int(L["ends"][pair[1]].get("pad", -1))})
	_find_parts(callers)
	_crossings()
	for i in links.size():
		links[i]["i"] = i
	_find_islands()
	_leaps()


## Drop and jump links along the walk mesh's outer edges (see the header), between different islands only.
func _leaps() -> void:
	var nm: NavigationMesh = nav.get("navmesh")
	if nm == null or nm.get_polygon_count() == 0:
		return
	var v := nm.get_vertices()
	var edges := {}   # Vector2i(a, b) sorted -> [count, polygon]
	for pi in nm.get_polygon_count():
		var poly := nm.get_polygon(pi)
		for k in poly.size():
			var a: int = poly[k]
			var b: int = poly[(k + 1) % poly.size()]
			var key := Vector2i(mini(a, b), maxi(a, b))
			var e: Array = edges.get_or_add(key, [0, pi])
			e[0] = int(e[0]) + 1
	var space := (level as Node3D).get_world_3d().direct_space_state
	var found := {}   # "kind|from island|to island" -> [edge points kept]
	for key: Vector2i in edges:
		var e: Array = edges[key]
		if int(e[0]) != 1:
			continue   # shared by two polygons: not an outer edge
		var a: Vector3 = v[key.x]
		var b: Vector3 = v[key.y]
		var len_ab := Vector2(b.x - a.x, b.z - a.z).length()
		if len_ab < 0.3:
			continue
		var c := _centre(nm, int(e[1]), v)
		var n := Vector3(b.z - a.z, 0, -(b.x - a.x)).normalized()
		var mid := (a + b) * 0.5
		if Vector2(mid.x - c.x, mid.z - c.z).dot(Vector2(n.x, n.z)) < 0.0:
			n = -n   # outward, away from its polygon
		var steps := maxi(1, int(len_ab / LEAP_STEP))
		for t in steps:
			var at := a.lerp(b, (t + 0.5) / steps)
			var L := _leap_at(space, at, n)
			if L.is_empty():
				continue
			var ia := _island(L["from"], true)
			var ib := _island(L["to"], true)
			if ia < 0 or ib < 0 or ia == ib:
				continue
			var fk := "%s|%d|%d" % [L["kind"], ia, ib]
			var kept: Array = found.get_or_add(fk, [])
			if kept.size() >= LEAP_MAX or kept.any(func(q: Vector3) -> bool: return q.distance_to(L["edge"]) < LEAP_APART):
				continue
			kept.append(L["edge"])
			L["isl_from"] = ia
			L["isl_to"] = ib
			L["id"] = -1
			L["i"] = links.size()
			links.append(L)


## The leap from edge point `at` outward along `n`: {kind, from, edge, to, cost_m} or {}.
func _leap_at(space: PhysicsDirectSpaceState3D, at: Vector3, n: Vector3) -> Dictionary:
	var below_near := _floor_y(space, at + n * 0.5, at.y)
	for d: float in [0.7, 1.1, 1.6, 2.0, 2.4]:
		var q := at + n * d
		if not _clear_walk(space, at, q):
			return {}   # a wall or rail across the way
		var fy := _floor_y(space, q, at.y)
		var dy := at.y - fy
		var kind := ""
		if dy >= DROP_DY.x and dy <= DROP_DY.y and d <= 1.1:
			kind = "drop"
		elif dy >= -JUMP_DY and dy <= 0.35 and d >= JUMP_GAP.x and d <= JUMP_GAP.y and at.y - below_near > 1.0:
			kind = "jump"   # the floor half a metre out falls away: a gap, then floor again
		if kind == "":
			continue
		var land := Vector3(q.x, fy, q.z) + n * (0.5 if kind == "drop" else 0.6)
		var s: Vector3 = nav.snap(land)
		if not on_mesh(land, s) or absf(s.y - fy) > 0.4:
			continue
		var from: Vector3 = nav.snap(at - n * 0.5)
		return {"kind": kind, "from": from, "edge": at, "to": s, "cost_m": d + (1.0 if kind == "drop" else 2.0)}
	return {}


## A way down from a ledge off the walk mesh (a bot that fell or was knocked onto one): the walk in one of 16
## directions to where the floor drops away (no wall or rail on the way), then the drop onto the mesh below and on to
## `to`. The way whose landing is nearest `to`; empty when there is none.
func escape(from: Vector3, to: Vector3) -> PackedVector3Array:
	var space := (level as Node3D).get_world_3d().direct_space_state
	var best := PackedVector3Array()
	var best_c := INF
	for k in 16:
		var a := k * TAU / 16.0
		var n := Vector3(sin(a), 0, cos(a))
		for d: float in [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]:
			var q := from + n * d
			if not _clear_walk(space, from, q):
				break   # a wall or rail this way
			var fy := _floor_y(space, q, from.y)
			if from.y - fy < PC.CLIMB:
				continue   # still the ledge
			if from.y - fy > DROP_DY.y:
				break      # too far down (or no floor)
			var land := Vector3(q.x, fy, q.z) + n * 0.4
			var s: Vector3 = nav.snap(land)
			if not on_mesh(land, s):
				break
			var c := s.distance_to(to) + d
			if c < best_c:
				best_c = c
				best = PackedVector3Array([q + n * 0.3, s])
			break
	if best.is_empty():
		return best
	best.append_array(nav.path(best[1], to))
	return best


## Nothing across the body's walk from `a` to `b` (feet, at a's height): rays at four heights from just over a step
## to the head, at its middle and both sides (a low rail stops a body that one ray at the knee misses).
static func _clear_walk(space: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> bool:
	var side := Vector3(b.z - a.z, 0, -(b.x - a.x)).normalized() * 0.15
	for h: float in [PC.CLIMB + 0.06, 0.55, 0.8, 1.0]:
		for o: Vector3 in [Vector3.ZERO, side, -side]:
			var p := a + o + Vector3(0, h, 0)
			var q := Vector3(b.x, a.y + h, b.z) + o
			if not space.intersect_ray(PhysicsRayQueryParameters3D.create(p, q, 1)).is_empty():
				return false
	return true


func _floor_y(space: PhysicsDirectSpaceState3D, q: Vector3, y: float) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(q.x, y + 0.4, q.z), Vector3(q.x, y - DROP_DY.y - 0.5, q.z), 1))
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else y - 100.0


static func _centre(nm: NavigationMesh, pi: int, v: PackedVector3Array) -> Vector3:
	var poly := nm.get_polygon(pi)
	var c := Vector3.ZERO
	for k: int in poly:
		c += v[k]
	return c / maxf(float(poly.size()), 1.0)


## Points over the floors the machinery reaches (bot_nav.gd prune seeds): beside both ends of every rising or sinking
## platform and on every teleport pad and destination, so a floor reached only that way stays in the walk mesh.
static func seed_points(lv: Node) -> Array:
	var out := []
	var mc: Node = lv.get("machinery")
	if mc == null:
		return out
	for id: int in mc.machines:
		var m: Dictionary = mc.machines[id]
		var c := _mover(m)
		if not c.is_empty() and m["body"] is AnimatableBody3D and absf((c["delta"] as Vector3).y) >= MIN_RISE:
			var bb := body_aabb(m["body"])
			if bb.size.x >= MIN_FOOT and bb.size.z >= MIN_FOOT:
				for y: float in [bb.end.y, bb.end.y + (c["delta"] as Vector3).y]:
					for k in 4:
						var a := k * TAU / 4.0
						var r := maxf(bb.size.x, bb.size.z) * 0.5 + 1.0
						out.append(Vector3(bb.get_center().x + sin(a) * r, y + 0.1, bb.get_center().z + cos(a) * r))
		for t: Variant in m["links"]:
			if mc.flats.has(int(t)):
				var f: Dictionary = mc.flats[int(t)]
				var delta := Vector3.ZERO
				for fc: Dictionary in (f.get("machine", {}) as Dictionary).get("controllers", []):
					if int(fc["type"]) == 261:
						delta = mc._vec(fc.get("delta_m"))
				var dest: Vector3 = (f["pos"] as Vector3) + delta
				var hit: Dictionary = (lv as Node3D).get_world_3d().direct_space_state.intersect_ray(
					PhysicsRayQueryParameters3D.create(dest + Vector3(0, 0.3, 0), dest - Vector3(0, 8.0, 0), 1))
				if not hit.is_empty():
					out.append((hit["position"] as Vector3) + Vector3(0, 0.1, 0))
				if m["body"] is CollisionObject3D:
					var pb := body_aabb(m["body"])
					out.append(Vector3(pb.get_center().x, pb.end.y + 0.1, pb.get_center().z))
	return out


static func _has(m: Dictionary, type: int) -> bool:
	for c: Dictionary in m["ctrls"]:
		if int(c["type"]) == type:
			return true
	return false


static func _mover(m: Dictionary) -> Dictionary:
	for c: Dictionary in m["ctrls"]:
		if int(c["type"]) == 261 and float(c["ms"]) > 0.0:
			return c
	return {}


## The world AABB of a body's collision faces (as it stands now).
static func body_aabb(body: Variant) -> AABB:
	var bb := AABB()
	var first := true
	if not (body is CollisionObject3D):
		return bb
	for cs: Node in (body as Node).get_children():
		if not (cs is CollisionShape3D) or (cs as CollisionShape3D).shape == null:
			continue
		var sh: Shape3D = (cs as CollisionShape3D).shape
		var pts := PackedVector3Array()
		if sh is ConcavePolygonShape3D:
			pts = (sh as ConcavePolygonShape3D).get_faces()
		elif sh is ConvexPolygonShape3D:
			pts = (sh as ConvexPolygonShape3D).points
		elif sh is BoxShape3D:
			var e := (sh as BoxShape3D).size * 0.5
			for k in 8:
				pts.append(Vector3(e.x * (1 if k & 1 else -1), e.y * (1 if k & 2 else -1), e.z * (1 if k & 4 else -1)))
		var xf := (cs as Node3D).global_transform
		for v: Vector3 in pts:
			var w := xf * v
			if first:
				bb = AABB(w, Vector3.ZERO)
				first = false
			else:
				bb = bb.expand(w)
	return bb


func _lift(id: int, m: Dictionary, call_ids: Array) -> Dictionary:
	var c := _mover(m)
	var body: Variant = m["body"]
	if c.is_empty() or not (body is AnimatableBody3D) or m["mesh"] == null:
		return {}
	var d: Vector3 = c["delta"]
	if absf(d.y) < MIN_RISE or Vector2(d.x, d.z).length() > 0.3 or bool(m.get("item_only", false)):
		return {}
	if not (_has(m, mach.STEP) or not call_ids.is_empty()):
		return {}
	var bb := body_aabb(body)
	if bb.size.x < MIN_FOOT or bb.size.z < MIN_FOOT:
		return {}
	var mesh: Node3D = m["mesh"]
	var top_off := bb.end.y - mesh.global_position.y
	var parent := mesh.get_parent() as Node3D
	var home_y: float = ((parent.global_transform * (m["home"] as Vector3)) if parent else (m["home"] as Vector3)).y + top_off
	var y0 := home_y
	var y1 := home_y + d.y
	var centre := bb.get_center()
	var half := Vector2(bb.size.x, bb.size.z) * 0.5
	var ends := []
	for y: float in [y0, y1]:
		var ex := _exit_near(centre, half, y)
		if ex == Vector3.INF:
			ex = _node_exit(centre, half, y)
		if ex != Vector3.INF:
			# where to wait for it: clear of the shaft (a figure there would stop it coming down), else the exit
			var wt := _exit_near(centre, half, y, [1.4, 1.9, 2.5])
			ends.append({"y": y, "exit": ex, "wait": wt if wt != Vector3.INF else ex})
			continue
		# no floor there, but a teleport pad (a catapult) the platform stops beside: the ride ends on the pad
		var pad := -1
		for pid: int in pads:
			var q: Vector3 = pads[pid]
			if pid != id and absf(q.y - y) < 0.7 and Vector2(q.x - centre.x, q.z - centre.z).length() < 4.5:
				pad = pid
		if pad < 0:
			return {}
		ends.append({"y": y, "exit": pad_spot(pad, centre), "pad": pad})
	var cl := []
	for cid: int in call_ids:
		var cm: Dictionary = mach.machines[cid]
		if cm["mesh"] == null:
			continue
		var p: Vector3 = body_aabb(cm["body"]).get_center() if cm["body"] is CollisionObject3D else (cm["mesh"] as Node3D).global_position
		var end := 0 if absf(p.y - PC.EYE_HEIGHT - y0) < absf(p.y - PC.EYE_HEIGHT - y1) else 1
		# pressed from beside the shaft, not in it: a figure under the raised platform keeps it from coming down
		# (owner, Cf1: with its lift left up, a bot at lift 40's foot pressed button 2 from inside the shaft and
		# waited under it until it gave up)
		var shaft := Rect2(centre.x - half.x - SHAFT_CLEAR, centre.z - half.y - SHAFT_CLEAR, (half.x + SHAFT_CLEAR) * 2.0, (half.y + SHAFT_CLEAR) * 2.0)
		var spot := _stand_for(p, cid, float([y0, y1][end]) - 0.1, shaft, ends[end]["exit"])
		if spot == Vector3.INF:
			spot = _stand_for(p, cid, float([y0, y1][end]) - 0.1)
		cl.append({"id": cid, "pos": p, "end": end, "spot": spot})
	return {"id": id, "ends": ends, "top_off": top_off, "centre": centre, "half": half, "callers": cl,
		"step": _has(m, mach.STEP), "ms": float(c["ms"])}


## The walkable spot beside a platform end at height `y` (the floor round a lift's foot or its landing), or INF.
func _exit_near(centre: Vector3, half: Vector2, y: float, radii := [0.7, 1.2, 1.8, 2.5]) -> Vector3:
	var best := Vector3.INF
	var best_d := INF
	for r: float in radii:
		for k in 16:
			var a := k * TAU / 16.0
			var dir := Vector2(sin(a), cos(a))
			# a point just past the footprint's edge along `dir`
			var t := minf(half.x / maxf(absf(dir.x), 0.001), half.y / maxf(absf(dir.y), 0.001)) + r
			var q := Vector3(centre.x + dir.x * t, y, centre.z + dir.y * t)
			var s: Vector3 = nav.snap(q)
			if absf(s.y - y) > EXIT_DY or Vector2(s.x - q.x, s.z - q.z).length() > 0.6:
				continue
			if absf(s.x - centre.x) < half.x + 0.1 and absf(s.z - centre.z) < half.y + 0.1:
				continue
			var dd := Vector2(s.x - centre.x, s.z - centre.z).length()
			if dd < best_d:
				best_d = dd
				best = s
		if best != Vector3.INF:
			return best
	return best


## A map's own path node beside a platform end where the walk mesh has none: a landing narrower than the bake's
## margin (bloodpit's spire crown, a ring round the needle, reached only by its two lifts). INF when none.
func _node_exit(centre: Vector3, half: Vector2, y: float) -> Vector3:
	var g: RefCounted = nav.graph
	if g == null:
		return Vector3.INF
	var best := Vector3.INF
	var best_d := INF
	for q: Vector3 in g.positions:
		if absf(q.y - y) > EXIT_DY:
			continue
		if absf(q.x - centre.x) < half.x + 0.1 and absf(q.z - centre.z) < half.y + 0.1:
			continue   # on the platform itself
		var dd := Vector2(q.x - centre.x, q.z - centre.z).length()
		if dd < maxf(half.x, half.y) + 2.5 and dd < best_d:
			best_d = dd
			best = q
	return best


func _door(id: int, m: Dictionary, switch_ids: Array) -> Dictionary:
	var c := _mover(m)
	if c.is_empty() or not (m["body"] is AnimatableBody3D) or _has(m, mach.USE) or _has(m, mach.STEP) or switch_ids.is_empty():
		return {}
	if body_aabb(m["body"]).size.y < 1.0:
		return {}   # a floor slab, not a door across a way
	var sw := []
	for sid: int in switch_ids:
		var sm: Dictionary = mach.machines[sid]
		if sm["mesh"] == null or bool(sm.get("item_only", false)):
			continue
		var p: Vector3 = body_aabb(sm["body"]).get_center() if sm["body"] is CollisionObject3D else (sm["mesh"] as Node3D).global_position
		var stand := _stand_for(p, sid)
		if stand != Vector3.INF:
			sw.append({"id": sid, "pos": p, "stand": stand})
	if sw.is_empty():
		return {}
	return {"id": id, "aabb": body_aabb(m["body"]), "switches": sw}


## A door a person opens by hand: a mover with its own use (or touch) controller, tall enough to stand across a way.
func _hand_door(id: int, m: Dictionary) -> Dictionary:
	var c := _mover(m)
	if c.is_empty() or not (m["body"] is AnimatableBody3D) or _has(m, mach.STEP) or pads.has(id) or bool(m.get("item_only", false)):
		return {}
	var use := _has(m, mach.USE)
	if not use and not _has(m, mach.TOUCH):
		return {}
	var bb := body_aabb(m["body"])
	if bb.size.y < 1.0:
		return {}   # a lid or a floor slab, not a door across a way
	return {"id": id, "aabb": bb, "touch": not use}


## The first hand door shut across the route ahead (`here`, then the points of `route`) within DOOR_AHEAD_M along it,
## that isn't skipped (`skip`: -2000 - door id, failed lately); -1 when none. Shut: not resting open (one opening or
## closing counts: the bot waits for it).
func hand_door_ahead(here: Vector3, route: PackedVector3Array, skip := {}) -> int:
	if hand_doors.is_empty():
		return -1
	var a := here
	var left := DOOR_AHEAD_M
	for q: Vector3 in route:
		var seg := a.distance_to(q)
		var b := q if seg <= left else a + (q - a) * (left / maxf(seg, 0.001))
		for id: int in hand_doors:
			if skip.has(-2000 - id) or mach.is_open(id):
				continue
			var bb: AABB = (hand_doors[id]["aabb"] as AABB).grow(0.1)
			if _segment_hits(bb, a + Vector3(0, 0.5, 0), b + Vector3(0, 0.5, 0)):
				return id
		left -= seg
		if left <= 0.0:
			break
		a = q
	return -1


## Where to stand to press object `obj` (its centre `p`): a walkable spot near it, at floor height `y` (INF: the
## floor under the object) whose eye sees the object itself (the use ray's first hit is its body: a recessed button
## is hidden from the side by its wall) within the use range; the nearest such spot, else INF.
## `keep_out`: no spot in this floor rectangle (x, z); `walk_from`: spots a straight walk from there reaches come first
## (Cf1's lifts 84 and 129: the nearest spot was across the shaft from the lift's foot, the walk there into the button).
func _stand_for(p: Vector3, obj := -1, y := INF, keep_out := Rect2(), walk_from := Vector3.INF) -> Vector3:
	var best := Vector3.INF
	var best_d := INF
	var fy := (p.y - PC.EYE_HEIGHT) if y == INF else y
	var space := (level as Node3D).get_world_3d().direct_space_state
	for k in 16:
		var a := k * TAU / 16.0
		for r: float in [0.5, 0.8, 1.1, 1.4]:
			var q := Vector3(p.x + sin(a) * r, fy, p.z + cos(a) * r)
			var s: Vector3 = nav.snap(q)
			if absf(s.y - fy) > 0.5 or Vector2(s.x - q.x, s.z - q.z).length() > 0.4:
				continue
			if keep_out.has_area() and keep_out.has_point(Vector2(s.x, s.z)):
				continue
			var eye := s + Vector3(0, PC.EYE_HEIGHT, 0)
			if eye.distance_to(p) > PC.USE_RANGE - 0.2 or Vector2(s.x - p.x, s.z - p.z).length() > SWITCH_REACH:
				continue
			var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, p + (p - eye).normalized() * 0.2))
			if hit.is_empty():
				continue
			var c: Object = hit["collider"]
			if obj >= 0 and not (c != null and c.has_meta("object_id") and int(c.get_meta("object_id")) == obj):
				continue   # a wall (or anything else) takes the ray first
			if obj < 0 and (hit["position"] as Vector3).distance_to(p) > 0.25:
				continue
			var dd := eye.distance_to(p)
			if walk_from != Vector3.INF and not _clear_walk(space, walk_from, s):
				dd += 50.0
			if dd < best_d:
				best_d = dd
				best = s
	return best


func _teleports(id: int, m: Dictionary) -> void:
	var trig := ""
	if _has(m, mach.STEP) or _has(m, mach.TOUCH):
		trig = "step"
	elif _has(m, mach.USE):
		trig = "use"
	if trig == "" or m["mesh"] == null or lifts.has(id):
		return
	for t: Variant in m["links"]:
		if not mach.flats.has(int(t)):
			continue
		var f: Dictionary = mach.flats[int(t)]
		var delta := Vector3.ZERO
		for c: Dictionary in (f.get("machine", {}) as Dictionary).get("controllers", []):
			if int(c["type"]) == 261:
				delta = mach._vec(c.get("delta_m"))
		var dest: Vector3 = (f["pos"] as Vector3) + delta
		var to := _floor_below(dest)
		var bb := body_aabb(m["body"])
		var pad: Vector3 = Vector3(bb.get_center().x, bb.end.y, bb.get_center().z) if m["body"] is CollisionObject3D else (m["mesh"] as Node3D).global_position
		var landed := lifts.values().any(func(L: Dictionary) -> bool: return (L["ends"] as Array).any(func(e: Dictionary) -> bool: return int(e.get("pad", -1)) == id))
		if landed:
			# a catapult a lift stops beside: the arm's end next to the lift (its basket), not the middle of its beam
			for L: Dictionary in lifts.values():
				for e: Dictionary in L["ends"]:
					if int(e.get("pad", -1)) == id:
						pad = e["exit"]
		var from: Vector3 = (pad if landed else nav.snap(pad)) if trig == "step" else _stand_for(bb.get_center(), id)
		if trig == "step" and not landed and not _has(m, mach.STEP) and not on_mesh(pad, from) and to != Vector3.INF:
			# a walk-in trigger (a modkit trigger_touch in a doorway or on a wall: solid, never drawn, its top no floor):
			# from a spot on the walk mesh in front of each open face, walk into it (the bump fires it)
			var spots := _touch_spots(id, bb)
			if not spots.is_empty():
				for s: Vector3 in spots:
					links.append({"kind": "teleport", "id": id, "trigger": "step", "pad": Vector3(bb.get_center().x, s.y, bb.get_center().z),
						"aim": bb.get_center(), "from": s, "to": to, "dest": dest, "cost_m": TELEPORT_M, "pad_from": -1})
				continue
		if trig == "step" and not landed and not on_mesh(pad, from):
			from = pad   # a pad off the walk mesh (in Dm1's pit): reached only from the floor round it
		if from == Vector3.INF or to == Vector3.INF:
			continue
		links.append({"kind": "teleport", "id": id, "trigger": trig, "pad": pad, "aim": bb.get_center(), "from": from, "to": to,
			"dest": dest, "cost_m": TELEPORT_M, "pad_from": id if landed else -1})


## Bloodpit: a walk-in trigger's standing spots, one per open side face: TOUCH_OUT m out from the face on the walk mesh
## at the trigger's foot, with nothing between the body there and the trigger (a door frame, a wall) at waist height,
## which must be inside the trigger's height. Empty: none (a trigger out of reach).
const TOUCH_OUT := 0.6
func _touch_spots(id: int, bb: AABB) -> Array:
	var out := []
	var c := bb.get_center()
	var space := (level as Node3D).get_world_3d().direct_space_state
	for dir: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
		var face := c + dir * absf((bb.size * 0.5).dot(dir))
		var q := face + dir * TOUCH_OUT
		var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(q.x, bb.position.y + 0.5, q.z), Vector3(q.x, bb.position.y - 1.5, q.z), 1))
		if hit.is_empty():
			continue
		var f: Vector3 = hit["position"]
		var s: Vector3 = nav.snap(f)
		if Vector2(s.x - f.x, s.z - f.z).length() > 0.4 or absf(s.y - f.y) > 0.5:
			continue   # no walk mesh there
		var waist := s.y + PC.HEIGHT * 0.5
		if waist < bb.position.y or waist > bb.end.y:
			continue   # the body would pass under or over it
		var see: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(s.x, waist, s.z), Vector3(c.x, waist, c.z), 1))   # the level only: no bodies standing about
		var o: Object = see.get("collider")
		if o == null or not o.has_meta("object_id") or int(o.get_meta("object_id")) != id:
			continue   # a wall or door frame first
		out.append(s)
	return out


## Where a body lands from `p` (a teleport's destination stands a little over the floor; a catapult's throw ends in
## the air and falls): the floor straight below within 30 m, near the walk mesh (a pit's floor beside it counts);
## INF if none.
func _floor_below(p: Vector3) -> Vector3:
	var hit: Dictionary = (level as Node3D).get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(p + Vector3(0, 0.3, 0), p - Vector3(0, 30.0, 0), 1))
	if hit.is_empty():
		return Vector3.INF
	var f: Vector3 = hit["position"]
	var s: Vector3 = nav.snap(f)
	if Vector2(s.x - f.x, s.z - f.z).length() < 0.6 and absf(s.y - f.y) < 0.6:
		return s
	if Vector2(s.x - f.x, s.z - f.z).length() < 4.0 and absf(s.y - f.y) < 1.0:
		return f
	return f if on_nodes(f) else Vector3.INF   # a landing the walk mesh leaves out but the map's nodes cover


## A floor point the map's own path network stands on (a node within NODE_FLOOR_M across and EXIT_DY up or down):
## bloodpit's spire crown, too narrow for the walk mesh, which its lifts and two teleports land on.
func on_nodes(f: Vector3) -> bool:
	var g: RefCounted = nav.graph
	if g == null:
		return false
	for q: Vector3 in g.positions:
		if absf(q.y - f.y) <= EXIT_DY and Vector2(q.x - f.x, q.z - f.z).length() < NODE_FLOOR_M:
			return true
	return false


## Where to step onto pad `id` coming from `near`: the point of its top nearest `near`, half a metre in from the
## edge (a catapult arm's basket end beside the lift that serves it).
func pad_spot(id: int, near: Vector3) -> Vector3:
	var bb: AABB = pad_box.get(id, AABB(pads.get(id, near), Vector3.ZERO))
	var lo := bb.position + Vector3(minf(0.5, bb.size.x * 0.5), 0, minf(0.5, bb.size.z * 0.5))
	var hi := bb.end - Vector3(minf(0.5, bb.size.x * 0.5), 0, minf(0.5, bb.size.z * 0.5))
	return Vector3(clampf(near.x, lo.x, hi.x), bb.end.y, clampf(near.z, lo.z, hi.z))


## A pad is there to step on: its machine at rest in its home pose (a thrown catapult arm swings away until its relay
## brings it back).
func pad_ready(id: int) -> bool:
	if id < 0 or mach == null or not mach.machines.has(id):
		return true
	var m: Dictionary = mach.machines[id]
	if mach.is_running(id) or m["mesh"] == null:
		return false
	return (m["mesh"] as Node3D).rotation.is_equal_approx(m["home_rot"]) and (m["mesh"] as Node3D).position.is_equal_approx(m["home"])


# --- islands and the plan -------------------------------------------------------------------------------------------

func mesh_reaches(a: Vector3, b: Vector3) -> bool:
	var p := NavigationServer3D.map_get_path(nav.map_rid, a, b, true)
	if p.is_empty():
		return false
	var e: Vector3 = p[p.size() - 1]
	return Vector2(e.x - b.x, e.z - b.z).length() < 1.0 and absf(e.y - b.y) < 1.2


func _find_islands() -> void:
	for L: Dictionary in links:
		var pf := int(L.get("pad_from", -1))
		var pt := int(L.get("pad_to", -1))
		L["isl_from"] = _pad_island(pf) if pf >= 0 else _island(L["from"], true)
		L["isl_to"] = _pad_island(pt) if pt >= 0 else _island(L["to"], true)


func _pad_island(pad: int) -> int:
	if not _virt.has(pad):
		islands.append(Vector3.INF)
		_virt[pad] = islands.size() - 1
	return int(_virt[pad])


## The island a point lies on (-1: none known). `grow`: a point no island reaches starts a new one.
func _island(p: Vector3, grow := false) -> int:
	var key := Vector3i((p / 0.5).round())
	if _isl_cache.has(key):
		return int(_isl_cache[key])
	var s: Vector3 = nav.snap(p)
	if not on_mesh(p, s):
		# off the walk mesh: the off-mesh floor it stands on (one a teleport reaches), or none
		for o: Array in offmesh:
			if (o[0] as Vector3).distance_to(p) < OFFMESH_M and absf((o[0] as Vector3).y - p.y) < 1.0:   # not a ledge over it
				_isl_cache[key] = int(o[1])
				return int(o[1])
		if not grow:
			return -1
		islands.append(Vector3.INF)
		offmesh.append([p, islands.size() - 1])
		_isl_cache[key] = islands.size() - 1
		return islands.size() - 1
	var found := -1
	for i in islands.size():
		if islands[i] != Vector3.INF and mesh_reaches(s, islands[i]):
			found = i
			break
	if found < 0 and grow:
		islands.append(s)
		found = islands.size() - 1
	if found >= 0:
		_isl_cache[key] = found
	return found


## A walk-mesh pocket no island reaches (a floor with no way out on foot or by any link: Cf1's hollow beside the red
## flag stand, 3.3 m under the base): the nearest walk-mesh spot on a known island within 15 m, else INF. Only for a
## level with islands (its machinery found); `s` on the walk mesh.
func pocket_exit(s: Vector3) -> Vector3:
	if islands.is_empty() or _island(s) >= 0:
		return Vector3.INF
	var seen := {}
	for r: float in [1.0, 2.0, 3.0, 4.5, 6.0, 8.0, 10.5, 13.0, 15.0]:
		var best := Vector3.INF
		for k in 12:
			var a := k * TAU / 12.0
			var t: Vector3 = nav.snap(s + Vector3(sin(a) * r, 0, cos(a) * r))
			var key := Vector3i((t / 0.5).round())
			if seen.has(key) or absf(t.y - s.y) > 4.0:
				continue
			seen[key] = true
			if _island(t) >= 0 and not offmesh_island(_island(t)) and (best == Vector3.INF or t.distance_to(s) < best.distance_to(s)):
				best = t
		if best != Vector3.INF:
			return best
	return Vector3.INF


## A link whose pad (a lift ending on a catapult, a catapult itself) is there to use now.
func link_ready(L: Dictionary) -> bool:
	if str(L["kind"]) == "cross":
		return (L["parts"] as Array).all(func(p: int) -> bool: return part_moved(p))
	return pad_ready(int(L.get("pad_to", -1))) and pad_ready(int(L.get("pad_from", -1))) \
		and (str(L["kind"]) != "teleport" or pad_ready(int(L["id"])))


## A point on the walk mesh (its snap is under it).
static func on_mesh(p: Vector3, s: Vector3) -> bool:
	return Vector2(s.x - p.x, s.z - p.z).length() < 1.0 and absf(s.y - p.y) < 0.8


func offmesh_island(i: int) -> bool:
	return offmesh.any(func(o: Array) -> bool: return int(o[1]) == i)


# --- crossings: drawbridges, trapdoor bridges and gates (Cf1) -------------------------------------------------------
## A rotator a button works (R: each press flips it) is a crossing part: a "deck" turns about a level axis and lies flat
## when moved (Cf1's moat drawbridges 107/71 and the trapdoor plates 119/120, 134/135 over the pits before the gates),
## a "leaf" turns about the upright axis (the gates 121/122, 138/139). Their bodies aren't in the walk mesh, so a
## crossing is a link of its own: the straight walk over the moved decks and through the moved leaves, between two
## walk-mesh points (found by walking the line out from each part), usable while every part on it rests moved. A
## crossing short of moved parts is reached by pressing their buttons first (plan's press errand), never a part that
## is moving or already moved (a press would flip it back), and one bot per button (press_claims).

const CROSS_STEP := 0.25          # m between the samples of a crossing's line
const CROSS_MAX := 16.0           # m a crossing's line is followed out from its part
const PRESS_M := 6.0              # a press errand's cost on top of the walks (the click, the part's swing)
var parts := {}                   # part id -> {id, kind: "deck" | "leaf", open: AABB (moved), home: AABB, buttons: [{id, pos, stand}]}
var press_claims := {}            # button id -> [slot, until ms]: a bot about to press or just pressed it
var _part_rids: Array[RID] = []


static func _rotator(m: Dictionary) -> Dictionary:
	for c: Dictionary in m["ctrls"]:
		if int(c["type"]) == 0x200 and float(c["ms"]) > 0.0 and str(c["flags"]).contains("R"):
			return c
	return {}


## The body's world AABB were its mesh turned to `rot` (its local Euler angles), the mesh's place kept.
static func _aabb_turned(m: Dictionary, rot: Vector3) -> AABB:
	var mesh: Node3D = m["mesh"]
	var body: CollisionObject3D = m["body"]
	var local := Transform3D(Basis.from_euler(rot, mesh.rotation_order).scaled(mesh.scale), mesh.position)
	var parent := mesh.get_parent() as Node3D
	var xf: Transform3D = (parent.global_transform * local) if parent else local
	var bb := AABB()
	var first := true
	for cs: Node in body.get_children():
		if not (cs is CollisionShape3D) or (cs as CollisionShape3D).shape == null:
			continue
		var sh: Shape3D = (cs as CollisionShape3D).shape
		var pts := PackedVector3Array()
		if sh is ConcavePolygonShape3D:
			pts = (sh as ConcavePolygonShape3D).get_faces()
		elif sh is ConvexPolygonShape3D:
			pts = (sh as ConvexPolygonShape3D).points
		elif sh is BoxShape3D:
			var e := (sh as BoxShape3D).size * 0.5
			for k in 8:
				pts.append(Vector3(e.x * (1 if k & 1 else -1), e.y * (1 if k & 2 else -1), e.z * (1 if k & 4 else -1)))
		var sxf := xf * (cs as Node3D).transform
		for v: Vector3 in pts:
			var w := sxf * v
			bb = AABB(w, Vector3.ZERO) if first else bb.expand(w)
			first = false
	return bb


func _find_parts(callers: Dictionary) -> void:
	for id: int in mach.machines:
		var m: Dictionary = mach.machines[id]
		var c := _rotator(m)
		if c.is_empty() or not (m["body"] is AnimatableBody3D) or m["mesh"] == null or _has(m, mach.STEP) or _has(m, mach.USE) \
				or (callers.get(id, []) as Array).is_empty() or not (m["mesh"] as Node3D).rotation.is_equal_approx(m["home_rot"]):
			continue
		var a: Array = c["angles"]
		var home := body_aabb(m["body"])
		var open := _aabb_turned(m, LevelMachinery.turned(m["home_rot"], a, 1.0, float(m.get("roll", 0.0))))
		var kind := ""
		if absf(float(a[1])) > 0.0 and float(a[0]) == 0.0 and float(a[2]) == 0.0 and home.size.y >= 1.5:
			kind = "leaf"
		elif float(a[1]) == 0.0 and open.size.y < 0.6 and open.size.x > 1.0 and open.size.z > 1.0:
			kind = "deck"
		if kind == "":
			continue
		var btns := []
		for cid: int in callers[id]:
			var cm: Dictionary = mach.machines[cid]
			if cm["mesh"] == null or not (cm["body"] is CollisionObject3D) or bool(cm.get("item_only", false)):
				continue
			var p: Vector3 = body_aabb(cm["body"]).get_center()
			var stand := _stand_for(p, cid)
			if stand == Vector3.INF:
				# a button low on a wall top (Cf1's 104, 106): pressed from the floor it is fixed above
				var hit := (level as Node3D).get_world_3d().direct_space_state.intersect_ray(
					PhysicsRayQueryParameters3D.create(p + Vector3(0, 0.3, 0.0), p - Vector3(0, 2.5, 0), 1, [(cm["body"] as CollisionObject3D).get_rid()]))
				for off: Vector3 in [Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0), Vector3(0, 0, 0.5), Vector3(0, 0, -0.5)]:
					if stand != Vector3.INF:
						break
					var h2 := (level as Node3D).get_world_3d().direct_space_state.intersect_ray(
						PhysicsRayQueryParameters3D.create(p + off + Vector3(0, 0.3, 0), p + off - Vector3(0, 2.5, 0), 1, [(cm["body"] as CollisionObject3D).get_rid()]))
					if not h2.is_empty() and (h2["position"] as Vector3).y < p.y + 0.2:
						stand = _stand_for(p, cid, float((h2["position"] as Vector3).y))
				if stand == Vector3.INF and not hit.is_empty():
					stand = _stand_for(p, cid, float((hit["position"] as Vector3).y))
			if stand != Vector3.INF:
				btns.append({"id": cid, "pos": p, "stand": stand, "links": (cm["links"] as Array).map(func(t: Variant) -> int: return int(t))})
		if btns.is_empty():
			continue
		parts[id] = {"id": id, "kind": kind, "open": open, "home": home, "buttons": btns}
		_part_rids.append((m["body"] as CollisionObject3D).get_rid())


## The floor under `q` within `up` above and `down` below `y`, the parts' bodies left out (INF: none).
func _floor_np(space: PhysicsDirectSpaceState3D, q: Vector3, y: float, up: float, down: float) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(q.x, y + up, q.z), Vector3(q.x, y - down, q.z), 1, _part_rids))
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else INF


static func _in_foot(bb: AABB, q: Vector3, margin: float) -> bool:
	return q.x > bb.position.x - margin and q.x < bb.end.x + margin and q.z > bb.position.z - margin and q.z < bb.end.z + margin


## Walk the line from `c` (floor height `y`) along `n`: over moved decks, through doorways, on the level's floor; the
## first walk-mesh point clear of every part, with the parts met on the way ([point, {ids}]); [] at a drop, a step
## up or a wall.
func _cross_walk(space: PhysicsDirectSpaceState3D, c: Vector3, y: float, n: Vector3) -> Array:
	var met := {}
	var prev := Vector3(c.x, y, c.z)
	var gap := false
	for k in range(1, int(CROSS_MAX / CROSS_STEP) + 1):
		var q := c + n * CROSS_STEP * k
		var fy := INF
		var inside := false
		for pid: int in parts:
			var P: Dictionary = parts[pid]
			if P["kind"] == "deck" and _in_foot(P["open"], q, 0.0) and absf((P["open"] as AABB).end.y - prev.y) < 0.5:
				fy = (P["open"] as AABB).end.y
				met[pid] = true
			if _in_foot(P["open"] if P["kind"] == "deck" else P["home"], q, 0.5):
				inside = true
			if P["kind"] == "leaf" and _in_foot(P["home"], q, 0.05) and prev.y > (P["home"] as AABB).position.y - 0.5 \
					and prev.y < (P["home"] as AABB).end.y:
				met[pid] = true
		if fy == INF:
			fy = _floor_np(space, q, prev.y, PC.CLIMB + 0.05, 0.6)
		if fy == INF and not gap:
			gap = true   # a crack between a deck and the floor (Cf1's 107 and the pier): one sample stepped over
			continue
		gap = false
		if fy == INF or fy - prev.y > PC.CLIMB + 0.05:
			return []
		var at := Vector3(q.x, fy, q.z)
		for h: float in [PC.CLIMB + 0.1, 1.0]:
			if not space.intersect_ray(PhysicsRayQueryParameters3D.create(prev + Vector3(0, h, 0), at + Vector3(0, h, 0), 1, _part_rids)).is_empty():
				return []
		prev = at
		if not inside:
			var s: Vector3 = nav.snap(at)
			if on_mesh(at, s):
				return [s, met]
	return []


## The crossings over the parts (two one-way links each), into `links`.
func _crossings() -> void:
	if parts.is_empty():
		return
	var space := (level as Node3D).get_world_3d().direct_space_state
	var seen := {}
	for pid: int in parts:
		var P: Dictionary = parts[pid]
		var bb: AABB = P["open"] if P["kind"] == "deck" else P["home"]
		var c := bb.get_center()
		var y := bb.end.y if P["kind"] == "deck" else _floor_np(space, c, bb.position.y + 0.5, 0.2, 1.0)
		if y == INF:
			continue
		var axes: Array = [Vector3(1, 0, 0), Vector3(0, 0, 1)]
		if P["kind"] == "leaf":
			axes = [Vector3(1, 0, 0)] if bb.size.x < bb.size.z else [Vector3(0, 0, 1)]   # through the doorway
		for n: Vector3 in axes:
			var a := _cross_walk(space, Vector3(c.x, y, c.z), y, n)
			var b := _cross_walk(space, Vector3(c.x, y, c.z), y, -n)
			if a.is_empty() or b.is_empty():
				continue
			var met: Dictionary = (a[1] as Dictionary).merged(b[1])
			met[pid] = true
			var ids: Array = met.keys()
			ids.sort()
			if seen.has(str(ids)):
				continue
			seen[str(ids)] = true
			for pair: Array in [[a[0], b[0]], [b[0], a[0]]]:
				links.append({"kind": "cross", "id": int(ids[0]), "parts": ids, "from": pair[0], "to": pair[1],
					"cost_m": (pair[0] as Vector3).distance_to(pair[1]) + 1.0})


## A part rests moved (a deck lowered or raised flat, a gate open): turned off its start and not moving.
func part_moved(id: int) -> bool:
	var m: Dictionary = mach.machines[id]
	return not mach.is_running(id) and not (m["mesh"] as Node3D).rotation.is_equal_approx(m["home_rot"])


## A part rests where it started (a press moves it).
func part_home(id: int) -> bool:
	var m: Dictionary = mach.machines[id]
	return not mach.is_running(id) and (m["mesh"] as Node3D).rotation.is_equal_approx(m["home_rot"])


## A press errand (bot_ride.gd "switch") is over: with `wait_open`, once every part it is for rests moved; else (a
## switch door) once its door runs or is open.
func switch_done(L: Dictionary) -> bool:
	if bool(L.get("wait_open", false)):
		return (L["parts"] as Array).all(func(p: int) -> bool: return part_moved(p))
	return mach.is_running(int(L["door"])) or mach.is_open(int(L["door"]))


## The buttons to press before crossing `L` (each once, nearest `from` first), [] when none is needed; null when it
## can't be made ready now (a part moving, one with no button, a button that would also flip a part already moved,
## one another bot has claimed, one this bot failed at lately).
func _presses(L: Dictionary, from: Vector3, skip: Dictionary, now_ms: float) -> Variant:
	var need := []
	for pid: int in L["parts"]:
		if part_moved(pid):
			continue
		if not part_home(pid):
			return null
		var pick: Dictionary = {}
		for btn: Dictionary in parts[pid]["buttons"]:
			if need.has(btn):
				pick = btn
				break
			var ok := not skip.has(-3000 - int(btn["id"])) and float((press_claims.get(int(btn["id"]), [-1, -INF]) as Array)[1]) < now_ms
			for t: int in btn["links"]:
				ok = ok and (not parts.has(t) or part_home(t))
			if ok and (pick.is_empty() or from.distance_to(btn["stand"]) < from.distance_to(pick["stand"])):
				pick = btn
		if pick.is_empty():
			return null
		if not need.has(pick):
			need.append(pick)
	need.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return from.distance_to(x["stand"]) < from.distance_to(y["stand"]))
	return need


var _in_sub := false
var now_ms := 0.0                 # the planning bot's clock (bot_brain sets it before plan): press claims


## The way from `from` to `to`, with the crossings' press errands (see _plan_core): {route, link, cost}. A crossing
## that needs presses first is weighed as the walks (and links) to each button, PRESS_M each, to the crossing, over it
## and on; when that is the cheapest way the first leg is returned: its own first link, or the press errand
## ({kind: "switch", wait_open}) once the bot walks to the button.
func plan(from: Vector3, to: Vector3, skip := {}, prefer := -2) -> Dictionary:
	var r := _walked(_plan_core(from, to, skip, prefer), from)
	if _in_sub or parts.is_empty():
		return r
	var best := float(r["cost"])
	var pick: Dictionary = {}
	_in_sub = true
	for L: Dictionary in links:
		if str(L["kind"]) != "cross" or skip.has(int(L["i"])) or link_ready(L) or int(L["isl_from"]) < 0:
			continue
		var need: Variant = _presses(L, from, skip, now_ms)
		if need == null or (need as Array).is_empty():
			continue
		var at := from
		var lb := 0.0
		for btn: Dictionary in need:
			lb += at.distance_to(btn["stand"]) + PRESS_M
			at = btn["stand"]
		lb += at.distance_to(L["from"]) + float(L["cost_m"]) + (L["to"] as Vector3).distance_to(to)
		if lb >= best:
			continue
		var total := 0.0
		at = from
		var legs := []
		for btn: Dictionary in need:
			var leg := _walked(_plan_core(at, btn["stand"], skip), at)
			legs.append(leg)
			total += float(leg["cost"]) + PRESS_M
			at = btn["stand"]
			if total >= best:
				break
		if total >= best:
			continue
		total += float(_walked(_plan_core(at, L["from"], skip), at)["cost"]) + float(L["cost_m"])
		if total >= best:
			continue
		total += float(_walked(_plan_core(L["to"], to, skip), L["to"])["cost"])
		if total < best:
			best = total
			var btn0: Dictionary = need[0]
			var leg0: Dictionary = legs[0]
			if not (leg0["link"] as Dictionary).is_empty():
				pick = {"route": leg0["route"], "link": leg0["link"], "cost": total}
			else:
				var for_parts: Array = (L["parts"] as Array).filter(func(p: int) -> bool: return (btn0["links"] as Array).has(p))
				pick = {"route": leg0["route"], "cost": total, "link": {"kind": "switch", "i": -3000 - int(btn0["id"]), "id": int(btn0["id"]),
					"door": int(for_parts[0]), "parts": for_parts, "wait_open": true, "from": btn0["stand"],
					"switch": {"id": int(btn0["id"]), "pos": btn0["pos"], "stand": btn0["stand"]}}}
	_in_sub = false
	return pick if not pick.is_empty() else r


## `r` (from _plan_core) with its first leg costed as the walk it is: the chain search takes the straight line to the
## first link, which across a moat or a wall is far short of the walk round (Cf1's lift 129 from the courtyard: 23 m
## straight, ~80 m by the tunnel), so a press errand is weighed against the real way.
func _walked(r: Dictionary, from: Vector3) -> Dictionary:
	var L: Dictionary = r["link"]
	if L.is_empty() or offmesh_island(_island(from)) or (r["route"] as PackedVector3Array).is_empty():
		return r
	var extra: float = nav.length_of(r["route"], from) - from.distance_to(L["from"])
	if extra > 0.0:
		r["cost"] = float(r["cost"]) + extra
	return r


## The cost of a walk-mesh route from `from` that should end at `to`: its length, INF when it ends short of it.
func _direct_cost(direct: PackedVector3Array, from: Vector3, to: Vector3) -> float:
	if direct.is_empty():
		return INF
	var e: Vector3 = direct[direct.size() - 1]
	if Vector2(e.x - to.x, e.z - to.z).length() > 1.5 or absf(e.y - to.y) > 2.0:
		return INF
	return nav.length_of(direct, from)


var _last_leg := {}   # "link i|goal (0.5 m grid)" -> the walk from the link's landing to the goal, in m


## The walk in metres from link `li`'s landing to `to` (on island `isl`): the walk mesh's way, else the straight line.
func _walk_m(li: int, to: Vector3, isl: int) -> float:
	var at: Vector3 = links[li]["to"]
	if offmesh_island(isl):
		return at.distance_to(to)
	var key := "%d|%s" % [li, Vector3i((to * 2.0).round())]
	if not _last_leg.has(key):
		if _last_leg.size() > 2048:
			_last_leg.clear()
		var p: PackedVector3Array = nav.path(at, to)
		_last_leg[key] = nav.length_of(p, at) + ((p[p.size() - 1] as Vector3).distance_to(to) if not p.is_empty() else at.distance_to(to))
	return float(_last_leg[key])


## The way from `from` to `to`: {route, link} - the walk to the first link's start (link {} when the walk alone
## gets there). `skip`: link indices not to use (failed for this bot just now).
## `prefer`: the way the bot is on now (-1 walking, a link's i; -2 none): kept while it still gets there unless another
## is at least STICKY cheaper (no flipping between a lift and the walk at the 40 m / 0.6x lines as the bot moves on).
func _plan_core(from: Vector3, to: Vector3, skip := {}, prefer := -2) -> Dictionary:
	var direct: PackedVector3Array = nav.path(from, to)
	if links.is_empty():
		return {"route": direct, "link": {}, "cost": _direct_cost(direct, from, to)}
	var ia := _island(from)
	var ib := _island(to)
	if ia < 0 or ib < 0:
		return {"route": direct, "link": {}, "cost": _direct_cost(direct, from, to)}
	var best_cost := INF
	var best_first: Dictionary = {}
	var off := offmesh_island(ia)
	if off:
		direct = PackedVector3Array([to]) if ia == ib else direct   # no walk mesh there: straight across
	var walk_cost := INF
	if ia == ib:
		# the walk gets there; a teleport only when it is a clear shortcut
		best_cost = nav.length_of(direct, from)
		walk_cost = best_cost
		if best_cost < 40.0 and prefer < 0:
			return {"route": direct, "link": {}, "cost": best_cost}
	# cheapest chain of links (Dijkstra over links, straight-line walks between them)
	var dist := {}
	var first := {}
	var open: Array = []
	for L: Dictionary in links:
		if skip.has(int(L["i"])) or int(L["isl_from"]) != ia or int(L["isl_from"]) < 0 or not link_ready(L) or int(L.get("fails", 0)) >= LEAP_FAILS:
			continue
		var g := from.distance_to(L["from"]) + float(L["cost_m"])
		dist[int(L["i"])] = g
		first[int(L["i"])] = L
		open.append(int(L["i"]))
	var done := {}
	var by_first := {}   # first link i -> the cheapest whole way through it
	var ends: Array = []   # chains that land on the goal's island: [cost with a straight last leg, cost to the landing, last link i]
	while not open.is_empty():
		var bi := 0
		for k in open.size():
			if float(dist[open[k]]) < float(dist[open[bi]]):
				bi = k
		var li: int = open.pop_at(bi)
		if done.has(li):
			continue
		done[li] = true
		var L: Dictionary = links[li]
		var g: float = dist[li]
		if int(L["isl_to"]) == ib:
			ends.append([g + (L["to"] as Vector3).distance_to(to), g, li])
			continue
		for L2: Dictionary in links:
			var l2 := int(L2["i"])
			if skip.has(l2) or done.has(l2) or int(L2["isl_from"]) != int(L["isl_to"]) or not link_ready(L2) or int(L2.get("fails", 0)) >= LEAP_FAILS:
				continue
			var g2 := g + (L["to"] as Vector3).distance_to(L2["from"]) + float(L2["cost_m"])
			if g2 < float(dist.get(l2, INF)):
				dist[l2] = g2
				first[l2] = first[li]
				open.append(l2)
	# The last leg, from the last link's landing to `to`, counts as the walk there, not the straight line (owner, Cf1:
	# the straight line under the walls made a step lift up a courtyard tower and the drop straight back down look a
	# short cut to the far base, and a flag carrier went up and down for ever). The straight line is never longer than
	# the walk, so the chains are tried cheapest-first and the walk measured only while one can win.
	ends.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	var cut := best_cost * 0.6 if ia == ib else INF
	for e: Array in ends:
		if float(e[0]) >= cut:
			break
		var total := float(e[1]) + _walk_m(int(e[2]), to, ib)
		var fi := int((first[int(e[2])] as Dictionary)["i"])
		by_first[fi] = minf(float(by_first.get(fi, INF)), total)
		if total < cut:
			cut = total
			best_cost = total
			best_first = first[int(e[2])]
	if prefer >= 0 and not by_first.has(prefer):
		for e: Array in ends:
			if int((first[int(e[2])] as Dictionary)["i"]) == prefer:
				by_first[prefer] = float(e[1]) + _walk_m(int(e[2]), to, ib)
				break
	# sticky: the current way stands unless the chosen one is STICKY cheaper
	var cur := INF
	if prefer == -1:
		cur = walk_cost
	elif prefer >= 0:
		cur = float(by_first.get(prefer, INF))
	if cur < INF:
		var alt := best_cost if not best_first.is_empty() else walk_cost
		if alt >= cur * (1.0 - STICKY):
			if prefer == -1:
				return {"route": direct, "link": {}, "cost": walk_cost}
			var keep: Dictionary = links[prefer]
			return {"route": PackedVector3Array([keep["from"]]) if off else nav.path(from, keep["from"]), "link": keep, "cost": cur}
	if best_first.is_empty():
		return {"route": direct, "link": {}, "cost": walk_cost}
	return {"route": PackedVector3Array([best_first["from"]]) if off else nav.path(from, best_first["from"]), "link": best_first, "cost": best_cost}


# --- the state of the machinery (what a person sees) ----------------------------------------------------------------

## The lift's walking surface height now.
func lift_top(id: int) -> float:
	var m: Dictionary = mach.machines[id]
	return (m["mesh"] as Node3D).global_position.y + float(lifts[id]["top_off"])


## The lift rests at end `e` (0 its start place, 1 the other).
func lift_at(id: int, e: int) -> bool:
	if mach.is_running(id):
		return false
	return absf(lift_top(id) - float(lifts[id]["ends"][e]["y"])) < 0.15


## A body stands on the lift's platform (inside its footprint, on its surface).
func on_lift(id: int, p: Vector3) -> bool:
	var L: Dictionary = lifts[id]
	var c0: Vector3 = L["centre"]   # lifts move up and down only: the footprint stays
	var h: Vector2 = L["half"]
	return absf(p.x - c0.x) < h.x - 0.05 and absf(p.z - c0.z) < h.y - 0.05 and absf(p.y - lift_top(id)) < 0.35


## A body stands on the platform at least partly (its edge under the body's feet: a step lift sets off then).
func on_lift_edge(id: int, p: Vector3) -> bool:
	var L: Dictionary = lifts[id]
	var c0: Vector3 = L["centre"]
	var h: Vector2 = L["half"]
	return absf(p.x - c0.x) < h.x + 0.4 and absf(p.z - c0.z) < h.y + 0.4 and absf(p.y - lift_top(id)) < 0.4


## A point well inside the platform's footprint (a step there keeps a rider on it).
func inside_platform(id: int, p: Vector3, margin := 0.35) -> bool:
	var L: Dictionary = lifts[id]
	var c0: Vector3 = L["centre"]
	var h: Vector2 = L["half"]
	return absf(p.x - c0.x) < h.x - margin and absf(p.z - c0.z) < h.y - margin


## A body stands in the lift's shaft below its platform (where it would come down on it).
func under_lift(id: int, p: Vector3) -> bool:
	var L: Dictionary = lifts[id]
	var c0: Vector3 = L["centre"]
	var h: Vector2 = L["half"]
	return absf(p.x - c0.x) < h.x + 0.35 and absf(p.z - c0.z) < h.y + 0.35 and p.y < lift_top(id) - 0.5


## A body stands in or at the edge of the lift's shaft (closer than a figure's width to the footprint).
func near_shaft(id: int, p: Vector3) -> bool:
	var L: Dictionary = lifts[id]
	var c0: Vector3 = L["centre"]
	var h: Vector2 = L["half"]
	return absf(p.x - c0.x) < h.x + 0.75 and absf(p.z - c0.z) < h.y + 0.75 and not on_lift(id, p)


## Where to stand on the platform: next to the end's caller (to press it from there), else the middle.
func board_point(id: int, e: int) -> Vector3:
	var L: Dictionary = lifts[id]
	var c0: Vector3 = L["centre"]
	var h: Vector2 = L["half"]
	var p := Vector3(c0.x, lift_top(id), c0.z)
	var cl := caller_at(id, e)
	if not cl.is_empty():
		var q: Vector3 = cl["pos"]
		p.x = clampf(q.x, c0.x - h.x + 0.45, c0.x + h.x - 0.45)
		p.z = clampf(q.z, c0.z - h.y + 0.45, c0.z + h.y - 0.45)
	return p


## The lift's use object at end `e` ({} none).
func caller_at(id: int, e: int) -> Dictionary:
	for cl: Dictionary in lifts[id]["callers"]:
		if int(cl["end"]) == e:
			return cl
	return {}


## A shut door that a switch opens across `route` (from `from`): {door, switch (the one to press: {} none)}. Only a
## switch whose standing spot the bot walks to (a navmesh way there, each leg a walk the body makes, not through the
## shut door) and isn't skipped (`skip`: -100000 - switch id, failed lately); the shortest walk of those.
func door_on(route: PackedVector3Array, from: Vector3, skip := {}) -> Dictionary:
	if doors.is_empty():
		return {}
	var a := from
	for q: Vector3 in route:
		for id: int in doors:
			var d: Dictionary = doors[id]
			if mach.is_open(id) or mach.is_running(id):
				continue
			var bb: AABB = (d["aabb"] as AABB).grow(0.2)
			if _segment_hits(bb, a + Vector3(0, 0.5, 0), q + Vector3(0, 0.5, 0)):
				var best: Dictionary = {}
				var bd := INF
				for sw: Dictionary in d["switches"]:
					if skip.has(-100000 - int(sw["id"])):
						continue
					var dd := walk_to_switch(from, sw["stand"], d["aabb"])
					if dd < bd:
						bd = dd
						best = sw
				return {"door": id, "switch": best}
		a = q
	return {}


## The length of the walk from `from` to a switch's standing spot `stand`, INF when the body can't make it: no
## navmesh way that ends there, a leg the body can't walk (bot_nav.clear_line), or a way through the shut door `bb`.
func walk_to_switch(from: Vector3, stand: Vector3, bb: AABB) -> float:
	var key := "%d,%d,%d>%s" % [roundi(from.x), roundi(from.y), roundi(from.z), str(stand)]
	if _walk_memo.has(key):
		return float(_walk_memo[key])
	var r: PackedVector3Array = nav.path(from, stand)
	var ok := not r.is_empty() and Vector2(r[-1].x - stand.x, r[-1].z - stand.z).length() < 0.6 and absf(r[-1].y - stand.y) < 1.0
	var a := from
	for q: Vector3 in r:
		if not ok:
			break
		if a.distance_to(q) > 0.05 and (_segment_hits(bb, a + Vector3(0, 0.5, 0), q + Vector3(0, 0.5, 0)) or not nav.clear_line(a, q)):
			ok = false
		a = q
	var len_m: float = nav.length_of(r, from) if ok else INF
	if _walk_memo.size() > 512:
		_walk_memo.clear()
	_walk_memo[key] = len_m
	return len_m


var _walk_memo := {}


static func _segment_hits(bb: AABB, a: Vector3, b: Vector3) -> bool:
	if bb.has_point(a) or bb.has_point(b):
		return true
	return bb.intersects_segment(a, b) != null
