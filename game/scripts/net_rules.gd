extends RefCounted
## The network game's pure rules, each with its GAME.EXE address. The texts are the player's own GAME.EXE strings
## (build/menus/multi.json, written by tools/bsre/multi.py); the port keeps fallbacks only so a missing build doesn't
## crash.

const CharacterMaker := preload("res://scripts/character_maker.gd")

enum Type { SINGLE, DEATHMATCH, COOP, TEAM }   # [0x3EF358] (MULT09 0x332EA / 0x33330 / 0x33376)
enum St { ERROR, JOINING, NAME, GENDER, RACE, FACE, CLASS, MODIFYING, LOADING, CHATTING, GOING_BACK, READY,
	CHATTING_GAME, DEAD, FINISHED }   # lobby statuses, table 0x5E207 (record +0x74)

const MAX_PLAYERS := 8                 # code (0x31FA8): CreateGame's cap; every game array has 8 entries
const SLOTS := 9                       # port: slot numbers 0-8; a dedicated server's hidden host
                                       # keeps 0 and its 8 people take 1-8 (MAX_PLAYERS still counts people)
const POINT_CHOICES := [1000, 2500, 5000, 7500, 9000]   # MULT07 (0x3471A switch)
const DEFAULT_POINTS := 5000           # [0xF2217] at start-up
const NAME_MAX := 31                   # game name and password (0x3479C / 0x347DF entry length)
const CHAT_MAX := 64                   # the chat line and the chat bar (0x34BDC, 0x3683C)
const TEAM_NAME_MAX := 31              # 0x34DF9
const LIMIT_ON := {"time": 15, "points": 15000, "points_c": 10, "kills": 25}   # DETH00 ON buttons (0x36CC0...)
const LIMIT_DIGITS := {"time": 4, "points": 7, "kills": 4}                    # entry lengths (0x36DC7 / 0x36E05 / 0x36E43)
const TICK_MS := 54.925                # one BIOS tick
const STATUS_TICKS := 36               # Status (35) every 36 ticks
const BOOT_HOST_TICKS := 2 * 182       # 0x63E9C: the host boots a slot silent this long
const BOOT_OTHER_TICKS := 3 * 182      # everyone else

static var _multi: Variant = null


static func data() -> Dictionary:
	if _multi == null:
		if Data.build_dir == "":
			return {}   # an autoload made before Data's _ready (Net): try again later
		var d: Variant = Data.read_json(Data.build_dir.path_join("menus/multi.json"))
		_multi = d if d is Dictionary else {}
	return _multi


static func table(name: String) -> Array:
	return data().get("tables", {}).get(name, {}).get("buttons", [])


## A screen string by its multi.json key (the player's GAME.EXE text).
static func text(key: String, fallback := "") -> String:
	var s: Variant = data().get("strings", {}).get(key, {})
	return str(s.get("text", fallback)) if s is Dictionary else fallback


## The status label (0x5E240 copies it to record +0x74).
static func status_text(code: int) -> String:
	var keys: Array = data().get("status_keys", [])
	if code < 0 or code >= keys.size():
		return text("status_error", "[[[ ERROR ]]]")
	return text(str(keys[code]))


## Why a network session ended, as MULT00 says it (app.gd, front_end.gd).
const ENDED_LINES := {"host_left": "The host closed the game.", "host_lost": "The host stopped answering.",
	"booted": "You were booted from the game.", "moved": "The game moved on to the next level: join again.",
	"character": "The host refused your character.", "kicked": "The host's checks removed you from the game.",
	"idle": "You were removed for inactivity.", "admin": "The server removed you from the game.",
	"ban": "That server has banned this computer."}


static func boot_ms(host: bool) -> float:
	return (BOOT_HOST_TICKS if host else BOOT_OTHER_TICKS) * TICK_MS


static func status_ms() -> float:
	return STATUS_TICKS * TICK_MS


## The advertised game text (0x31E5D-0x3201B): every '-' in the name becomes '=' (the list splits on " - "), then
## "<name> - <row code>" + " DM" / " Coop" / " Team", "%s, %d Points", and " (M)" with monsters on.
static func info_string(game_name: String, row_code: String, type: int, points: int, monsters: bool) -> String:
	var s := text("info_name", "%s - %s") % [game_name.replace("-", "="), row_code]
	match type:
		Type.DEATHMATCH:
			s += text("info_dm", " DM")
		Type.COOP:
			s += text("info_coop", " Coop")
		_:
			s += text("info_team", " Team")
	s = text("info_points", "%s, %d Points") % [s, points]
	if monsters:
		s += " (M)"
	return s


