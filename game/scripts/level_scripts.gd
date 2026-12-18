extends Node
## A level's own scripted rules. GAME.EXE has no script format: each level's
## rules are code in the per-level hook 0x3E578 (run on every use and when the floor object changes), keyed on
## the play number. They're ported here as small per-level tables, plus the object records that script a level:
## STRU 120 (links fired at load, 0x2383C), STRU 119 (a conversation flag set on first use, 0x53BA7 -> 0x59755)
## and STRU 123 (a group of four levers that starts the level's "spikes" object, 0x4CADC).

const LevelCollision := preload("res://scripts/level_collision.gd")
const CreatureSpecials := preload("res://scripts/creature_specials.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Settings := preload("res://scripts/settings.gd")
const Dialogue := preload("res://scripts/dialogue.gd")
const Spells := preload("res://scripts/spells.gd")

signal advance_requested                       # the level's exit: go on to the next level (0x268A1)
signal ally_calls                             # the last talk raised its ally's figures: her line is due (level_viewer.gd)
signal ending_requested(kind: String, record: int)

## code (0x3E578), by play number: the item-only panel's item, counter panels (named object, item, uses for
## completion), the exit test, and level 1's panel group. Play numbers 2 and 3's exits test the floor plane's texture
## code (below).
const PANEL_ITEMS := {1: 36, 2: 30}
## Each panel's lines (level_flow.json panel_lines, read from GAME.EXE): play 3 says "placed" on a placement short of
## the last and "opened" on the last (0x3E8F7-0x3E92A); play 6 says "placed" on every placement, "opened" too on the
## last, and "needed" when the item isn't carried (0x3EA97 -> 0x3EB1C).
## Play 6's panel never gets the item-only bit (only play 3's branch sets it, 0x3E86C), so any use also runs its own
## controllers (0x4D1D2): it turns and hums from the first use on: "runs".
const COUNTER_PANELS := {3: {"model": "l2spool", "item": 37, "uses": 3, "needs": ["l2but4", "l2but05"]},
	6: {"model": "l6phone", "item": 35, "uses": 3, "needs": [], "placed_always": true, "runs": true}}
## code (0x3E7DA-0x3E83F): play 3's gate doors (5-character compares). A use before the counter panel is complete
## says the "blocked" line and sets the door's item-only bit (+0x13 |= 8), so the use fires nothing, the riddle
## included (the hook runs before the trigger, 0x4D1BB -> 0x4D1CF); once complete a use clears the bit again.
const GATE_DOORS := {3: ["l2dr1", "l2dr2"]}
const LEVER_WINDOW_MS := 3000.0               # code: levers are checked in the first 1000 ms of every 3000 ms
const LEVER_CHECK_MS := 1000.0

var play := 1
var machinery: Node = null
var flags: RefCounted = null                  # talk_flags.gd (the session's)
var objects := {}                             # id -> object dict
var by_node := {}                             # glTF node name -> id
var counter := 0                              # code: player +0x25E, the level's progress counter
var _flag_once := {}                          # object id -> flag name (cleared once used)
var _levers: Array = []
var _spikes := -1
var _clock := 0.0
var _panels_were_moved := false
## The hook's floor inputs. The original calls the hook every frame the player has a floor (0x404FD -> 0x40511) and its
## rules read the floor object [0x16BF48] and the floor plane's texture code ([0x3DADEC] + 2) directly, also on a use;
## the port runs it every physics frame the player is on the floor, when either changes and on every use.
var floor_id := -1                            # code: [0x16BF48], the object stood on (-1 none)
var floor_code := -1                          # the floor face's texture code when it is a special one, else -1
var exit_codes := {}                          # play number -> the exit floor's packed texture name (level_flow.json)
const EXIT_MODEL_3 := "l2a46"                 # code (0x3E93F): play 3's exit object, a 5-character compare
var rope_creature: Node = null                # code [0x16C238]: play 5's creature the rope moves (level_viewer.gd)
const ROPE_MODEL := "belrope"                 # code (0x3E9D0): a 7-character compare
const ROPE_PLAY := 5
const ROPE_TO := Vector3(57.37, 11.37, -209.15)   # code (0x3E9C5-0x3EA20): (5737, -1137, 20915) in Godot metres
## The last level's final rule. The player's +0x241 is set by using the object modelled "l8tbeam" (0x4AC18-0x4AC93, any
## level: only that level has it); +0x2DA is a death timer, set to now + 2000 by that use while the talk flag 0x59A7F
## reads is 0 (with a message line), and to now + 3000 when a conversation whose code starts "ZZ" closes (0x5817E ->
## 0x58205); when it runs out the player dies (0x13520). The final rule itself (0x498C9-0x49A0E) runs in the player's
## attack over the coded flats (final_check).
const BEAM_MODEL := "l8tbeam"
const BEAM_DOOM_MS := 2000.0
const TALK_DOOM_MS := 3000.0
const DOOM_CODE := "ZZ"
const FINAL_CODE := "ZZ1"
const FINAL_RANGE := 90                       # code (0x498FA): within 90 units (0x45F99)
const FINAL_CLOSE := 10                       # code (0x49900): within 10 units the facing test passes
const FINAL_VIEW := 200                       # code (0x49958): in front, < 200 angle units (0x1D14A)
const FINAL_WEAPON_TYPE := 3                  # code (0x499EF)
const FINAL_WEAPON_ID := 0x1F4B               # code (0x499F9)
const KNOCK_UNITS := 300.0                    # code (0x439B8 from 0x49A65): the other coded flats knock back 300
const KNOCK_SPEED := 6.0                      # assumed, as sigils.gd: the knockback is a push over time (m/s)
var beam_used := false                        # code: player +0x241
var doom_at_ms := -1.0                        # code: player +0x2DA (-1 = none), on this script's clock
var _push := {}                               # a knockback in progress: {dir, left (m)}
var _who: Node = null                         # the player the hook last ran for (the floor probe follows it)
var net_shared: Node = null                   # net_shared.gd in a network game (LevelSpecific 58)
var story := false                            # modern co-op (net_coop.gd): the single-player path, per player


func setup(object_list: Array, mach: Node, play_number: int, flag_store: RefCounted) -> void:
	add_to_group("level_scripts")
	machinery = mach
	play = play_number
	flags = flag_store
	for o: Dictionary in object_list:
		var id := int(o["id"])
		objects[id] = o
		by_node[str(o.get("node", ""))] = id
		if o.get("script_flag") != null:
			_flag_once[id] = str(o["script_flag"])
		if o.get("lever") and _levers.size() < 4:
			_levers.append(id)   # code: at most 4
		if _model(id) == "spikes":
			_spikes = id
	if machinery and machinery.has_signal("triggered"):
		machinery.triggered.connect(_on_triggered)
		machinery.gate = _may_trigger
	if machinery:
		machinery.panel_item = int(PANEL_ITEMS.get(play, -1))   # code: only levels 1 and 2 have an item panel rule
		var cp: Dictionary = COUNTER_PANELS.get(play, {})
		for o: Dictionary in object_list:
			# code (0x3E869): a counter panel is item-only, so the normal use never fires it; the hook does
			if not cp.is_empty() and str(o.get("model", "")).to_lower().begins_with(cp["model"]) and machinery.machines.has(int(o["id"])):
				machinery.machines[int(o["id"])]["item_only"] = not cp.get("runs", false)
		for o: Dictionary in object_list:
			if o.get("at_load"):
				if machinery.has_method("snap_links"):
					machinery.snap_links(int(o["id"]))   # code (0x4C7BC): snapped to the end, not run
				else:
					machinery.fire_links(int(o["id"]), null)
	if machinery and machinery.has_signal("blocked"):
		machinery.blocked.connect(func(_id: int, by: Node) -> void: _tell(by, BLOCKED_LINE))
	if play == 1 and machinery and "in_step" in machinery and not Settings.original_anchor_count():
		for id: int in objects:
			if not _halves(id).is_empty():
				machinery.in_step[id] = _halves(id)
	if play == 1:
		_panels_were_moved = _moved("1doorpan") > 0
	var flow: Variant = Data.read_json(Data.levels_dir().path_join("level_flow.json"))
	if flow is Dictionary:
		for k: Variant in (flow.get("exit_textures", {}) as Dictionary):
			exit_codes[int(str(k))] = int(flow["exit_textures"][k].get("code", -1))
	if machinery and play in PANEL_ITEMS and "panel_stages" in machinery:
		machinery.panel_stages = panel_stages(play, flow)
		# The panel's texture per stage (level_flow.json panel_textures; none in older data)
		var tex: Variant = (flow as Dictionary).get("panel_textures", {}) if flow is Dictionary else {}
		if "panel_textures" in machinery and tex is Dictionary and (tex as Dictionary).get(str(play)) is Array:
			machinery.panel_textures = (tex[str(play)] as Array).duplicate()


## Uses an item panel needs on `play`: the panel texture count the level setup
## stores in [0x16BF24] (0x26528 play 1, 0x2658E play 2; read from GAME.EXE into level_flow.json panel_counts) less
## one, the first texture being the panel's starting look. Without the json, the code's counts (6 and 5).
const PANEL_COUNTS := {1: 6, 2: 5}


static func panel_stages(play_number: int, flow: Variant) -> int:
	var counts: Variant = (flow as Dictionary).get("panel_counts") if flow is Dictionary else null
	var n := int(PANEL_COUNTS.get(play_number, 6))
	if counts is Dictionary and (counts as Dictionary).has(str(play_number)):
		n = int(counts[str(play_number)])
	return maxi(n - 1, 1)


## Saved games: the progress counter (player +0x25E), the once-only flags still unused, the clock, the final rule's
## state (player +0x241 / +0x2DA) and level 1's panel state. A knockback in progress is dropped.
func snapshot() -> Dictionary:
	return {"counter": counter, "flag_once": _flag_once, "clock": _clock, "panels_were_moved": _panels_were_moved,
		"beam_used": beam_used, "doom_at_ms": doom_at_ms, "room_open": _room_open}


func restore(d: Dictionary) -> void:
	counter = int(d.get("counter", counter))
	var once: Variant = d.get("flag_once")
	if once is Dictionary:
		_flag_once = once
	_clock = float(d.get("clock", _clock))
	_panels_were_moved = bool(d.get("panels_were_moved", _panels_were_moved))
	beam_used = bool(d.get("beam_used", beam_used))
	_room_open = bool(d.get("room_open", _room_open))
	doom_at_ms = float(d.get("doom_at_ms", -1.0))
	_push = {}
	var cp: Dictionary = COUNTER_PANELS.get(play, {})
	if cp.get("runs", false) and machinery:   # a save from when the panel was item-only
		for id: int in machinery.machines:
			if _model(id).begins_with(cp["model"]):
				machinery.machines[id]["item_only"] = false
				if counter > 0 and not machinery.is_running(id):
					machinery._start_all(machinery.machines[id], false)


func _model(id: int) -> String:
	return str(objects.get(id, {}).get("model", "")).to_lower()


func _moved_id(id: int) -> bool:
	# assumed (0x4C5C0 counts flagged mover controllers on the object and its links): at its far end
	if machinery == null:
		return false
	if machinery.is_open(id):
		return true
	for t in machinery.machines.get(id, {}).get("links", []):
		if machinery.is_open(int(t)):
			return true
	return false


const BLOCKED_LINE := "Something is in the way."
const ANCHORS_LINE := "Not all the anchors are closed."


## An anchor counts for the exit when its halves are joined. Counting any of its parts let a lit pillar alone
## pass (leaving with one anchor open). Settings.original_anchor_count keeps the any-part count.
func _anchor_closed(id: int) -> bool:
	var halves := _halves(id)
	if halves.is_empty() or Settings.original_anchor_count():
		return _moved_id(id)
	return halves.all(func(t: Variant) -> bool: return machinery.is_open(int(t)))


func _halves(id: int) -> Array:
	if machinery == null or not _model(id).begins_with("1doorpan"):
		return []
	return (machinery.machines.get(id, {}).get("links", []) as Array).filter(
		func(t: Variant) -> bool: return _model(int(t)).begins_with("1pow"))


func _anchors_closed() -> int:
	return objects.keys().filter(func(id: int) -> bool:
		return _model(id).begins_with("1doorpan") and _counts("1doorpan", id) and _anchor_closed(id)).size()


## The own player steps onto play 1's exit, the panel done, short of its anchors: a line says why nothing happens
## (port; the original says nothing). Once per step on.
var _noted := false


func exit_note(fid: int, who: Node) -> void:
	if play != 1 or fid < 0 or not _model(fid).begins_with("1zoom"):
		_noted = false
		return
	if _noted or not _panel_done() or _anchors_closed() >= 5:
		return
	_noted = true
	_tell(who, ANCHORS_LINE)


## A line to this machine's own player only.
func _tell(who: Node, line: String) -> void:
	if who != null and is_instance_valid(who) and who.has_signal("message") and not who.is_in_group("net_remote") \
			and who.get("bot") != true:
		who.emit_signal("message", line)


func _moved(prefix: String) -> int:
	var n := 0
	for id: int in objects:
		if _model(id).begins_with(prefix) and _moved_id(id) and _counts(prefix, id):
			n += 1
	return n


## L1 has six "1doorpan" panels; five close an anchor (they link "1pow" movers) and the sixth, in a cave, opens a plain
## door. The code counts all six (0x3E578 by model name), so with that door open the failure never comes and four
## anchors pass the exit. Only anchor panels count; Settings.original_anchor_count keeps all six.
func _counts(prefix: String, id: int) -> bool:
	if prefix != "1doorpan" or Settings.original_anchor_count() or machinery == null:
		return true
	var links: Array = machinery.machines.get(id, {}).get("links", [])
	if links.is_empty():
		return true   # a panel with no links (moves itself) counts as the code does
	for t: Variant in links:
		if _model(int(t)).begins_with("1pow"):
			return true
	return false   # linked, but to no anchor: the cave panel


## The hook after a use of object `id` (code: every use runs 0x3E578 with the object).
func on_use(id: int, who: Node) -> void:
	if who:
		_who = who
	if play == ROPE_PLAY and _model(id).begins_with(ROPE_MODEL):
		if net_shared != null and not net_shared.is_host():
			net_shared.level_specific("rope", id)   # the creature is the host's (a mirror here)
		else:
			_pull_rope()
	if _model(id).begins_with(BEAM_MODEL):
		_use_beam(who)
	if _flag_once.has(id):
		flags.set_flag(_flag_once[id], -1)   # code 0x59755: a global flag, once
		_flag_once.erase(id)
	var cp: Dictionary = COUNTER_PANELS.get(play, {})
	# port fix: a complete panel takes nothing more and says nothing (the original went on counting past 3 and its
	# play 6 panel still asked for all three items)
	if not cp.is_empty() and _model(id).begins_with(cp["model"]) and counter < int(cp["uses"]):
		var all_ready := true
		for need: String in cp["needs"]:
			all_ready = all_ready and _moved(need) > 0
		var inv: RefCounted = who.get("inventory") if who else null
		var item: Variant = null
		if inv:
			for it: Dictionary in inv.items:
				if int(it["type"]) == int(cp["item"]):
					item = it
					break
		if item == null:
			_say(who, "needed")   # play 6 only (play 3 has no such line)
		elif all_ready:
			inv.remove(item)
			counter += 1
			if net_shared != null:
				net_shared.level_specific("counter", id)   # every machine adds one (player +0x25E)
			if cp.get("placed_always", false) or counter < int(cp["uses"]):
				_say(who, "placed")
			if counter >= int(cp["uses"]):
				machinery.fire_links(id, who)
				_say(who, "opened")
	_check(who)


## code (0x3E7DA-0x3E83F, GATE_DOORS): true when the use of `id` is refused before it fires anything (player.gd asks
## before the riddle and the trigger). The gate counts as complete with the shared counter at its uses, so in a
## network game every machine's players get through (the original set its gate flag only on the machine that placed
## the last item).
func refuses_use(id: int, who: Node) -> bool:
	var models: Array = GATE_DOORS.get(play, [])
	var model := _model(id)
	if models.is_empty() or not models.any(func(prefix: String) -> bool: return model.begins_with(prefix)):
		return false
	var m: Dictionary = machinery.machines.get(id, {}) if machinery else {}
	if counter >= int(COUNTER_PANELS.get(play, {}).get("uses", 0)):
		if not m.is_empty():
			m["item_only"] = false
		return false
	_say(who, "blocked")
	if not m.is_empty():
		m["item_only"] = true
	return true


## A line of this play's panels (level_flow.json panel_lines) on the user's message line.
func _say(who: Node, key: String) -> void:
	var all: Variant = CreatureSpecials.flow().get("panel_lines", {})
	var lines: Variant = (all as Dictionary).get(str(play), {}) if all is Dictionary else {}
	var text := str((lines as Dictionary).get(key, "")) if lines is Dictionary else ""
	if text != "" and who != null and who.has_signal("message"):
		who.message.emit(text)


## LevelSpecific from another machine (net_shared.gd): the counter panels' step (0x605A3: plays 3 / 5 / 6 add one to
## the player's +0x25E on every machine, so the count is shared), and the rope on the host.
func apply_shared(kind: String, id: int, by: Node) -> void:
	match kind:
		"counter":
			var cp: Dictionary = COUNTER_PANELS.get(play, {})
			if cp.is_empty() or counter >= int(cp["uses"]):
				return
			counter += 1
			if counter >= int(cp["uses"]):
				machinery.fire_links(id, by)
		"rope":
			if net_shared != null and net_shared.is_host():
				_pull_rope()


## The beam rule sits in the trigger rule itself (0x4AC18 in 0x4ABA1, after only the riddle's use test), so a touch or
## a step on the beam sets +0x241 as a use does: the player walks into it. A use already runs it through on_use (the
## per-level hook), so only the other causes are taken here.
func _on_triggered(id: int, kind: int, by: Node) -> void:
	_note_ally(id, by)
	# a touch repeats while the player stays against it: once the flag is set the rule has nothing new to do
	if kind != 16 and not beam_used and _model(id).begins_with(BEAM_MODEL) and by != null and by.get("team") in [0, 1]:
		_use_beam(by)


## code (0x3E9C5): the rope moves the remembered creature to a fixed spot unless it is already at that height.
func _pull_rope() -> void:
	if rope_creature == null or not is_instance_valid(rope_creature) or not rope_creature.is_inside_tree():
		return
	var at: Vector3 = (rope_creature as Node3D).global_position
	# the port drops it onto the floor there, so "already at that height" is also "already standing there"
	if absf(at.y - ROPE_TO.y) < 0.005 or Vector2(at.x - ROPE_TO.x, at.z - ROPE_TO.z).length() < 0.05:
		return
	if rope_creature.has_method("teleport_to"):
		rope_creature.teleport_to(ROPE_TO)
	else:
		(rope_creature as Node3D).global_position = ROPE_TO


## The last room has no way out, and its fight needs the armour's six pieces and the sword: the scripts' own rules
## (talk/rules.json "Armor" and "Reiver") ask whether the player carries them (0x59AEE); the beam's own line speaks of
## wearing the armour, so here it is worn. Without them the teleporter refuses, with a line that doesn't say why. Whoever
## may take the other way through that talk (its flag) is let in, and in co-op everyone once a teammate went through.
## Settings.original_last_room lets anyone in.
const LAST_ROOM_ARMOUR := [[24, 5010], [25, 5011], [26, 5012], [27, 5013], [28, 5014], [29, 5015]]
const LAST_PLAY := 8
const LAST_ROOM_FLAG := "&ServeDagon"
const NOT_READY_MSG := "You are not ready yet."
const NOT_READY_MS := 4000.0
var _not_ready_at := -NOT_READY_MS
var _room_open := false                       # co-op: a teammate went through


func last_room_ready(who: Node) -> bool:
	if Settings.original_last_room() or _room_open or (net_shared != null and not story) or who == null or who.get("inventory") == null:
		return true
	return _fit_for_last_room(who)


## Modern co-op: who may open the last talk. Its replies end the session for everyone (the armour without the sword) or
## close it for everyone (without the armour), so it is for the player with the armour on and the sword, the one who can
## strike. The others, who may follow into the room, get the teleporter's line.
func last_talk_refused(code: String, who: Node) -> bool:
	return code.to_upper().begins_with(FINAL_CODE) and story and net_shared != null and not Settings.original_last_room() \
			and who != null and who.get("inventory") != null and not _fit_for_last_room(who)


func _fit_for_last_room(who: Node) -> bool:
	if flags != null and int(flags.get_flag(LAST_ROOM_FLAG.trim_prefix("&"), -1)) != 0:
		return true
	var on: Array = who.inventory.worn.values()
	return Dialogue.has_item(who.inventory.items, FINAL_WEAPON_TYPE, FINAL_WEAPON_ID) \
			and LAST_ROOM_ARMOUR.all(func(n: Array) -> bool: return Dialogue.has_item(on, n[0], n[1]))


## The figures the last talk raises (DialogLink_13) belong to a line that is recorded (JM2A21) but that nothing in the
## original plays. Modern: it is heard as that talk closes; a teammate's machine, where no talk is open, plays it as
## the figures rise. Settings.original_last_room: silent.
const ALLY_LINK := 13
var _ally_due := false


func _note_ally(id: int, by: Node) -> void:
	if _ally_due or play != LAST_PLAY or Settings.original_last_room() or not id in machinery.dialog_links.get(ALLY_LINK, []):
		return
	_ally_due = true
	if net_shared != null and (by == null or by.is_in_group("net_remote")):
		ally_calls.emit()


func _may_trigger(id: int, by: Node) -> bool:
	if not _model(id).begins_with(BEAM_MODEL) or last_room_ready(by):
		return true
	if _clock - _not_ready_at >= NOT_READY_MS and by.has_signal("message"):
		_not_ready_at = _clock   # a touch repeats while the player stands against it
		by.message.emit(NOT_READY_MSG)
	return false


func _use_beam(who: Node) -> void:
	if not last_room_ready(who):
		return
	if story and net_shared != null and who != net_shared.own_player():
		_room_open = true
		return   # +0x241 / +0x2DA are each player's own; another machine's player runs its own rule
	beam_used = true
	if net_shared != null and not story:
		advance_requested.emit()   # in network play the beam ends the game (the tally, then the end)
		return
	if not Settings.original_last_room():
		return   # let in (last_room_ready): the flag below is only as fresh as the last talk's start
	var flag := str(CreatureSpecials.flow().get("armor_flag", ""))
	if flag == "" or flags == null or int(flags.get_flag(flag, -1)) != 0:
		return
	var said := str(CreatureSpecials.flow().get("beam_message", ""))
	if said != "" and who != null and who.has_signal("message"):
		who.message.emit(said)
	doom_at_ms = _clock + BEAM_DOOM_MS


## A conversation closed (conversation_screen.gd `closed`): a "ZZ" one starts the 3 s timer.
func on_conversation_closed(code: String) -> void:
	if code.to_upper().begins_with(DOOM_CODE):
		doom_at_ms = _clock + TALK_DOOM_MS
		if _ally_due:
			ally_calls.emit()
	_ally_due = false


## code (0x498C9-0x49A0E), from the player's attack: each coded flat within 90 units, in front and in sight. The one
## coded "ZZ1", with +0x241 and +0x2DA set and the ready weapon of type 3 with magic id 0x1F4B, ends the game ("ending");
## any other coded flat there knocks the player back ("knockback"); "" for nothing. `coded` holds nodes with a
## `talk_code` (the group "coded_flats": coded_flat.gd, the named talker flats; interiors.gd keeps the current zone's).
func final_check(who: Node3D, coded: Array) -> String:
	var result := ""
	for c: Variant in coded:
		if not (c is Node3D) or not is_instance_valid(c) or str(c.get("talk_code") if c.get("talk_code") != null else "") == "":
			continue
		var at: Vector3 = (c as Node3D).global_position
		var d := MonsterMath.dist3d(who.global_position, at)
		if d > FINAL_RANGE:
			continue
		if d > FINAL_CLOSE:
			var off := wrapf(MonsterMath.yaw_to(who.global_position, at) - float(who.get("yaw")), -PI, PI)
			if absf(off) * 2048.0 / TAU >= FINAL_VIEW:
				continue
		var skip: Array[RID] = []
		var own: Variant = c.get("body")
		if own is CollisionObject3D and is_instance_valid(own):
			skip.append((own as CollisionObject3D).get_rid())   # the flat's own body doesn't hide it
		var q := PhysicsRayQueryParameters3D.create(who.global_position + Vector3(0, 0.6, 0), at + Vector3(0, 0.6, 0), 1, skip)
		if not who.get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			continue
		if beam_used and doom_at_ms >= 0.0 and str(c.get("talk_code")).to_upper().begins_with(FINAL_CODE):
			var inv: Variant = who.get("inventory")
			var w: Variant = inv.weapon if inv != null else null
			if w is Dictionary and int(w.get("type", -1)) == FINAL_WEAPON_TYPE and int(w.get("id", -1)) == FINAL_WEAPON_ID:
				ending_requested.emit("final", -1)   # code: [0x1703B7] = 1, the session ends with the video by sex
				return "ending"
			continue
		var dir := Vector3(who.global_position.x - at.x, 0, who.global_position.z - at.z)
		_push = {"dir": dir.normalized() if dir.length() > 0.001 else -who.global_basis.z, "left": KNOCK_UNITS / 100.0, "who": who}
		if who.has_signal("hurt"):
			who.hurt.emit(0, null)   # assumed: the flash is the hurt flash (no damage)
		result = "knockback"
	return result


## The hook when the floor object changes (code: 0x40511 calls it with no object).
func on_floor(node_name: String, who: Node) -> void:
	if who:
		_who = who
	if _probing():
		return   # the floor probe below owns the floor object here (the object of the plane it found)
	floor_id = int(by_node.get(node_name, -1))
	_check(who)


## The hook when the floor face's texture code changes (the floor probe below; tests call it directly).
func set_floor_code(code: int, who: Node) -> void:
	if code == floor_code:
		return
	floor_code = code
	_check(who)


func _panel_done() -> bool:
	for id: int in machinery.machines if machinery else {}:
		if machinery.machines[id].get("done", false):
			return true
	return false


func _on_floor() -> bool:
	return _who != null and is_instance_valid(_who) and _who.is_inside_tree() and _who is CharacterBody3D \
		and (_who as CharacterBody3D).is_on_floor()


func _check(_by: Node) -> void:
	# code: [0x16BF48] is null in the air (the floor rules see no floor); tests drive the floor without a player
	var fid := floor_id if _who == null or not is_instance_valid(_who) or _on_floor() else -1
	match play:
		1:
			var n := _moved("1doorpan")
			if n > 0:
				_panels_were_moved = true
			elif _panels_were_moved:
				_panels_were_moved = false
				ending_requested.emit("failure", -1)   # code: no panel left moved -> the failure ending
				return
			if fid >= 0 and _model(fid).begins_with("1zoom") and _panel_done() and _anchors_closed() >= 5:
				advance_requested.emit()
			elif _who != null and is_instance_valid(_who):
				if fid >= 0:   # -1: in the air, not off it
					exit_note(fid, _who)
		2:
			# code (0x3E78E-0x3E7B9): the floor face's texture is the packed name set at level start ([0x16BF3C],
			# 0x2661F) and the item panel is done (0x16FFB8); no floor object test
			if floor_code >= 0 and floor_code == int(exit_codes.get(2, -2)) and _panel_done():
				advance_requested.emit()
		3:
			# code (0x3E931-0x3E980): the floor object's model starts "l2a46" and the floor face's texture is the packed
			# name; no counter test
			if fid >= 0 and _model(fid).begins_with(EXIT_MODEL_3) and floor_code >= 0 \
					and floor_code == int(exit_codes.get(3, -2)):
				advance_requested.emit()
		4, 5:
			if fid >= 0 and _floor_item_only(fid):   # code (0x3E993): the floor object [0x16BF48]
				advance_requested.emit()
		6:
			if fid >= 0 and counter >= 3 and _floor_item_only(fid):
				advance_requested.emit()


## Whether a player standing at `at` meets this play's exit rule as the host sees it: the floor under it (its object
## and texture code, as the probe below reads them) or, in a network game, the beam within reach (0x4AC4B). The same
## rules as _check, without its side effects.
func exit_at(at: Vector3, space: PhysicsDirectSpaceState3D, exclude: Array = [], slack_m := 0.0) -> bool:
	if space == null and not exit_probe_override.is_valid():
		return false
	if space != null:
		var near := PhysicsShapeQueryParameters3D.new()
		var ball := SphereShape3D.new()
		ball.radius = EXIT_REACH_M + maxf(slack_m, 0.0)
		near.shape = ball
		near.transform = Transform3D(Basis(), at + Vector3(0, 0.6, 0))
		near.exclude = exclude
		for h: Dictionary in space.intersect_shape(near, 16):
			var oid := _object_of(h["collider"], int(h["shape"]))
			if oid >= 0 and _model(oid).begins_with(BEAM_MODEL) and net_shared != null and not story:
				return true
	var offs: Array = [Vector3.ZERO, Vector3(0.4, 0, 0), Vector3(-0.4, 0, 0), Vector3(0, 0, 0.4), Vector3(0, 0, -0.4)]
	if slack_m > 0.0:
		for r: float in [slack_m * 0.5, slack_m]:
			for k in 8:
				offs.append(Vector3(cos(k * PI / 4.0), 0, sin(k * PI / 4.0)) * r)   # lag: a ring around the place
	for off: Vector3 in offs:
		if exit_probe_override.is_valid():
			if bool(exit_probe_override.call(at + off)):
				return true
			continue
		var q := PhysicsRayQueryParameters3D.create(at + off + Vector3(0, 0.5, 0), at + off - Vector3(0, 1.5, 0), 1, exclude)
		q.hit_back_faces = false
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		if exit_rule(_object_of(hit["collider"], int(hit["shape"])), LevelCollision.tex_code(hit["collider"], int(hit["shape"]))):
			return true
	return false


## Tests only: a place -> whether it is exit floor, instead of the floor probe (the beam is still looked for).
var exit_probe_override: Callable = Callable()


const EXIT_REACH_M := 1.5   # how near the beam a player must be (it walks into it; the figure lags)


## This play's exit rule for a floor object `fid` and floor texture code `code` (_check's, pure).
func exit_rule(fid: int, code: int) -> bool:
	match play:
		1:
			return fid >= 0 and _model(fid).begins_with("1zoom") and _panel_done() and _anchors_closed() >= 5
		2:
			return code >= 0 and code == int(exit_codes.get(2, -2)) and _panel_done()
		3:
			return fid >= 0 and _model(fid).begins_with(EXIT_MODEL_3) and code >= 0 and code == int(exit_codes.get(3, -2))
		4, 5:
			return fid >= 0 and _floor_item_only(fid)
		6:
			return fid >= 0 and counter >= 3 and _floor_item_only(fid)
	return false


func _floor_item_only(id: int) -> bool:
	var m: Dictionary = objects.get(id, {}).get("machine") if objects.get(id, {}).get("machine") is Dictionary else {}
	return bool(m.get("item_only", false))


func tick(ms: float) -> void:
	_clock += ms
	if doom_at_ms >= 0.0 and _clock > doom_at_ms:
		doom_at_ms = -1.0
		_doom()
	if _levers.size() < 4 or _spikes < 0 or machinery == null:
		return
	if fmod(_clock, LEVER_WINDOW_MS) >= LEVER_CHECK_MS:
		return
	for id in _levers:
		if not _moved_id(id):
			return
	if not _moved_id(_spikes) and not machinery.is_running(_spikes):
		machinery._force_start(_spikes, null)


## code (0x13541): the timer ran out: the player dies (the death stamp, no damage).
func _doom() -> void:
	if _who == null or not is_instance_valid(_who) or bool(_who.get("dead")):
		return
	if not Settings.original_last_room():
		_strike(_who)
	if _who.has_method("_die"):
		_who.call("_die")
	elif _who.has_method("take_damage"):
		_who.take_damage(1000000, null)


func _physics_process(delta: float) -> void:
	tick(delta * 1000.0)
	_probe_floor()
	# code (0x404FD -> 0x40511): the hook runs every frame the player has a floor, so state that changes on its own
	# (panels finishing or reversing their move) is seen without a use or a floor change
	if _on_floor():
		_check(_who)
	if not _push.is_empty():
		var who: Variant = _push["who"]
		if not is_instance_valid(who) or not (who is CharacterBody3D):
			_push = {}
			return
		var step := minf(KNOCK_SPEED * delta, float(_push["left"]))
		(who as CharacterBody3D).move_and_collide(_push["dir"] * step)
		_push["left"] = float(_push["left"]) - step
		if float(_push["left"]) <= 0.0:
			_push = {}


## The floor face under the player (the original's collision probe, [0x3DADEC]) and its object, on every play, only on
## the floor (in the air there is no floor and the hook doesn't run, 0x404FD).
var _probe_q: PhysicsRayQueryParameters3D = null


var probe_floor := true                       # false: the floor comes only from on_floor / set_floor_code (tests)


func _probing() -> bool:
	# On every play (the original's floor object is always the probe's plane owner). Contacts alone picked either of
	# two coplanar floors (play 1's exit pad sits flush in the floor around it), so the exit could be missed.
	return probe_floor


func _probe_floor() -> void:
	if not _probing() or _who == null or not is_instance_valid(_who) \
			or not _who.is_inside_tree() or not (_who is CharacterBody3D) or not (_who as CharacterBody3D).is_on_floor():
		return
	var body := _who as CharacterBody3D
	if _probe_q == null:
		_probe_q = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1, [body.get_rid()])
		# the floor plane is the one facing up at the player: the port's collision is two-sided, and some exit
		# floors are a face with another face's back a few units above it (play 2's spinning platform)
		_probe_q.hit_back_faces = false
	_probe_q.from = body.global_position + Vector3(0, 0.3, 0)
	_probe_q.to = body.global_position - Vector3(0, 0.6, 0)   # the feet can rest on that back face, above
	_probe_q.exclude = [body.get_rid()]
	var hit := body.get_world_3d().direct_space_state.intersect_ray(_probe_q)
	for i in 3:   # a sack or item lying there is not the floor: look past it
		if hit.is_empty() or not (hit["collider"] as Object).has_meta("world_items"):
			break
		_probe_q.exclude = _probe_q.exclude + [(hit["collider"] as CollisionObject3D).get_rid()]
		hit = body.get_world_3d().direct_space_state.intersect_ray(_probe_q)
	if hit.is_empty():
		return
	var id := _object_of(hit["collider"], int(hit["shape"]))
	var code := LevelCollision.tex_code(hit["collider"], int(hit["shape"]))
	if id == floor_id and code == floor_code:
		return
	floor_id = id   # code: [0x16BF48] is the object owning the plane the probe found ([0x3DADEC])
	floor_code = code
	_check(body)


