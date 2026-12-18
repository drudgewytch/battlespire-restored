extends Node
## Items lying in a level and items held by containers and sacks. Level-owned, so
## any player can take from them (co-op ready). Every move goes through take/put so nothing is lost.
## Level objects with STRU 116 contents or a STRU 105 world item hold items; death sacks and dropped weapons
## are added at run time.
## World models (GAME.EXE): an item lying in the world is an item entity (kind 2) drawn
## by the object pass (0x3D919) with its template's world model (0x5222F: the per-type table 0x3FB1A4, loaded
## from template +0x33 at 0x5157F; the same models as the inventory, build/items/models), lit and hazed like
## any level object, at the entity's angles (zero for a new item: the entity is zero-filled, 0x21E34), no spin.
## A death sack is simply an item of template 16, "Sack" (0x47A55 -> 0x521AB), holding the creature's items;
## a STRU 105 world item is replaced at load by an item entity with the object's position and angles (0x26E47),
## so it shows its item's model even where the level gave the object another one.

const Items := preload("res://scripts/items.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const ItemModelView := preload("res://scripts/item_model_view.gd")
const SACK_TYPE := 16          # code (0x47A4B): the death sack is an item of template 16
const MagicItems := preload("res://scripts/magic_items.gd")
const RandomLoot := preload("res://scripts/random_loot.gd")
const SCROLL := 21             # item types (templates "Scroll" and "Book")
const BOOK := 32
const SP_POTION_KIND := 40     # Potion of Restoration (spell points)
const POTION_TYPE := 15        # the template "Potion" (0xDE22B)
const SACK_UP := 0.16          # code: a death sack appears 16 units above the creature (0x47A31)
const FloorReach := preload("res://scripts/floor_reach.gd")
const Settings := preload("res://scripts/settings.gd")
const RUN_TIME_IDS := 1000000000   # holders made at run time (sacks, random containers, piles) start here
## An item lying in the world is an item entity (kind 2), and the code's walking tests look only at kind-6 level
## objects (the wall segment's callback 0x2CDF9 and the spheres' 0x2D109 both test kind == 6), so a sack, a dropped
## item or a level's STRU 105 item never blocks, holds up or floors a body. Their bodies sit on a layer no movement
## mask includes; the select ray takes every layer (as object_talker.gd's flats).
const ITEM_LAYER := 16

var holders := {}              # id -> {items: Array, body: Node3D or null, pos: Vector3}
var graph: RefCounted = null   # node_graph.gd, for the out-of-reach fix
var last_dropped := -1
var _next_id := RUN_TIME_IDS   # ids for run-time holders: above every level and interior id
var _rng := RandomNumberGenerator.new()
var lighting: Node = null      # level_lighting.gd: lights the item models like the level's own objects
var zone := ""                 # the zone run-time holders are made in ("" = the level; interiors.gd set_zone)
static var _scenes := {}       # model name -> PackedScene of its GLB (or null when missing)
var net_shared: Node = null    # net_shared.gd in a network game (one copy of every world item)
## Holders whose floor search found nothing, id -> [the spot asked for, reach test]: placed again on the next physics
## frame. At level load the level's collision isn't in the physics space yet, so a "stuff" marker's container stayed
## at the marker (up to half a metre over the floor, or moved to a path node): a pot floating on Dm1.
var _replace := {}
var _missed := false           # set by _floor_spot / _reachable when no floor was found


## A loose item (a world item or a dropped weapon) leaves the floor once taken (a taken item stayed visible and looked
## duplicated). An emptied run-time sack goes too, unless Settings.original_empty_sacks (the original leaves it: see
## there); chests and the level's own containers stay. Paused with the inventory, so a sack goes only after the screen
## closes (the player may put something back first).
func _process(_delta: float) -> void:
	var gone := []
	for id: int in holders:
		var h: Dictionary = holders[id]
		if not h["items"].is_empty():
			continue
		if h["loose"] and h["mesh"] is Node3D and (h["mesh"] as Node3D).visible:
			(h["mesh"] as Node3D).visible = false
			if h["body"] is CollisionObject3D:
				if (h["body"] as CollisionObject3D).collision_layer != 0:
					h["layer_was"] = (h["body"] as CollisionObject3D).collision_layer   # for _reshow
				(h["body"] as CollisionObject3D).collision_layer = 0
		elif h.get("sack", false) and not Settings.original_empty_sacks() and not _shown(h):
			gone.append(id)
	for id: int in gone:
		remove_holder(id)


## An open inventory screen lists this holder (a network level runs under the screen): it stays until the screen
## closes, as when the screen pauses the game.
func _shown(h: Dictionary) -> bool:
	if net_shared == null:
		return false
	var p: Node = net_shared.own_player()
	var scr: Variant = p.get("inventory_screen") if p != null else null
	return scr != null and is_instance_valid(scr) and scr.visible and is_same(scr.get("_holder"), h)


## Take a run-time holder out of the level (an emptied sack): its body and model go.
func remove_holder(id: int) -> void:
	var h: Dictionary = holders.get(id, {})
	if h.get("body") is Node and is_instance_valid(h["body"]):
		(h["body"] as Node).queue_free()
	holders.erase(id)


## Play 6's treasure room shows six cuirass models, five with an item record (STRU 105) and one, object 722, without,
## so it couldn't be taken. Level -> object id -> the item it holds: a plain cuirass of the level's material.
const MISSING_ITEMS := {"L6": {722: {"kind": "plain", "type": 25}}}


## Give the level's objects their missing items. Called before the level's bodies are made: an item holder has a body
## of its own, and without it the crosshair never finds the object.
static func add_missing(level_name: String, objects: Array) -> void:
	if Settings.original_missing_items():
		return
	var missing: Dictionary = MISSING_ITEMS.get(level_name.to_upper(), {})
	for o: Dictionary in objects:
		if not missing.is_empty() and missing.has(int(o["id"])) and o.get("world_item") == null:
			o["world_item"] = missing[int(o["id"])]


## Play 5's temple has four potions (MTEMPLE 17-20) lying on the outer face of the roof, 1.51 m over the walkway lift
## 29 reaches; from the walkway the roof hides them from the crosshair, and only a jump under them with the inventory
## opened at its top lists them. They lie on the walkway under them. Interior -> its own object ids (before the
## interior's id offset) -> metres down.
const ROOF_ITEMS := {"MTEMPLE": {17: 1.51, 18: 1.51, 19: 1.51, 20: 1.51}}
const INTERIOR_ID_STEP := 100000   # interiors.gd ID_STEP


## root: the level; objects: the level JSON's objects; bodies: LevelCollision "bodies"; level number for
## item materials.
func setup(root: Node3D, objects: Array, bodies: Dictionary, node_graph: RefCounted, level: int) -> void:
	graph = node_graph
	_rng.randomize()
	for o: Dictionary in objects:
		if LevelCollision.removed_here(o):
			continue   # multiplayer-only containers and items aren't in a single-player level (STRU 122)
		var list := []
		# A level potion (STRU 115, 0x24C51 -> 0x26C73(object, {15, 0, 0, type}, 0)) replaces its object by a potion
		# item (0x51EAA) at the object's place; on a chest the chest leaves the world (0x26E9D) with its contents
		# (original mode); the modern default puts the potion in the chest instead
		var potion: Variant = o.get("potion")
		var holds_more: bool = not (o.get("contents", []) as Array).is_empty() or o.get("world_item") is Dictionary or o.get("book") != null or o.get("scroll") != null
		var swap_for_potion: bool = potion != null and (Settings.original_level_potions() or not holds_more)
		if swap_for_potion:
			list.append(level_potion(int(potion)))   # whatever else the object held left the world with it
		else:
			for c: Dictionary in o.get("contents", []):
				list.append(item_from(c, level))
			if potion != null:
				list.append(level_potion(int(potion)))
		var wi: Variant = o.get("world_item")
		if wi is Dictionary and not swap_for_potion:
			list.append(item_from(wi, level))
		# code (0x24A6D -> 0x26C73): STRU 107 makes the object itself a readable item: a Book on the book model
		# (0xE1470), else a Scroll; STRU 112 puts a Scroll inside the object (0x522D7)
		if o.get("book") != null and not swap_for_potion:
			var r := readable(BOOK if str(o.get("model", "")).to_lower() == "book" else SCROLL, int(o["book"]))
			if o.get("script_flag") != null:
				r["script_flag"] = str(o["script_flag"])   # code 0x53BA7: a book's flag is set when it's read
			list.append(r)
		if o.get("scroll") != null and not swap_for_potion:
			list.append(readable(SCROLL, int(o["scroll"])))
		if list.is_empty():
			continue
		var id := int(o["id"])
		var body: Variant = bodies.get(id)
		var mesh := root.find_child(str(o.get("node", "")), true, false) as Node3D
		var drop := float((ROOF_ITEMS.get(str(o.get("zone", "")), {}) as Dictionary).get(id % INTERIOR_ID_STEP, 0.0))
		if drop > 0.0 and level == 5 and mesh != null and not Settings.original_roof_potions():
			if mesh.is_inside_tree():
				mesh.global_translate(Vector3(0, -drop, 0))   # its body is its child and goes with it
			else:
				mesh.position.y -= drop
		holders[id] = {"items": list, "body": body, "pos": mesh.global_position if mesh else Vector3.ZERO,
			"object_model": str(o.get("model", "")).to_lower(), "mesh": mesh, "type": int(wi.get("type", -1)) if wi is Dictionary and wi.get("type") != null else -1,
			"loose": swap_for_potion or ((wi is Dictionary or o.get("book") != null) and o.get("contents", []).is_empty() and o.get("scroll") == null)}
		holders[id]["level_model"] = str(o.get("model", "")).to_upper()
		# a map kit container holding only random rolls (contents random:<kind>): pvp_extras.gd rolls it as a PvP chest
		var codes: Array = o.get("contents", [])
		holders[id]["random_only"] = not holders[id]["loose"] and not codes.is_empty() and list.size() == codes.size() \
			and codes.all(func(c: Dictionary) -> bool: return str(c.get("kind", "")).begins_with("random_"))
		holders[id]["level_mesh"] = mesh
		# A loose map kit item that comes back (PvP ITEM RESPAWN, net_shared.gd) rolled again: a random one always, a
		# set one with `rand` 1 (its material)
		var wcode: Variant = o.get("world_item")
		if holders[id]["loose"] and wcode is Dictionary and (str(wcode.get("kind", "")).begins_with("random_") \
				or bool(wcode.get("reroll", false))):
			respawn_codes[id] = (wcode as Dictionary).duplicate(true)
		if (wi is Dictionary or swap_for_potion) and holders[id]["loose"] and list.size() == 1 and mesh != null:
			_show_item_model(holders[id], str(o.get("model", "")), list[0])
			_tint(holders[id]["mesh"], list[0])
		if body is Node:
			(body as Node).set_meta("world_items", self)
			(body as Node).set_meta("object_id", id)
			if (wi is Dictionary or swap_for_potion) and holders[id]["loose"] and body is CollisionObject3D:
				# 0x26E47: replaced by an item entity (a level potion too: players stepped on them)
				(body as CollisionObject3D).collision_layer = ITEM_LAYER


## A level potion of `kind` (code 0x51EAA: template 15, the kind at +0x39; kind 14 is read as 21, 0x51F12).
static func level_potion(kind: int) -> Dictionary:
	var it := Items.make(POTION_TYPE, 0, 0)
	it["potion"] = 21 if kind == 14 else kind
	return it


## An item instance for a contents code (code 0x26C73 / 0x26C76): a plain template; template b with magic record
## a (0x5261A); a magic item by id, or random for -1 (0x524F6); a sigil amulet with its record (0x52384); a random
## weapon (b = 23).
var respawn_codes := {}   # holder id -> its contents code, rolled again when its item comes back (_refresh_model)


func item_from(code: Dictionary, level: int) -> Dictionary:
	var it: Dictionary
	match str(code.get("kind")):
		"plain":
			it = Items.make(int(code["type"]), Items.roll_material(level, _rng), _rng.randi_range(0, 3))
		"magic" when int(code["type"]) == POTION_TYPE or int(code["magic"]) == SP_POTION_KIND:
			# code 0x26CD5-0x26CEB: template 15, or id 40, makes a potion of
			# that kind (0x51EAA), not a magic item
			it = level_potion(int(code["magic"]))
		"magic":
			it = MagicItems.make_on(int(code["type"]), int(code["magic"]), level, _rng)
			if not MagicItems.is_magic(it):
				it["id"] = int(code["magic"])   # an id with no record: the plain template (code 0x2292D still looks)
		"random_magic":
			it = MagicItems.make_by_id(int(code["magic"]) if code.get("magic") != null else -1, level, _rng)
		"sigil":
			it = MagicItems.attach(Items.make(31, 0, 0), int(code["magic"]))   # code: ids 9001-9052 are Sigil Amulets
			it["id"] = int(code["magic"])
		"random_weapon":
			it = RandomLoot.weapon(level, _rng)   # code (0x51701): the Sling re-rolled, arrows 16 % of the time
		"random_potion":
			it = RandomLoot.potion(_rng)   # 0x51DC0
		"random_armour":
			it = RandomLoot.make_slot(6, level, _rng, false, false)   # 0x51B81: armour 24-29
		"random_arrows":
			it = RandomLoot.arrows(level, _rng)
		"random_scroll":
			it = RandomLoot.scroll(_rng)
		"scroll":
			it = readable(SCROLL, int(code["id"]))   # a creature's STRU 112 scroll (tools/bsre/monsters.py)
		"random_any":   # a weapon, armour, a potion or a magic item (a scroll 8 %), a quarter each
			it = RandomLoot.make_slot(_rng.randi_range(3, 14), level, _rng, false, false)
	if it.is_empty():
		it = {"type": -1, "name": "Unknown magic item", "material": 0, "condition": 1, "max_condition": 1,
			"weight_half": 1, "qty": 1, "flags": 0, "digit": 0, "uid": Items.uid()}
		if code.get("magic") != null:
			it["id"] = int(code["magic"])
	if code.get("count") != null and int(it.get("type", -1)) == Items.ARROWS:
		it["qty"] = maxi(int(code["count"]), 1)   # map kit `count`: 2 or more lie as a quiver
	return it


## A book or scroll item that reads bk??<id>.txt.
func readable(type: int, id: int) -> Dictionary:
	var it := Items.make(type, 0, 0)
	it["id"] = id
	return it


func items_of(id: int) -> Array:
	return holders.get(id, {}).get("items", [])


## A loose map item's model for the item it holds now (a re-rolled item comes back as another item or material): the
## item's own model, or the level object's when that is the item's, coloured by it.
func _refresh_model(h: Dictionary, item: Dictionary) -> void:
	var lmesh: Variant = h.get("level_mesh")
	if not (lmesh is Node3D) or not is_instance_valid(lmesh):
		return
	var lm := str(h.get("level_model", ""))
	var want := ItemModelView.model_name_for(item)
	if want.to_upper() == lm:
		want = ""
	if want != str(h.get("model_name", "")):
		var old: Variant = h.get("model")
		if old is Node3D and is_instance_valid(old) and old != lmesh:
			(old as Node3D).queue_free()
		h.erase("model")
		h.erase("model_name")
		h["mesh"] = lmesh
		(lmesh as Node3D).visible = true
		if want != "":
			_show_item_model(h, lm, item)
	_tint(h["mesh"], item)


## The item world model drawn for holder `id` ("" = none of its own: a level object, or a placeholder).
func model_of(id: int) -> String:
	return str(holders.get(id, {}).get("model_name", ""))


## A level world item whose object model differs from its item's (a random weapon, or a placed object shown
## as another item): the item's model takes the object's place and transform (code 0x26E47, see the top).
func _show_item_model(h: Dictionary, level_model: String, item: Dictionary) -> void:
	var n := ItemModelView.model_name_for(item)
	if n == "" or n == level_model.to_upper():
		return
	var model := _world_model(n, item)
	var mesh := h["mesh"] as Node3D
	if model == null or mesh.get_parent() == null:
		return
	mesh.get_parent().add_child(model)
	model.transform = mesh.transform
	_rest_in_place(model, n, mesh)
	mesh.visible = false
	h["mesh"] = model
	h["model"] = model
	h["model_name"] = n


## A lit instance of item world model `n` (GLB from build/items/models), or null when it isn't exported. a loose item's
## model coloured by its material or potion kind (level_lighting.gd tint_model).
func _tint(model: Variant, item: Variant) -> void:
	if model is Node and lighting != null and is_instance_valid(lighting) and lighting.has_method("tint_model"):
		lighting.tint_model(model, item)


func _world_model(n: String, item: Variant = null) -> Node3D:
	if not _scenes.has(n):
		var node: Node3D = ItemModelView.load_model(n)
		var ps: PackedScene = null
		if node != null:
			_own(node, node)
			ps = PackedScene.new()
			if ps.pack(node) != OK:
				ps = null
			node.free()
		_scenes[n] = ps
	if _scenes[n] == null:
		return null
	var model := (_scenes[n] as PackedScene).instantiate() as Node3D
	model.name = "model_" + n
	if lighting != null and is_instance_valid(lighting):
		lighting.light_model(model, ItemModelView.model_materials(n), ItemModelView.textures_dir(n))
		_tint(model, item)
	return model


static func _own(n: Node, root: Node) -> void:
	for c in n.get_children():
		c.owner = root
		_own(c, root)


func position_of(id: int) -> Vector3:
	return holders.get(id, {}).get("pos", Vector3.ZERO)


## Use a holder: the inventory opens with it as the second list (0x4D0C6 for an item entity, 0x4D405 for a level object
## whose first child is an item); without a screen everything the player can carry moves to their inventory. Returns a
## message ("" for none). An empty level object (0x4D153 -> 0x4D564): the sack line (0xE8C81) when its model name
## starts with "sack", otherwise nothing (an empty chest gave the sack line); a run-time sack or chest is an item
## entity and opens even when empty (0x4D0C6).
func use(id: int, player: Node) -> String:
	if not holders.has(id):
		return ""
	var list: Array = holders[id]["items"]
	if net_shared != null and net_shared.started and not net_shared.is_host() and player.get("inventory_screen") == null:
		for it: Dictionary in list:
			net_shared.request_pick(it)   # a client asks the host for each; the grants bring them
		return ""
	if list.is_empty() and holders[id]["loose"]:
		return ""   # a taken loose item (an item entity: it is gone from the floor)
	if list.is_empty() and id < RUN_TIME_IDS:
		return empty_sack_message() if str(holders[id].get("object_model", "")).begins_with("sack") else ""
	var screen: Variant = player.get("inventory_screen")
	if screen != null:
		# A lone item lying in the world is an item entity: a container (+0x42 bit 0, e.g. the Coffer of Restoration)
		# opens on its contents; any other item opens the floor view (0x3E16D) with it
		if holders[id]["loose"] and list.size() == 1 and screen.has_method("open_floor"):
			if int((list[0] as Dictionary).get("flags", 0)) & 1:
				screen.open(player, list, holders[id])
				screen.open_bag(list[0], 1)
			else:
				screen.open_floor(player, id)
			return ""
		if id >= RUN_TIME_IDS and int(holders[id].get("type", -1)) in screen.FLOOR_CONTAINERS \
				and screen.has_method("open_floor_on") and not Settings.original_floor_open() \
				and screen.open_floor_on(player, id):
			return ""   # inside the floor view, the sack beside it a step back
		screen.open(player, list, holders[id])   # code: the inventory opens with the container as the second list
		return ""
	var refused := ""
	for it: Dictionary in list.duplicate():
		var msg: String = player.inventory.add(it)
		if msg == "":
			list.erase(it)
		else:
			refused = msg
	_process(0.0)
	if net_shared != null:
		net_shared.sync_world()   # the host's own pick-ups go to the others
	return refused


## A sack holding `items` at `pos` (a death sack: code 0x47A31). Bug fix from the complaints list: if the spot can't be
## walked to and back from the path network (floor_reach.gd), it drops at the nearest floored node; original mode (SACK
## SPOT) leaves it where the creature stood; and it never shares its spot with another holder (_apart).
func drop_sack(pos: Vector3, items: Array) -> int:
	_missed = false
	var id := _add_holder(_apart(_reachable(pos + Vector3(0, SACK_UP, 0))), items, SACK_TYPE)
	_place_later(id, pos + Vector3(0, SACK_UP, 0), true)
	holders[id]["type"] = SACK_TYPE
	holders[id]["sack"] = true   # an emptied one goes (modern; Settings.original_empty_sacks)
	return id


## The empty-sack line from GAME.EXE (pointer 0xE8C81 -> 0xD4ADF), exported to build/text/names.json at
## conversion; "" when the export predates it.
static var _sack_line: Variant = null


static func empty_sack_message() -> String:
	if _sack_line == null:
		var names: Variant = Data.read_json(Data.build_dir.path_join("text/names.json"))
		_sack_line = str(names.get("messages", {}).get("empty_sack", "")) if names is Dictionary else ""
	return str(_sack_line)


## A random container at a "stuff" marker (0x526B1). Returns the holder id, or -1 when nothing was rolled.
## The marker's floor point; the container is template rand(16..18) (0x5200F: Sack, Large or Small Chest), filled
## by row level - 1 (0x527B8) and deleted when nothing was rolled (0x527D0).
func random_container(pos: Vector3, level: int, rng: RandomNumberGenerator, level_cd := false) -> int:
	var items: Array = RandomLoot.roll(RandomLoot.row(level - 1), level, rng, level_cd)
	if items.is_empty():
		return -1
	var kind := rng.randi_range(16, 18)
	_missed = false
	var id := _add_holder(_apart(_floor_spot(pos)), items, kind)   # drawn with the Sack / Large / Small Chest model
	_place_later(id, pos, false)
	holders[id]["type"] = kind
	holders[id]["sack"] = kind == SACK_TYPE   # a random Sack goes once emptied like a death sack; chests stay
	return id


## PVP ITEMS (pvp_extras.gd): a loose item (`shown` -1) or a chest (its template) at a chosen floor spot, turned by
## `yaw`; settled on the floor under it on the next physics frame (at load the level's collision isn't in the space
## yet).
func place_extra(pos: Vector3, items: Array, yaw := 0.0, shown := -1) -> int:
	var id := _add_holder(pos, items, shown)
	turn(id, yaw)
	_missed = true
	_place_later(id, pos, false)
	return id


## A run-time holder turned about the vertical (the others get it with the holder: holder_info, snapshot).
func turn(id: int, yaw: float) -> void:
	if absf(yaw) < 0.001 or not holders.has(id) or not (holders[id]["body"] is Node3D):
		return
	holders[id]["yaw"] = yaw
	(holders[id]["body"] as Node3D).rotation.y = yaw


## A loose item on the floor (a weapon knocked from a hand: code 0x5134A).
func drop_item(pos: Vector3, item: Dictionary) -> int:
	_missed = false
	var id := _add_holder(_floor_spot(pos), [item])
	_place_later(id, pos, false)
	return id


## A holder just made whose floor search missed is placed again on the next physics frame (see _replace), paused or
## not (a network level loads under its countdown).
func _place_later(id: int, asked: Vector3, reach: bool) -> void:
	if _missed and is_inside_tree():
		_replace[id] = [asked, reach]
		if not get_tree().physics_frame.is_connected(_place_again):
			get_tree().physics_frame.connect(_place_again, CONNECT_ONE_SHOT)
	_missed = false


## The holders in _replace, placed again now that the level's collision is in the physics space.
func _place_again() -> void:
	if _replace.is_empty() or not is_inside_tree():
		return
	var again := _replace
	_replace = {}
	for id: int in again:
		var h: Dictionary = holders.get(id, {})
		if h.is_empty() or not (h.get("body") is Node3D) or not is_instance_valid(h["body"]):
			continue
		var asked: Vector3 = again[id][0]
		var z0 := zone
		zone = str(h.get("zone", ""))   # the zone it was made in (interiors keep their spot rules)
		_missed = false
		var at := _reachable(asked) if again[id][1] else _floor_spot(asked)
		zone = z0
		if _missed:
			continue   # still no floor (a drop over a pit): where it was put
		h["pos"] = at
		(h["body"] as Node3D).global_position = at


## Drops other than a death sack (the player's own, a conversation's, a knocked weapon, a "stuff" marker's container)
## lie on the floor under the spot; the reach test is the death sack's (complaints list). With no floor under it (a
## drop over a pit), the nearest path node, as before.
func _floor_spot(pos: Vector3) -> Vector3:
	var space := get_viewport().get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		_missed = true
		return pos
	var hit := _floor_below(space, pos + Vector3(0, 0.2, 0), pos - Vector3(0, 30.0, 0))   # no floating items
	if not hit.is_empty():
		return hit["position"]
	_missed = true
	if zone != "" or graph == null or graph.size() == 0:
		return pos
	var near := -1
	var best := INF
	for k in graph.size():
		var d: float = graph.positions[k].distance_to(pos)
		if d < best:
			best = d
			near = k
	return graph.positions[near]


## shown_type: the template of the holder itself (a sack or chest: drawn with its model, never loose), or -1 for
## a loose item drawn with its own model.
func _add_holder(pos: Vector3, items: Array, shown_type := -1, at_id := -1) -> int:
	var id := at_id
	if id < 0:
		id = _next_id
		_next_id += 1
	var body := StaticBody3D.new()
	body.collision_layer = ITEM_LAYER
	var cs := CollisionShape3D.new()
	cs.shape = BoxShape3D.new()
	(cs.shape as BoxShape3D).size = Vector3(0.3, 0.3, 0.3)
	cs.position.y = 0.15
	body.add_child(cs)
	var n := ItemModelView.model_name_for({"type": shown_type if shown_type >= 0 else SACK_TYPE}) \
		if shown_type >= 0 or items.size() != 1 else ItemModelView.model_name_for(items[0])
	var model := _world_model(n, items[0] if shown_type < 0 and items.size() == 1 else null)
	if model != null:
		model.position.y = float(ItemModelView.model_info(n).get("floor_m", 0.0))
		body.add_child(model)
	else:   # no exported model (build/items/models missing): a small box
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.3, 0.3, 0.3)
		mi.mesh = bm
		mi.position.y = 0.15
		body.add_child(mi)
		n = ""
	body.set_meta("world_items", self)
	body.set_meta("object_id", id)
	add_child(body)
	body.global_position = pos
	holders[id] = {"items": items.duplicate(), "body": body, "pos": pos, "mesh": body, "loose": items.size() == 1 and shown_type < 0,
		"model": model, "model_name": n, "shown": shown_type, "zone": zone}
	if shown_type >= 0:
		holders[id]["type"] = shown_type   # known before the network message below (drop_sack sets it too)
	last_dropped = id
	if net_shared != null:
		net_shared.holder_added(id)   # the same holder on every machine (the port's holder 117) # the same holder on every machine (the port's holder 117)
	return id


