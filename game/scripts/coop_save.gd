extends RefCounted
## Co-op saves. The original refuses saving and loading in any network game ("Not during network play!", 0x2EF77 /
## 0x2EFB1); CO-OP = ORIGINAL keeps that. In a modern co-op game the host saves and loads with the format and slots
## (save_game.gd):
## - the save is the host's world (level_viewer.gd save_state) with `state.coop` = {"players": {character key: {"name",
##   "record"}}}, every player's own record (player.gd snapshot) gathered from its machine, and the host's record as
##   `state.player` too (so a single-player load plays it as the host's character)
## - a load re-forms the group: every machine goes to the save's map (the next level's path: the room, then the
##   start), the host's world comes from the save (clients get it by the start's tables and a resync), and each
##   player whose character is in the save gets that record at the start; a player whose character isn't keeps its
##   own; records with no player stay in `absent` and go into the next save (the drop-in can fill them).
## Characters are matched by `char_key`: the character's name (NAME THYSELF) and sex, case ignored.

const SaveCodec := preload("res://scripts/save_codec.gd")
const NetCodec := preload("res://scripts/net_codec.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const T := NetCodec.T

static var pending_record: Dictionary = {}   # this machine's record from a co-op load, for the next start
static var absent: Dictionary = {}           # host: key -> {name, record} of saved players not in the game
static var loading := false                  # a co-op load is under way (the next start applies the records)
static var my_claim := ""                    # the saved character this player claimed (its key)
static var resume_data: Dictionary = {}      # host: the save a co-op game is being hosted from (LOAD SAVE)
const CLAIM_TAKEN := "That character is already in the game."


## Host, LOAD SAVE on the co-op list: the game will start from `data`; every saved character waits in `absent` to be
## claimed. A save that knows no PCs (single player, or older) is this PC's character.
static func host_resume(data: Dictionary, net: Node) -> String:
	if map_row_for(str(data.get("level", ""))).is_empty():
		return "not_coop_map"
	var state: Dictionary = data.get("state", {})
	var party := party_of(state)
	if not has_pcs(party) and state.get("player") is Dictionary and (state["player"] as Dictionary).get("stats") is Dictionary:
		var k := char_key(state["player"]["stats"])
		if party.has(k):
			party[k]["pc"] = str(net.my_key())
	for e: Dictionary in party.values():
		if str(e.get("level", "")) == "":
			e["level"] = str(data.get("level", "")).to_upper()
	absent = party
	resume_data = data
	return ""


## The world a game from a save starts with (app.gd start_network_game): the save without a player record (each
## player's own comes by its claim at the start).
static func take_resume() -> Dictionary:
	if resume_data.is_empty():
		return {}
	var d: Dictionary = resume_data.duplicate(true)
	resume_data = {}
	(d.get("state", {}) as Dictionary).erase("player")
	return d


static func char_key(stats: Dictionary) -> String:
	var n := str(stats.get("name", "")).strip_edges().to_lower()
	if n == "":
		n = str(stats.get("class_name", "")).strip_edges().to_lower()
	return "%s|%s" % [n, str(stats.get("sex", "M")).to_upper()]


## A record as bytes on the wire (save_codec text, gzip) and back.
static func pack(rec: Dictionary) -> PackedByteArray:
	return SaveCodec.to_text(rec).to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)


## What a record's message may claim (a real one is a few hundred KB of text in 1 or 2 parts).
const MAX_PARTS := 64
const MAX_RAW := 8 << 20

static func parts_ok(parts: Variant, size: Variant, chunk: Variant, most: int) -> bool:
	return parts is int and parts >= 1 and parts <= MAX_PARTS and size is int and size >= 1 and size <= MAX_RAW \
		and chunk is PackedByteArray and (chunk as PackedByteArray).size() <= most


static func unpack(b: PackedByteArray, size: int) -> Variant:
	if size < 1 or size > MAX_RAW:
		return null
	var raw := b.decompress(size, FileAccess.COMPRESSION_GZIP)
	return SaveCodec.from_text(raw.get_string_from_utf8())


static func chunks(b: PackedByteArray, n: int) -> Array:
	var out := []
	var i := 0
	while i < b.size():
		out.append(b.slice(i, i + n))
		i += n
	if out.is_empty():
		out.append(PackedByteArray())
	return out


static func join(parts: Array) -> PackedByteArray:
	var b := PackedByteArray()
	for p: Variant in parts:
		if p is PackedByteArray:
			b.append_array(p)
	return b


