extends Node
## Interior buildings (GAME.EXE, code unless marked).
##
## STRU 100 on an object names an interior .bs6; at level load every name not seen before is loaded into the
## same world in its own coordinates (0x234A8 -> 0x2387B), and loaded files can name further interiors (the
## export lists them in order as meta "interiors"). Each interior is its own group of objects: while the player
## is inside one, only that group is drawn and collided with (0x3DE51 walks the current door's group instead of
## the level's grid), so interiors may overlap the level and each other.
## STRU 101 flats fill one destination table (0x3B6B38), the level's first, then each interior's, later entries
## replacing earlier ones.
## Using a door that names a loaded interior (0x4D4B7): the player goes to the destination with y + 32 units
## (down, in XnGine's y), turned 180 degrees (+1024 of 2048 on the yaw; the port faces into the room instead,
## see arrival_yaw), and the door's record sets the view
## (0x11181): ambient = light x 256, far 1500, haze 444 if haze != 0 else 555, and the water level (record +0x16, water.gd).
## Using an object whose name starts with the main level's two letters (0x4D287 -> 0x26790): the player goes to
## the destination as it is (no drop, no turn), into the group the destination flat was loaded with (the level,
## or an interior with its first door's view).
## Port: an interior's object and flat ids are moved up by ID_STEP per interior (by its place in the export's list)
## so they don't clash with the level's (the original moves each file's ids too, 0x234C0 / 0x2539A).
## each interior has its own creatures (build/monsters "interior_spawns", placed with the level's); only the
## current zone's creatures move and are drawn (apply_zone_to_creatures, code 0x450F8), run-time world items and
## the named talker flats ("coded_flats") follow the zone too, and play 5's temple door takes exactly six.

const LevelCollision := preload("res://scripts/level_collision.gd")
const ModLevel := preload("res://scripts/mod_level.gd")
const Water := preload("res://scripts/water.gd")
const CreatureSpecials := preload("res://scripts/creature_specials.gd")
const Settings := preload("res://scripts/settings.gd")
const ID_STEP := 100000
const DROP_M := 0.32             # code (0x4D525): y + 32.0 (XnGine y points down)
const INSIDE_FAR := 1500         # code (0x1118E): the view distance inside
const FOG_BACK := 512            # code (0x1120E): the haze starts 512 units before the far distance
## Most exits put the player 40-115 units over the ground outside, and the code drops them from there. The port sets
## them on ground this near, unless it is under water (Settings.original_exit_drop keeps the drop).
const EXIT_REACH := 1.3
const START_INDICES := [0, 666]  # code (0x248FF): the player's start, not a table entry
const KEY_ITEM := 38             # code (0x4D456): play number 5's "mtempd" needs exactly six of item 38, consumed
const KEY_COUNT := 6

signal zone_changed(zone: String)

var level_root: Node3D
var main_name := ""
var meta: Dictionary = {}
var collision: Dictionary = {}
var lighting: Node = null
var monsters_root: Node3D = null
var machinery: Node = null    # level_machinery.gd (EXIT_GATES)
## Play 6's keep is left onto destination 221, between its door and the drawbridge (object 87); raised, the player
## stands in a 0.36 m gap with the bridge's switch (86) out of reach. Leaving that way lowers it, as the switch would.
## Level -> destination -> [switch, bridge].
const EXIT_GATES := {"L6": {221: [86, 87]}}
var world_items: Node = null   # world_items.gd: run-time holders belong to a zone (set_zone)
var coded: Array = []          # coded_flat.gd nodes: in the group "coded_flats" while they count (apply_coded)
var zones := {}        # interior name -> {root: Node3D, offset: int}
var main_nodes: Array = []   # the level's own geometry and collision
var doors := {}        # object id -> {kind: "enter" / "exit", zone (its own; "" = the level), target, dest, record, model}
var table := {}        # destination index -> {pos: Vector3, zone: String}
var zone := ""         # where the player is: "" the level, else an interior's name
var zone_record: Variant = null   # the door record that set the view inside (saved games)
var play := 1
var _first_record := {}   # interior -> the record of the first door naming it (the view when arriving by an exit)