# --- One copy of every world item in a network game (net_shared.gd) -------------------------------------------------

## Where item `uid` lies in the world: [holder id, the list holding it, the item, the bag's uid or -1], or [].
func find_uid(uid: int) -> Array:
	for id: int in holders:
		var r := _find_in(holders[id]["items"], uid, -1)
		if not r.is_empty():
			return [id] + r
	return []


static func _find_in(list: Array, uid: int, bag_uid: int) -> Array:
	for it: Variant in list:
		if not (it is Dictionary):
			continue
		if int(it.get("uid", -1)) == uid:
			return [list, it, bag_uid]
		if (it as Dictionary).get("contents") is Array:
			var r := _find_in(it["contents"], uid, int(it.get("uid", -1)))
			if not r.is_empty():
				return r
	return []


## Take item `uid` out of the world (a pick-up, a move): the item, or {}.
func take_uid(uid: int) -> Dictionary:
	var r := find_uid(uid)
	if r.is_empty():
		return {}
	var list: Array = r[1]
	for i in list.size():
		if is_same(list[i], r[2]):
			list.remove_at(i)
			break
	_process(0.0)
	return r[2]


## Put an item into holder `id` (into its bag `bag_uid` when given). False when the holder (or bag) isn't here.
func put_item(item: Dictionary, id: int, bag_uid := -1) -> bool:
	if not holders.has(id):
		return false
	var list: Array = holders[id]["items"]
	if bag_uid >= 0:
		var r := _find_in(list, bag_uid, -1)
		if r.is_empty():
			return false
		var bag: Dictionary = r[1]
		if not (bag.get("contents") is Array):
			bag["contents"] = []
		list = bag["contents"]
	list.append(item)
	_reshow(id)
	return true


