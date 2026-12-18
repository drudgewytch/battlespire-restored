extends RefCounted
## The bots' lobby records on the host. A bot is a `players` record with "bot": true, peer 0, status Ready and the
## game's level; its character waits in the session's `bot_data[slot]` for the level (bot_manager.gd). The host's
## settings say how many: `bots` (a fixed number) or `bot_fill` (keep the game at N players: a person who joins before
## the start takes the newest bot's place). Never in co-op.

const BotCharacter := preload("res://scripts/bot_character.gd")
const BotSkill := preload("res://scripts/bot_skill.gd")
const NetRules := preload("res://scripts/net_rules.gd")

static var rng := RandomNumberGenerator.new()
static var _seeded := false
static var want_class := ""     # the harness: every new bot takes this preset ("" = random)
static var want_budget := -1    # the harness: this many points instead of the game's
static var want_queue: Array = []   # the next bots take these presets in turn (then want_class)


static func allowed(settings: Dictionary) -> bool:
	return int(settings.get("type", NetRules.Type.COOP)) != NetRules.Type.COOP


static func skill_of(settings: Dictionary) -> String:
	return str(settings.get("bot_skill", BotSkill.DEFAULT))


static func is_bot(net: Node, slot: int) -> bool:
	return bool(net.players.get(slot, {}).get("bot", false))


## A table record of a bot: the host's ("bot") or a client's copy ("bot_row").
static func is_bot_record(r: Variant) -> bool:
	return r is Dictionary and (bool(r.get("bot", false)) or bool(r.get("bot_row", false)))


static func bots(net: Node) -> Array:
	var out := []
	for s: int in net.players:
		if is_bot(net, s):
			out.append(s)
	out.sort()
	return out


static func humans(net: Node) -> int:
	return net.players.size() - bots(net).size()


## How many bots the settings ask for with the people now in the game. `held`: slots kept for people who dropped and
## may reconnect (the refill waits for the rejoin hold).
static func target(net: Node, held := 0, more_people := 0) -> int:
	if not allowed(net.settings):
		return 0
	var people := humans(net) + more_people
	var room := cap(net) - people - held
	var fill := int(net.settings.get("bot_fill", 0))
	if fill > 0:
		return clampi(fill - people - held, 0, maxi(room, 0))
	return clampi(int(net.settings.get("bots", 0)), 0, maxi(room, 0))


## The most records the game holds (people and bots): 8 (a dedicated server's hidden host has no record).
static func cap(net: Node) -> int:
	return mini(int(net.max_players), NetRules.MAX_PLAYERS) if net.get("max_players") != null else NetRules.MAX_PLAYERS


## Bring the bots to the target (before the start only: the game closes at the start, faithful).
static func apply(net: Node) -> void:
	if not net.is_host() or net.started_game:
		return
	var want := target(net)
	var have := bots(net)
	var changed := false
	while have.size() > want:
		_drop(net, have.pop_back())
		changed = true
	while have.size() < want:
		var s := add(net, false)
		if s < 0:
			break
		have.append(s)
		changed = true
	if changed:
		net._broadcast_table()


## A person is joining a full game: the newest bot makes room. The freed slot (the joiner's), -1 when none. Before the
## start as the lobby always did; mid-match (`drop_in_open`) the newest bot on `team` (any team when -1 or none there)
## leaves the match: its record and score row go on every machine (the table), in team games its points stay with its
## team (`team_carry`), a flag it carried drops where it stood (net_flags.gd `_on_table`).
static func make_room(net: Node, team := -1) -> int:
	if not net.is_host() or net.players.size() < cap(net):
		return -1
	if net.started_game and not net.drop_in_open():
		return -1
	return leave_one_slot(net, team)


## A person dropping into a running bot game whom FILL lets a bot go for takes that bot's slot (its lobby box), not the
## lowest free one. The bot leaves now; its slot, -1 when no bot goes for this joiner.
static func give_way(net: Node, team := -1) -> int:
	if not net.is_host() or not net.started_game or not net.drop_in_open() or not allowed(net.settings):
		return -1
	if bots(net).size() <= target(net, (net.held_slots() as Array).size(), 1):
		return -1
	return leave_one_slot(net, team)


## Mid-match: the newest bot (on `team` when it has one there) leaves the match. True when one left.
static func leave_one(net: Node, team := -1) -> bool:
	return leave_one_slot(net, team) >= 0


## leave_one, answering the slot the bot left (-1 when there was no bot).
static func leave_one_slot(net: Node, team := -1) -> int:
	var have := bots(net)
	if have.is_empty():
		return -1
	var on_team := have.filter(func(s: int) -> bool: return int(net.players[s].get("team", 0)) == team)
	var slot: int = on_team.back() if team >= 0 and not on_team.is_empty() else have.back()
	if net.started_game:
		_carry(net, slot)
	_drop(net, slot)
	net._broadcast_table()
	return slot


