extends RefCounted
## Where a bot can walk. One per level, shared by every bot.
## - A level with NODES (Dm4 = DMNN, Cf1 = DMKK, Cf2 = DMSC and the campaign levels): the level's own node_graph.gd,
##   A* from the node nearest the start to the node nearest the goal, then straight to the goal (as the creatures).
## - A level without (Dm1-3 = L9, L10, L11): a Godot navigation mesh baked from the level's static collision when the
##   level loads (door bodies and hazard floors left out; islands no start joins pruned), cached in user://bots/ per
##   level and face count.
## - Neither: kind "none", the path is the goal itself (straight-line steering).
## path() returns world points ending at the goal; random_point() a walkable spot (wandering, tests).

const PC := preload("res://scripts/player_constants.gd")
const Water := preload("res://scripts/water.gd")
const CACHE_DIR := "user://bots"
const CELL := 0.2
const CELL_H := 0.02
## The bake's agent is the player body (player_constants.gd): at least its radius (0.16) with a cell's margin, rounded
## up by Recast to whole cells (0.4 m off walls and ledges: the pilot's corners keep clear of ramp sides); its
## headroom; its step (just under the wall ray); a slope a person walks (the body's 74 degree limit is the sphere
## geometry, not a floor anyone uses).
const AGENT_R := 0.3
const AGENT_H := PC.HEIGHT
const AGENT_CLIMB := PC.CLIMB
const AGENT_SLOPE := 60.0
const FORMAT := 5                      # bump when the bake settings change (the cache key); 4: pruned islands; 5: lift and teleport seeds
const LINE_STEP := 0.2                 # m between the floor samples of clear_line
const LINE_WIDTH := 0.12               # m: clear_line's side rays (inside the body's 0.16, so a walk along a wall passes)
const LINE_DROP := 1.2                 # m: a fall the line test still calls a walk
const LEVEL_EPS := 0.001                # m: floor samples this close in height make one level stretch (clear_line)

var level: Node = null
var kind := "none"
var graph: RefCounted = null           # node_graph.gd
var navmesh: NavigationMesh = null
var map_rid := RID()
var region_rid := RID()
var bake_ms := 0.0                     # tests / the report: how long the bake took (0 from the cache)
var from_cache := false
var links: RefCounted = null           # bot_links.gd: lifts, teleports, switch doors


func _init(lv: Node) -> void:
	level = lv


## Get ready: the node graph at once; the navmesh baked (or loaded) and its map synced. Await it once per level.
func ready_async() -> void:
	var g: Variant = level.get("node_graph")
	if g != null and int(g.size()) > 1:
		graph = g
		kind = "nodes"
	# the navmesh too: on a NODES map it carries a route the node network doesn't (separate areas: the creatures'
	# networks often stop at a level's halves)
	var src := source_geometry()
	if src == null or not src.has_data():
		if kind != "nodes":
			kind = "none"
		return
	var key := "%s/nav_%s_%d_%d.res" % [CACHE_DIR, str(level.get("level_name")).to_lower(), src.get_vertices().size(), FORMAT]
	if ResourceLoader.exists(key):
		var r: Resource = load(key)
		if r is NavigationMesh:
			navmesh = r
			from_cache = true
	if navmesh == null:
		navmesh = new_navmesh()
		var t0 := Time.get_ticks_msec()
		NavigationServer3D.bake_from_source_geometry_data(navmesh, src)
		navmesh = prune(navmesh, seeds())   # only the walkable parts joined to where players stand
		bake_ms = Time.get_ticks_msec() - t0
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)
		ResourceSaver.save(navmesh, key)
	if navmesh.get_polygon_count() == 0:
		navmesh = null
		if kind != "nodes":
			kind = "none"
		return
	map_rid = NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(map_rid, CELL)
	NavigationServer3D.map_set_cell_height(map_rid, CELL_H)
	NavigationServer3D.map_set_active(map_rid, true)
	region_rid = NavigationServer3D.region_create()
	NavigationServer3D.region_set_map(region_rid, map_rid)
	NavigationServer3D.region_set_navigation_mesh(region_rid, navmesh)
	if kind != "nodes":
		kind = "navmesh"
	var probe: Vector3 = navmesh.get_vertices()[0]
	for i in 120:   # the server syncs maps on its own step
		await level.get_tree().physics_frame
		if NavigationServer3D.map_get_iteration_id(map_rid) > 0 and NavigationServer3D.map_get_closest_point(map_rid, probe).distance_to(probe) < 1.0:
			break
	links = load("res://scripts/bot_links.gd").new(level, self)
	links.build()


