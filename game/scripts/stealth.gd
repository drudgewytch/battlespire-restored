extends RefCounted
## Chameleon and Shadow (the design notes). GAME.EXE never reads either flag; in the port's modern mode a bearer is
## *cloaked* while its condition holds, exactly as Invisibility hides: not drawn for a viewer without Detect
## Invisibility, never a creature's target. Chameleon: a solid level surface close by. Shadow: darkness by the original
## light model (the same on every machine). Landing a blow or releasing a harmful spell reveals for REVEAL_MS. The
## original mode (Settings.original_spell_effects) never cloaks.
##
## State in the actor's stats record: "cloak" (the mask of F_SHADOW / F_CHAMELEON whose condition hides it now; 0 when
## not cloaked) and "cloak_reveal_ms" (ms left of the reveal). Each owner works its own out (a remote player's comes in
## its state word, a host creature's in its MonsterMove row).
##
## The rules are pure static functions so a headless balance simulation can call them without a scene: cloak_mask,
## is_dark, shade_of, seen_by. near_surface and update need a physics space and the level's lighting.

const LevelLighting := preload("res://scripts/level_lighting.gd")

const F_DETECT_INVISIBILITY := 0x10   # Spells.F_* (kept here so spells.gd can stay free of this script)
const F_SHADOW := 0x40
const F_CHAMELEON := 0x80
const MASK := F_SHADOW | F_CHAMELEON
const WORLD_LAYER := 1

const REACH := 32.0          # units from the body's edge to a surface
const RAYS := 8              # horizontal rays, every 45 degrees (world axes)
const WALL_NORMAL_Y := 0.7   # only near-vertical faces (|normal.y| under this) count
const DARK_SHADE := 8        # shade level (0-31) at or under this is dark (a total under 4608 of 16128)
const SPELL_BRIT := 40       # a spell in flight or a burst lights like the player's lantern ...
const SPELL_R := 256         # ... over 256 units (port design: the original model gives spells no light)
const REVEAL_MS := 3000.0
const CREATURE_EVERY := 4    # a creature with either flag updates every 4th physics frame


## The conditions that hide the bearer now. `flags`: its effect flags; `near`: a surface within reach; `shade`: the
## shade level at it (0-31); `reveal_ms`: ms left of a reveal; `original`: original mode.
static func cloak_mask(flags: int, near: bool, shade: int, reveal_ms: float, original: bool) -> int:
	if original or reveal_ms > 0.0:
		return 0
	var m := 0
	if flags & F_CHAMELEON and near:
		m |= F_CHAMELEON
	if flags & F_SHADOW and is_dark(shade):
		m |= F_SHADOW
	return m


static func is_dark(shade: int) -> bool:
	return shade <= DARK_SHADE


## The shade level (0-31) at `point` (units) from [[pos (units), radius, brit], ...] and the ambient, by the original
## light model (level_lighting.gd light_total).
static func shade_of(point: Vector3, lights: Array, ambient: int) -> int:
	return LevelLighting.shade_level(LevelLighting.light_total(point, lights, ambient))


## True when a viewer with effect flags `viewer_flags` sees the actor `st` as far as the cloak goes (Detect
## Invisibility sees through it). Invisibility is the callers' own test.
static func seen_by(st: Dictionary, viewer_flags: int) -> bool:
	return int(st.get("cloak", 0)) == 0 or viewer_flags & F_DETECT_INVISIBILITY != 0


static func cloaked(st: Dictionary) -> bool:
	return int(st.get("cloak", 0)) != 0


## No cloak, and no keys left in the record.
static func clear(st: Dictionary) -> void:
	st.erase("cloak")
	st.erase("cloak_reveal_ms")


## Landing a blow or releasing a harmful spell: no cloak for REVEAL_MS (only for a bearer).
static func reveal(st: Dictionary) -> void:
	if int(st.get("flags", 0)) & MASK:
		st["cloak_reveal_ms"] = REVEAL_MS
		st["cloak"] = 0


## Any of RAYS horizontal rays from `centre` (m) hits a near-vertical world face within the body's radius (m) + REACH
## units.
static func near_surface(space: PhysicsDirectSpaceState3D, centre: Vector3, radius: float, exclude: Array) -> bool:
	if space == null:
		return false
	var reach := radius + REACH / 100.0
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = WORLD_LAYER
	q.exclude = exclude
	q.from = centre
	for i in RAYS:
		var a := TAU * i / RAYS
		q.to = centre + Vector3(sin(a), 0.0, cos(a)) * reach
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and absf((hit["normal"] as Vector3).y) < WALL_NORMAL_Y:
			return true
	return false


## The lights for the Shadow test at `point` (units): the level's (lighting.stealth_lights: the zone's lights
## unflickered and the players' lanterns), the own lantern at `lantern_at` (units, null when off), and every spell in
## flight or burst in the tree.
static func lights_at(body: Node, point: Vector3, lighting: Node, lantern_at: Variant) -> Array:
	var out: Array = []
	if lighting != null and is_instance_valid(lighting) and lighting.has_method("stealth_lights"):
		out = lighting.stealth_lights(point, body)
	if lantern_at is Vector3:
		out.append([lantern_at, float(LevelLighting.PLAYER_R), LevelLighting.PLAYER_BRIT])
	if body != null and body.is_inside_tree():
		var tree := body.get_tree()
		for g: String in ["spell_projectile", "spell_impact"]:
			for n: Node in tree.get_nodes_in_group(g):
				if n is Node3D and (n as Node3D).is_inside_tree():
					var at: Vector3 = (n as Node3D).global_position * 100.0
					if at.distance_squared_to(point) < SPELL_R * SPELL_R:
						out.append([at, float(SPELL_R), SPELL_BRIT])
	return out


static func ambient_of(lighting: Node) -> int:
	if lighting != null and is_instance_valid(lighting) and lighting.has_method("stealth_ambient"):
		return int(lighting.stealth_ambient())
	return 0   # no level lighting (test rooms): dark


## One update for a body whose stats are `st`: counts the reveal down by `delta_ms` and works the cloak out (rays only
## for Chameleon, the light only for Shadow). `centre` (m) is the body's middle, `radius` (m) its width; `lantern_at`
## (units) the own lantern when lit, else null. `allowed` false (a waiting talker, an ally) never cloaks. Returns the
## mask, also stored in st["cloak"].
static func update(body: Node3D, st: Dictionary, delta_ms: float, centre: Vector3, radius: float, lighting: Node,
		lantern_at: Variant, original: bool, allowed := true) -> int:
	var f := int(st.get("flags", 0))
	if f & MASK == 0 and not st.has("cloak_reveal_ms"):
		clear(st)   # no bearer: the record carries no cloak keys at all (saves and round trips stay as they were)
		return 0
	var left := maxf(float(st.get("cloak_reveal_ms", 0.0)) - delta_ms, 0.0)
	if left > 0.0:
		st["cloak_reveal_ms"] = left
	else:
		st.erase("cloak_reveal_ms")
	if not allowed or original or left > 0.0 or f & MASK == 0:
		st["cloak"] = 0
		return 0
	var near := false
	if f & F_CHAMELEON and body != null and body.is_inside_tree():
		var ex: Array = [body.get_rid()] if body is CollisionObject3D else []
		near = near_surface(body.get_world_3d().direct_space_state, centre, radius, ex)
	var shade := 31
	if f & F_SHADOW:
		var p := centre * 100.0
		shade = shade_of(p, lights_at(body, p, lighting, lantern_at), ambient_of(lighting))
	var m := cloak_mask(f, near, shade, left, original)
	st["cloak"] = m
	return m