## A loose holder holding its one item again (put back, a level item's respawn, the host's table): drawn and in reach
## again (the emptied holder's body kept collision layer 0, so a put-back item couldn't be picked).
func _reshow(id: int) -> void:
	var h: Dictionary = holders.get(id, {})
	if h.is_empty() or not h["loose"] or (h["items"] as Array).size() != 1:
		return
	_refresh_model(h, h["items"][0])
	var on := str(h.get("zone", "")) == zone or id < RUNTIME_FROM
	if h["mesh"] is Node3D:
		(h["mesh"] as Node3D).visible = on
	if h["body"] is CollisionObject3D and h.has("layer_was"):
		(h["body"] as CollisionObject3D).collision_layer = int(h["layer_was"])


## Every world item's place: uid -> [holder id, bag uid or -1].
func world_map() -> Dictionary:
	var out := {}
	for id: int in holders:
		_map_list(holders[id]["items"], id, -1, out)
	return out


static func _map_list(list: Array, id: int, bag_uid: int, out: Dictionary) -> void:
	for it: Variant in list:
		if it is Dictionary:
			out[int(it.get("uid", -1))] = [id, bag_uid]
			if (it as Dictionary).get("contents") is Array:
				_map_list(it["contents"], id, int(it.get("uid", -1)), out)