## The join list's header for a selected row (0x3437B): the text up to the first '-', minus one character.
static func header_name(info: String) -> String:
	var k := info.find("-")
	if k < 0:
		return info
	return info.left(maxi(k - 1, 0))


## Competitive = deathmatch or a C (flag) row (0x5E6BC). Not original: team on a D row (a mod deathmatch map with red
## starts, map_catalogue.gd row_ok) is too: an arena with no level goal, so the limits end it.
static func competitive(type: int, letter: String) -> bool:
	return type == Type.DEATHMATCH or letter == "C" or (type == Type.TEAM and letter == "D")


## DETH00 is shown for deathmatch or a C row only (0x31E2C-0x31E3E).
static func has_limits(type: int, letter: String) -> bool:
	return competitive(type, letter)


## A level list row is kept by column 4's first letter (0x640CD): N always, D in deathmatch, C in team.
static func row_allowed(letter: String, type: int) -> bool:
	match letter:
		"N":
			return true
		"D":
			return type == Type.DEATHMATCH
		"C":
			return type == Type.TEAM
	return false


## The ON value of a limit (DETH00, 0x36CC0 / 0x36D10 / 0x36D77).
static func limit_on(which: String, c_row: bool) -> int:
	if which == "points" and c_row:
		return LIMIT_ON["points_c"]
	return int(LIMIT_ON.get(which, 0))


## Clamp on commit (0x3719C): time 5..60 min, points 1000..100000 (C row 1..100), kills 1..100; 0 stays off.
static func clamp_limit(which: String, v: int, c_row: bool) -> int:
	if v <= 0:
		return 0
	match which:
		"time":
			return clampi(v, 5, 60)
		"points":
			return clampi(v, 1, 100) if c_row else clampi(v, 1000, 100000)
		"kills":
			return clampi(v, 1, 100)
	return v


## NEW CLASS in a network game (0x372DE): POINTS := the game's points (the single-player creation's 300 for one INT
## still comes off, 0x3B273), tier := points / 100, plus the level bonuses for each level it missed (0x373ED).
static func new_class_points(game_points: int, play: int) -> int:
	return game_points - CharacterMaker.MAGERY_START_PRICE + CharacterMaker.missed_level_bonus(0, play)


static func tier_of(game_points: int) -> int:
	return game_points / 100


## An existing class in a network game (0x33CA3-0x33E37): {} = accepted, else {lines} refused. Tier 0 is a
## single-player class worth 5000.
static func class_refusal(tier: int, game_points: int) -> Array:
	var allowed := text("points_allowed", "The current network game allows up to %d points.") % game_points
	if tier > 0 and tier * 100 > game_points:
		return [text("points_char", "That is a %d point character.") % (tier * 100), allowed]
	if tier <= 0 and game_points < CharacterMaker.START_POINTS:
		return [text("points_5000", "That is a 5000 point character."), allowed]
	return []


## The CHOOSE CLASS list (0x337EE(1, play number)): classes of level 1 .. play number.
static func class_level_ok(level: int, play: int) -> bool:
	return level >= 1 and level <= maxi(play, 1)


## "Choose your level %d character." (0x33661): co-op or team on a campaign row past play 1.
static func level_class_message(type: int, letter: String, play: int) -> String:
	if competitive(type, letter) or play == 1:
		return ""
	return text("choose_level_char", "Choose your level %d character.") % play


## The default team names (0x5CB57): blue = team 0, red = team 1.
static func default_team_names() -> Array:
	return [text("blue_default", "The Blue Guys"), text("red_default", "The Red Guys")]


## A slot shows NEWPLAY.BSI instead of its portrait while its status is below this (0x34EE5): until the face
## exists on play 1 and in competitive games, until the class exists otherwise.
static func newplay_below(type: int, letter: String, play: int) -> int:
	return St.FACE if play == 1 or competitive(type, letter) else St.MODIFYING


## The chat audience a receiver sees (0x607E3): 0 everyone, 1 the blue team, 2 the red team.
static func chat_visible(audience: int, my_team: int) -> bool:
	return audience == 0 or audience - 1 == my_team