func free_rids() -> void:
	if region_rid.is_valid():
		NavigationServer3D.free_rid(region_rid)
		region_rid = RID()
	if map_rid.is_valid():
		NavigationServer3D.free_rid(map_rid)
		map_rid = RID()


static func new_navmesh() -> NavigationMesh:
	var nm := NavigationMesh.new()
	nm.cell_size = CELL
	nm.cell_height = CELL_H
	nm.agent_radius = AGENT_R
	nm.agent_height = AGENT_H
	nm.agent_max_climb = AGENT_CLIMB
	nm.agent_max_slope = AGENT_SLOPE
	nm.region_min_size = 1.0
	return nm


## The level's static collision faces in world space: the merged static body and the non-moving machine bodies; door
## bodies (AnimatableBody3D) and hazard floors left out.
func source_geometry() -> NavigationMeshSourceGeometryData3D:
	var col: Variant = level.get("collision")
	if not (col is Dictionary) or not (col as Dictionary).has("static"):
		return null
	var src := NavigationMeshSourceGeometryData3D.new()
	var bodies: Array = [col["static"]]
	for b: Variant in (col.get("bodies", {}) as Dictionary).values():
		if b is StaticBody3D and not (b is AnimatableBody3D):
			bodies.append(b)
	for body: Variant in bodies:
		if not (body is Node3D) or not is_instance_valid(body):
			continue
		for cs: Node in (body as Node).get_children():
			if not (cs is CollisionShape3D) or not ((cs as CollisionShape3D).shape is ConcavePolygonShape3D):
				continue
			if cs.has_meta("hazard"):
				continue
			src.add_faces(((cs as CollisionShape3D).shape as ConcavePolygonShape3D).get_faces(), (cs as Node3D).global_transform)
	return src


## The way to `to` with the level's machinery (bot_links.gd plan): {route, link}; just the walk without links.
func plan(from: Vector3, to: Vector3, skip := {}, prefer := -2) -> Dictionary:
	if links == null:
		return {"route": path(from, to), "link": {}}
	return links.plan(from, to, skip, prefer)


## A walkable route from `from` to `to`, ending at `to` (or at the nearest walkable point to it on a navmesh).
func path(from: Vector3, to: Vector3) -> PackedVector3Array:
	if kind == "nodes":
		var np := _node_path(from, to)
		if np.size() > 1 or not map_rid.is_valid():
			return np
	if map_rid.is_valid():
		var p := NavigationServer3D.map_get_path(map_rid, from, to, true)
		if not p.is_empty():
			# off the mesh (closer to a wall or a ramp's side than the bake's radius): the nearest mesh point can lie
			# across a thin wall or up a ramp's side face; then the way in is one the body can walk to
			if from.distance_to(p[0]) > 0.15 and not clear_line(from, p[0]):
				var e := _entry(from, to)
				if not e.is_empty():
					return e
				if links != null and absf(p[0].y - from.y) > 0.6:
					var esc: PackedVector3Array = links.escape(from, to)   # off the mesh on a ledge
					if not esc.is_empty():
						return esc
			return p
	return PackedVector3Array([to])