## A run-time holder's description for the others (the port's holder 117).
func holder_info(id: int) -> Dictionary:
	var h: Dictionary = holders.get(id, {})
	return {"pos": h.get("pos", Vector3.ZERO), "items": h.get("items", []), "shown": int(h.get("shown", -1)),
		"type": int(h.get("type", -1)), "zone": str(h.get("zone", "")), "loose": bool(h.get("loose", false)),
		"sack": bool(h.get("sack", false)) or int(h.get("shown", -1)) == SACK_TYPE, "yaw": float(h.get("yaw", 0.0))}


## Make holder `id` from another machine's description.
func add_from(id: int, info: Dictionary) -> void:
	if holders.has(id):
		return
	var keep := zone
	zone = str(info.get("zone", ""))
	_add_holder(info.get("pos", Vector3.ZERO), info.get("items", []), int(info.get("shown", -1)), id)
	zone = keep
	holders[id]["items"] = info.get("items", [])
	holders[id]["loose"] = bool(info.get("loose", holders[id]["loose"]))
	if int(info.get("type", -1)) >= 0:
		holders[id]["type"] = int(info["type"])
	if bool(info.get("sack", false)):
		holders[id]["sack"] = true
	turn(id, float(info.get("yaw", 0.0)))
	set_zone(zone)