## The records of `party` (key -> {name, record}) matched to the players present (slot -> key): {slot: record},
## and what is left over (key -> entry).
static func match_party(party: Dictionary, present: Dictionary) -> Array:
	var got := {}
	var left := party.duplicate()
	for s: int in present:
		var k := str(present[s])
		if left.has(k):
			got[s] = (left[k] as Dictionary).get("record", {})
			left.erase(k)
	return [got, left]


## The records matched to the players present by the PC (install key) each was saved from (`present`: slot -> install
## key). [got: slot -> character key, left: key -> entry].
static func match_by_pc(party: Dictionary, present: Dictionary) -> Array:
	var got := {}
	var left := party.duplicate()
	for s: int in present:
		var pc := str(present[s])
		if pc == "":
			continue
		for k: String in left.keys():
			if str((left[k] as Dictionary).get("pc", "")) == pc:
				got[s] = k
				left.erase(k)
				break
	return [got, left]


## A saved PC as the joiners see it: salted, so the install key itself never leaves the host.
static func pc_hash(pc: String, salt: String) -> String:
	return "" if pc == "" else (pc + "|" + salt).sha256_text()


## Whether any record of the party knows its PC (saves from before the resume change, and single-player ones, don't).
static func has_pcs(party: Dictionary) -> bool:
	for k: String in party:
		if str((party[k] as Dictionary).get("pc", "")) != "":
			return true
	return false


## The unclaimed saved characters as the joiners' list (Net.settings["resume"]): no records, no install keys.
static func resume_list(party: Dictionary, salt: String) -> Array:
	var out := []
	var keys: Array = party.keys()
	keys.sort()
	for k: String in keys:
		var e: Dictionary = party[k]
		var st: Dictionary = (e.get("record", {}) as Dictionary).get("stats", {})
		out.append({"key": k, "name": str(e.get("name", st.get("name", ""))), "sex": str(st.get("sex", "M")),
			"race": int(st.get("race", 0)), "face": (st.get("face", [0, 1, 1]) as Array).duplicate(),
			"class_name": str(st.get("class_name", "")), "level_no": int(st.get("level", 1)),
			"pc_hash": pc_hash(str(e.get("pc", "")), salt)})
	return out


## The party of a save's state ({} for a single-player save: its one record, by its character).
## The co-op catalogue row of a save's level file ({} when the level isn't a co-op map).
static func map_row_for(file: String) -> Dictionary:
	for r: Dictionary in MapCatalogue.for_type(NetRules.Type.COOP):
		if str(r.get("file", "")).to_upper() == file.to_upper():
			var out := r.duplicate()
			out["hash"] = MapCatalogue.content_hash(r)
			return out
	return {}


static func party_of(state: Dictionary) -> Dictionary:
	var c: Variant = state.get("coop")
	if c is Dictionary and (c as Dictionary).get("players") is Dictionary:
		return (c["players"] as Dictionary).duplicate()
	var p: Variant = state.get("player")
	if p is Dictionary and (p as Dictionary).get("stats") is Dictionary:
		return {char_key(p["stats"]): {"name": str(p["stats"].get("name", "")), "record": p}}
	return {}


# --- the game side (net_coop.gd calls these) -------------------------------------------------------------------------

## Host: every present player's record (2 s at most; a player who doesn't answer is left out), the absent ones kept
## from the last load. key -> {name, record}.
static func gather(nc: Node) -> Dictionary:
	var party := absent.duplicate()
	var p: Node = nc.own_player()
	if p != null:
		party[char_key(p.stats)] = {"name": str(p.stats.get("name", "")), "record": p.snapshot(), "pc": str(nc.net.my_key()),
			"level": _level_of(nc)}
		_store_personal(nc)
	if nc.net.players.size() <= 1:
		return party
	nc.save_token += 1
	var token: int = nc.save_token
	nc.save_wait[token] = {}
	nc.send([T.COOP, nc.my_slot(), "save_ask", token])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < nc.SAVE_WAIT_MS:
		await nc.get_tree().process_frame
		if not is_instance_valid(nc):
			return party
		if _all_in(nc, token):
			break
	var got: Dictionary = nc.save_wait.get(token, {})
	nc.save_wait.erase(token)
	for s: int in got:
		var e: Dictionary = got[s]
		if int(e.get("have", 0)) < int(e.get("parts", 1)):
			continue
		var rec: Variant = unpack(join(e["chunks"]), int(e.get("size", 0)))
		if rec is Dictionary:
			party[party_key(party, str(e["key"]), str(nc.net.slot_key(s)))] = {"name": str(e.get("name", "")), "record": rec, "pc": str(nc.net.slot_key(s)),
				"level": _level_of(nc)}
	return party