## A way onto the mesh from `from` (off it) that starts with a straight walk the body can make: the mesh points around
## it that clear_line reaches, the one with the shortest way on to `to`; empty when none.
func _entry(from: Vector3, to: Vector3) -> PackedVector3Array:
	var cands := []
	for r: float in [0.45, 0.8, 1.2, 1.7]:
		for k in 12:
			var a := k * TAU / 12.0
			var s := snap(from + Vector3(sin(a), 0, cos(a)) * r)
			if s.distance_to(from) > 2.2 or absf(s.y - from.y) > 0.6:
				continue
			cands.append([from.distance_to(s) + s.distance_to(to), s])
	cands.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var best := PackedVector3Array()
	var best_l := INF
	var tried := 0
	for c: Array in cands:
		if tried >= 4:
			break
		var s: Vector3 = c[1]
		if not clear_line(from, s):
			continue
		tried += 1
		var r := NavigationServer3D.map_get_path(map_rid, s, to, true)
		if r.is_empty():
			continue
		var l := from.distance_to(s) + length_of(r, s)
		if l < best_l:
			best_l = l
			best = PackedVector3Array([s])
			best.append_array(r)
	return best


## The player body's straight walk from `a` to `b` (feet): the floor under the line, sampled every LINE_STEP, never
## rises more than a step (PC.CLIMB) nor falls more than LINE_DROP between samples, and nothing stands across it just
## over the step (the wall ray's 30 units) or at the body's middle, at its centre or either side. What the pilot asks
## before cutting a corner (a ramp's side face, the lip between a ramp and a walkway beside it) and a route asks of
## its way onto the mesh.
func clear_line(a: Vector3, b: Vector3, width := LINE_WIDTH) -> bool:
	if level == null or not is_instance_valid(level) or not (level as Node3D).is_inside_tree():
		return true
	var space: PhysicsDirectSpaceState3D = (level as Node3D).get_world_3d().direct_space_state
	var flat := Vector2(b.x - a.x, b.z - a.z)
	var dist := flat.length()
	var fy := _line_floor(space, a, a.y + 0.05)
	if fy == INF:
		fy = a.y
	if dist < 0.05:
		return absf(b.y - fy) < PC.CLIMB + 0.1
	var dir := Vector3(flat.x / dist, 0, flat.y / dist)
	var side := Vector3(-dir.z, 0, dir.x) * width
	var n := maxi(ceili(dist / LINE_STEP), 1)
	# the wall rays follow the floor from sample to sample; along a level stretch those legs lie on one straight line,
	# so the stretch takes one ray per height and side instead of one per leg (the same answer for far fewer rays: a
	# bot's walk checks were a large share of its frame on big, detailed maps, Bloodpit)
	var run_from := Vector3(a.x, fy, a.z)   # the start of the level stretch not yet ray-checked
	var prev := run_from
	for i in range(1, n + 1):
		var q := a + dir * (dist * float(i) / n)
		var y := _line_floor(space, q, fy)
		if y == INF:
			return false   # a fall the route doesn't take
		var at := Vector3(q.x, y, q.z)
		if absf(y - run_from.y) > LEVEL_EPS:
			# the floor rises or falls here: the level stretch up to the last sample, then this leg on its own
			if not _walls_clear(space, run_from, prev, side) or not _walls_clear(space, prev, at, side):
				return false
			run_from = at
		fy = y
		prev = at
	if not _walls_clear(space, run_from, prev, side):
		return false
	return absf(fy - b.y) < 0.6


## clear_line's wall rays along one straight leg `from` -> `to` (feet): just over the step and at the body's middle, at
## its centre and either side (`side` off it). True when none hits; a leg of no length is clear.
var wall_rays := 0                     # tests: the wall rays cast so far


func _walls_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, side: Vector3) -> bool:
	if from.is_equal_approx(to):
		return true
	for h: float in [PC.WALL_RAY + 0.005, 0.62]:
		for k: float in [0.0, -1.0, 1.0]:
			var o := side * k + Vector3(0, h, 0)
			wall_rays += 1
			if not space.intersect_ray(PhysicsRayQueryParameters3D.create(from + o, to + o, 1)).is_empty():
				return false
	return true


## The floor a body standing at height `fy` meets at `q`'s spot: the highest surface from a step over `fy` down to
## LINE_DROP under it (INF none: a riser over the step stops the ray at its top, which clear_line's wall rays catch).
static func _line_floor(space: PhysicsDirectSpaceState3D, q: Vector3, fy: float) -> float:
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(q.x, fy + PC.CLIMB, q.z), Vector3(q.x, fy - LINE_DROP, q.z), 1))
	return (hit["position"] as Vector3).y if not hit.is_empty() else INF