## This machine's run-time holder ids start here (a slot's own range: ids never clash between machines).
func id_floor(n: int) -> void:
	_next_id = maxi(_next_id, n)


## The player's place changed. A run-time holder belongs to the zone it was made in: a death sack is the dead
## creature's child (code 0x47A31: 0x21F95 at 0x47AA6), so it is drawn and collided only in the creature's group
## (0x3DE51); an item dropped by the player stays in the player's zone (assumed). The level's own holders go with their
## objects (interiors.gd shows each zone's geometry).
func set_zone(z: String) -> void:
	zone = z
	for id: int in holders:
		var h: Dictionary = holders[id]
		if id < RUNTIME_FROM or not is_instance_valid(h["body"]) or not (h["body"] is Node3D):
			continue
		var on := str(h.get("zone", "")) == z
		var body := h["body"] as Node3D
		body.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED   # out of physics too
		body.visible = on and not (h["loose"] and (h["items"] as Array).is_empty())
		if on and z != "":
			_settle[id] = true
	if not _settle.is_empty() and is_inside_tree() and not get_tree().physics_frame.is_connected(_settle_zone):
		_settle_wait = 2
		get_tree().physics_frame.connect(_settle_zone)


## An interior's collision is off until the
## player is in it, so a "stuff" marker's container made at the level's load could miss its floor and stay at the
## marker's height. Entering, its run-time holders with no floor at their spot are set on the one below.
var _settle := {}
var _settle_wait := 0