## The level object a ray hit: a machinery body carries its id, a static shape its node name, a door body sits
## under its mesh.
func _object_of(collider: Object, shape_index: int) -> int:
	if collider == null:
		return -1
	if collider.has_meta("object_id"):
		return int(collider.get_meta("object_id"))
	if collider is CollisionObject3D:
		var co := collider as CollisionObject3D
		var owner_id := co.shape_find_owner(shape_index)
		var cs: Object = co.shape_owner_get_owner(owner_id) if owner_id >= 0 else null
		if cs != null and cs.has_meta("node"):
			return int(by_node.get(str(cs.get_meta("node")), -1))
		var parent := co.get_parent()
		if parent != null:
			return int(by_node.get(String(parent.name), -1))
	return -1


## The death above, shown (Settings.original_last_room: nothing to see): fire leaves the one the talk was with and bursts
## on the player, with the spell's sounds, the hurt flash and the jolt of a heavy blow.
func _strike(who: Node) -> void:
	if not (who is Node3D) or not who.is_inside_tree():
		return
	var Shot: GDScript = load("res://scripts/spell_projectile.gd")
	var at: Vector3 = (who as Node3D).global_position + Vector3(0, 0.6, 0)
	for c: Node in who.get_tree().get_nodes_in_group("coded_flats"):
		if c is Node3D and str(c.get("talk_code")).to_upper().begins_with(DOOM_CODE):
			var from: Vector3 = (c as Node3D).global_position + Vector3(0, 0.3, 0)
			Shot.Impact.spawn(who.get_parent(), from + (at - from).limit_length(0.5), Spells.FIRE)
			Sound.spell_launch(Spells.FIRE, c)
			at += (from - at).limit_length(0.35)   # between the two, in the player's view
			break
	Shot.Impact.spawn(who.get_parent(), at, Spells.FIRE)
	Sound.spell_impact(Spells.FIRE, who)
	if who.has_signal("hurt"):
		who.hurt.emit(int(who.stats.get("wounds", 1)), null)
	if who.has_method("cam_jolt"):
		who.cam_jolt()
