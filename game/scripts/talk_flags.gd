extends RefCounted
## Conversation flags (code 0x1BAE9 / 0x595AC). A flag is a 32-bit hash of its name; values are only ever set to 1 by
## scripts (the item rules rebuild theirs at every start). Global flags (256 in the original) plus per-talker local
## flags (8 per talker), registered from that talker's talkcheck block. Kept for the whole session (saved with the game
## ).

const LOCAL_MAX := 8

var global := {}    # hash -> value
var local := {}     # talker id -> {hash: value}
var counters := {}  # creature type -> conversations so far (code 0x401D44, saved with the flags)
## A co-op game shares the flags scripts set. `listener` hears each change made here (kind "g" a global, "t" a talker's
## local, "l" a local registered, "c" a talk counter; talker, hash, value); `quiet` while the per-player flags are
## rebuilt (the item rules and the sex, dialogue.gd rebuild_flags) or a change from the network is applied.
var listener: Callable
var quiet := false

static var _session: RefCounted = null


## The flags for the whole play session (they carry across levels).
static func session() -> RefCounted:
	if _session == null:
		_session = load("res://scripts/talk_flags.gd").new()
	return _session


## code (0x43CFD -> 0x5ACF2, at a level change and on death): every flag and talk counter goes.
func reset() -> void:
	global.clear()
	local.clear()
	counters.clear()


## Saved games (SAVEVARS 0x3B81-0x8794): the global and local flags and the visit counters.
func snapshot() -> Dictionary:
	return {"global": global, "local": local, "counters": counters}


## In place: the conversation engine (dialogue.gd) keeps references to these dictionaries.
func restore(d: Dictionary) -> void:
	for pair: Array in [[global, d.get("global", {})], [local, d.get("local", {})], [counters, d.get("counters", {})]]:
		(pair[0] as Dictionary).clear()
		if pair[1] is Dictionary:
			(pair[0] as Dictionary).merge((pair[1] as Dictionary).duplicate(true))   # never share a snapshot's dictionaries


## Skip spaces and '&', uppercase, h = rol(h, 4) + c, 32-bit.
static func hash_name(n: String) -> int:
	var h := 0
	for ch in n.to_upper():
		if ch == " " or ch == "&" or ch == "\t":
			continue
		h = ((((h << 4) | (h >> 28)) & 0xFFFFFFFF) + ch.unicode_at(0)) & 0xFFFFFFFF
	return h


## code (0x58B17 / 0x5950C): only a flag that isn't already local to the talker or global becomes local.
func register_local(n: String, talker: int) -> void:
	var slot: Dictionary = local.get_or_add(talker, {})
	var h := hash_name(n)
	if not slot.has(h) and not global.has(h) and slot.size() < LOCAL_MAX:
		slot[h] = 0
		_heard("l", talker, h, 0)


func is_local(n: String, talker: int) -> bool:
	return local.get(talker, {}).has(hash_name(n))


## code: the talker's local copy if it has one, else the global flag (added if new).
func set_flag(n: String, talker: int, value := 1) -> void:
	var h := hash_name(n)
	var slot: Dictionary = local.get(talker, {})
	if slot.has(h):
		slot[h] = value
		_heard("t", talker, h, value)
	else:
		global[h] = value
		_heard("g", talker, h, value)


## code (0x401D44): one more conversation with a creature of `type`; the count before it.
func count_talk(type: int) -> int:
	var n := int(counters.get(type, 0))
	counters[type] = n + 1
	_heard("c", type, 0, n + 1)
	return n


func _heard(kind: String, talker: int, h: int, value: int) -> void:
	if not quiet and listener.is_valid():
		listener.call(kind, talker, h, value)


## A change from another machine, by hash (not heard again).
func apply_change(kind: String, talker: int, h: int, value: int) -> void:
	match kind:
		"g":
			global[h] = value
		"t":
			(local.get_or_add(talker, {}) as Dictionary)[h] = value
		"l":
			var slot: Dictionary = local.get_or_add(talker, {})
			if not slot.has(h) and not global.has(h):
				slot[h] = 0
		"c":
			counters[talker] = maxi(int(counters.get(talker, 0)), value)


func get_flag(n: String, talker: int) -> int:
	var h := hash_name(n)
	var slot: Dictionary = local.get(talker, {})
	if slot.has(h):
		return int(slot[h])
	return int(global.get(h, 0))