func _settle_zone() -> void:
	_settle_wait -= 1
	if _settle_wait > 0:
		return   # the shapes just switched on are in the physics space on the next frame
	get_tree().physics_frame.disconnect(_settle_zone)
	var ids := _settle
	_settle = {}
	var space := get_viewport().get_world_3d().direct_space_state
	for id: int in ids:
		var h: Dictionary = holders.get(id, {})
		if h.is_empty() or str(h.get("zone", "")) != zone or not is_instance_valid(h["body"]):
			continue
		var at: Vector3 = h["pos"]
		var hit := _floor_below(space, at + Vector3(0, 0.2, 0), at - Vector3(0, 30.0, 0))
		if hit.is_empty() or at.y - (hit["position"] as Vector3).y < 0.05:
			continue
		h["pos"] = hit["position"]
		(h["body"] as Node3D).global_position = hit["position"]

## Saved games (the tree's kind-2 records): every holder's items, and the run-time holders (sacks, drops, random
## containers: ids from RUNTIME_FROM) with their place and look. restore() replaces the set: a level holder keeps its
## object and gets the saved items; run-time holders are made again where they were; ones not in the save are gone.
const RUNTIME_FROM := 1000000000


func snapshot() -> Dictionary:
	var out := {}
	for id: int in holders:
		var h: Dictionary = holders[id]
		var e := {"items": h["items"], "loose": bool(h["loose"])}
		if id >= RUNTIME_FROM:
			e["pos"] = h["pos"]
			e["shown"] = int(h.get("shown", h.get("type", -1)))
			e["type"] = int(h.get("type", -1))
			e["zone"] = str(h.get("zone", ""))
			if h.get("sack", false):
				e["sack"] = true   # an emptied sack made again from this still goes
			if h.has("yaw"):
				e["yaw"] = float(h["yaw"])
		out[id] = e
	return {"next_id": _next_id, "last_dropped": last_dropped, "holders": out}


