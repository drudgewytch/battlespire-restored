extends Node
## Made with net_world.gd when a network level opens its room (level_viewer.gd `_open_net_room`), started with it. The
## host is the star's centre and relays; the authority split is the original's:
## - Trigger 18 (0x66499 from the trigger rule 0x4ABA1): the player who used, stepped on or touched an object runs the
##   rule and sends it; every other machine runs the same rule for that object (not re-sent: `applying`, the
##   original's [0x3F8688]). An item-only panel's step travels with the trigger (the panel took the user's item).
## - LevelSpecific 58 (0x68A00 -> 0x605A3): the per-level hook's shared steps (the counter panels' count; the rope,
##   which moves a host creature, goes to the host).
## - Teleporters (0x4AEA6 / 0x4B040): refused while another player stands within 100 units of the destination.
## Offline play has no NetShared at all; single player runs the same systems with `net_shared == null`.

const NetCodec := preload("res://scripts/net_codec.gd")
const BotRoster := preload("res://scripts/bot_roster.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const PvpExtras := preload("res://scripts/pvp_extras.gd")
const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const NetFlowScript := preload("res://scripts/net_flow.gd")
const Settings := preload("res://scripts/settings.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")
const T := NetCodec.T
const NO_SLOT := 255

## Types a client sends whose origin slot (index 1) the host overwrites with the sender's before using or relaying.
const ORIGIN_AT_1 := [T.TRIGGER, T.LEVEL_SPECIFIC, T.PICK_ITEM, T.MOVE_ITEM, T.DROP_ITEM, T.DESTROY_ITEM, T.ENTER,
	T.LEAVE, T.SUBMAP, T.LEVEL_ADVANCE, T.RESYNC_REQ, T.MISS, T.HOLDER_ADD]

var level: Node = null
var net: Node = null
var world: Node = null          # net_world.gd
var started := false
var applying := false           # a network message is being applied: the systems' hooks send nothing
var sent: Array = []            # tests: every message this machine sent ([type, ...])


func setup(lv: Node, session: Node, nw: Node) -> void:
	level = lv
	net = session
	world = nw
	name = "net_shared"
	add_to_group("net_shared")
	process_mode = Node.PROCESS_MODE_ALWAYS
	net.game.connect(_on_game)
	net.changed.connect(_free_rides)
	lv.set("net_shared", self)
	for k: String in ["machinery", "level_scripts", "world_items", "vehicles", "interiors", "sigils"]:
		var n: Variant = lv.get(k)
		if n is Object and "net_shared" in n:
			n.set("net_shared", self)


func begin() -> void:
	started = true
	begin_items()
	if not is_host() and net.rejoined:
		send([T.RESYNC_REQ, my_slot()])   # a reconnect asks for the world as it is now (a drop-in too)
		net.rejoined = false
		net.dropped_in = false


# --- the resync (the port's 114 / 115) ------------------------------------------------------------------------------
## The original resends nothing to a reconnected player; the port's host sends it everything a level
## start would plus the shared state since: the creatures, the items, the machinery (doors, levers, panels), the goal
## progress, the parked and dispelled sigils, the vehicles' riders.
func resync_state() -> Dictionary:
	var sg: Node = level.get("sigils")
	var gone := []
	if sg != null:
		for id: int in sg.sigils:
			if sg.sigils[id].get("gone", false):
				gone.append(id)
	return {"put": net.story_put.duplicate(), "machinery": level.machinery.snapshot(), "scripts": level.level_scripts.snapshot(),
		"sigils": sg.snapshot() if sg != null else {}, "gone": gone, "riders": riders.duplicate(),
		"match_ms": float(level.net_flow.match_ms) if level.get("net_flow") != null else -1.0,   # the match clock
		"flags": level.net_flags.snapshot() if level.get("net_flags") != null else {}}   # the flags


func _on_resync_req(slot: int) -> void:
	if not is_host():
		return
	world.send_creature_table(slot)
	send_item_table(slot)
	send([T.RESYNC, my_slot(), resync_state()], slot)


func apply_resync(d: Dictionary) -> void:
	applying = true
	if d.get("put") is Dictionary:
		_strip_put(d["put"])
	if d.get("machinery") is Dictionary:
		level.machinery.restore(d["machinery"])
	if d.get("scripts") is Dictionary:
		level.level_scripts.restore(d["scripts"])
	var sg: Node = level.get("sigils")
	if sg != null and d.get("sigils") is Dictionary:
		sg.restore(d["sigils"])
		for id: Variant in d.get("gone", []):
			if sg.sigils.has(int(id)):
				sg.sigils[int(id)]["gone"] = true
	if level.get("net_flow") != null and float(d.get("match_ms", -1.0)) > 0.0:
		level.net_flow.resume_match(float(d["match_ms"]))   # a reconnect keeps the match's clock
	if level.get("net_flags") != null and d.get("flags") is Dictionary:
		level.net_flags.restore(d["flags"])
	if d.get("riders") is Dictionary:
		for id: Variant in d["riders"]:
			if int(d["riders"][id]) != my_slot():
				_board(int(d["riders"][id]), int(id))
	applying = false


## The shared world as one string's hash: every world item's place (uid -> holder, bag), each machine's runs and
## direction (ambient loops left out), the live creatures' ids, the dispelled sigils. Positions are left out (they
## stream); two machines at rest agree on it.
func world_hash() -> String:
	var parts := []
	var wi := _items()
	if wi != null:
		var m: Dictionary = wi.world_map()
		var keys := m.keys()
		keys.sort()
		for k: int in keys:
			parts.append("i%d:%s" % [k, str(m[k])])
	var mc: Node = level.get("machinery")
	if mc != null:
		var ids: Array = mc.machines.keys()
		ids.sort()
		for id: int in ids:
			for c: Dictionary in mc.machines[id]["ctrls"]:
				if not c.get("ambient", false):
					parts.append("m%d:%s:%s" % [id, str(c.get("ran", false)), str(c.get("dir", 1.0))])
	if world != null:
		var live := []
		for id: int in world.creatures:
			var cr: Node = world.creatures[id]
			if is_instance_valid(cr) and not cr.dead:
				live.append(id)
		live.sort()
		parts.append("c" + str(live))
	var sg: Node = level.get("sigils")
	if sg != null:
		var gone := []
		for id: int in sg.sigils:
			if sg.sigils[id].get("gone", false):
				gone.append(id)
		gone.sort()
		parts.append("s" + str(gone))
	return "|".join(parts).sha256_text()


func is_host() -> bool:
	return net != null and net.is_host()


func my_slot() -> int:
	return int(net.my_slot) if net != null else 0


func own_player() -> Node:
	return level.get("player") if level != null else null


## The node standing for `slot` on this machine: the own player, a remote figure, or null.
func actor(slot: int) -> Node:
	if slot == my_slot():
		return own_player()
	return world.figures.get(slot) if world != null else null


func player_name(slot: int) -> String:
	return str(net.players.get(slot, {}).get("name", "")) if net != null else ""


## Send to the host (a client) or to every client (the host); counted for the tests.
func send(msg: Array, to_slot := -1) -> void:
	sent.append(msg)
	if sent.size() > 400:
		sent = sent.slice(-200)   # tests read the recent ones
	if started and net != null and net.level_live:
		net.send_game(msg, to_slot)


func sent_of(t: int) -> Array:
	return sent.filter(func(m: Array) -> bool: return int(m[0]) == t)


# --- Trigger 18 ------------------------------------------------------------------------------------------------------

## The trigger rule ran on this machine for `by`: sent when it was the own player's (level_machinery.gd `trigger`).
## `stepped`: an item-only panel took the user's item and moved on a stage.
func trigger_ran(id: int, kind: int, by: Node, press: bool, stepped: bool) -> void:
	if applying or not started or by == null:
		return
	var from := my_slot()
	if by != own_player():
		if not (is_host() and by.get("bot") == true):
			return
		from = int(by.get("bot_slot"))   # 8-bots: a bot's trigger on the host goes out as its own, as a client's would
	send([T.TRIGGER, from, id, kind, press, stepped])


## True when the trigger rule must not run here: another machine's player (a figure) or a mirror can't trigger
## anything on this machine (its owner sends it).
func foreign(by: Node) -> bool:
	return not applying and by != null and by != own_player() and (by.is_in_group("net_remote") or by.get("net_mirror") == true)


func _apply_trigger(a: Array) -> void:
	if a.size() < 6:
		return
	var machinery: Node = level.get("machinery")
	if machinery == null:
		return
	var id := int(a[2])
	var kind := int(a[3])
	var by := actor(int(a[1]))
	applying = true
	var m: Dictionary = machinery.machines.get(id, {})
	if kind == machinery.USE and bool(m.get("item_only", false)) and not m.get("done", false):
		if bool(a[5]):
			machinery.panel_step(id, by)   # the user's machine took the item; here only the stage moves
	else:
		machinery.no_guess = by == null and int(a[1]) != my_slot()
		machinery.remote_press = true
		machinery.trigger(id, kind, by, bool(a[4]))
		machinery.remote_press = false
		machinery.no_guess = false
	applying = false


# --- LevelSpecific 58 ------------------------------------------------------------------------------------------------

## The per-level hook's shared step on this machine (level_scripts.gd): every other machine applies it too.
func level_specific(kind: String, id: int) -> void:
	if applying or not started:
		return
	send([T.LEVEL_SPECIFIC, my_slot(), kind, id])


func _apply_level_specific(a: Array) -> void:
	if a.size() < 4:
		return
	var ls: Node = level.get("level_scripts")
	if ls == null:
		return
	applying = true
	ls.apply_shared(str(a[2]), int(a[3]), actor(int(a[1])))
	applying = false


# --- teleporters ------------------------------------------------------------------------------------------------------

## code (0x4AEA6 / 0x4B040): a teleport is refused while any other player stands within 100 units of the destination
## (horizontally and vertically).
func teleport_blocked(to: Vector3) -> bool:
	if world == null:
		return false
	var r := NetRules.TELEPORT_BLOCK_UNITS / 100.0
	for f: Node in world.figure_list():
		if f.get("dead") == true or not f.visible:
			continue
		var p: Vector3 = f.global_position
		if Vector2(p.x - to.x, p.z - to.z).length() <= r and absf(p.y - to.y) <= r:
			return true
	return false


# --- receiving ---------------------------------------------------------------------------------------------------------

func _on_game(from: int, a: Array) -> void:
	if level == null or not is_instance_valid(level) or a.is_empty():
		return
	var t := int(a[0])
	if is_host() and from != my_slot() and t in ORIGIN_AT_1:
		if a.size() < 2:
			return
		a[1] = from   # a client speaks only for itself
	match t:
		T.TRIGGER:
			_apply_trigger(a)
			if is_host():
				net.relay_game(from, a)
		T.LEVEL_SPECIFIC:
			_apply_level_specific(a)
			if is_host():
				net.relay_game(from, a)
		T.RESYNC_REQ:
			if from == my_slot() or net.rate_ok(from, "resync", 2, 5000.0):
				_on_resync_req(from)   # the whole world's tables, so 2 at once, then one per 5 s
		T.RESYNC:
			if not is_host() and a.size() >= 3 and a[2] is Dictionary:
				apply_resync(a[2])
	_on_game_items(from, a)


# --- items ----------------------------------------------------------------------------------------------------------
## Every world item exists once, with the same uid everywhere: the host's item table (113) replaces each client's own
## at the start (the original's seeded population and ItemScan token pass). Then:
## - PickItem 27 (0x676E3, host arbitrated 0x61F8E): a client asks [27, slot, 0, uid]; the host takes it out of the
##   world and grants it to everyone [27, slot, 1, uid, item] (the requester's grant puts it in its pack) or denies the
##   requester [27, slot, 2, uid] ("Somebody grabs that item before you could get it...", 0x67A77). The host picks for
##   itself without asking (0x67956) and sends the grant. The others see "%s takes %s..." (0x5FD12).
## - DropItem 29 / MoveItem 28 (0x67B54 / 0x67A8B, the maintainer's, unarbitrated): [t, slot, uid, item, holder, bag uid].
##   A new pile or sack is the port's holder 117 (the original gives the dropped item an id in the existing table).
##   "%s drops %s..." (0x60033).
## - DestroyItem 26 (0x68955): a world item consumed or gone; a carried one used up goes to the host's pool for
##   Regenerate 62 (0x5555B: every 5 s a 1-in-13 chance, a pooled item restored into a random sack or chest).
## The diff (`sync_world`) finds what this machine's own screens changed in the world since the last look.
const UID_RANGE := 100000000      # each slot's own item uids start at (slot + 1) x this
const HOLDER_RANGE := 10000000    # each slot's own run-time holder ids (world_items RUNTIME_FROM + slot x this)
const TABLE_HOLDERS := 24         # holders per item-table part (a message stays well under the session's 64 KB cap)
const TABLE_MAX_PARTS := 1024     # an item table never comes in more parts (reassembly cap)
const REGEN_TYPES := [15, 21]     # potions and scrolls: the consumed kinds (0x5027D / 0x50449) the pool takes
var known := {}                   # uid -> [holder id, bag uid]: the world as last seen or sent
var pending := {}                 # client: uid -> the item asked for (still in the world here)
var use_on_grant := {}            # client: uids asked for by a right click's use: used once granted
var equip_on_grant := {}          # client: uid -> where it was dropped on the doll (-1 the portrait, else the slot): equipped once granted
var pool: Array = []              # host: consumed items waiting for Regenerate
var table_applied := false
var _table_parts: Array = []
var _regen_ms := 0.0
var regen_rng := RandomNumberGenerator.new()
var dropped_for_leavers: Array = []   # tests: what the host put down for players who left
var _quiet := false
var _strip_after_table := false   # a reconnect's own pack is checked against the world once the table is in


func _items() -> Node:
	return level.get("world_items") if level != null else null


## The start (host): the item table in parts; every machine: its own uid and holder id ranges, the known map.
func begin_items() -> void:
	var wi := _items()
	if wi == null:
		return
	regen_rng.randomize()
	if Items.next_uid() < (my_slot() + 1) * UID_RANGE:
		Items.set_next_uid((my_slot() + 1) * UID_RANGE)
	if net.rejoined and not net.dropped_in:
		_strip_after_table = true   # the pack keeps its uids (already this slot's or the world's) to be checked
	else:
		_reuid_own()
	wi.id_floor(wi.RUNTIME_FROM + my_slot() * HOLDER_RANGE)
	if is_host():
		send_item_table(-1)
		track_placed()
	known = wi.world_map()


## The own carried items get uids from this slot's range (a client's creation uids could equal the host's level ones).
func _reuid_own() -> void:
	var p := own_player()
	if p == null or p.get("inventory") == null:
		return
	_reuid_list(p.inventory.items)


static func _reuid_list(list: Array) -> void:
	for it: Variant in list:
		if it is Dictionary:
			it["uid"] = Items.uid()
			if (it as Dictionary).get("contents") is Array:
				_reuid_list(it["contents"])


func send_item_table(to_slot: int) -> void:
	var snap: Dictionary = _items().snapshot()
	var ids: Array = (snap["holders"] as Dictionary).keys()
	var parts := maxi(ceili(ids.size() / float(TABLE_HOLDERS)), 1)
	for k in parts:
		var chunk := {}
		for id: int in ids.slice(k * TABLE_HOLDERS, (k + 1) * TABLE_HOLDERS):
			chunk[id] = snap["holders"][id]
		send([T.ITEM_TABLE, my_slot(), chunk, k, parts, int(snap.get("next_id", 0))], to_slot)


func _apply_item_table(a: Array) -> void:
	if is_host() or a.size() < 6 or not (a[2] is Dictionary):
		return
	if int(a[3]) == 0:
		_table_parts = []
	if _table_parts.size() >= TABLE_MAX_PARTS:
		_table_parts = []   # a broken stream, dropped (reassembly cap)
		return
	_table_parts.append(a[2])
	if int(a[3]) < int(a[4]) - 1:
		return
	var all := {}
	for c: Dictionary in _table_parts:
		all.merge(c)
	_table_parts = []
	var wi := _items()
	applying = true
	wi.restore({"holders": all, "next_id": 0, "last_dropped": -1})
	applying = false
	wi.id_floor(wi.RUNTIME_FROM + my_slot() * HOLDER_RANGE)
	pending.clear()
	for k: String in waits.keys():
		if k.begins_with("pick"):
			waits.erase(k)   # the table answers every pick-up still out
	if _strip_after_table:
		_strip_after_table = false
		strip_world_items()
		_reuid_own()   # then the rest takes this slot's uids, as at any start (the world may be a new level's)
	known = wi.world_map()
	table_applied = true


## A run-time holder made on this machine (a drop, a death sack, a regenerated chest): the others make it too.
func holder_added(id: int) -> void:
	var wi := _items()
	if applying or not started or wi == null:
		return
	var info: Dictionary = wi.holder_info(id)
	for it: Variant in info["items"]:
		if it is Dictionary:
			known[int(it.get("uid", -1))] = [id, -1]
	# a loose single item is a player's drop (the line "%s drops %s..."); a sack or chest isn't announced, nor what
	# the host puts down for a player who left (0x60297 prints nothing)
	var msg := [T.HOLDER_ADD, my_slot(), id, info, bool(info["loose"]) and not _quiet and not _respawning]
	if _respawning:
		msg.append(true)   # the port's flag: an item respawn (ITEM RESPAWN)
	send(msg)


func _apply_holder(a: Array) -> void:
	if a.size() < 5 or not (a[3] is Dictionary):
		return
	var wi := _items()
	var lo: int = wi.RUNTIME_FROM + int(a[1]) * HOLDER_RANGE
	if int(a[2]) < lo or int(a[2]) >= lo + HOLDER_RANGE:
		return   # a holder only from its maker's own range
	var respawn: bool = a.size() >= 6 and a[5] == true
	if wi.holders.has(int(a[2])):
		if not respawn or int(a[1]) != 0:
			return   # never over one that exists; only the host's (slot 0) respawn adds to it
		applying = true   # a respawn into the sack still open on a screen here: its items go in
		for it: Variant in (a[3] as Dictionary).get("items", []):
			if it is Dictionary and wi.find_uid(int(it.get("uid", -1))).is_empty():
				wi.put_item((it as Dictionary).duplicate(true), int(a[2]), -1)
		applying = false
	else:
		applying = true
		wi.add_from(int(a[2]), a[3])
		applying = false
	if respawn:
		respawn_cue(int(a[2]))
		_refresh_screen()
	for it: Variant in (a[3] as Dictionary).get("items", []):
		if it is Dictionary:
			known[int(it.get("uid", -1))] = [int(a[2]), -1]
			pending.erase(int(it.get("uid", -1)))
			wait_end("pick%d" % int(it.get("uid", -1)))
			if bool(a[4]) and int(a[1]) != my_slot():
				if _item_notices():
					_say(NetRules.text("drops", "%s drops %s...") % [player_name(int(a[1])), _item_name(it)])


## The requests this machine waits on, key -> the msec they went out (a pick-up "pick<uid>", boarding "board<id>", a
## summon "summon"); net_synch.gd shows the picture once one is older than 1 s.
var waits := {}


func wait_begin(key: String) -> void:
	if not waits.has(key):
		waits[key] = Time.get_ticks_msec()


func wait_end(key: String) -> void:
	waits.erase(key)


func longest_wait_ms() -> float:
	var now := Time.get_ticks_msec()
	var w := 0.0
	for k: String in waits:
		w = maxf(w, float(now - int(waits[k])))
	return w


## the host: a player who left carried `keys` (its last record); each one not already in the world (a death drop
## just before the leave) goes down at `at` by the death-drop rule, quietly. Returns net_flow.drop_list's pairs.
func drop_for_leaver(keys: Array, at: Vector3) -> Array:
	var nf: Node = level.get("net_flow")
	var wi := _items()
	if not is_host() or not started or not net.level_live or nf == null or wi == null or bool(nf.advancing):
		return []
	var in_world: Dictionary = wi.world_map()
	var list := keys.filter(func(it: Dictionary) -> bool: return not in_world.has(int(it.get("uid", -1))))
	_quiet = true
	var out: Array = nf.drop_list(list.map(func(it: Dictionary) -> Dictionary: return it.duplicate(true)), at)
	_quiet = false
	known = wi.world_map()
	dropped_for_leavers.append_array(out)
	return out


## a reconnect: once the host's item table is in, a key or goal item in the own pack that is also in the world
## (what the host put down when this player dropped out: same uid, same kind) leaves the pack, so nothing exists twice.
func strip_world_items() -> int:
	var p := own_player()
	var wi := _items()
	if p == null or wi == null or p.get("inventory") == null:
		return 0
	var n := 0
	for it: Variant in _all_carried(p.inventory.items):
		if not (it is Dictionary) or not (int(it.get("type", -1)) in NetRules.CRITICAL_TYPES):
			continue
		var found: Array = wi.find_uid(int(it.get("uid", -1)))
		if found.is_empty():
			continue
		var same := false
		for w: Variant in _all_carried(wi.holders[int(found[0])]["items"]):
			same = same or (w is Dictionary and int(w.get("uid", -2)) == int(it.get("uid", -1)) and int(w.get("type", -2)) == int(it.get("type", -1)))
		if same:
			p.inventory.remove(it)
			NetFlowScript._erase_nested(p.inventory.items, it)
			n += 1
	if n > 0 and p.has_method("sync_weapon"):
		p.sync_weapon()
	return n


## A reconnect: the story items the host put down for this player are the others' now.
func _strip_put(put: Dictionary) -> void:
	var p := own_player()
	if p == null or p.get("inventory") == null:
		return
	var n := 0
	for it: Dictionary in _all_carried(p.inventory.items):
		var i: int = world.story_index(it)
		if i >= 0 and put.get(int(it.get("uid", -1)), -1) is int and int(put.get(int(it.get("uid", -1)), -1)) == i:
			p.inventory.remove(it)
			NetFlowScript._erase_nested(p.inventory.items, it)
			n += 1
	if n > 0 and p.has_method("sync_weapon"):
		p.sync_weapon()


static func _all_carried(list: Array) -> Array:
	var out := []
	for it: Variant in list:
		if it is Dictionary:
			out.append(it)
			if (it as Dictionary).get("contents") is Array:
				out.append_array(_all_carried(it["contents"]))
	return out


## Client: ask the host for a world item (it stays where it is until the grant). True when asked.
func request_pick(item: Dictionary) -> bool:
	if not started or is_host():
		return false
	var uid := int(item.get("uid", -1))
	if pending.has(uid):
		return true
	pending[uid] = item
	wait_begin("pick%d" % uid)
	send([T.PICK_ITEM, my_slot(), 0, uid])
	return true


func _on_pick(a: Array) -> void:
	if a.size() < 4:
		return
	var slot := int(a[1])
	var uid := int(a[3])
	var wi := _items()
	match int(a[2]):
		0:
			if not is_host():
				return
			var it: Dictionary = wi.take_uid(uid)   # first request wins (0x61F8E)
			if it.is_empty():
				send([T.PICK_ITEM, slot, 2, uid], slot)
				return
			known = wi.world_map()   # a bag's contents went with it
			if world != null and world.checks != null and slot != my_slot():
				world.checks.grant(slot, it)   # the host knows the player has it now
			send([T.PICK_ITEM, slot, 1, uid, it])
			_said_take(slot, it)
		1:
			var it2: Dictionary = wi.take_uid(uid)
			known = wi.world_map()
			if slot == my_slot():
				var mine: Variant = pending.get(uid, null)
				pending.erase(uid)
				wait_end("pick%d" % uid)
				var got: Dictionary = it2 if not it2.is_empty() else (mine if mine is Dictionary else (a[4] if a.size() >= 5 and a[4] is Dictionary else {}))
				_grant(got)
			elif a.size() >= 5 and a[4] is Dictionary:
				_said_take(slot, a[4])
		2:
			if slot == my_slot():
				var asked := pending.has(uid)
				pending.erase(uid)
				use_on_grant.erase(uid)
				equip_on_grant.erase(uid)
				wait_end("pick%d" % uid)
				var dup: Variant = _carried(own_player(), uid)
				if not asked and dup != null:
					own_player().inventory.remove(dup)   # a pick that didn't ask first goes back
				_say(NetRules.text("grabbed", "Somebody grabs that item before you could get it..."))   # 0x67A77
	_refresh_screen()


## A granted item into the own pack (also after the screen closed); one the pack refuses drops at the feet.
func _grant(it: Dictionary) -> void:
	var p := own_player()
	if it.is_empty() or p == null or _carried(p, int(it.get("uid", -1))) != null:
		return
	var msg: String = p.inventory.add(it)
	if msg != "":
		use_on_grant.erase(int(it.get("uid", -1)))
		equip_on_grant.erase(int(it.get("uid", -1)))
		_items().drop_item((p as Node3D).global_position, it)
		known = _items().world_map()
	elif equip_on_grant.has(int(it.get("uid", -1))):
		var at := int(equip_on_grant[int(it.get("uid", -1))])
		equip_on_grant.erase(int(it.get("uid", -1)))
		var scr: Variant = p.get("inventory_screen")
		if scr != null and is_instance_valid(scr):
			if at < 0:
				scr.drop_on_portrait(it)
			else:
				scr.drop_on_slot(it, at)
			scr._after_change()
	elif use_on_grant.has(int(it.get("uid", -1))):
		use_on_grant.erase(int(it.get("uid", -1)))
		var r: Dictionary = p.use_item(it) if p.has_method("use_item") else {}
		if r.get("used", false):
			_say(str(r.get("message", "")))
			sync_world()   # a used-up item leaves the pack: the host's regeneration pool hears of it (player.gd)


func _said_take(slot: int, it: Dictionary) -> void:
	if slot != my_slot() and _item_notices():
		_say(NetRules.text("takes", "%s takes %s...") % [player_name(slot), _item_name(it)])   # 0x5FD12


## What this machine's own screens changed in the world since the last look: picks (the host's own), drops, moves
## and items gone (inventory_screen.gd after every change; world_items.use).
func sync_world() -> void:
	var wi := _items()
	if applying or not started or wi == null:
		return
	var now: Dictionary = wi.world_map()
	var p := own_player()
	for uid: int in known:
		if now.has(uid):
			continue
		var it: Variant = _carried(p, uid)
		if it != null:
			if is_host():
				send([T.PICK_ITEM, my_slot(), 1, uid, it])   # the host picks for itself without asking (0x67956)
			else:
				send([T.PICK_ITEM, my_slot(), 0, uid])   # (a path that didn't ask first) the host still decides
		else:
			send([T.DESTROY_ITEM, my_slot(), uid, {}])
	for uid: int in now:
		var at: Array = now[uid]
		if known.has(uid) and known[uid] == at:
			continue
		var found: Array = wi.find_uid(uid)
		if found.is_empty():
			continue
		send([T.MOVE_ITEM if known.has(uid) else T.DROP_ITEM, my_slot(), uid, found[2], int(at[0]), int(at[1])])
	known = now


static func _carried(p: Node, uid: int) -> Variant:
	if p == null or p.get("inventory") == null:
		return null
	var r := preload("res://scripts/world_items.gd")._find_in(p.inventory.items, uid, -1)
	return r[1] if not r.is_empty() else null


func _on_drop_move(a: Array) -> void:
	if a.size() < 6 or not (a[3] is Dictionary):
		return
	var wi := _items()
	var uid := int(a[2])
	var it: Dictionary = {}
	if int(a[0]) == T.MOVE_ITEM:
		it = wi.take_uid(uid)
		if it.is_empty():
			return   # already granted or taken here: a move creates nothing (no copy)
	elif not wi.find_uid(uid).is_empty():
		return   # it is already in the world here
	else:
		it = (a[3] as Dictionary).duplicate(true)
	applying = true
	var ok: bool = wi.put_item(it, int(a[4]), int(a[5]))
	if not ok:
		# the holder is gone on this machine (an emptied sack removed here): a pile where the dropper stands, so
		# nothing is lost (picks find items by uid)
		var by := actor(int(a[1]))
		wi.drop_item((by as Node3D).global_position if by is Node3D else Vector3.ZERO, it)
		ok = true
	applying = false
	if ok:
		known[uid] = [int(a[4]), int(a[5])]
		if int(a[0]) == T.DROP_ITEM and int(a[1]) != my_slot():
			if _item_notices():
				_say(NetRules.text("drops", "%s drops %s...") % [player_name(int(a[1])), _item_name(it)])   # 0x60033
	_refresh_screen()


## The item-ownership checks apply in PvP games only: in co-op the players are on one side and the level's scripts hand
## out items (dialogue, quests) the host never hears of, so co-op keeps the original's trust.
func _item_checks() -> RefCounted:
	if world == null or world.checks == null:
		return null
	if int(net.settings.get("type", NetRules.Type.DEATHMATCH)) == NetRules.Type.COOP:
		return null
	return world.checks


## A drop puts an item into the world. With HOST CHECKS on, an item new to the world must be one the player owns as the
## host knows it (its checked CHARACTER, what the host handed it since; host_checks.gd take_owned), and the host's copy
## of it is what goes down and on to the others. A move of a world item creates nothing. Checks off: the original's
## trust.
func _drop_ok(from: int, a: Array) -> bool:
	if int(a[0]) != T.DROP_ITEM or a.size() < 6 or not (a[3] is Dictionary):
		return true
	if not _items().find_uid(int(a[2])).is_empty():
		return true   # already in the world here (its holder came first): nothing is made
	var hc: RefCounted = _item_checks()
	if hc == null:
		return true
	var it: Dictionary = hc.take_owned(from, a[3])
	if it.is_empty():
		hc._fail(from, "item", "a drop of an item it doesn't have")
		return false
	it["uid"] = int(a[2])
	a[3] = it
	return true


## A client's new holder (a pile, a sack): a finite place in the world (every mode); with HOST CHECKS on, only items it
## owns go in (its death's class loot too, host_checks.gd loot_ok); none left: no holder.
func _holder_ok(from: int, a: Array) -> bool:
	if a.size() < 5 or not (a[3] is Dictionary) or not NetCodec.pos_ok((a[3] as Dictionary).get("pos")):
		return false
	var hc: RefCounted = _item_checks()
	var list: Variant = (a[3] as Dictionary).get("items", [])
	if hc == null or not (list is Array) or (list as Array).is_empty():
		return true
	var kept := []
	for x: Variant in list:
		if not (x is Dictionary) or not _items().find_uid(int((x as Dictionary).get("uid", -1))).is_empty():
			continue
		var it: Dictionary = hc.take_owned(from, x)
		if it.is_empty():
			it = hc.loot_ok(from, x)
		if it.is_empty():
			hc._fail(from, "item", "an item it doesn't have, put down")
			continue
		it["uid"] = int((x as Dictionary).get("uid", -1))
		kept.append(it)
	if kept.is_empty():
		return false
	a[3]["items"] = kept
	return true


## A carried item used up on this machine (a potion drunk, a scroll learnt): to the host's pool (0x5027D / 0x50449).
func consumed(it: Dictionary) -> void:
	if not started or int(it.get("type", -1)) not in REGEN_TYPES:
		return
	var c := it.duplicate(true)
	c["qty"] = 1
	if is_host():
		pool.append(c)
	else:
		send([T.DESTROY_ITEM, my_slot(), int(c.get("uid", -1)), c])


func _on_destroy(a: Array) -> void:
	if a.size() < 4:
		return
	var uid := int(a[2])
	if known.has(uid):
		_items().take_uid(uid)
		known = _items().world_map()
	if is_host() and a[3] is Dictionary and not (a[3] as Dictionary).is_empty() and int(a[3].get("type", -1)) in REGEN_TYPES:
		pool.append(a[3])
	_refresh_screen()


## Host, every 5 s (0x13241 -> 0x40C9A -> 0x5555B): a 1-in-13 chance that one pooled item comes back, restored
## (condition, magic charges 10), inside a random sack, large or small chest (templates 16-18).
func regen_tick() -> void:
	if not is_host() or pool.is_empty() or regen_rng.randi_range(1, NetRules.REGEN_ONE_IN) != 1:
		return
	var wi := _items()
	var boxes := []
	for id: int in wi.holders:
		if int(wi.holders[id].get("type", -1)) in [16, 17, 18]:
			boxes.append(id)
	if boxes.is_empty():
		return
	var it: Dictionary = pool.pop_at(regen_rng.randi_range(0, pool.size() - 1))
	it["condition"] = int(it.get("max_condition", it.get("condition", 1)))
	if it.get("magic") is Dictionary:
		it["charges"] = 10
	it["uid"] = Items.uid()
	var id: int = boxes[regen_rng.randi_range(0, boxes.size() - 1)]
	wi.put_item(it, id, -1)
	known[int(it["uid"])] = [id, -1]
	send([T.REGENERATE, my_slot(), int(it["uid"]), it, id])


## [62, slot, uid, item, holder] (+ the port's flag: true = an item respawn at its own spot, ITEM RESPAWN below).
func _on_regen(a: Array) -> void:
	if is_host() or a.size() < 5 or not (a[3] is Dictionary):
		return
	if not _items().find_uid(int(a[2])).is_empty():
		return
	if _items().put_item((a[3] as Dictionary).duplicate(true), int(a[4]), -1):
		known[int(a[2])] = [int(a[4]), -1]
		if a.size() >= 6 and a[5] == true:
			respawn_cue(int(a[4]))
		_refresh_screen()


func _process(delta: float) -> void:
	if not started or not is_host():
		return
	_regen_ms += delta * 1000.0
	if _regen_ms >= NetRules.REGEN_MS:
		_regen_ms -= NetRules.REGEN_MS
		regen_tick()
	respawn_step(delta * 1000.0)


# --- ITEM RESPAWN (not original) ------------------------------------------------------------------------------------
## In a deathmatch or flag game (NetRules.competitive) the host notes every item the world holds at the start: the
## level's or map's own (loose or in its containers) and what its "stuff" markers rolled (level_viewer.gd roll_stuff).
## One that leaves the world (taken by a player or bot, used up) comes back after NetRules.item_respawn_ms into the
## same holder, as placed (template, magic, charges, quantity) with new uids: Regenerate 62 with the port's flag, so
## every machine puts it there and shows the original's twinkle (TWINKLE, sound 420) at the spot; an emptied sack that
## went is made again with it (holder 117, flagged the same). Late joiners get it with the item table. Death drops,
## dropped and thrown items, and creatures' sacks come later, so never come back; nor keys and goal items. ITEM
## RESPAWN original (Settings.original_item_respawn, the host's) has none; co-op and single player never do.
const RESPAWN_LOOK_MS := 500.0    # how often the host looks for placed items gone
var placed := {}                  # host: uid -> [holder id, the item as placed]
var came_back := {}               # host: uids of items that came back (the bot harness counts their pickups)
var spots := {}                   # host: holder id -> its holder_info as at the start (an emptied sack is made again)
var respawn_due := {}             # host: placed uid -> the respawn clock when it comes back
var respawn_clock := 0.0
var _respawn_look := 0.0
var _respawning := false
var respawn_cues := 0             # tests: the cues shown on this machine


func respawn_on() -> bool:
	var nf: Node = level.get("net_flow") if level != null else null
	return is_host() and nf != null and nf.competitive() \
		and not bool(net.settings.get("original_item_respawn", Settings.original_item_respawn()))


## The host notes the world's items as placed (once per item; the start, or a test's own set-up after it).
func track_placed() -> void:
	var wi := _items()
	if wi == null or not respawn_on():
		return
	for id: int in wi.holders:
		if not spots.has(id):
			var info: Dictionary = wi.holder_info(id)
			info.erase("items")
			spots[id] = info
		for it: Variant in wi.holders[id]["items"]:
			if it is Dictionary and int(it.get("uid", -1)) >= 0 and not placed.has(int(it["uid"])) \
					and int(it.get("type", -1)) not in NetRules.CRITICAL_TYPES:
				placed[int(it["uid"])] = [id, (it as Dictionary).duplicate(true)]


## The host's clock for the respawns (`_process`; tests step it).
func respawn_step(ms: float) -> void:
	if placed.is_empty() or not respawn_on():
		return
	respawn_clock += ms
	_respawn_look += ms
	if _respawn_look < RESPAWN_LOOK_MS:
		return
	_respawn_look = 0.0
	var here: Dictionary = _items().world_map()
	for uid: int in placed.keys():
		if here.has(uid):
			continue
		if not respawn_due.has(uid):
			respawn_due[uid] = respawn_clock + (PvpExtras.CHEST_RESPAWN_MS if _pvp_chest(int(placed[uid][0])) else NetRules.item_respawn_ms(placed[uid][1]))
		elif respawn_clock >= float(respawn_due[uid]):
			_respawn(uid)


func _respawn(uid: int) -> void:
	var e: Array = placed[uid]
	placed.erase(uid)
	respawn_due.erase(uid)
	var wi := _items()
	var id := int(e[0])
	var it: Dictionary = (e[1] as Dictionary).duplicate(true)
	if _pvp_chest(id):
		# rolled again, of the taken item's grade (a chest keeps its great item and its ordinary ones)
		it = PvpExtras.respawn_roll(e[1], regen_rng, int(level.play_number()) if level.has_method("play_number") else 4)
	elif wi.respawn_codes.has(id):
		# A map's random item comes back rolled again; a set one with `rand` 1 with a new material
		it = wi.item_from(wi.respawn_codes[id], int(level.play_number()) if level.has_method("play_number") else 4)
	_reuid_list([it])
	if wi.holders.has(id):
		if not wi.put_item(it, id, -1):
			return
		known[int(it["uid"])] = [id, -1]
		send([T.REGENERATE, my_slot(), int(it["uid"]), it.duplicate(true), id, true])
		respawn_cue(id)
	elif spots.has(id) and id >= wi.RUNTIME_FROM:
		var info: Dictionary = (spots[id] as Dictionary).duplicate(true)
		info["items"] = [it]
		_respawning = true
		wi.add_from(id, info)   # holder_added sends it (flagged)
		_respawning = false
		respawn_cue(id)
	else:
		return
	placed[int(it["uid"])] = [id, e[1]]
	came_back[int(it["uid"])] = true
	_refresh_screen()


## PVP ITEMS (pvp_extras.gd): a chest the port added, whose items come back later and rolled again.
func _pvp_chest(id: int) -> bool:
	var wi := _items()
	return wi != null and bool(wi.holders.get(id, {}).get("pvp_chest", false))   # a chest stays when emptied


## The original's twinkle and its sound (blood_effect.gd teleport_fx) where an item came back, when in view here: the
## sparkle a sigil shows when it comes back (sigils.gd _twinkle), on the level like the sigil's (not under the holder,
## whose node may be scaled, hidden or freed while it plays).
func respawn_cue(id: int) -> void:
	var wi := _items()
	var h: Dictionary = wi.holders.get(id, {}) if wi != null else {}
	var m: Variant = h.get("mesh")
	if not (m is Node3D) or not (m as Node3D).is_visible_in_tree():
		return
	respawn_cues += 1
	var at: Vector3 = (m as Node3D).global_position
	var cam := (m as Node3D).get_viewport().get_camera_3d()
	var parent: Node = level if level != null and level.is_inside_tree() else (m as Node3D).get_parent()
	BloodEffect.spawn(parent, at, cam.global_position if cam else at, 0.2, "TWINKLE")
	Sound.play_at(BloodEffect.TELEPORT_SOUND, at)


static func _item_name(it: Dictionary) -> String:
	return MagicItems.display_name(it) if MagicItems.is_magic(it) else str(it.get("name", ""))


## in deathmatch, team and flag games the message line carries kills and captures only, not who took or
## dropped what (co-op keeps the original's lines, 0x5FD12 / 0x60033).
func _item_notices() -> bool:
	return net == null or int((net.get("settings") if net.get("settings") is Dictionary else {}).get("type", 2)) == 2


func _say(t: String) -> void:
	var p := own_player()
	if p != null and t != "":
		p.message.emit(t)


func _refresh_screen() -> void:
	var p := own_player()
	var scr: Variant = p.get("inventory_screen") if p != null else null
	if scr != null and is_instance_valid(scr) and scr.visible:
		scr._refresh()


# --- vehicles (Enter 50, Leave 51, granted 52, denied 53; 0x68009 / 0x6269F / 0x682DB) ------------------------------
## The host arbitrates boarding (object +0x19 = occupant slot + 1): a client asks and boards on the grant; anyone else
## trying a taken vehicle hears "Someone already has control of the boat." (0x4D88D). The rider's figure carries the
## vehicle on the other machines (vehicles.gd). The original's relayed grant swaps two fields: not copied.
var riders := {}   # vehicle object id -> the occupant's slot


func _vehicles() -> Node:
	return level.get("vehicles") if level != null else null


func ask_board(id: int, by: Node) -> bool:
	if by != own_player():
		return false
	var ve := _vehicles()
	var e: Dictionary = ve.entry(id)
	var kind := 0x20 if str(e.get("kind", "")) == "balloon" else 0x10
	if riders.has(id) and int(riders[id]) != my_slot():
		_say(NetRules.text("boat_taken", "Someone already has control of the boat."))
		return true
	if is_host():
		_board(my_slot(), id)
		send([T.ENTER_GRANTED, my_slot(), kind, id])
	else:
		wait_begin("board%d" % id)
		send([T.ENTER, my_slot(), kind, id])
	return true


func _board(slot: int, id: int) -> void:
	var ve := _vehicles()
	var e: Dictionary = ve.entry(id)
	if e.is_empty():
		return
	riders[id] = slot
	if slot == my_slot():
		ve.board(id, own_player())
		if str(e.get("kind", "")) != "balloon":
			_say(NetRules.text("boat_you"))   # 0x4D899: the boat's use, once the host grants it
	else:
		var fmt := NetRules.text("boat_other")
		if fmt != "":
			_say(fmt % player_name(slot))   # 0x62885: another player's grant, any vehicle
		var f := actor(slot)
		if f != null:
			f.riding_id = id
			e["rider"] = f


## A player who left the game leaves its vehicle free (the original's leave path clears the occupant with the avatar).
func _free_rides() -> void:
	var ve := _vehicles()
	for id: int in riders.keys():
		if int(riders[id]) != my_slot() and not net.players.has(int(riders[id])):
			riders.erase(id)
			if ve != null and not ve.entry(id).is_empty():
				ve.entry(id)["rider"] = null


func left_vehicle(id: int) -> void:
	riders.erase(id)
	if applying or not started:
		return
	send([T.LEAVE, my_slot(), 0, id])


func _on_vehicle(from: int, a: Array) -> void:
	if a.size() < 4:
		return
	var slot := int(a[1])
	var id := int(a[3])
	var ve := _vehicles()
	if ve == null or ve.entry(id).is_empty():
		return
	match int(a[0]):
		T.ENTER:
			if not is_host():
				return
			if riders.has(id) and int(riders[id]) != slot:
				send([T.ENTER_DENIED, slot, int(a[2]), id], slot)
				return
			_board(slot, id)
			send([T.ENTER_GRANTED, slot, int(a[2]), id])
		T.ENTER_GRANTED:
			if is_host() and from != my_slot():
				return
			if slot == my_slot():
				wait_end("board%d" % id)
			_board(slot, id)
		T.ENTER_DENIED:
			if slot == my_slot():
				wait_end("board%d" % id)
				_say(NetRules.text("boat_taken", "Someone already has control of the boat."))
		T.LEAVE:
			if int(riders.get(id, slot)) != slot:
				return   # only the rider leaves its vehicle
			riders.erase(id)
			var e: Dictionary = ve.entry(id)
			var f := actor(slot)
			if f != null and f != own_player():
				f.riding_id = -1
				if e.get("rider") == f:
					e["rider"] = null
					e["idle_ms"] = 0.0
			if is_host():
				net.relay_game(from, a)


# --- interiors (SubmapChange 55, 0x6842B) and the freeze rule -------------------------------------------------------

func zone_changed(z: String) -> void:
	if applying or not started:
		return
	send([T.SUBMAP, my_slot(), z])


## The zones the other players are in (the host's freeze rule wakes their creatures too).
func player_zones() -> Array:
	var out := []
	if world != null:
		for f: Node in world.figure_list():
			if not out.has(str(f.zone)):
				out.append(str(f.zone))
	return out


func _on_submap(from: int, a: Array) -> void:
	if a.size() < 3:
		return
	var f := actor(int(a[1]))
	if f != null and f != own_player():
		f.zone = str(a[2])
	var it: Node = level.get("interiors")
	if it != null:
		it.apply_zone_to_creatures()
	if is_host():
		net.relay_game(from, a)


func _on_game_items(from: int, a: Array) -> void:
	match int(a[0]):
		T.ENTER, T.ENTER_GRANTED, T.ENTER_DENIED, T.LEAVE:
			_on_vehicle(from, a)
		T.SUBMAP:
			_on_submap(from, a)
		T.ITEM_TABLE:
			_apply_item_table(a)
		T.HOLDER_ADD:
			if is_host() and from != my_slot() and not BotRoster.is_bot(net, from) and not _holder_ok(from, a):
				return   # no place, or nothing in it the player owns
			_apply_holder(a)
			if is_host():
				net.relay_game(from, a)
		T.PICK_ITEM:
			if is_host() and from != my_slot() and (a.size() < 3 or int(a[2]) != 0):
				return   # a client only asks; grants and denials are the host's
			_on_pick(a)
		T.DROP_ITEM, T.MOVE_ITEM:
			if is_host() and from != my_slot() and not BotRoster.is_bot(net, from) and not _drop_ok(from, a):
				return   # an item the player doesn't own (as the host knows it)
			_on_drop_move(a)
			if is_host():
				net.relay_game(from, a)
		T.DESTROY_ITEM:
			if is_host() and from != my_slot() and not BotRoster.is_bot(net, from) and a.size() >= 4 and a[3] is Dictionary and not (a[3] as Dictionary).is_empty():
				var hc: RefCounted = _item_checks()
				if hc != null and _items().find_uid(int(a[2])).is_empty():
					a[3] = hc.take_owned(from, a[3])   # only an owned item goes to the pool
			_on_destroy(a)
			if is_host():
				net.relay_game(from, a)
		T.REGENERATE:
			_on_regen(a)