## The place of PC `pc`'s character `key` in the party: never another PC's (two friends' characters may share a name).
static func party_key(party: Dictionary, key: String, pc: String) -> String:
	var k := key.left(80)
	var n := 2
	while party.has(k) and str((party[k] as Dictionary).get("pc", "")) not in ["", pc]:
		k = "%s|%d" % [key.left(80), n]
		n += 1
	return k


static func _level_of(nc: Node) -> String:
	return str(nc.level.get("level_name")).to_upper() if nc.level != null else ""


static func _all_in(nc: Node, token: int) -> bool:
	var got: Dictionary = nc.save_wait.get(token, {})
	for s: int in nc.net.players:
		if s == nc.my_slot():
			continue
		var e: Dictionary = got.get(s, {})
		if e.is_empty() or int(e.get("have", 0)) < int(e.get("parts", 1)):
			return false
	return true


## This machine's record to the host, in parts.
static func send_record(nc: Node, token: int) -> void:
	var p: Node = nc.own_player()
	if p == null:
		return
	_store_personal(nc)
	var raw := SaveCodec.to_text(p.snapshot()).to_utf8_buffer()
	var b := raw.compress(FileAccess.COMPRESSION_GZIP)
	var parts := chunks(b, nc.CHUNK)
	for i in parts.size():
		nc.send([T.COOP, nc.my_slot(), "save_rec", token, char_key(p.stats), str(p.stats.get("name", "")),
			i, parts.size(), raw.size(), parts[i]])


## Host: a co-op load of `data` (a save_game.gd read). The records go to their players first, then "load" moves
## everyone to the save's map. Returns "" or why not ("not_coop_map").
static func host_load(nc: Node, data: Dictionary, map_row: Dictionary) -> String:
	if map_row.is_empty():
		return "not_coop_map"
	var state: Dictionary = data.get("state", {})
	nc.net.story_put.clear()   # the save's world: nothing is lying there for anyone who left
	var party := party_of(state)
	var p: Node = nc.own_player()
	var m := claim_present(nc, party, state)
	var got: Dictionary = m[0]
	absent = m[1]
	for e: Dictionary in absent.values():
		if str(e.get("level", "")) == "":
			e["level"] = str(data.get("level", "")).to_upper()   # an older save's records: its level
	refresh_list(nc)
	for s: int in got:
		if s == nc.my_slot():
			continue
		var raw := SaveCodec.to_text(got[s]).to_utf8_buffer()
		var parts := chunks(raw.compress(FileAccess.COMPRESSION_GZIP), nc.CHUNK)
		for i in parts.size():
			nc.send([T.COOP, 0, "rec", s, i, parts.size(), raw.size(), parts[i]], s)
	# the host's own: the save's player record is this player's matched one, else its own as it is now
	var mine: Variant = got.get(nc.my_slot())
	if p != null:
		state["player"] = mine if mine is Dictionary else p.snapshot()
	pending_record = mine if mine is Dictionary else {}
	nc.send([T.COOP, 0, "load", str(map_row.get("file", "")), int(map_row.get("play", 1)), str(map_row.get("id", "")),
		str(map_row.get("hash", ""))])
	loading = true
	return ""


## The players present matched to a save's records by their PCs ([slot -> record, key -> unclaimed entry]). A save that
## knows no PC (single player, or older) gives the host its `state.player`.
static func claim_present(nc: Node, party: Dictionary, state: Dictionary) -> Array:
	var present := {nc.my_slot(): str(nc.net.my_key())}
	for s: int in nc.net.players:
		if s != nc.my_slot():
			present[s] = str(nc.net.slot_key(s))
	var got := {}
	var left := party.duplicate()
	if has_pcs(party):
		var m := match_by_pc(party, present)
		left = m[1]
		for s: int in m[0]:
			got[s] = (party[m[0][s]] as Dictionary).get("record", {})
	elif state.get("player") is Dictionary and (state["player"] as Dictionary).get("stats") is Dictionary:
		got[nc.my_slot()] = state["player"]
		left.erase(char_key(state["player"]["stats"]))
	return [got, left]