func _node_path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var a := _node_near(from)
	var b := _node_near(to, true)
	var out := PackedVector3Array()
	if a >= 0 and a == b:
		if absf(to.y - from.y) > 1.0:
			return PackedVector3Array([to])   # a climb the node can't tell: the navmesh
		if clear_line(from, to):
			return PackedVector3Array([to, to])   # the same node: straight there (two points: a route, not a failure)
		# The straight line from beside the dais stepped off its edge onto the landing below, the route from there
		# came back up round the side, and the carrier paced for a minute; the navmesh's way when the straight line
		# isn't a walk the body makes
		return PackedVector3Array([to])
	if a >= 0 and b >= 0 and int(graph.areas[a]) == int(graph.areas[b]):
		out = graph.astar.get_point_path(a, b)
		# the first node may lie behind: start at the second when it is nearer the start than the first is, and at
		# about the start's height (Bloodpit: a bot at a shut door, just past the node outside it, with the next node
		# up a ramp inside; skipping to that one failed the height check below and the route fell back on a navmesh
		# that doesn't climb in: "no way" and another goal at every door)
		if out.size() >= 2 and from.distance_to(out[1]) < out[0].distance_to(out[1]) and absf(out[1].y - from.y) <= 1.0:
			out.remove_at(0)
	if out.is_empty() or absf(out[out.size() - 1].y - to.y) > 1.0 or absf(out[0].y - from.y) > 1.0:
		return PackedVector3Array([to])   # no node route (or one that joins or leaves at another height): the navmesh
	out.append(to)
	return out


## The node to join or leave the graph at (`leave`: walking from the node to `p`): the closest one the body walks
## straight to from `p` (clear_line)
## by 3D distance with height weighed three times, so a node on a balcony overhead isn't taken for the floor's (the
## creatures' 0x1A91F pick is 2D first); the game's own pick when none is in sight.
func _node_near(p: Vector3, leave := false) -> int:
	var best := -1
	var cand := []
	for i in graph.positions.size():
		var q: Vector3 = graph.positions[i]
		var s := Vector2(q.x - p.x, q.z - p.z).length() + 3.0 * absf(q.y - p.y)
		if s < 14.0:
			cand.append([s, i])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for c: Array in cand.slice(0, 12):
		var q: Vector3 = graph.positions[c[1]]
		# a walk the body makes (a waist-high ray passes over a ramp's side lip the feet can't climb)
		if (clear_line(q, p) if leave else clear_line(p, q)):
			best = c[1]
			break
	if best < 0:
		best = graph.nearest(p)
	if best < 0:
		best = graph.astar.get_closest_point(p)
	return best


## A walkable spot (a random node, or a random point on the navmesh); `from` itself when there is none.
func random_point(rng: RandomNumberGenerator, from := Vector3.ZERO) -> Vector3:
	match kind:
		"nodes":
			return graph.positions[rng.randi_range(0, graph.size() - 1)]
		"navmesh":
			# a random polygon's random point, by `rng` (the server's own pick isn't seeded: tests and the harness
			# want the same bots to do the same thing)
			var n := navmesh.get_polygon_count()
			var poly := navmesh.get_polygon(rng.randi_range(0, n - 1))
			var v := navmesh.get_vertices()
			var a: Vector3 = v[poly[0]]
			var k := rng.randi_range(1, maxi(poly.size() - 2, 1))
			var b: Vector3 = v[poly[k]]
			var c: Vector3 = v[poly[mini(k + 1, poly.size() - 1)]]
			var r1 := rng.randf()
			var r2 := rng.randf()
			if r1 + r2 > 1.0:
				r1 = 1.0 - r1
				r2 = 1.0 - r2
			return a + (b - a) * r1 + (c - a) * r2
	return from


## The length of a route in metres (the goal weights' distance term).
static func length_of(p: PackedVector3Array, from: Vector3) -> float:
	var d := 0.0
	var at := from
	for q: Vector3 in p:
		d += at.distance_to(q)
		at = q
	return d