func restore(d: Dictionary) -> void:
	var saved: Dictionary = d.get("holders", {})
	for id: int in holders.keys():
		if id >= RUNTIME_FROM:
			var h: Dictionary = holders[id]
			if h["body"] is Node and is_instance_valid(h["body"]):
				(h["body"] as Node).queue_free()
			holders.erase(id)
		elif not saved.has(id):
			holders[id]["items"] = []   # not in the save: emptied (a loose one hides itself)
	for id: int in saved:
		var e: Dictionary = saved[id]
		if id >= RUNTIME_FROM:
			_add_holder(e.get("pos", Vector3.ZERO), e.get("items", []), int(e.get("shown", -1)), id)
			holders[id]["zone"] = str(e.get("zone", ""))
			holders[id]["items"] = e.get("items", [])
			holders[id]["loose"] = bool(e.get("loose", false))
			if int(e.get("type", -1)) >= 0:
				holders[id]["type"] = int(e["type"])
			# a client's item table or a saved game: a sack still goes once emptied (an older save: by its look)
			if bool(e.get("sack", false)) or int(e.get("shown", -1)) == SACK_TYPE:
				holders[id]["sack"] = true
			turn(id, float(e.get("yaw", 0.0)))
		elif holders.has(id):
			holders[id]["items"] = e.get("items", [])
			_match_model(holders[id])
			_reshow(id)
	_next_id = maxi(_next_id, int(d.get("next_id", _next_id)))
	last_dropped = int(d.get("last_dropped", -1))
	_process(0.0)
	set_zone(zone)


## A level world item's model follows the saved item (the level load rolled its own random weapon).
func _match_model(h: Dictionary) -> void:
	if not h["loose"] or (h["items"] as Array).size() != 1 or not (h["mesh"] is Node3D):
		return
	var want := ItemModelView.model_name_for(h["items"][0])
	var level_model := str(h.get("level_model", ""))
	if want == "" or want == str(h.get("model_name", level_model)):
		return
	var old := h["mesh"] as Node3D
	var level_mesh: Variant = h.get("level_mesh")
	if old.get_parent() == null or not (level_mesh is Node3D):
		return
	var model: Node3D = level_mesh if want == level_model else _world_model(want, h["items"][0])
	if model == null:
		return
	_tint(model, h["items"][0])
	if model != level_mesh:
		old.get_parent().add_child(model)
		model.transform = (level_mesh as Node3D).transform
		_rest_in_place(model, want, level_mesh)
	model.visible = true
	if old != level_mesh:
		old.queue_free()
	else:
		old.visible = false
	h["mesh"] = model
	if model == level_mesh:
		h.erase("model")
		h.erase("model_name")
	else:
		h["model"] = model
		h["model_name"] = want


## reference capture: the single arrow (centred, unlike the item models whose origin is floor_m above their lowest
## point) put in a level object's place lies flat, turned as the object, its lowest point where the object's was.
func _rest_in_place(model: Node3D, n: String, was: Node3D) -> void:
	if n != ItemModelView.SINGLE_ARROW or not model.is_inside_tree() or not was.is_inside_tree():
		return
	var f := model.basis.z
	model.basis = Basis(Vector3.UP, atan2(f.x, f.z)) if Vector2(f.x, f.z).length() > 0.001 else Basis()
	var bottom := _lowest(was)
	var now := _lowest(model)
	if is_finite(bottom) and is_finite(now):
		model.global_position.y += bottom - now


## The lowest drawn point of `n` in world space (INF for none).
static func _lowest(n: Node3D) -> float:
	var low := INF
	var meshes: Array = n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		meshes.append(n)
	for mi: MeshInstance3D in meshes:
		if mi.mesh != null:
			low = minf(low, (mi.global_transform * mi.mesh.get_aabb()).position.y)
	return low