## Host: the joiners' list of the unclaimed saved characters (Net.settings, sent at every join).
static func refresh_list(nc: Node) -> void:
	if nc.net == null:
		return
	if absent.is_empty():
		nc.net.settings.erase("resume")
		return
	var salt := str(nc.net.settings.get("resume_salt", ""))
	if salt == "":
		salt = "%08x%08x" % [randi(), randi()]
		nc.net.settings["resume_salt"] = salt
	nc.net.settings["resume"] = resume_list(absent, salt)


## Every co-op save also writes each machine's own personal save (the level it is on).
static func _store_personal(nc: Node) -> void:
	var lv: Node = nc.level
	if lv != null and lv.has_method("store_personal"):
		lv.store_personal(int(lv.play_number()), str(lv.level_name))


static func on_message(nc: Node, slot: int, kind: String, a: Array) -> void:
	match kind:
		"save_ask":
			if not nc.is_host() and a.size() >= 4:
				send_record(nc, int(a[3]))
		"save_rec":
			if nc.is_host() and a.size() >= 10 and nc.save_wait.has(int(a[3])) and parts_ok(a[7], a[8], a[9], nc.CHUNK):
				var w: Dictionary = nc.save_wait[int(a[3])]
				var e: Dictionary = w.get_or_add(slot, {"chunks": [], "have": 0})
				var parts := int(a[7])
				if (e["chunks"] as Array).size() != parts:
					e["chunks"] = []
					(e["chunks"] as Array).resize(parts)
				var i := int(a[6])
				if i >= 0 and i < parts and e["chunks"][i] == null:
					e["chunks"][i] = a[9]
					e["have"] = int(e["have"]) + 1
				e["parts"] = parts
				e["key"] = str(a[4])
				e["name"] = str(a[5])
				e["size"] = int(a[8])
		"key":
			if nc.is_host() and a.size() >= 4:
				nc.keys[slot] = str(a[3])   # no longer claims a saved character (the PC or a pick does)
		"claim":
			if nc.is_host() and a.size() >= 4 and slot != nc.my_slot():
				claim(nc, slot, str(a[3]))
		"claim_no":
			if not nc.is_host() and a.size() >= 4 and int(a[3]) == nc.my_slot():
				my_claim = ""
				nc.level._on_net_message(CLAIM_TAKEN)
		"drec":
			if not nc.is_host() and a.size() >= 8 and int(a[3]) == nc.my_slot() and nc.claimed != "" \
					and parts_ok(a[5], a[6], a[7], nc.CHUNK):   # only what this player asked for
				var parts := int(a[5])
				if nc.drec_parts.get("parts", -1) != parts:
					nc.drec_parts = {"parts": parts, "chunks": [], "have": 0, "size": int(a[6])}
					(nc.drec_parts["chunks"] as Array).resize(parts)
				var i := int(a[4])
				if i >= 0 and i < parts and nc.drec_parts["chunks"][i] == null:
					nc.drec_parts["chunks"][i] = a[7]
					nc.drec_parts["have"] = int(nc.drec_parts["have"]) + 1
				if int(nc.drec_parts["have"]) == parts:
					var rec: Variant = unpack(join(nc.drec_parts["chunks"]), int(nc.drec_parts["size"]))
					nc.drec_parts = {}
					var want := str(nc.claimed)
					nc.claimed = ""
					if rec is Dictionary and rec.get("stats") is Dictionary and (want + "|").begins_with(char_key(rec["stats"]) + "|"):
						apply_live(nc, rec, a.size() >= 9 and int(a[8]) == 1)
		"rec":
			if not nc.is_host() and a.size() >= 8 and int(a[3]) == nc.my_slot() and parts_ok(a[5], a[6], a[7], nc.CHUNK):
				var parts := int(a[5])
				if nc.rec_parts.get("parts", -1) != parts:
					nc.rec_parts = {"parts": parts, "chunks": [], "have": 0, "size": int(a[6])}
					(nc.rec_parts["chunks"] as Array).resize(parts)
				var i := int(a[4])
				if i >= 0 and i < parts and nc.rec_parts["chunks"][i] == null:
					nc.rec_parts["chunks"][i] = a[7]
					nc.rec_parts["have"] = int(nc.rec_parts["have"]) + 1
				if int(nc.rec_parts["have"]) == parts:
					var rec: Variant = unpack(join(nc.rec_parts["chunks"]), int(nc.rec_parts["size"]))
					pending_record = rec if rec is Dictionary else {}
					nc.rec_parts = {}
		"load":
			if not nc.is_host() and a.size() >= 7:
				if not (nc.rec_parts as Dictionary).is_empty():
					pending_record = {}   # the record didn't arrive whole: the own character goes on
				loading = true
				nc.go_to_load(str(a[3]), int(a[4]), str(a[5]), str(a[6]), {})


