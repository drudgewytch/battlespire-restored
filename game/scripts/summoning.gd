extends RefCounted
## Monster Summoning's creature (case 1 -> 0x2804A, spawn 0x47B33). Numbers are code unless marked assumed.
## - The type is rolled from the level's four-entry creature table (0xE80A1). GAME.EXE's spawn routine never reads the
##   rolled type and takes the first creature in the reserve container (0x16C2B0), which holds the level's hidden
##   creatures and returned summons, so it could pull a level's script-held creature into play.
## - The spot: a random candidate on a ring round the caster (128-512 units, assumed: 4 radii x 8 headings), rejected
##   with an actor within 42 units, a hazard floor (0x2D700) or no room for the body; then each candidate in turn; then
##   the caster's last four positions (sampled every 500 ms, assumed).
## - Inside an interior ([0x16C1AC], 0x47BDB; read as "on a moving object"): "This space is too crowded
##   for more monsters!"; nothing possible: "No monster
##   hears your summons...".
## - The creature: the caster's team, full health and spell points, AI state 9; it targets actors of another
##   team (0x48476); at now + duration it leaves the level with no death, sound or loot sack.
## - The deathmatch and flag maps have no creature table of their own in the port (their spawns are unused), so the
##   spell found nothing. UESP (Deathmatch levels 5-7, both flag maps) has it bring a Dremora, Fire Daedra, Frost
##   Daedra or Seducer there: play 4's row. Modern, in a network game: a level with no table uses NET_TABLE, and a
##   caster's earlier summon leaves when a new one comes (table_for, level_viewer.gd summon).
##   Settings.original_pvp_magic: neither.

const MonsterMath := preload("res://scripts/monster_math.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const RADII := [128, 256, 384, 512]     # assumed (0x1A554's ring)
const HEADINGS := 8                      # assumed
const CLEAR := 42                        # code: no actor this close to the spot
const BODY_RADIUS := 0.3                 # assumed: room for a creature's body
const BODY_HEIGHT := 1.0
const FLOOR_REACH := 1.0                 # assumed: the spot's floor within 1 m of the caster's feet
const CROWDED_MSG := "This space is too crowded for more monsters!"   # code (0xE8CB1)
const NONE_MSG := "No monster hears your summons..."                  # code (0xE8949)
const NET_TABLE := [2, 8, 9, 12]   # UESP (Dm5-7, Cf1, Cf2): Dremora, Fire Daedra, Frost Daedra, Seducer (play 4's row)


## The four-entry table the spell rolls from: the level's own, or in a network game (modern) NET_TABLE where the level
## has none.
static func table_for(level_table: Array, net_game: bool) -> Array:
	if level_table.size() >= 4 or not net_game or preload("res://scripts/settings.gd").original_pvp_magic():
		return level_table
	return NET_TABLE.duplicate()


## Modern, network games: one summon per caster; true when an earlier one should leave for a new one.
static func one_per_caster(net_game: bool) -> bool:
	return net_game and not preload("res://scripts/settings.gd").original_pvp_magic()


## Every ring candidate round `at` (metres), in order.
static func candidates(at: Vector3) -> Array:
	var out := []
	for r: int in RADII:
		for k in HEADINGS:
			var a := TAU * k / HEADINGS
			out.append(at + Vector3(sin(a), 0, cos(a)) * (r / 100.0))
	return out


## The floor point under a candidate when a creature fits there and no actor is within 42 units; else null.
static func usable(world: World3D, from: Vector3, at: Vector3, actors: Array, wall_check := true) -> Variant:
	var space := world.direct_space_state
	# a wall between the caster and the spot (assumed: the original's space check isn't decoded)
	var up := Vector3(0, 0.5, 0)
	if wall_check and not space.intersect_ray(PhysicsRayQueryParameters3D.create(from + up, at + up, 1)).is_empty():
		return null
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0, FLOOR_REACH, 0), at - Vector3(0, FLOOR_REACH, 0), 1))
	if hit.is_empty():
		return null
	if LevelCollision.is_hazard(hit["collider"], int(hit["shape"])):
		return null   # code (0x2D700, the space check 0x47B33 makes): never onto a floor that burns
	var feet: Vector3 = hit["position"]
	for a: Node in actors:
		if is_instance_valid(a) and a is Node3D and MonsterMath.dist3d((a as Node3D).global_position, feet) <= CLEAR:
			return null
	var shape := CylinderShape3D.new()
	shape.radius = BODY_RADIUS
	shape.height = BODY_HEIGHT
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), feet + Vector3(0, BODY_HEIGHT / 2.0 + 0.05, 0))
	q.collision_mask = 1
	if not space.intersect_shape(q, 1).is_empty():
		return null
	return feet


## Where the creature appears: a random ring candidate, then each in turn, then the last positions; null if none.
static func spot(caster: Node3D, actors: Array, rng: RandomNumberGenerator, recent: Array) -> Variant:
	var at := caster.global_position
	var cands := candidates(at)
	var first := rng.randi_range(0, cands.size() - 1)
	var order: Array = [cands[first]] + cands + recent
	for c: Vector3 in order:
		var s: Variant = usable(caster.get_world_3d(), at, c, actors)
		if s != null:
			return s
	return null


## code (0x47B33 at 0x47B4A-0x47F98): the spot as GAME.EXE picks it: the nodes of the player's area 128-512 units
## off (0x1A554, 3D approximation), one at random first, then each in turn, each refused with an actor within 42
## units (0x2B502) or a failed space check (0x2D700: here the floor, hazard and body room of `usable`; a node is a
## walkable spot, so no wall test); then the player's last positions. Used by the conversations' SUMMON and
## MONSTERRALLY (the spell still uses the ring above).
const NODE_NEAR := 128
const NODE_FAR := 512


static func node_spot(caster: Node3D, graph: RefCounted, actors: Array, rng: RandomNumberGenerator, recent: Array) -> Variant:
	var at := caster.global_position
	var cands := []
	if graph != null and graph.size() > 0:
		var own: int = graph.nearest(at)
		var area: int = graph.areas[own] if own >= 0 else -1
		for i in graph.size():
			if area >= 0 and graph.areas[i] != area:
				continue
			var d: float = MonsterMath.dist3d(at, graph.positions[i])
			if d >= NODE_NEAR and d <= NODE_FAR:
				cands.append(graph.positions[i])
	var order: Array = ([cands[rng.randi_range(0, cands.size() - 1)]] if not cands.is_empty() else []) + cands + recent
	for c: Vector3 in order:
		var s: Variant = usable(caster.get_world_3d(), at, c, actors, false)
		if s != null:
			return s
	return null