func setup(root: Node3D, level_name: String, level_meta: Dictionary, coll: Dictionary, light: Node = null) -> void:
	level_root = root
	main_name = level_name.to_upper()
	meta = level_meta
	collision = coll
	lighting = light
	for key: String in ["objects", "flats", "lights"]:
		if not (meta.get(key) is Array):
			meta[key] = []
	if not (meta.get("materials") is Dictionary):
		meta["materials"] = {}
	for ch: Node in root.get_children():
		if ch is Node3D:
			main_nodes.append(ch)


## Load the exported interiors (meta "interiors": [{name, door}], in the original's order) from `dir` (default: the
## converted levels; a modkit map's own interiors lie in its folder, R11-28, and get its textures and models).
func load_files(list: Array, dir := "") -> void:
	var from := dir if dir != "" else Data.levels_dir()
	for i in list.size():
		var z: Dictionary = list[i]
		var nm := str(z.get("name", "")).to_upper()
		var root := Data.load_glb(from.path_join(nm + ".glb"))
		var m: Variant = Data.read_json(from.path_join(nm + ".json"))
		if root == null or not (m is Dictionary):
			if root != null:
				root.free()
			continue
		if int(m.get("modkit", 0)) > 0:
			ModLevel.prepare(root, m)
		for l: Node in root.find_children("*", "Light3D", true, false):
			l.free()   # the sidecar's lights are used instead, as for the level
		add_zone(nm, root, m, ID_STEP * (i + 1))


## The last level's building has two like globes beside the beam, and the level's data gives a switch to only one
## (DAGLOBE 22; 23 has no record at all). The other does the same here. Settings.original_last_room: as the data.
const PAIRED_SWITCHES := {"INDAGON": {23: 22}}


func _pair_switches(nm: String, objs: Array, off: int) -> void:
	var pairs: Dictionary = {} if Settings.original_last_room() else PAIRED_SWITCHES.get(nm, {})
	for o: Dictionary in objs:
		var twin := int(pairs.get(int(o["id"]) - off, -1)) + off
		for t: Dictionary in objs:
			if pairs.has(int(o["id"]) - off) and int(t["id"]) == twin and o.get("machine") == null and t.get("machine") is Dictionary:
				o["machine"] = (t["machine"] as Dictionary).duplicate(true)
				o["kind"] = t["kind"]


## Add one interior: its scene (nodes named "obj<id>_<MODEL>") and its level JSON. `off`: its id offset, by its
## place in meta "interiors" (the export moves the interior's spawn ids the same way, bsre.monsters ID_STEP); -1 =
## the next free one.
func add_zone(nm: String, root: Node3D, m: Dictionary, off := -1) -> void:
	if off < 0:
		off = ID_STEP * (zones.size() + 1)
	root.name = "interior_" + nm
	root.set_meta("zone", nm)   # level_lighting: which zone a mesh belongs to (modern flame lights)
	var objs := []
	for o0: Dictionary in m.get("objects", []):
		var o: Dictionary = o0.duplicate(true)
		var old := str(o.get("node", ""))
		o["id"] = int(o["id"]) + off
		o["node"] = "obj%d_%s" % [int(o["id"]), str(o.get("model", "")).to_upper()]
		var n := root.find_child(old, true, false)
		if n:
			n.name = o["node"]
		_shift_links(o, off)
		o["zone"] = nm
		objs.append(o)
	_pair_switches(nm, objs, off)
	var flats := []
	for f0: Dictionary in m.get("flats", []):
		var f: Dictionary = f0.duplicate(true)
		f["id"] = int(f["id"]) + off
		_shift_links(f, off)
		f["zone"] = nm
		flats.append(f)
	level_root.add_child(root)
	var built: Dictionary = LevelCollision.build(root, objs)
	if collision.get("bodies") is Dictionary:
		collision["bodies"].merge(built["bodies"])
	if collision.get("doors") is Dictionary:
		collision["doors"].merge(built["doors"])
	meta["objects"].append_array(objs)
	meta["flats"].append_array(flats)
	for l0: Dictionary in m.get("lights", []):   # positions are already in the shared space
		var l: Dictionary = l0.duplicate()
		l["zone"] = nm   # lit only while inside (code: lights belong to the interior's group)
		meta["lights"].append(l)
	meta["materials"].merge(m.get("materials", {}))
	zones[nm] = {"root": root, "offset": off}