## Host, a player joined the running game with a character the last co-op load kept in `absent`: the record goes to it
## in parts ("drec") and leaves `absent` (the next save gathers it from the player itself). the saved place goes with
## it when the record was saved on the level being played.
static func give_absent(nc: Node, slot: int, key: String) -> void:
	var e: Dictionary = absent[key]
	var rec: Dictionary = e.get("record", {})
	var keep := 1 if str(e.get("level", "")) != "" and str(e.get("level", "")) == _level_of(nc) else 0
	absent.erase(key)
	refresh_list(nc)
	if slot == nc.my_slot():
		apply_live(nc, rec, keep == 1)   # the host's own claim
		return
	var raw := SaveCodec.to_text(rec).to_utf8_buffer()
	var parts := chunks(raw.compress(FileAccess.COMPRESSION_GZIP), nc.CHUNK)
	for i in parts.size():
		nc.send([T.COOP, 0, "drec", slot, i, parts.size(), raw.size(), parts[i], keep], slot)


## A player's claim of a saved character (YOUR CHARACTERS' saved-game row, or its PC): the record if nobody has it yet,
## else CLAIM_TAKEN.
static func claim(nc: Node, slot: int, key: String) -> void:
	var pc := str(nc.net.my_key()) if slot == nc.my_slot() else str(nc.net.slot_key(slot))
	if absent.has(key) and may_have(absent[key], pc):
		give_absent(nc, slot, key)
	elif slot == nc.my_slot():
		nc.level._on_net_message(CLAIM_TAKEN)
	else:
		nc.send([T.COOP, 0, "claim_no", slot], slot)


## A saved character goes only to the PC that made it (an older save that doesn't know the PC: to anyone).
static func may_have(e: Dictionary, pc: String) -> bool:
	return str(e.get("pc", "")) in ["", pc]


## The stand-in a claiming player starts with until its record comes (a fresh character with the saved one's name,
## sex, race and face).
static func claim_carry(e: Dictionary) -> Dictionary:
	var CharacterMaker: GDScript = load("res://scripts/character_maker.gd")
	var who := {"name": str(e.get("name", "")), "sex": str(e.get("sex", "M")), "race": int(e.get("race", 0)),
		"face": (e.get("face", [0, 1, 1]) as Array).duplicate()}
	var carry: Dictionary = CharacterMaker.finalize(CharacterMaker.new_class(who), {"equipment": [], "magic": []}, 1)
	var st: Dictionary = carry["stats"]
	st["name"] = str(e.get("name", ""))
	st["sex"] = str(e.get("sex", "M"))
	st["race"] = int(e.get("race", 0))
	st["face"] = (e.get("face", [0, 1, 1]) as Array).duplicate()
	carry["claim"] = str(e.get("key", ""))
	my_claim = str(e.get("key", ""))
	return carry


## A drop-in's saved record on its body as it stands: the place, view and ride stay the start's (unless `keep_place`:
## the record's own level). (bug): on its own level the record keeps its keys and goal items: a saved character never
## put them down (the leave rule drops a LEAVING player's), and the save's world no longer has them, so stripping them
## lost them for good. Another level's record still starts without them.
static func apply_live(nc: Node, rec: Dictionary, keep_place := false) -> void:
	var p: Node = nc.own_player()
	if p == null:
		return
	var r := rec.duplicate()
	for k: String in (["riding", "in_water"] if keep_place else ["pos", "yaw", "pitch", "riding", "in_water"]):
		r.erase(k)
	p.restore(r)
	var NetFlow: GDScript = load("res://scripts/net_flow.gd")
	for it: Dictionary in ([] if keep_place else NetFlow._criticals(p.inventory.items)):
		p.inventory.remove(it)
		NetFlow._erase_nested(p.inventory.items, it)
	if p.has_method("sync_weapon"):
		p.sync_weapon()


## At the start of the loaded level (net_coop.gd begin): the own record, if the save had one for this character.
static func apply_pending(nc: Node) -> void:
	if not loading:
		return
	loading = false
	var rec := pending_record
	pending_record = {}
	var p: Node = nc.own_player()
	if p == null or rec.is_empty():
		return
	p.restore(rec)
	if p.has_method("sync_weapon"):
		p.sync_weapon()
