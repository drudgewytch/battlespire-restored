extends RefCounted
## Physics for a loaded level.
##
## build(level_root, objects) adds collision for every solid object in the level JSON:
##   - static solids: one StaticBody3D ("collision") holding a CollisionShape3D per placement
##   - doors: an AnimatableBody3D parented under the door's mesh, so moving the mesh moves the door.
## Shapes are trimeshes built once per mesh and shared between placements. Level faces are one-sided,
## so back-face collision is on (otherwise you could walk out through a wall from behind).

const Vehicles := preload("res://scripts/vehicles.gd")
const MOVER := 261
const ROTATOR := 0x200

static var _hazards: Variant = null


## The floor textures that burn the player (code: GAME.EXE's seven names packed at 0x418C2, compared with the floor
## plane's 32-bit texture code by 0x41817), as {code: true}.
static func mp_only(rec: Dictionary) -> bool:
	var m: Variant = rec.get("machine")
	return m is Dictionary and m.get("mode") == 1


## The level being loaded is a network game's (level_viewer.gd sets it before every load).
static var network := false


## code (STRU 122: objects 0x246EC / 0x2471B, flats 0x25483 / 0x254B9, markers 0x25A87 / 0x25AB6): value 1 is removed
## at load in single player, value 0 in network play (net_rules.gd stru122_removed, the same rule).
static func removed_here(rec: Dictionary) -> bool:
	var m: Variant = rec.get("machine")
	if not (m is Dictionary) or m.get("mode") == null:
		return false
	return int(m["mode"]) == (0 if network else 1)


static func hazard_codes() -> Dictionary:
	if _hazards == null:
		var h := {}
		var j: Variant = Data.read_json(Data.levels_dir().path_join("floor_hazards.json"))
		if j is Dictionary:
			for c: Variant in j.get("codes", []):
				h[int(c)] = true
		_hazards = h
	return _hazards


## The 32-bit texture code of a level material ("tex_<code>", bsre.export_level), or -1.
static func material_code(mat: Material) -> int:
	if mat == null or not String(mat.resource_name).begins_with("tex_"):
		return -1
	var s := String(mat.resource_name).substr(4)
	return int(s) if s.is_valid_int() else -1


## The floor textures the level-flow rules test (code: play 2's exit 0x2661F / 0x3E78E, play 3's 0x3E96A; names read
## from the player's own GAME.EXE by bsre.flow into build/levels/level_flow.json), as {code: true}; empty without it.
static var _flow: Variant = null


static func flow_codes() -> Dictionary:
	if _flow == null:
		var h := {}
		var j: Variant = Data.read_json(Data.levels_dir().path_join("level_flow.json"))
		if j is Dictionary:
			for k: Variant in (j.get("exit_textures", {}) as Dictionary):
				h[int(j["exit_textures"][k].get("code", -1))] = true
		_flow = h
	return _flow


## A texture whose faces get their own collision shape: a burning floor or a level-flow exit floor.
static func _special(code: int) -> bool:
	return hazard_codes().has(code) or flow_codes().has(code)


## Collision shapes for a mesh: [[shape, code]...]: the ordinary faces first (code -1), then one shape per special
## texture present (hazard or level-flow floor), so a floor contact or ray can tell which texture it hit. A mesh with
## no special surface keeps the single trimesh it always had.
static func _shapes(mesh: Mesh) -> Array:
	var split := false
	for k in mesh.get_surface_count():
		split = split or _special(material_code(mesh.surface_get_material(k)))
	if not split:
		var whole := mesh.create_trimesh_shape()
		return [[whole, -1]] if whole else []
	var faces := {}   # code (-1 = ordinary) -> PackedVector3Array
	for k in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(k)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: Variant = arrays[Mesh.ARRAY_INDEX]
		var c := material_code(mesh.surface_get_material(k))
		var side := c if _special(c) else -1
		var out: PackedVector3Array = faces.get(side, PackedVector3Array())
		if idx is PackedInt32Array and not (idx as PackedInt32Array).is_empty():
			for i: int in idx:
				out.append(verts[i])
		else:
			out.append_array(verts)
		faces[side] = out   # packed arrays are values: put the grown copy back
	var r := []
	var keys := faces.keys()
	keys.sort()   # -1 (ordinary) first
	for c: int in keys:
		var f: PackedVector3Array = faces[c]
		if f.size() >= 3:
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(f)
			r.append([shape, c])
	return r