static func _shift_links(o: Dictionary, off: int) -> void:
	var mach: Variant = o.get("machine")
	if mach is Dictionary and mach.get("links") is Array:
		var links := []
		for t: Variant in mach["links"]:
			links.append(int(t) + off)
		mach["links"] = links


## After every interior is added: the destination table, the doors, and the view from outside.
func finish(play_number: int) -> void:
	play = play_number
	for f: Dictionary in meta["flats"]:
		if f.get("destination") == null or f.get("pos") == null or int(f["destination"]) in START_INDICES:
			continue
		var p: Array = f["pos"]
		table[int(f["destination"])] = {"pos": Vector3(p[0], p[1], p[2]), "zone": str(f.get("zone", ""))}
	for o: Dictionary in meta["objects"]:
		var rec: Variant = o.get("interior")
		if not (rec is Dictionary):
			continue
		var nm := str(rec.get("name", ""))
		var file := nm if "." in nm else nm + ".bs6"   # code (0x238C3)
		var target := file.get_basename().to_upper()
		var d := {"zone": str(o.get("zone", "")), "record": rec, "dest": int(rec.get("dest", 0)),
			"model": str(o.get("model", "")), "target": ""}
		if nm != "" and not nm.begins_with(".") and zones.has(target):
			d["kind"] = "enter"
			d["target"] = target
			if not _first_record.has(target):
				_first_record[target] = rec
		elif nm.length() >= 2 and nm.to_upper().begins_with(main_name.substr(0, 2)):
			d["kind"] = "exit"   # code (0x26790): the first two letters name the main level
		else:
			continue   # an empty name, or nothing loaded: inert (assumed; the original reads past its table)
		var mi := level_root.find_child(str(o.get("node", "")), true, false) as MeshInstance3D
		if mi and mi.mesh:
			d["at"] = LevelCollision._relative_transform(mi, level_root) * mi.mesh.get_aabb().get_center()
		doors[int(o["id"])] = d
		var body: Variant = collision.get("bodies", {}).get(int(o["id"]))
		if body is Node:
			(body as Node).set_meta("interiors", self)
	_mend_shared_destinations()
	enter_zone("", null)


## The meant spot is the interior's own destination that no door names, nearest its way out (play 6: 212, 0.75 m inside
## the gate; the only such case in the campaign). Kept as "mended_dest"; ENTRY POINT = Original uses the data's.
func _mend_shared_destinations() -> void:
	var named := {}
	for id: int in doors:
		named[int(doors[id]["dest"])] = true
	for id: int in doors:
		var d: Dictionary = doors[id]
		if d["kind"] != "enter":
			continue
		var way_out: Variant = null
		for id2: int in doors:
			var o: Dictionary = doors[id2]
			if o["kind"] == "exit" and o["zone"] == d["target"] and int(o["dest"]) == int(d["dest"]) and o.has("at"):
				way_out = o["at"]
		if way_out == null:
			continue
		var best := -1
		for k: int in table:
			if named.has(k) or str(table[k]["zone"]) != str(d["target"]):
				continue
			var at: Vector3 = table[k]["pos"]
			if best < 0 or at.distance_to(way_out) < (table[best]["pos"] as Vector3).distance_to(way_out):
				best = k
		if best >= 0:
			d["mended_dest"] = best


## A use of object `id` by `by` (a player). True if it took the player somewhere (or refused, for the keys).
func use(id: int, by: Node) -> bool:
	var d: Dictionary = doors.get(id, {})
	if d.is_empty() or by == null:
		return false
	var t: Dictionary = table.get(int(d["dest"]), {})
	if d.has("mended_dest") and not Settings.original_entry_point():
		t = table[int(d["mended_dest"])]
	if d["kind"] == "enter":
		if play == 5 and str(d["model"]).to_lower().begins_with("mtempd") and not _take_keys(id, by):
			return true   # code: refused with the message line
		if t.is_empty():
			return false
		enter_zone(d["target"], d["record"])
		_move(by, t["pos"] - Vector3(0, DROP_M, 0))
		by.set("yaw", arrival_yaw(d["target"], t["pos"], float(by.get("yaw"))))
	else:
		if t.is_empty():
			return false
		var z: String = t["zone"]
		enter_zone(z, _first_record.get(z) if z != "" else null)
		_move(by, t["pos"], 0.0 if z != "" or Settings.original_exit_drop() else EXIT_REACH)
		var gate: Array = (EXIT_GATES.get(main_name, {}) as Dictionary).get(int(d["dest"]), [])
		if not gate.is_empty() and machinery != null and not Settings.original_keep_gate() \
				and not machinery.at_far_end(int(gate[1])) and not machinery.is_running(int(gate[1])):
			machinery.trigger(int(gate[0]), machinery.USE, by)
	return true