## A walkable spot to put a body back on when it is lost inside a solid or hangs in the air (bot_body.gd unstick):
## the navmesh's closest point, or the closest path node, at least `min_m` from `p` horizontally if one is that close
## (`p` itself inside a solid can sit right over the walk mesh); INF none.
func refuge(p: Vector3, min_m := 0.0) -> Vector3:
	var cands := []
	if map_rid.is_valid():
		var q := NavigationServer3D.map_get_closest_point(map_rid, p)
		if q.is_finite():
			cands.append(q)
	if graph != null:
		var by := []
		for q: Vector3 in graph.positions:
			by.append([Vector2(q.x - p.x, q.z - p.z).length() + 3.0 * absf(q.y - p.y), q])
		by.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		for e: Array in by.slice(0, 6):
			cands.append(e[1])
	for q: Vector3 in cands:
		if Vector2(q.x - p.x, q.z - p.z).length() >= min_m:
			return q
	return Vector3.INF


## Where a swimmer climbs out (bot_body.gd Pilot): the floors within `radius` m that a body floating at the surface
## climbs onto (over the float depth, up to water.gd climb_top), with headroom over them; the one with the cheapest
## swim there (a line blocked at the swimmer's waist or chest costs more) plus the walk on to `goal`. `avoid`: spots
## tried already (within 1 m of one is skipped). INF: none (no water, none near).
func swim_exit(at: Vector3, goal := Vector3.INF, avoid: Array = [], radius := 12.0) -> Vector3:
	if Water.level == Water.NONE or level == null or not is_instance_valid(level) or not (level as Node3D).is_inside_tree():
		return Vector3.INF
	var space: PhysicsDirectSpaceState3D = (level as Node3D).get_world_3d().direct_space_state
	var fy := Water.float_feet(Water.level)
	var top := Water.climb_top(Water.level) - 0.03
	var cands := []
	var step := 0.5
	var n := int(radius / step)
	for ix in range(-n, n + 1):
		for iz in range(-n, n + 1):
			var x := at.x + ix * step
			var z := at.z + iz * step
			if Vector2(x - at.x, z - at.z).length() > radius:
				continue
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, top + 0.05, z), Vector3(x, fy, z), 1))
			if hit.is_empty() or (hit["normal"] as Vector3).y < 0.7:
				continue
			var f: Vector3 = hit["position"]
			if f.y <= fy + 0.02:
				continue
			# headroom (a ray from inside a solid meets the far side of its top face: no room)
			if not space.intersect_ray(PhysicsRayQueryParameters3D.create(f + Vector3(0, 0.05, 0), f + Vector3(0, PC.HEIGHT, 0), 1)).is_empty():
				continue
			var skip := false
			for a: Vector3 in avoid:
				if Vector2(a.x - f.x, a.z - f.z).length() < 1.0:
					skip = true
					break
			if not skip:
				cands.append([Vector2(f.x - at.x, f.z - at.z).length(), f])
	if cands.is_empty():
		return Vector3.INF
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var best := Vector3.INF
	var best_c := INF
	for c: Array in cands.slice(0, 10):
		var f: Vector3 = c[1]
		var cost: float = c[0]
		var flat := Vector3(f.x - at.x, 0, f.z - at.z)
		var short := flat.normalized() * maxf(flat.length() - 0.5, 0.0)
		for h: float in [0.35, 0.7]:
			var o := Vector3(at.x, fy + h, at.z)
			if short.length() > 0.05 and not space.intersect_ray(PhysicsRayQueryParameters3D.create(o, o + short, 1)).is_empty():
				cost += 15.0   # a pillar or a wall between: swum round only if nothing better
				break
		if goal != Vector3.INF and goal.is_finite():
			var r := path(f, goal)
			cost += 0.5 * length_of(r, f) if not r.is_empty() else 30.0
		if cost < best_c:
			best_c = cost
			best = f
	return best