## The three-way audience cycle on Tab (team games only): all -> blue -> red -> all.
static func next_audience(a: int) -> int:
	return (a + 1) % 3


## The 11-byte settings block's fields (0x4133A2) as the port's dictionary.
static func settings_block(s: Dictionary) -> Dictionary:
	return {"type": int(s.get("type", Type.COOP)), "play": int(s.get("play", 1)), "row": int(s.get("row", 0)),
		"monsters": bool(s.get("monsters", true)), "points": int(s.get("points", DEFAULT_POINTS)),
		"time": int(s.get("time", 0)), "point_limit": int(s.get("point_limit", 0)), "kill_limit": int(s.get("kill_limit", 0))}


# --- Score, kills, the tally, respawn lists, STRU 122 ---------------------------------------------------------------

## Keys, the sigil amulet and the level-goal items (templates), dropped at death or when a player leaves
## (callback 0x60297).
const CRITICAL_TYPES := [30, 31, 34, 35, 36, 37, 38, 41]
## [template, magic id (-1: none)] of the one-of-a-kind items the conversations and the last fight ask for (the checks of
## talk/rules.json that aren't in the list above). Modern co-op: the host puts a new one down for a player who leaves
## with it, so the others can still finish. Not at a death: the pack is kept then.
const STORY_ITEMS := [[0, 9405], [3, 8011], [6, 9412], [7, 2017], [26, 1011], [24, 5010], [25, 5011], [26, 5012],
	[27, 5013], [28, 5014], [29, 5015], [40, -1]]
const DEATH_ROOM_MS := 2000.0          # 0x135DD: the chat room opens 2000 ms after the death
const REGEN_MS := 5000.0               # 0x13241 -> 0x40C9A: the 5 s tick
const REGEN_ONE_IN := 13               # 0x5555B: a 1-in-13 chance per tick
## (not original): how long a level's own item takes to come back once taken (net_shared.gd ITEM RESPAWN): arrows and
## potions, which run out fastest, 20 s; anything else (weapons, armour) 30 s. The original's healing gems go dark for
## 60 s (level_machinery.gd), so a spent item returns sooner than a gem.
const ITEM_RESPAWN_SHORT_MS := 20000.0
const ITEM_RESPAWN_MS := 30000.0
const ITEM_RESPAWN_SHORT_TYPES := [22, 15]   # Arrows, Potion


static func item_respawn_ms(it: Dictionary) -> float:
	return ITEM_RESPAWN_SHORT_MS if int(it.get("type", -1)) in ITEM_RESPAWN_SHORT_TYPES else ITEM_RESPAWN_MS
const TELEPORT_BLOCK_UNITS := 100      # 0x4AEA6 / 0x4B040: a player within 100 units (horizontal and vertical)

## The score change for the player whose score it is. Events: "hit_m" own blow on a
## creature, "hurt_m" hit by a creature, "hit_p" own blow on a player, "hurt_p" hit by a player, "kill_m" own creature
## kill, "kill_p" own player kill, "death" own death, "finish" finishing the level, "dispel" one sigil removed by the
## own Dispel Sigil, "capture" a flag captured. `friend`: the other player is a co-op partner or on the same team.
static func score_delta(event: String, type: int, letter: String, friend: bool, original_ctf := false) -> int:
	if event == "capture":
		return 1
	if event == "death":
		return 0 if letter == "C" and not original_ctf else -500   # 0x66CC4
	if letter == "C":
		return 0
	friend = friend or type == Type.COOP
	match event:
		"hit_m":
			return 30                                   # 0x430DB
		"hurt_m":
			return -10                                  # 0x42F45 / 0x42FD0
		"hit_p":
			return -150 if friend else 100              # 0x43042 / 0x43058
		"hurt_p":
			return 5 if friend else -20                 # 0x432F8 / 0x4330B
		"kill_m":
			return 1000                                 # 0x64643 / 0x61DF4
		"kill_p":
			return -5000 if friend else 2500            # 0x61C9C / 0x61CBD
		"finish":
			return 500                                  # 0x68417
		"dispel":
			return -500                                 # 0x5BEFD
	return 0