## `reach`: how far below the spot a floor is stepped down onto (0: the code's own probe).
static func _move(by: Node, pos: Vector3, reach := 0.0) -> void:
	if by.has_method("arrive_at"):
		by.arrive_at(pos, reach)   # code: the destination as it is, settled by the next move's floor probe
	else:
		by.spawn_at(pos)


## The facing on arriving inside. Code (0x4D53B): the player's yaw + 1024 (turned around). With the shipped data that
## leaves the player facing a wall or the inside of the door in most interiors (13 of L5's 19: the interiors are laid
## out as if the facing were kept), so the port (bug fix) faces away from the interior's nearest door instead, into the
## room. ENTRY FACING (Settings.original_entry_facing) restores the original rule.


func arrival_yaw(z: String, at: Vector3, yaw: float) -> float:
	if Settings.original_entry_facing():
		return yaw + PI
	var best: Variant = null
	for id: int in doors:
		var d: Dictionary = doors[id]
		if d["zone"] == z and d.has("at") and (best == null or Vector2(d["at"].x, d["at"].z).distance_to(Vector2(at.x, at.z))
				< Vector2(best.x, best.z).distance_to(Vector2(at.x, at.z))):
			best = d["at"]
	if best == null:
		return yaw + PI
	var away: Vector3 = at - best
	if Vector2(away.x, away.z).length() < 0.01:
		return yaw + PI
	return atan2(-away.x, -away.z)   # Godot yaw 0 faces -z


## code (0x4D42A): the player's item objects of type 38 are counted (0x228DD: one per object, any subtype); exactly six
## (`cmp 6 / jne` at 0x4D46B) are all taken (0x22782 + 0x21D54 x 6) and the door opens; any other count shows one
## message line (pointer 0xE82C1 -> 0x1D211; text from the player's GAME.EXE, build/levels/level_flow.json) and nothing
## else: no sound, nothing taken. `keys_taken` (door id -> count) remembers what a door took, for saved games.
var keys_taken := {}


func _take_keys(id: int, by: Node) -> bool:
	var inv: Variant = by.get("inventory")
	var keys := []
	if inv != null:
		for it: Dictionary in inv.items:
			if int(it.get("type", -1)) == KEY_ITEM:
				keys.append(it)
	if keys.size() != KEY_COUNT:
		var line := str(CreatureSpecials.flow().get("temple_message", ""))
		if line != "" and by.has_signal("message"):
			by.message.emit(line)
		return false
	for k: Dictionary in keys:
		inv.remove(k)
	keys_taken[id] = int(keys_taken.get(id, 0)) + KEY_COUNT
	return true


## Make `z` the current group ("" = the level): only it is drawn and collided with; `record` sets the view.
func enter_zone(z: String, record: Variant) -> void:
	_made_in = zone   # what was made under monsters_root until now (missiles, traps, effects) belongs to that zone
	zone = z
	zone_record = record
	# code (0x111E4 / 0x4D356): inside, the door record's water height (10000 = none); outside, the level's own
	Water.level = int(record.get("water", Water.NONE)) if record is Dictionary else Water.main_level
	for n: Node in main_nodes:
		_zone_on(n, z == "")
	for nm: String in zones:
		_zone_on(zones[nm]["root"], nm == z)
	if lighting:
		if record is Dictionary:
			lighting.set_zone(int(record.get("light", 0)) * 256, INSIDE_FAR, INSIDE_FAR - FOG_BACK,
				"444" if int(record.get("haze", 0)) != 0 else "555")
		else:
			lighting.restore_zone()
		lighting.set_light_zone(z)
		for mi: Node in lighting.flats:
			(mi as Node3D).visible = str(mi.get_meta("zone", "")) == z and not mi.get_meta("gone", false)   # a talker gone
	apply_zone_to_creatures()
	apply_coded()
	if world_items and world_items.has_method("set_zone"):
		world_items.set_zone(z)
	if net_shared != null:
		net_shared.zone_changed(z)   # SubmapChange 55 (0x6842B from 0x4D369)
	zone_changed.emit(z)