## A team keeps the points of a bot that leaves mid-match.
static func _carry(net: Node, slot: int) -> void:
	if int(net.settings.get("type", 0)) != NetRules.Type.TEAM:
		return
	var t := clampi(int(net.players[slot].get("team", 0)), 0, 1)
	var c: Array = net.team_carry.duplicate()
	c[t] = int(c[t]) + int(net.players[slot].get("score", 0))
	net.team_carry = c


## The team a person dropping into a running game plays for: the team with fewer people; on a tie the one with fewer
## players (people and bots); then team 0. Deathmatch: 0.
static func joiner_team(net: Node) -> int:
	if int(net.settings.get("type", 0)) != NetRules.Type.TEAM:
		return 0
	var people := [0, 0]
	var total := [0, 0]
	for s: int in net.players:
		var t := clampi(int(net.players[s].get("team", 0)), 0, 1)
		total[t] += 1
		if not is_bot(net, s):
			people[t] += 1
	if people[0] != people[1]:
		return 0 if people[0] < people[1] else 1
	if total[0] != total[1]:
		return 0 if total[0] < total[1] else 1
	return 0


## Slots of people who dropped and may still reconnect (`held_slots`, the rejoin hold) count as taken, so the refill
## waits for the hold. `team`: the team a leaving bot is taken from first (a joiner's).
static func refill(net: Node, team := -1) -> void:
	if not net.is_host() or not net.started_game or not net.drop_in_open() or not allowed(net.settings):
		return
	var held: Array = net.held_slots()
	var want := target(net, held.size())
	var have := bots(net)
	while have.size() > want:
		if not leave_one(net, team):
			break
		have = bots(net)
	var added := false
	while have.size() < want:
		var s := add(net, false, held)
		if s < 0:
			break
		have.append(s)
		added = true
	if added:
		net._broadcast_table()


## One more bot (host, before the start; mid-match through `refill`). Its slot, or -1 when the game is full or not a
## bot game. `skip`: slots held for people who may reconnect.
static func add(net: Node, broadcast := true, skip := []) -> int:
	if not net.is_host() or (net.started_game and not net.drop_in_open()) or not allowed(net.settings):
		return -1
	if net.players.size() >= cap(net):
		return -1
	var slot := -1
	for s in range(1, NetRules.SLOTS if bool(net.get("dedicated")) else NetRules.MAX_PLAYERS):
		if not net.players.has(s) and not skip.has(s):
			slot = s
			break
	if slot < 0:
		return -1
	if not _seeded:
		rng.randomize()
		_seeded = true
	var taken := []
	for s: int in net.players:
		taken.append(str(net.players[s].get("name", "")))
	var budget := want_budget if want_budget > 0 else int(net.settings.get("points", NetRules.DEFAULT_POINTS))
	var cls := str(want_queue.pop_front()) if not want_queue.is_empty() else want_class
	var made := BotCharacter.make(rng, budget, int(net.settings.get("play", 1)), taken, cls, true, sex_for(net))
	var rec: Dictionary = net._record(0, made["profile"])
	rec["bot"] = true
	rec["class"] = str(made["class_name"])   # the scoreboard's class column
	rec["status"] = NetRules.St.READY
	rec["level"] = int(net.level_index)
	rec["team"] = _team_for(net)
	net.players[slot] = rec
	net.bot_data[slot] = {"carry": made["carry"], "class_name": made["class_name"], "budget": budget}
	if broadcast:
		net._broadcast_table()
	return slot


## "the bots are always female figures": a free draw per bot can give a room of one sex (seed 4242: 7 of 8).
## A new bot takes the sex fewer of the room's players have (people and bots), "" (its own draw) on a tie.
static func sex_for(net: Node) -> String:
	var f := 0
	var m := 0
	for s: int in net.players:
		if str(net.players[s].get("sex", "M")) == "F":
			f += 1
		else:
			m += 1
	return "" if f == m else ("F" if f < m else "M")


static func _drop(net: Node, slot: int) -> void:
	net.players.erase(slot)
	net.bot_data.erase(slot)


## Team games: the bot joins the smaller team (blue on a tie).
static func _team_for(net: Node) -> int:
	if int(net.settings.get("type", 0)) != NetRules.Type.TEAM:
		return 0
	var n := [0, 0]
	for s: int in net.players:
		n[clampi(int(net.players[s].get("team", 0)), 0, 1)] += 1
	return 0 if n[0] <= n[1] else 1


## The start (net_session start_game): in team games the bots even out the teams the people chose.
static func before_start(net: Node) -> void:
	if int(net.settings.get("type", 0)) != NetRules.Type.TEAM:
		return
	var n := [0, 0]
	for s: int in net.players:
		if not is_bot(net, s):
			n[clampi(int(net.players[s].get("team", 0)), 0, 1)] += 1
	for s: int in bots(net):
		var t := 0 if n[0] <= n[1] else 1
		net.players[s]["team"] = t
		n[t] += 1
	net._broadcast_table()


## A new level of the same game (team on campaign rows): the bots are Ready for it at once.
static func on_next_level(net: Node) -> void:
	for s: int in bots(net):
		net.players[s]["status"] = NetRules.St.READY
		net.players[s]["level"] = int(net.level_index)