## The kills change (record +0xC): player kills of an enemy in every mode (also C rows); creature kills only in co-op.
static func kill_delta(event: String, type: int, _letter: String, friend: bool) -> int:
	match event:
		"kill_p":
			return 0 if (friend or type == Type.COOP) else 1   # 0x61CE6
		"kill_m":
			return 1 if type == Type.COOP else 0                # 0x61E11 / 0x66DC2
	return 0


## The tally's rows (0x5E70F): used slots by score, highest first, ties in slot order (a selection sort).
static func tally_rows(tbl: Dictionary) -> Array:
	var slots: Array = tbl.keys()
	slots.sort()
	var rows := []
	for s: int in slots:
		var p: Dictionary = tbl[s]
		rows.append({"slot": s, "name": str(p.get("name", "")), "team": int(p.get("team", 0)),
			"score": int(p.get("score", 0)), "kills": int(p.get("kills", 0))})
	for i in rows.size():   # selection sort: strict >, so equal scores keep their slot order
		var best := i
		for j in range(i + 1, rows.size()):
			if int(rows[j]["score"]) > int(rows[best]["score"]):
				best = j
		if best != i:
			var t: Dictionary = rows[best]
			rows.remove_at(best)
			rows.insert(i, t)
	return rows


## The tally's headline (0x402DC4): deathmatch "Winner: %s" (the top row), team "Both teams have tied!" or "%s wins %d
## to %d!" (team totals), co-op "Level complete.". `carry` holds the points of players who left each team mid-match (a
## bot giving up its slot).
static func tally_headline(type: int, rows: Array, team_names: Array, carry := [0, 0]) -> String:
	match type:
		Type.DEATHMATCH:
			return text("winner", "Winner: %s") % (str(rows[0]["name"]) if not rows.is_empty() else "")
		Type.TEAM:
			var tot := [_carry_of(carry, 0), _carry_of(carry, 1)]
			for r: Dictionary in rows:
				tot[clampi(int(r["team"]), 0, 1)] += int(r["score"])
			if tot[0] == tot[1]:
				return text("teams_tied", "Both teams have tied!")
			var w := 0 if tot[0] > tot[1] else 1
			var names: Array = team_names if team_names.size() == 2 else default_team_names()
			return text("team_wins", "%s wins %d to %d!") % [str(names[w]), tot[w], tot[1 - w]]
	return text("level_complete", "Level complete.")


## Each team's total, [team 0, team 1]: the sum of its players' scores plus `carry` (the points of players who left the
## team mid-match: a joiner never costs a team the lead).
static func team_totals(players: Dictionary, carry: Array) -> Array:
	var tot := [_carry_of(carry, 0), _carry_of(carry, 1)]
	for k: Variant in players:
		var p: Dictionary = players[k]
		tot[clampi(int(p.get("team", 0)), 0, 1)] += int(p.get("score", 0))
	return tot


static func _carry_of(carry: Array, team: int) -> int:
	return int(carry[team]) if carry.size() > team and (carry[team] is int or carry[team] is float) else 0


## Where a player respawns (0x5DC9B with the respawn flag): co-op and C rows use the team starts (red team on a C row
## -> rstart, everyone else bstart); deathmatch and team on campaign rows (and on a mod D map) use the restart list.
static func respawn_list(type: int, letter: String, team: int) -> String:
	if type == Type.COOP:
		return "b"
	if type == Type.TEAM and letter == "C":
		return "r" if team == 1 else "b"
	return "restart"


## FRIENDLY FIRE (the host's; on, the original): with it off a blow, arrow or spell from a partner (co-op) or a
## teammate (team) does no damage. `settings`: the game's; `players`: slot -> record (team).
static func ff_spared(settings: Dictionary, players: Dictionary, victim: int, attacker: int) -> bool:
	if bool(settings.get("friendly_fire", true)) or victim < 0 or attacker < 0 or victim == attacker:
		return false
	var t := int(settings.get("type", Type.COOP))
	if t == Type.COOP:
		return true
	return t == Type.TEAM and int(players.get(victim, {}).get("team", -1)) == int(players.get(attacker, {}).get("team", -2))


## STRU 122 (0x246EC / 0x25483 / 0x25A87): value 0 is removed in network play, value 1 in single player.
static func stru122_removed(rec: Dictionary, network: bool) -> bool:
	var m: Variant = rec.get("machine")
	if not (m is Dictionary) or m.get("mode") == null:
		return false
	return int(m["mode"]) == (0 if network else 1)


# --- Deathmatch and team -----------------------------------------------------