## The freeze rule (code 0x450F8 at 0x452AA-0x4534E): while the player is outside, creatures under a door aren't
## listed; while inside, only those under the current door. Each creature's `zone` is its group (monster.gd). Co-op
## will need "any player's group".
func apply_zone_to_creatures() -> void:
	if monsters_root == null:
		return
	# On a network host a creature also wakes for another player in its zone (drawn only in ours)
	var awake := {zone: true}
	if net_shared != null and net_shared.is_host():
		for z: String in net_shared.player_zones():
			awake[z] = true
	for m: Node in monsters_root.get_children():
		if m.has_method("set_frozen"):
			var mz := str(m.get("zone"))
			m.set_frozen(not awake.has(mz))
			if not m.frozen and mz != zone and m.visible:
				m.visible = false
				m.set_meta("zone_hid", true)
			elif m.has_meta("zone_hid") and (mz == zone or m.frozen):
				m.remove_meta("zone_hid")
				if mz == zone and not m.frozen:
					m.visible = float(m.get("_hidden_ms")) <= 0.0
		elif m is Node3D:
			# A creature's spell, trap or blood (made under monsters_root) waits with its zone too
			if not m.has_meta("zone"):
				m.set_meta("zone", _made_in)
			var on := str(m.get_meta("zone")) == zone
			if not on and m.process_mode != Node.PROCESS_MODE_DISABLED:
				m.set_meta("zone_visible", (m as Node3D).visible)
				m.process_mode = Node.PROCESS_MODE_DISABLED
				(m as Node3D).visible = false
			elif on and m.process_mode == Node.PROCESS_MODE_DISABLED and m.has_meta("zone_visible"):
				m.process_mode = Node.PROCESS_MODE_INHERIT
				(m as Node3D).visible = bool(m.get_meta("zone_visible"))
				m.remove_meta("zone_visible")
	_made_in = zone


var _made_in := ""   # the zone current before the last change (apply_zone_to_creatures tags new nodes with it)
var net_shared: Node = null   # a network game (SubmapChange 55, the freeze rule for every player)


## The named talker flats the player's attack checks (code 0x4553C -> 0x498C9; coded_flat.gd): the current zone's
## (bug fix), or every group's in original mode (the code's list has no group test).
func apply_coded() -> void:
	var all := Settings.original_coded_flats()
	for n: Node in coded:
		if not is_instance_valid(n):
			continue
		if all or str(n.get("zone")) == zone:
			n.add_to_group("coded_flats")
		else:
			n.remove_from_group("coded_flats")


## Saved games: the interior the player is in (player +0x298) and its view; restore re-enters it (0x2672D). also
## what the temple door took (keys_taken).
func snapshot() -> Dictionary:
	return {"zone": zone, "record": zone_record, "keys_taken": keys_taken.duplicate()}


func restore(d: Dictionary) -> void:
	keys_taken = {}
	var kt: Variant = d.get("keys_taken", {})
	if kt is Dictionary:
		for k: Variant in kt:
			keys_taken[int(k)] = int(kt[k])
	var z := str(d.get("zone", ""))
	if z != "" and not zones.has(z):
		z = ""
	enter_zone(z, d.get("record") if z != "" else null)


static func _zone_on(n: Node, on: bool) -> void:
	if n is Node3D:
		(n as Node3D).visible = on
	var shapes: Array = n.find_children("*", "CollisionShape3D", true, false)
	if n is CollisionShape3D:
		shapes.append(n)
	for cs: CollisionShape3D in shapes:
		if on:
			if cs.has_meta("zone_off"):
				cs.disabled = false
				cs.remove_meta("zone_off")
		elif not cs.disabled:
			cs.disabled = true      # shapes off for other reasons (a dispelled sigil) stay off
			cs.set_meta("zone_off", true)