## True if a ray or contact hit `shape_index` of `collider` on a hazard surface.
static func is_hazard(collider: Object, shape_index: int) -> bool:
	if not (collider is CollisionObject3D):
		return false
	var co := collider as CollisionObject3D
	var owner_id := co.shape_find_owner(shape_index)
	var cs: Object = co.shape_owner_get_owner(owner_id) if owner_id >= 0 else null
	return cs != null and cs.has_meta("hazard")


## The texture code of the face a ray or contact hit, when it is one of the special textures (hazard or level-flow
## floor); -1 for any other face.
static func tex_code(collider: Object, shape_index: int) -> int:
	if not (collider is CollisionObject3D):
		return -1
	var co := collider as CollisionObject3D
	var owner_id := co.shape_find_owner(shape_index)
	var cs: Object = co.shape_owner_get_owner(owner_id) if owner_id >= 0 else null
	return int(cs.get_meta("tex_code", -1)) if cs != null else -1


static func build(level_root: Node3D, objects: Array) -> Dictionary:
	var by_node := {}
	for o: Dictionary in objects:
		by_node[o["node"]] = o
	var static_body := StaticBody3D.new()
	static_body.name = "collision"
	level_root.add_child(static_body)
	var shapes := {}
	var doors := {}
	var bodies := {}   # object id -> its own body (objects with machinery)
	for mi: MeshInstance3D in level_root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var info: Dictionary = by_node.get(String(mi.name), {"kind": "static", "solid": true, "door": null})
		var machine: Variant = info.get("machine")
		if machine is Dictionary and removed_here(info):
			mi.visible = false   # code (STRU 122): 1 = multiplayer only, 0 = single player only
			continue
		if not info.get("solid", true):
			continue
		var pair: Variant = shapes.get(mi.mesh)
		if pair == null:
			pair = _shapes(mi.mesh)
			for e: Array in pair:
				(e[0] as ConcavePolygonShape3D).backface_collision = true
			shapes[mi.mesh] = pair
		if (pair as Array).is_empty():
			continue
		var css: Array[CollisionShape3D] = []
		for e: Array in pair:
			var c := CollisionShape3D.new()
			c.shape = e[0]
			var code := int(e[1])
			if code >= 0:
				c.set_meta("tex_code", code)   # the floor plane's texture code (code: [0x3DADEC] + 2)
				if hazard_codes().has(code):
					c.set_meta("hazard", true)   # a floor that burns the player (code 0x41817)
			css.append(c)
		if machine is Dictionary or info.has("contents") or info.has("world_item") or info.has("heal") or info.has("spell_heal") or info.has("talk") or info.has("plaque") or info.has("riddle") or info.has("book") or info.has("scroll") or info.has("potion") or info.has("interior") or Vehicles.kind_of(str(info.get("model", ""))) != "":
			if not (machine is Dictionary):
				machine = {"controllers": []}   # an item holder, talker or vehicle: its own body so it can be used
			# Objects with machinery get their own body tagged with their id, so use, step-on and touch know
			# what was hit. Movers and rotators get an AnimatableBody3D (carries riders as it moves).
			var moves := false
			for c: Dictionary in machine.get("controllers", []):
				moves = moves or int(c["type"]) in [MOVER, ROTATOR]
			var body: CollisionObject3D = AnimatableBody3D.new() if moves else StaticBody3D.new()
			body.name = "door_body" if moves else "machine_body"
			body.collision_mask = 2 | 4  # players and monsters: lets a mover test whether its next step hits one
			body.set_meta("object_id", int(info["id"]))
			for cs in css:
				body.add_child(cs)
			mi.add_child(body)
			bodies[int(info["id"])] = body
			if info.get("kind") == "door":
				doors[String(mi.name)] = body
		elif info.get("kind") == "door":
			var body := AnimatableBody3D.new()
			body.name = "door_body"
			body.collision_mask = 2 | 4  # players and monsters: lets a door test whether its next step hits one
			for cs in css:
				body.add_child(cs)
			mi.add_child(body)
			doors[String(mi.name)] = body
		else:
			for cs in css:
				cs.transform = _relative_transform(mi, level_root)
				cs.set_meta("node", String(mi.name))   # which object a floor contact is (the level-script hook)
				static_body.add_child(cs)
	return {"static": static_body, "doors": doors, "bodies": bodies}


## Transform of `node` expressed in `ancestor`'s space (works before the tree is ready).
static func _relative_transform(node: Node3D, ancestor: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != ancestor:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t