const TICKS_PER_MINUTE := 1080        # 0x438: the code's "minute" (1080 BIOS ticks = 59.3 s)
const MINUTE_MS := 60000.0            # the port's minute
const RESTART_RADIUS := 1000          # 0x5DC9B: the first pass's radius, doubled for each of 5 passes
const RESTART_PASSES := 5
const RESTART_DROP := 128             # 0x2BA21: a marker whose floor is more than this below it is skipped
const NO_KILLER := 255                # +0x2DF: no player dealt the last blow


## One "minute" of the time limit: real minutes by default, the original's 1080 ticks with TIME LIMIT.
static func minute_ms(original: bool) -> float:
	return TICKS_PER_MINUTE * TICK_MS if original else MINUTE_MS


## The host's limits check (0x5EE01; deathmatch or a C row only): "" while the game goes on, else why it ended: "time"
## (start + minutes), "points" (a slot's score >= the point limit), "kills" (a slot's kills >= the kill limit),
## "team_points" (C row with a point limit: a team total reaching it; the original only past it, s["original_ctf"]).
static func limit_reached(players: Dictionary, s: Dictionary, elapsed_ms: float, original: bool, carry := [0, 0]) -> String:
	var type := int(s.get("type", Type.COOP))
	var letter := str(s.get("letter", "N"))
	if not competitive(type, letter):
		return ""
	var minutes := int(s.get("time", 0))
	if minutes > 0 and elapsed_ms >= minutes * minute_ms(original):
		return "time"
	var pl := int(s.get("point_limit", 0))
	var kl := int(s.get("kill_limit", 0))
	var tot := [_carry_of(carry, 0), _carry_of(carry, 1)]   # a departed bot's points stay with its team
	var slots: Array = players.keys()
	slots.sort()
	for k: int in slots:
		var p: Dictionary = players[k]
		if pl > 0 and int(p.get("score", 0)) >= pl:
			return "points"
		if kl > 0 and int(p.get("kills", 0)) >= kl:
			return "kills"
		tot[clampi(int(p.get("team", 0)), 0, 1)] += int(p.get("score", 0))
	if letter == "C" and pl > 0:
		var strict := bool(s.get("original_ctf", false))   # 0x5EE01: strictly greater
		if (tot[0] > pl or tot[1] > pl) if strict else (tot[0] >= pl or tot[1] >= pl):
			return "team_points"
	return ""


## The time warnings for a limit of `minutes`, as [[ms after the start, text]] in order (0x5EE45-0x5EEE1). Original:
## the first at half time, then at half of what is left each time, each naming half the real time left (h / 1080 + 1 of
## the code's minutes) and "One minute left!" once that half is under 1080 ticks. Fixed: the same halving points name
## the real time left in real minutes (rounded up, as the code's + 1), and "One minute left!" comes at one minute left.
static func warnings(minutes: int, original: bool) -> Array:
	var out := []
	if minutes <= 0:
		return out
	var one := text("one_minute", "One minute left!")
	var left := text("minutes_left", "There are %d minutes remaining.")
	if original:
		var end := minutes * TICKS_PER_MINUTE
		var warn := minutes * (TICKS_PER_MINUTE / 2)
		while true:
			var h := (end - warn) / 2
			if h < TICKS_PER_MINUTE:
				out.append([warn * TICK_MS, one])
				break
			out.append([warn * TICK_MS, left % (h / TICKS_PER_MINUTE + 1)])
			warn = end - h
		return out
	var total := minutes * MINUTE_MS
	var r := total
	while true:
		var half := r / 2.0
		if half <= MINUTE_MS:
			if r > MINUTE_MS:
				out.append([total - MINUTE_MS, one])
			break
		out.append([total - half, left % ceili(half / MINUTE_MS)])
		r = half
	return out