## The closest walkable point to `p` (navmesh), else `p`.
func snap(p: Vector3) -> Vector3:
	if map_rid.is_valid():
		return NavigationServer3D.map_get_closest_point(map_rid, p)
	return p


## Only the polygons joined (by shared corners) to a polygon under one of `seeds` (a point over a floor, up to 1.6 m);
## all of `nm` when there are no seeds or none lands. A brush map (the modkit's) bakes walkable islands nobody can
## reach: the roofs of its rooms and the insides of solids standing on a floor (a ramp, a platform); the original
## levels' one-sided meshes have few. Islands make wander goals and snaps nobody can walk to.
static func prune(nm: NavigationMesh, seed_list: Array) -> NavigationMesh:
	var n := nm.get_polygon_count()
	if seed_list.is_empty() or n == 0:
		return nm
	var verts := nm.get_vertices()
	var parent := PackedInt32Array()
	parent.resize(n)
	for i in n:
		parent[i] = i
	var find := func(i: int) -> int:
		while parent[i] != i:
			parent[i] = parent[parent[i]]
			i = parent[i]
		return i
	var first := {}
	for i in n:
		for vi: int in nm.get_polygon(i):
			var k := verts[vi].snapped(Vector3(0.01, 0.01, 0.01))
			if first.has(k):
				var a: int = find.call(i)
				var b: int = find.call(int(first[k]))
				if a != b:
					parent[a] = b
			else:
				first[k] = i
	var keep := {}
	for s: Vector3 in seed_list:
		var best := -1
		var best_d := INF
		for i in n:
			var poly := nm.get_polygon(i)
			var y := 0.0
			for vi: int in poly:
				y += verts[vi].y
			y /= float(poly.size())
			var dy := s.y - y
			if dy < -0.5 or dy > 1.6:
				continue
			var d := absf(dy) if _inside_xz(verts, poly, s) else 2.0 + _centre_xz(verts, poly).distance_to(Vector2(s.x, s.z))
			if d < best_d:
				best_d = d
				best = i
		if best >= 0 and best_d < 4.0:
			keep[find.call(best)] = true
	if keep.is_empty():
		return nm
	var out: NavigationMesh = nm.duplicate()
	out.clear_polygons()
	var remap_ids := {}
	var nv := PackedVector3Array()
	var polys := []
	for i in n:
		if not keep.has(find.call(i)):
			continue
		var poly := PackedInt32Array()
		for vi: int in nm.get_polygon(i):
			if not remap_ids.has(vi):
				remap_ids[vi] = nv.size()
				nv.append(verts[vi])
			poly.append(int(remap_ids[vi]))
		polys.append(poly)
	out.vertices = nv
	for poly: PackedInt32Array in polys:
		out.add_polygon(poly)
	return out


static func _inside_xz(verts: PackedVector3Array, poly: PackedInt32Array, p: Vector3) -> bool:
	var sgn := 0.0
	for k in poly.size():
		var a := verts[poly[k]]
		var b := verts[poly[(k + 1) % poly.size()]]
		var c := (b.x - a.x) * (p.z - a.z) - (b.z - a.z) * (p.x - a.x)
		if absf(c) < 1e-6:
			continue
		if sgn == 0.0:
			sgn = signf(c)
		elif signf(c) != sgn:
			return false
	return true


static func _centre_xz(verts: PackedVector3Array, poly: PackedInt32Array) -> Vector2:
	var c := Vector2.ZERO
	for vi: int in poly:
		c += Vector2(verts[vi].x, verts[vi].z)
	return c / float(maxi(poly.size(), 1))


## Where players come into the level (its start, team start and respawn markers) and, on a NODES level, the nodes:
## the seeds prune() keeps the walkable mesh round.
func seeds() -> Array:
	var out := []
	for mk: Dictionary in level.get("markers") if level.get("markers") is Array else []:
		if str(mk.get("kind", "")) in ["start", "bstart", "rstart", "restart"]:
			out.append(mk["pos"])
	if graph != null:
		for q: Vector3 in graph.positions:
			out.append(q)
	out.append_array(load("res://scripts/bot_links.gd").seed_points(level))   # floors reached only by a lift or a teleport
	return out
