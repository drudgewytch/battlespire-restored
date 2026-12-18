extends RefCounted
## Walking reachability of a floor spot: can the player walk from the level's path network to `spot` and back? Used by
## the death sack's out-of-reach fix (world_items.gd _reachable; complaints list: "if a key carrier dies out of reach,
## drop its loot at the nearest reachable floor point"). The original drops the sack where the creature stands
## (0x47A31) whatever the spot; the port moves it only when the spot can't be walked to and from.
##
## Two flood fills over a grid of CELL metres from the spot, each step probing the floor under the next cell
## (walkable slope, not a hazard) and the gap between the two cells at knee and chest height (no wall):
## - out (spot -> paths): a step may climb STEP_HEIGHT and drop DROP; a jump may cross JUMP_GAP of no floor onto a
##   floor no higher than the take-off
## - in (paths -> spot): the same moves walked the other way round.
## Both must reach a path node (within NODE_NEAR across, NODE_Y up or down) or walk out past RADIUS (a floor that
## big is no pocket); MAX_CELLS bounds the work the same way.

const PC := preload("res://scripts/player_constants.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")

const CELL := 0.5
const RADIUS := 18.0
const MAX_CELLS := 3000
const DROP := 4.0            # a drop the player survives from full health and walks on from (landing damage only)
const JUMP_GAP := 1.0        # metres of no floor a running jump crosses onto a floor no higher than the take-off
const NODE_NEAR := 1.0
const NODE_Y := 1.2
const MIN_NORMAL_Y := 0.64   # cos(50 degrees): PC.MAX_SLOPE_DEG
const WORLD_MASK := 1
const ESCAPED := Vector2i(2147483647, 2147483647)   # key in `seen`: a move reached the search radius


## True if the player can walk between `spot` (a floor point) and one of `nodes` both ways. `nodes`: positions
## (PackedVector3Array). A spot on a hazard floor, or with no floor under it, isn't reachable. `exclude`: RIDs the
## probes ignore (the dead creature's body, say).
static func reachable(space: PhysicsDirectSpaceState3D, spot: Vector3, nodes: PackedVector3Array, exclude: Array = []) -> bool:
	var f0: Variant = _floor(space, spot.x, spot.z, spot.y, exclude)
	if f0 == null:
		return false
	var near := {}
	for i in nodes.size():
		var n: Vector3 = nodes[i]
		if Vector2(n.x - spot.x, n.z - spot.z).length() <= RADIUS + NODE_NEAR:
			var k := Vector2i(floori(n.x / CELL), floori(n.z / CELL))
			if not near.has(k):
				near[k] = []
			near[k].append(n)
	return _flood(space, spot, float(f0), near, false, exclude) and _flood(space, spot, float(f0), near, true, exclude)


## Breadth-first over cells from the spot; `inward` walks the moves backwards (the player coming to the spot).
static func _flood(space: PhysicsDirectSpaceState3D, spot: Vector3, y0: float, near: Dictionary, inward: bool, exclude: Array) -> bool:
	var start := Vector2i(floori(spot.x / CELL), floori(spot.z / CELL))
	var seen := {start: y0}
	var queue: Array = [start]
	var head := 0
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	while head < queue.size():
		if queue.size() > MAX_CELLS:
			return true   # a wide open floor: not a pocket
		var c: Vector2i = queue[head]
		head += 1
		var cy: float = seen[c]
		if _near_node(c, cy, near) or seen.has(ESCAPED):
			return true
		for d: Vector2i in dirs:
			var n1: Vector2i = c + d
			var f1: Variant = _try(space, spot, c, cy, n1, 1, inward, seen, queue, exclude)
			if f1 == null or absf(float(f1) - cy) > PC.STEP_HEIGHT:
				_try(space, spot, c, cy, c + d * 2, 2, inward, seen, queue, exclude)   # a jump over the gap or dip
	return false


## One move from cell `c` (floor `cy`) to cell `n`, `hop` cells away (1 a step, 2 a jump); queues `n` when the
## player can make it (outward) or make it the other way (inward). Returns the floor height found at `n` or null.
static func _try(space: PhysicsDirectSpaceState3D, spot: Vector3, c: Vector2i, cy: float, n: Vector2i, hop: int, inward: bool, seen: Dictionary, queue: Array, exclude: Array) -> Variant:
	var centre := Vector2((n.x + 0.5) * CELL, (n.y + 0.5) * CELL)
	if centre.distance_to(Vector2(spot.x, spot.z)) > RADIUS:
		seen[ESCAPED] = true   # the walkable floor runs on past the search's edge: no pocket
		return null
	if seen.has(n):
		return seen[n]   # a cell already reached costs no new ray
	var fy: Variant = _floor(space, centre.x, centre.y, cy, exclude)
	if fy == null:
		return fy
	var climb: float = (float(fy) - cy) if not inward else (cy - float(fy))   # the player's own move
	var ok: bool = (climb <= PC.STEP_HEIGHT + 0.01) if hop == 1 else (climb <= 0.05)
	ok = ok and -climb <= DROP
	if ok and not _wall_between(space, c, cy, n, float(fy), exclude):
		seen[n] = float(fy)
		queue.append(n)
	return fy


static func _near_node(c: Vector2i, cy: float, near: Dictionary) -> bool:
	for dx in [-2, -1, 0, 1, 2]:
		for dz in [-2, -1, 0, 1, 2]:
			var k := Vector2i(c.x + dx, c.y + dz)
			for n: Vector3 in near.get(k, []):
				if Vector2(n.x - (c.x + 0.5) * CELL, n.z - (c.y + 0.5) * CELL).length() <= NODE_NEAR and absf(n.y - cy) <= NODE_Y:
					return true
	return false


## The walkable floor height under (x, z) near `ref_y` (from a step above it down to a drop below), or null:
## none, too steep, or a hazard (a burning floor isn't a place to stand).
static func _floor(space: PhysicsDirectSpaceState3D, x: float, z: float, ref_y: float, exclude: Array) -> Variant:
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, ref_y + PC.STEP_HEIGHT + 0.25, z), Vector3(x, ref_y - DROP - 0.1, z), WORLD_MASK, exclude)
	var h := space.intersect_ray(q)
	if h.is_empty() or (h["normal"] as Vector3).y < MIN_NORMAL_Y:
		return null
	if LevelCollision.is_hazard(h["collider"], int(h["shape"])):
		return null
	return (h["position"] as Vector3).y


## A wall between two cells: rays at knee and chest height over the higher floor.
static func _wall_between(space: PhysicsDirectSpaceState3D, a: Vector2i, ay: float, b: Vector2i, by: float, exclude: Array) -> bool:
	var top := maxf(ay, by)
	var pa := Vector2((a.x + 0.5) * CELL, (a.y + 0.5) * CELL)
	var pb := Vector2((b.x + 0.5) * CELL, (b.y + 0.5) * CELL)
	for up: float in [PC.STEP_HEIGHT + 0.1, 0.9]:
		var q := PhysicsRayQueryParameters3D.create(Vector3(pa.x, top + up, pa.y), Vector3(pb.x, top + up, pb.y), WORLD_MASK, exclude)
		if not space.intersect_ray(q).is_empty():
			return true
	return false