## The level-start lines (0x5F311): deathmatch and C rows one per limit that is on, or the free-for-all line; any
## other game (co-op, team on a campaign row) the goal lines of play `play` (multi.json goals: the switch on the play
## number, two lines for plays 1-6, none for 7, one for 8).
static func start_lines(s: Dictionary, play := 0) -> Array:
	if not competitive(int(s.get("type", Type.COOP)), str(s.get("letter", "N"))):
		var g: Variant = data().get("goals", {})
		var lines: Variant = (g as Dictionary).get(str(play), []) if g is Dictionary else []
		return (lines as Array).duplicate() if lines is Array else []
	var out := []
	if int(s.get("time", 0)) > 0:
		out.append(text("start_time", "The game will last for %d minutes at most.") % int(s["time"]))
	if int(s.get("point_limit", 0)) > 0:
		out.append(text("start_points", "Game ends when someone has a score of %d.") % int(s["point_limit"]))
	if int(s.get("kill_limit", 0)) > 0:
		out.append(text("start_kills", "Game ends when someone makes at least %d kills.") % int(s["kill_limit"]))
	if out.is_empty():
		out.append(text("start_free", "This is a free for all without any limits."))
	return out


## The kill line a death shows on the other machines (0x5F538(victim, killer)): no killer "%s has been slain!";
## the local player the killer: "You" with one of four lines; another player: its name with one of four others.
## `r` is the original's rand() % 4.
static func kill_line(victim: String, killer: String, local: bool, r: int) -> String:
	r = posmod(r, 4)
	if local:
		return text("kill_you%d" % r, "%s have slain %s...") % [text("you", "You"), victim]
	if killer == "":
		return text("slain", "%s has been slain!") % victim
	return text("kill_other%d" % r, "%s has slain %s...") % [killer, victim]


## (PvP): a player killed by a summoned creature, credited to its summoner (net_flow.gd summon_credit). The
## original has no such line (its summons' kills were the creature's); no multi.json entry, so the fallbacks.
static func summon_kill_line(victim: String, summoner: String, creature: String, local: bool) -> String:
	if local:
		return text("summon_kill_you", "Your %s slew %s...") % [creature, victim]
	return text("summon_kill_other", "%s's %s slew %s...") % [summoner, creature, victim]


## The victim's own death line, on its own screen. The original has none (0x5F538 runs on the receivers, and the victim
## isn't one of its own figures); no multi.json entry, so the fallbacks. `killer` "" (no killer, a creature, or the
## victim's own blow): "You have been slain!"; `creature`: a summoned creature's kill.
static func death_line(killer: String, creature := "") -> String:
	if killer == "":
		return text("death_you", "You have been slain!")
	if creature != "":
		return text("summon_death_you", "%s's %s slew you...") % [killer, creature]
	return text("kill_by", "%s has slain you...") % killer


## A creature's death line (0x5F68F(creature type, killer slot); `r` is the original's rand() % 4): the local player
## the killer "coop_kill", another killer within hearing (0x5F4CA: within 0x2000 units of the local player) "coop_hear",
## else "" (nothing said).
const HEAR_UNITS := 0x2000


static func creature_kill_line(creature_name: String, local: bool, near: bool, r: int) -> String:
	r = posmod(r, 4)
	if local:
		return text("coop_kill%d" % r) % creature_name
	if near:
		return text("coop_hear%d" % r) % creature_name
	return ""


## The respawn search over the restart list (0x5DC9B): from `start`, the first marker `ok(i, radius)` accepts
## (its floor, no one within 256, within the radius of the death), radius 1000 doubling for 5 passes; none: the
## last index tried. -1 for an empty list.
static func restart_pick(n: int, start: int, ok: Callable) -> int:
	if n <= 0:
		return -1
	var radius := RESTART_RADIUS
	var i := posmod(start, n)
	for _pass in RESTART_PASSES:
		for k in n:
			i = posmod(start + k, n)
			if ok.call(i, radius):
				return i
		radius *= 2
	return i


## Modern: of the spots `cands`, the index farthest from its nearest living enemy (`enemies`, their positions); with no
## enemy the caller's random pick `fallback`; -1 for no spots.
static func farthest_spot(cands: Array, enemies: Array, fallback: int) -> int:
	if cands.is_empty():
		return -1
	if enemies.is_empty():
		return posmod(fallback, cands.size())
	var best := -1
	var best_d := -1.0
	for k in cands.size():
		var near := INF
		for e: Vector3 in enemies:
			near = minf(near, (cands[k] as Vector3).distance_to(e))
		if near > best_d:
			best_d = near
			best = k
	return best


## The automap shows another player (0x5795E): co-op every partner; team the same colour; otherwise (deathmatch, the
## other team) only while the viewer has Detect Enemy (+0x172 bit 8).
static func automap_shows(type: int, my_team: int, their_team: int, detect: bool) -> bool:
	if type == Type.COOP:
		return true
	if type == Type.DEATHMATCH:
		return detect
	return my_team == their_team or detect


