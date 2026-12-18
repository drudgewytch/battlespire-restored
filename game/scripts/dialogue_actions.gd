extends RefCounted
## Conversation actions (GAME.EXE 0x59D62). The keyword is the action up to
## the first `_` or space and is matched by prefix against the original's list, in the original's order (so
## PCTEAMALL is caught by PCTEAM and never runs, and DROPREADYWEAPON is checked before DROP). Parameters are
## `a_b`, or a two-letter creature code then `_n`. Unknown words do nothing, as in the original.

const Items := preload("res://scripts/items.gd")
const Settings := preload("res://scripts/settings.gd")
const Summoning := preload("res://scripts/summoning.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const MonsterCaster := preload("res://scripts/monster_caster.gd")

## code: dispatch order (0x59D62)
const KEYWORDS := ["DROPREADYWEAPON", "PCATTACK", "MONSTERATTACK", "MONSTERWANDER", "MONSTERFLEE",
	"MONSTERRALLY", "MONSTERWAIT", "MONSTERSEEK", "MONSTERGUARD", "MONSTERLEAD", "HEALTHHALF", "PAINSFX", "KILL",
	"PCTEAM", "PCTEAMALL", "SUMMON", "COMMANDALL", "COMMAND", "PUT", "DROP", "TAKE", "DIALOGLINK", "ENDFRAME",
	"TELEPORT"]
const SUMMON_MAX := 16   # the game's own scripts call two at most
const RALLY := 4                 # code: MONSTERRALLY brings 4 of the speaker's kind
const SUMMON_TEAM := 2           # code (0x5A64A): SUMMON and MONSTERRALLY creatures join team 2 (0x48115 +0x22A)
const SCROLL := 21               # code (0x522D7 copies template 21, 0xDF3D7): PUT / DROP of type 21 or 32
const BOOK := 32
const SIGIL := 31                # code (0x52384): a sigil amulet with its record
const GENERIC_ID := 10000        # code: item id 10000 = a plain item of the type

var player: Node = null
var speaker: Node = null
var world_items: Node = null
var machinery: Node = null
var monsters_root: Node = null
var creature_codes: Array = []   # two-letter code per creature type (GAME.EXE 0xF1C86)
var spawner: Callable            # (type: int, at: Vector3) -> Node or null (types not built yet)
var nodes: RefCounted = null     # the level's node network (SUMMON / MONSTERRALLY spots, 0x1A554)
var retarget: Callable           # the level's candidate-list refresh (after PCTEAM)
var kill_on_close := false
var end_frame := -1              # ENDFRAME n: the end-of-session clip
var level := 1
## A co-op game's router, (keyword, action, self) -> true when the action runs elsewhere (on the host, which owns the
## creatures) and not here.
var shared: Callable
var given: Callable              # co-op (net_coop.gd): told of each item PUT gives the player


## code (0x870A9 calls): each keyword is compared over its own length, so a word starting with it is it; these five
## are compared over their first 4 letters only.
const SHORT_COMPARE := {"KILL": 4, "PCTEAM": 4, "PCTEAMALL": 4, "DROP": 4, "TAKE": 4}


static func keyword(action: String) -> String:
	var word := _word(action)
	for kw: String in KEYWORDS:
		if word.begins_with(kw.substr(0, int(SHORT_COMPARE.get(kw, kw.length())))):
			return kw
	# code (0x59D62): the keyword's letters are all compared, so a misspelt one runs nothing (scripts' typos); data fix
	# (TALK DATA, Settings.original_talk_data): a word one letter off exactly one keyword is that keyword
	if not Settings.original_talk_data() and word.length() > 3:
		var near := KEYWORDS.filter(func(kw: String) -> bool: return _one_edit(word, kw))
		if near.size() == 1:
			return str(near[0])
	return ""


## The action's first word (up to the first `_` or space), uppercased.
static func _word(action: String) -> String:
	var word := action.strip_edges()
	var cut := word.length()
	for sep in ["_", " "]:
		var k := word.find(sep)
		if k >= 0:
			cut = mini(cut, k)
	return word.substr(0, cut).to_upper()


static func params(action: String) -> PackedStringArray:
	var word := action.strip_edges()
	var cut := word.length()
	for sep in ["_", " "]:
		var k := word.find(sep)
		if k >= 0:
			cut = mini(cut, k)
	var out := word.substr(cut).replace("_", " ").split(" ", false)
	# code (0x59E2C): SUMMON / COMMAND read a creature code after the word's separator, so "SUMMONxx_n" leaves both
	# parameters unset (scripts' error); the two letters run on after the keyword are the code
	var kw := keyword(action)
	var head := word.substr(0, cut).to_upper()
	if not Settings.original_talk_data() and kw in ["SUMMON", "COMMAND", "COMMANDALL"] and head.begins_with(kw) \
			and head.length() == kw.length() + 2:
		out.insert(0, head.substr(kw.length()))
	return out


static func _one_edit(a: String, b: String) -> bool:
	if a == b or absi(a.length() - b.length()) > 1:
		return false
	var i := 0
	while i < mini(a.length(), b.length()) and a[i] == b[i]:
		i += 1
	if a.length() == b.length():
		return a.substr(i + 1) == b.substr(i + 1)
	if a.length() > b.length():
		return a.substr(i + 1) == b.substr(i)
	return a.substr(i) == b.substr(i + 1)


func _type_of(code: String) -> int:
	return creature_codes.find(code.to_upper())


func _speaker_ok() -> bool:
	return speaker != null and is_instance_valid(speaker) and not speaker.get("dead")


func run(action: String) -> void:
	var kw := keyword(action)
	if kw != "" and shared.is_valid() and shared.call(kw, action, self):
		return
	var p := params(action)
	match kw:
		"DROPREADYWEAPON":
			_drop_weapon()
		"MONSTERATTACK", "MONSTERSEEK":
			_set_state(8)
		"PCATTACK":
			if not Settings.original_talk_data():
				_set_state(8)
		"MONSTERWANDER", "MONSTERFLEE":
			_set_state(14)
		"MONSTERWAIT":
			_set_state(13)
		"MONSTERRALLY":
			if _speaker_here() and speaker.has_method("creature_type"):
				for i in RALLY:
					_spawn(speaker.creature_type())
		"HEALTHHALF":
			# code (0x5A117): health (+0x66) shifted right once, then 0x43996 stamps the red flash (no cry)
			player.stats["wounds"] = int(player.stats["wounds"]) >> 1
			if player.has_signal("hurt"):
				player.hurt.emit(0, null)
		"KILL":
			kill_on_close = true
		"PCTEAM":
			if _speaker_ok():
				speaker.team = player.team   # code (0x5A195): the speaker only; nothing else changes
				if speaker.get("ai") != null:
					speaker.ai.target = null
				if retarget.is_valid():
					retarget.call()   # port: the level's candidate lists follow the new team
		"SUMMON":
			if p.size() >= 2 and _type_of(p[0]) >= 0:
				for i in clampi(int(p[1]), 0, SUMMON_MAX):
					_spawn(_type_of(p[0]))
		"COMMANDALL":
			if p.size() >= 2 and _type_of(p[0]) >= 0 and monsters_root:
				for m in monsters_root.get_children():
					if m.has_method("creature_type") and m.creature_type() == _type_of(p[0]) and not m.dead:
						m.ai.state = int(p[1])
						m.ai.make_aware(player)   # driven by the script: no Stealth check against the player
		"COMMAND":
			if p.size() >= 2:
				_set_state(int(p[1]))
			elif p.size() == 1 and p[0].is_valid_int() and not Settings.original_talk_data():
				_set_state(int(p[0]))   # code: "COMMAND n" without a creature code leaves n unset; state n
		"PUT":
			if p.size() >= 2:
				_put(_item(int(p[0]), int(p[1])))
		"TAKE":
			if p.size() >= 2:
				_take(int(p[0]), int(p[1]))
		"DROP":
			if p.size() >= 2 and world_items and _speaker_here():
				world_items.drop_item(speaker.global_position, _item(int(p[0]), int(p[1])))
		"DIALOGLINK":
			if p.size() >= 1 and machinery:
				machinery.dialog_link(int(p[0]), player)
		"ENDFRAME":
			end_frame = int(p[0]) if p.size() >= 1 else 0
		"TELEPORT":
			if _speaker_ok():
				var n := int(p[0]) if p.size() >= 1 else 0
				if n <= 0:
					speaker.remove_from_level()
				else:
					speaker.hide_for(n)
		_:
			pass   # MONSTERGUARD, MONSTERLEAD, PAINSFX and unknown words: nothing (code)


## The conversation closed: a KILLed speaker leaves the level now (code: on close).
func finish() -> void:
	if kill_on_close and shared.is_valid() and shared.call("KILLNOW", "KILL", self):
		kill_on_close = false
		return
	if kill_on_close and _speaker_ok():
		speaker.remove_from_level()
	kill_on_close = false


func _set_state(n: int) -> void:
	if _speaker_ok() and speaker.get("ai") != null:
		speaker.ai.state = n
		speaker.ai.make_aware(player)   # driven by the script: no Stealth check against the player
		if n == 8 and speaker.ai.has_method("attack_now"):
			speaker.ai.attack_now()   # turned hostile by the talk, it attacks at once


## code (0x5A1E0 SUMMON, 0x5A04D MONSTERRALLY -> 0x5A615): each creature through the summoning spell's spawn (0x47B33
## with team 2, no message): a spot round the PLAYER (0x1A554 from the player's position; 0x5A615 is handed the
## speaker's position but never reads it), on team 2, full health, state 9, for good. Nothing inside an interior
## (0x47BDB) or with no spot. A TELEPORT_0 earlier in the same reply changes nothing.
func _spawn(type: int) -> void:
	if not spawner.is_valid() or player == null or not (player is Node3D):
		return
	if player.has_method("in_interior") and player.in_interior():
		return
	var actors: Array = [player]
	if monsters_root:
		actors += monsters_root.get_children().filter(func(who: Node) -> bool:
			return "dead" in who and not who.dead and not who.get("frozen"))
	var recent: Array = player.get("recent_positions") if player.get("recent_positions") is Array else []
	var at: Variant = Summoning.node_spot(player, nodes, actors, _rng, recent)
	if at == null:
		return
	var m: Node = spawner.call(type, at)
	if m == null:
		return
	m.team = SUMMON_TEAM
	if m.get("ai") != null:
		m.ai.state = 9
	if retarget.is_valid():
		retarget.call()


var _rng := RandomNumberGenerator.new()


## The speaker's node is still there to give a position (gone or not).
func _speaker_here() -> bool:
	return speaker != null and is_instance_valid(speaker) and speaker is Node3D


## code (0x5A791): PUT / DROP's item. Template 21 or 32: a Scroll reading `id` (0x522D7, template 21 either way);
## 31: the sigil amulet with record `id` (0x52384); another id than 10000: the template with record `id` (0x5261A);
## 10000: a plain item of the template, its material rolled for the level (0x521AB -> 0x51634).
func _item(type: int, id: int) -> Dictionary:
	if world_items != null and world_items.has_method("item_from"):
		var lvl: int = MonsterCaster.level_number
		if type == SCROLL or type == BOOK:
			return world_items.readable(SCROLL, id)
		if type == SIGIL:
			return world_items.item_from({"kind": "sigil", "magic": id}, lvl)
		if id != GENERIC_ID:
			return world_items.item_from({"kind": "magic", "type": type, "magic": id}, lvl)
		return world_items.item_from({"kind": "plain", "type": type}, lvl)
	var it := Items.make(type, 0, 0)
	if id != GENERIC_ID:
		it["id"] = id
	return it


## Into the player's pack; if it's too heavy it goes on the floor at the player instead (never lost: assumed).
func _put(it: Dictionary) -> void:
	if given.is_valid():
		given.call(it)
	var msg: String = player.inventory.add(it)
	if msg != "":
		player.message.emit(msg)
		if world_items:
			world_items.drop_item(player.global_position, it)


func _take(type: int, id: int) -> void:
	for it: Dictionary in player.inventory.items:
		if int(it["type"]) == type and (id == GENERIC_ID or int(it.get("id", -1)) == id):
			player.inventory.remove(it)
			player.sync_weapon()
			return


## code: the player drops the ready weapon at their feet, with the original's message.
func _drop_weapon() -> void:
	var inv: RefCounted = player.inventory
	if inv == null or inv.weapon == null:
		return
	var w: Dictionary = inv.weapon
	inv.remove(w)
	player.combat.ready_weapon(-1)
	player.message.emit("You comply and drop your weapon on the ground.")
	if world_items:
		world_items.drop_item(player.global_position, w)