## The floor under `pos`, or the nearest path node when it's out of reach (complaints-list bug fix).
func _reachable(pos: Vector3) -> Vector3:
	var space := get_viewport().get_world_3d().direct_space_state if is_inside_tree() else null
	var floor_hit := {}
	if space:
		# a death in mid-air (a jump, a fall, a lift) still leaves the sack on the floor below: searched 30 m
		floor_hit = _floor_below(space, pos + Vector3(0, 0.2, 0), pos - Vector3(0, 30.0, 0))
	_missed = floor_hit.is_empty()
	if Settings.original_sack_spot():
		return pos   # code (0x47A31): where the creature stands, whatever is under it
	var on_floor := (floor_hit["position"] as Vector3) if not floor_hit.is_empty() else pos
	# The path nodes are the level's only; inside an interior the spot is kept (play 5: a sack sent out through the
	# walls of the interior its creature died in)
	if zone != "" or graph == null or graph.size() == 0:
		return on_floor
	# Kept wherever the player can walk to it and back from the path network (floor_reach.gd: steps, drops, short
	# jumps, walls, burning floors); the 3c rule moved every sack over 2 m from a node, even off a floor the creature
	# itself stood on (play 3: 7.7 m)
	if not floor_hit.is_empty() and space != null and FloorReach.reachable(space, on_floor, graph.positions):
		return on_floor
	# out of reach (no floor, a pocket, a burning floor): the nearest path node standing on a floor, nearest in 3D
	# so a node a storey away loses to one on the creature's own level; with none on a floor, a found floor is kept
	# and a spot over nothing takes the nearest node
	var near := -1
	var near_any := -1
	var best := INF
	var best_any := INF
	for k in graph.size():
		var d: float = graph.positions[k].distance_to(pos)
		if d < best_any:
			best_any = d
			near_any = k
		if d < best and space != null and _node_on_floor(space, graph.positions[k]):
			best = d
			near = k
	if near >= 0:
		return graph.positions[near]
	return on_floor if not floor_hit.is_empty() else graph.positions[near_any]


static func _node_on_floor(space: PhysicsDirectSpaceState3D, at: Vector3) -> bool:
	return not space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.5, 0), at - Vector3(0, 2.0, 0), 1)).is_empty()   # (a holder's box is a floor here too: harmless for a node)


## Bug fix (the play 3 sweep's seed-dependent fail): _reachable sends every drop far from the paths to the nearest
## node, so a death sack and a "stuff" marker's random chest (rolled at load, 0x526B1) could land on one node with
## coinciding boxes, and the select ray (player.use_target: the first body it meets) found the chest every time: the
## sack, maybe holding a required item, could not be taken. The original drops the sack where the creature stands
## (0x47A31) and has no such move; this keeps a new sack or container off every other holder: on a spot taken by one
## it goes to the nearest free floor beside it (same floor, not a hazard, in sight of the spot), else stays.
const APART := 0.3                                  # holder boxes are 0.3 m (_add_holder)
const APART_RINGS := [0.4, 0.6, 0.9]                # m from the taken spot
const APART_STEP := 0.35                            # m up or down: the same floor (a step at most)


func _apart(pos: Vector3) -> Vector3:
	var taken: Array[RID] = _holders_at(pos)
	if taken.is_empty():
		return pos
	var space := get_viewport().get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		return pos
	for r: float in APART_RINGS:
		for k in 8:
			var c := pos + Vector3(sin(k * TAU / 8.0), 0, cos(k * TAU / 8.0)) * r
			var down := _floor_below(space, c + Vector3(0, 0.5, 0), c - Vector3(0, 1.0, 0))
			if down.is_empty() or (down["normal"] as Vector3).y < 0.7:
				continue
			var at: Vector3 = down["position"]
			if absf(at.y - pos.y) > APART_STEP or LevelCollision.is_hazard(down["collider"], int(down["shape"])):
				continue
			var lift := Vector3(0, 0.2, 0)
			if not space.intersect_ray(PhysicsRayQueryParameters3D.create(pos + lift, at + lift, 1, taken)).is_empty():
				continue   # a wall or an object between: not beside it
			if _holders_at(at).is_empty():
				return at
	return pos


## The RIDs of the holder bodies a holder box at `pos` would share space with: run-time holders of this zone by their
## spot (a body made this frame is not in the physics space yet) and any holder body (a level container) by a shape
## query of the box just above the floor.
func _holders_at(pos: Vector3) -> Array[RID]:
	var out: Array[RID] = []
	for id: int in holders:
		var h: Dictionary = holders[id]
		if id < RUNTIME_FROM or str(h.get("zone", "")) != zone or (h.get("loose", false) and (h["items"] as Array).is_empty()):
			continue
		var d: Vector3 = h["pos"] - pos
		if Vector2(d.x, d.z).length() < APART and absf(d.y) < APART and is_instance_valid(h["body"]) and h["body"] is CollisionObject3D:
			out.append((h["body"] as CollisionObject3D).get_rid())
	var space := get_viewport().get_world_3d().direct_space_state if is_inside_tree() else null
	if space != null:
		var q := PhysicsShapeQueryParameters3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(APART - 0.02, 0.2, APART - 0.02)
		q.shape = box
		q.transform = Transform3D(Basis(), pos + Vector3(0, 0.17, 0))
		q.collision_mask = 1 | ITEM_LAYER
		for hit: Dictionary in space.intersect_shape(q, 8):
			var col: Object = hit.get("collider")
			if col is CollisionObject3D and col.has_meta("world_items") and not out.has(hit["rid"] as RID):
				out.append(hit["rid"])
	return out


## The first floor on the segment from `from` down to `to` (mask 1), looking past holder bodies: a sack or chest is
## never a floor for another (a drop's floor ray met a chest's or an emptied sack's box and the new holder lay on it).
func _floor_below(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var skip: Array[RID] = []
	for i in 8:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1, skip))
		if hit.is_empty() or not (hit["collider"] as Object).has_meta("world_items"):
			return hit
		skip.append(hit["rid"])
	return {}