# --- Capture the flag (0x4DC7C, 0x629D8, 0x4E10A, 0x5D7F8, 0x5F04E) -----------------------------

const FLAG_UP := 80                  # 0x4E3A2: a carried flag stands 80 units over its carrier
const FLAG_TILT := 200               # 0x4E187: a dropped flag's pitch word (200 / 2048 of a turn)
const FLAG_DROP_UP := 4              # 0x4E171: the floor under the dropper, 4 units up
const RETURN_TICKS := 1080           # 0x4E21D: a dropped flag goes home this long after the drop (59.3 s)
const REMIND_FIRST := 40             # 0x62B8D: the first "has your flag" this long after a steal
const REMIND_TICKS := 360            # 0x655E2: then every 360 ticks (19.8 s)
const FLAG_BRIT := 312               # 0x2417A: each flag's and base's light (BRIT, +0x15)
const FLAG_R := 256                  # 0x24184: its radius (+0x21)
const FLAG_ICON_AT := Vector2(566, 10)   # 0x5F2B1: the carried flag's icon in the 640 x 480 layout
const FLAG_USE_UNITS := 192          # 0x4D16C: the use reach
const SOUND_BAD := 505               # 0x1F9: the own flag stolen or lost
const SOUND_GOOD := 506              # 0x1FA: a steal, return, capture, the enemy's loss
const FLAG_KINDS := {"rflag": "flag1", "bflag": "flag0", "rbase": "base1", "bbase": "base0"}   # loader 0x240FC (5 chars)


## The flag kind of a level object's model ("flag0" blue flag, "flag1" red, "base0" bbase, "base1" rbase) or "".
static func flag_kind(model: String) -> String:
	return str(FLAG_KINDS.get(model.to_lower().left(5), ""))


## What a use click on a flag or base does (0x4DC7C; network games only, before any other use): "" not a flag
## object (the normal use goes on); "ethereal" refused; "safe" the own flag at home; "return" / "steal" a request to
## the host; "capture" the base named after the flag the player carries, the own flag home; "own_away" refused, the
## own flag isn't home; "none" eaten without a word (a carried flag, any other base click). `carrier`: per flag the
## carrying slot or -1; `home`: per flag at its home spot; `me` the own slot. Flag / team 0 blue, 1 red.
static func flag_click(kind: String, my_team: int, carrier: Array, home: Array, me: int, ethereal: bool) -> String:
	if kind.length() != 5 or not (kind.begins_with("flag") or kind.begins_with("base")):
		return ""
	if ethereal:
		return "ethereal"   # 0x4DCE0 (+0x175 bit 1)
	var f := clampi(int(kind.right(1)), 0, 1)
	if kind.begins_with("flag"):
		if int(carrier[f]) >= 0:
			return "none"
		if f == my_team:
			return "safe" if bool(home[f]) else "return"
		return "steal"
	if int(carrier[f]) != me:
		return "none"
	return "capture" if bool(home[1 - f]) else "own_away"   # 0x4DF41: the other colour (the own) flag at home


## The sound for a flag event on this machine (505 bad news, 506 good). Own: "you_steal" / "you_return" / "you_capture"
## 506, "you_lost" 505. Others: "stolen" 505 when `flag` is the listener's team's; "returned" 506 when it is; "lost"
## 505 when the dropper (`dropper_team`) is on the listener's team; "captured" 505 when the captured flag is the
## listener's (`original` keeps the code's inverted pair, 0x62F13 / 0x62FF1); "auto" none.
static func flag_sound(event: String, flag: int, my_team: int, dropper_team: int, original: bool) -> int:
	match event:
		"you_steal", "you_return", "you_capture":
			return SOUND_GOOD
		"you_lost":
			return SOUND_BAD
		"stolen":
			return SOUND_BAD if flag == my_team else SOUND_GOOD      # 0x62AC3
		"returned":
			return SOUND_GOOD if flag == my_team else SOUND_BAD      # 0x62CC0
		"lost":
			return SOUND_BAD if dropper_team == my_team else SOUND_GOOD   # 0x5D995
		"captured":
			var mine := flag == my_team
			if original:
				mine = not mine
			return SOUND_BAD if mine else SOUND_GOOD
	return 0
