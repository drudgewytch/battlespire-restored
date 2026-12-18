extends RefCounted
## A level's NODES network (build/monsters/<LEVEL>.json "nodes", exported by bsre.nodes): positions in
## Godot metres, an area id, and directed links. Nearest-node search follows the game (code, 0x1A91F):
## nodes bucketed in 768-unit cells, the 3x3 cells around a point searched, score = 2D distance + 8 x |dy|.
## Paths: A* with a Euclidean heuristic, as the game's (code, 0x1AF80); Godot's AStar3D does the search.

const CELL := 7.68   # code: 768 units
const MonsterMath := preload("res://scripts/monster_math.gd")

var positions := PackedVector3Array()
var areas := PackedInt32Array()
var astar := AStar3D.new()
var grid := {}   # Vector2i cell -> Array of node indices


static func from_json(nodes: Array) -> RefCounted:
	var g: RefCounted = load("res://scripts/node_graph.gd").new()
	for i in nodes.size():
		var p: Array = nodes[i]["pos"]
		var v := Vector3(p[0], p[1], p[2])
		g.positions.append(v)
		g.areas.append(int(nodes[i]["area"]))
		g.astar.add_point(i, v)
		var c := Vector2i(floori(v.x / CELL), floori(v.z / CELL))
		if not g.grid.has(c):
			g.grid[c] = []
		g.grid[c].append(i)
	var neighbours := []
	neighbours.resize(nodes.size())
	for i in nodes.size():
		neighbours[i] = []
	for i in nodes.size():
		for l: Array in nodes[i]["links"]:
			var j := int(l[0])
			if j >= 0 and j < nodes.size() and j != i:
				if not g.astar.are_points_connected(i, j, false):
					g.astar.connect_points(i, j, false)
				neighbours[i].append(j)
				neighbours[j].append(i)
	g._flood_areas(neighbours)
	return g


## Area = connected part of the link graph, numbered by flood fill when the level loads (code, 0x1995D);
## the file's own area field isn't used.
func _flood_areas(neighbours: Array) -> void:
	areas.fill(-1)
	var next := 0
	for start in positions.size():
		if areas[start] != -1:
			continue
		var stack := [start]
		areas[start] = next
		while not stack.is_empty():
			var n: int = stack.pop_back()
			for j: int in neighbours[n]:
				if areas[j] == -1:
					areas[j] = next
					stack.append(j)
		next += 1


func size() -> int:
	return positions.size()


## The node the game would pick for a point, or -1 if none is in the 3x3 cells around it.
func nearest(p: Vector3) -> int:
	var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
	var best := -1
	var best_score := INF
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for i: int in grid.get(c + Vector2i(dx, dz), []):
				var n := positions[i]
				var score := float(MonsterMath.dist2d(p, n)) + 8.0 * absf(p.y - n.y) * 100.0
				if score < best_score:
					best_score = score
					best = i
	return best


## Modern, Settings.original_chase off: the nearest node (by the game's score) that `p` can see over the level
## (`space`, world layer), out of the VISIBLE_TRIES best; else the plain nearest. The game's nearest can sit behind a
## wall, in another area or at the end of a path that leads the wrong way round it.
const VISIBLE_TRIES := 6
const EYE := 0.5   # m over both points


func nearest_visible(p: Vector3, space: PhysicsDirectSpaceState3D, exclude: Array = []) -> int:
	var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
	var cand := []
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for i: int in grid.get(c + Vector2i(dx, dz), []):
				var n := positions[i]
				cand.append([float(MonsterMath.dist2d(p, n)) + 8.0 * absf(p.y - n.y) * 100.0, i])
	if cand.is_empty():
		return -1
	cand.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, EYE, 0), Vector3.ZERO, 1, exclude)
		for k in mini(cand.size(), VISIBLE_TRIES):
			q.to = positions[int(cand[k][1])] + Vector3(0, EYE, 0)
			if space.intersect_ray(q).is_empty():
				return int(cand[k][1])
	return int(cand[0][1])


## Node indices from a to b inclusive, or empty if there is no path.
func path(a: int, b: int) -> PackedInt64Array:
	if a < 0 or b < 0:
		return PackedInt64Array()
	return astar.get_id_path(a, b)
