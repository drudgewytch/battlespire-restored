extends CanvasLayer
## The scoreboard (port, not in the original, whose scores are the chat room's faces and the level-end tally): while
## SCORES is held in a network game (bindings.gd, bs_scores; WASD: `), a stone panel in the game's own look
## (options_art.gd's SCREEN00 border) over the view, centred; nothing else changes (no pause, the mouse and keys as
## they were). Rows from the lobby table (net_session.gd players): name, class, kills, deaths, score, captures in a
## flag game, ping in ms (the host reads ENet's round trip once a second; the host's own row and a bot's 0). Sorted by
## score, then kills; team games in two groups with each team's totals; the own row on the list bar, as the original's
## lists mark the chosen row. Fonts as the tally (tally_screen.gd): the headings in the small green face, a team's
## heading in font 1 tinted its colour (TEAM_TINTS), the rest in font 1. A match with a time limit says what is left of
## it at the bottom, in the headings' small face.

const OptionsArt := preload("res://scripts/options_art.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const UiStack := preload("res://scripts/ui_stack.gd")

const LAYOUT := Vector2(640, 480)
const ACTION := "bs_scores"
const TITLE := "SCORES"
const TIME_LEFT := "TIME LEFT %d:%02d"
const WIDTH := 600.0
const LINE := 18.0                  # a row: font 1's 16 px and 2 between
const TOP := 44.0                   # the column headings, below the title
const MARGIN := 18.0
const BAR := Color8(66, 66, 132)    # the original's list bar (0x16FDB)
## [heading, x in the panel, "left" / "centre"]
const COLUMNS := [["NAME", 22.0, "left"], ["CLASS", 196.0, "left"], ["KILLS", 350.0, "centre"], ["DEATHS", 408.0, "centre"],
	["SCORE", 466.0, "centre"], ["CAPS", 520.0, "centre"], ["PING", 568.0, "centre"]]
## The team headings' tints over font 1's white glyphs: the blue and red of fonts 5 and 2, lifted to read alike on
## the stone (the red team's line was too dark).
const TEAM_TINTS := [Color(0.55, 0.72, 1.0), Color(1.0, 0.48, 0.38)]
const HEAD_FONT := 9                # the headings: the small green face (the tally's font 4 in its 9 px size)

var level: Node = null
var net: Node = null
var forced := false                 # tests and shots: shown without the key
var _root := Node2D.new()


func _ready() -> void:
	layer = 7   # over the HUD (5) and the messages (6), under every menu
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	if net == null:
		net = get_node_or_null("/root/Net")
	_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # no slide-in on first show (as chat_bar.gd)
	_root.draw.connect(_draw)
	add_child(_root)


## Shown: SCORES held (or forced) in a network game, no menu or bar up, not typing a chat line.
func wanted() -> bool:
	if net == null or not net.active():
		return false
	if not forced and not (InputMap.has_action(ACTION) and Input.is_action_pressed(ACTION)):
		return false
	if UiStack.any_up():
		return false
	if level != null:
		for k: String in ["chat_room", "options_bar", "chat_bar"]:
			var n: Variant = level.get(k)
			if n is Node and is_instance_valid(n):
				if n.has_method("is_open") and n.is_open():
					return false
				if k == "options_bar" and bool(n.get("is_open")):
					return false
		var p: Variant = level.get("player")
		if p is Node and p.has_method("window_open") and p.window_open():
			return false
	return true


func _process(_delta: float) -> void:
	var on := wanted()
	if on != visible:
		visible = on
	if on:
		_root.queue_redraw()


func flag_game() -> bool:
	return net != null and str(net.settings.get("letter", "N")) == "C"


func team_game() -> bool:
	return net != null and int(net.settings.get("type", NetRules.Type.COOP)) == NetRules.Type.TEAM


## The rows: [{slot, name, class, kills, deaths, score, captures, ping (ms), team, me}], sorted by score,
## then kills, then slot.
static func rows_of(players: Dictionary, my_slot: int) -> Array:
	var out := []
	for s: int in players:
		var p: Dictionary = players[s]
		var bot := bool(p.get("bot", false)) or bool(p.get("bot_row", false))
		out.append({"slot": s, "name": str(p.get("name", "")) + (" (bot)" if bot else ""), "class": str(p.get("class", "")),
			"kills": int(p.get("kills", 0)), "deaths": int(p.get("deaths", 0)), "score": int(p.get("score", 0)),
			"captures": int(p.get("captures", 0)), "ping": "0" if bot else str(int(p.get("ping", 0))),   # a bot's ping is 0; its name says "(bot)"
			"team": int(p.get("team", 0)), "me": s == my_slot})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["score"] != b["score"]:
			return a["score"] > b["score"]
		if a["kills"] != b["kills"]:
			return a["kills"] > b["kills"]
		return a["slot"] < b["slot"])
	return out


## Team games: [{team, name, rows, kills, deaths, score, captures}] for blue then red; else one group of every row.
static func groups_of(rows: Array, teams: bool, team_names: Array, carry := [0, 0]) -> Array:
	if not teams:
		return [{"team": -1, "name": "", "rows": rows}]
	var out := []
	for t in 2:
		var g := {"team": t, "name": str(team_names[t]) if t < team_names.size() else "", "rows": [], "kills": 0,
			"deaths": 0, "score": NetRules._carry_of(carry, t), "captures": 0}   # a departed bot's points
		for r: Dictionary in rows:
			if int(r["team"]) == t:
				g["rows"].append(r)
				for k: String in ["kills", "deaths", "score", "captures"]:
					g[k] = int(g[k]) + int(r[k])
		out.append(g)
	return out


func columns() -> Array:
	return COLUMNS.filter(func(c: Array) -> bool: return c[0] != "CAPS" or flag_game())


func groups() -> Array:
	return groups_of(rows_of(net.players, int(net.my_slot)), team_game(), net.team_names if net.get("team_names") is Array else [],
		net.team_carry if net.get("team_carry") is Array else [0, 0])


## "TIME LEFT 12:34" in a running match with a time limit, else "". The clock is the host's (net_flow.gd match_ms:
## it comes every 2 s and counts on in between); a second begun counts whole, so 0:00 is the end.
func time_line() -> String:
	var nf: Variant = level.get("net_flow") if level != null else null
	if net == null or not (nf is Node) or not is_instance_valid(nf) or float(nf.match_ms) < 0.0 or not nf.competitive():
		return ""
	var minutes := int(net.settings.get("time", 0))
	if minutes <= 0:
		return ""
	var s := ceili(maxf(minutes * NetRules.minute_ms(nf.original_time()) - float(nf.play_ms()), 0.0) / 1000.0)
	return TIME_LEFT % [s / 60, s % 60]


func panel_rect() -> Rect2:
	var n := 0
	for g: Dictionary in groups():
		n += (g["rows"] as Array).size() + (2 if int(g["team"]) >= 0 else 0)
	var h := TOP + LINE * (n + 1 + (1 if time_line() != "" else 0)) + MARGIN
	return Rect2(roundf((LAYOUT.x - WIDTH) / 2.0), roundf((LAYOUT.y - h) / 2.0), WIDTH, h)


func _draw() -> void:
	if net == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_root.draw_set_transform((vp - LAYOUT * k) / 2.0, 0.0, Vector2(k, k))
	var pr := panel_rect()
	var panel: Texture2D = OptionsArt.texture_of("panel%s" % pr.size, OptionsArt.panel(Vector2i(pr.size)))
	if panel != null:
		_root.draw_texture(panel, pr.position)
	var w := OptionsArt.word(TITLE)
	_root.draw_texture(OptionsArt.texture_of("w" + TITLE, w), Vector2(roundf(pr.get_center().x - w.get_width() / 2.0), pr.position.y + 10.0))
	var f1: RefCounted = BsFont.load_font(1)
	var f4: RefCounted = BsFont.load_font(HEAD_FONT)
	var cols := columns()
	var y := pr.position.y + TOP
	for c: Array in cols:
		_text(f4, pr.position.x, c, str(c[0]), y + 5.0)
	y += LINE
	for g: Dictionary in groups():
		if int(g["team"]) >= 0:   # a team's heading: its name and totals, in its colour
			var ft: RefCounted = f1   # the white lettering tinted the team's colour, brighter than fonts 5 / 2 on the stone
			var tint: Color = TEAM_TINTS[int(g["team"])]
			var tot := {"NAME": str(g["name"]), "KILLS": str(g["kills"]), "DEATHS": str(g["deaths"]), "SCORE": str(g["score"]),
				"CAPS": str(g["captures"])}
			for c: Array in cols:
				if tot.has(c[0]):
					_text(ft, pr.position.x, c, str(tot[c[0]]), y, tint)
			y += LINE
		for r: Dictionary in g["rows"]:
			if bool(r["me"]):
				_root.draw_rect(Rect2(pr.position.x + 12.0, y - 1.0, pr.size.x - 24.0, LINE), BAR)
			var fn: RefCounted = f1
			var vals := {"NAME": str(r["name"]), "CLASS": str(r["class"]), "KILLS": str(r["kills"]), "DEATHS": str(r["deaths"]),
				"SCORE": str(r["score"]), "CAPS": str(r["captures"]), "PING": str(r["ping"])}
			for c: Array in cols:
				_text(fn, pr.position.x, c, vals[c[0]], y)
			y += LINE
		if int(g["team"]) >= 0:
			y += LINE   # a gap between the teams
	var left := time_line()
	if left != "" and f4 != null:
		f4.draw(_root, Vector2(roundf(pr.get_center().x - f4.measure(left) / 2.0), pr.end.y - MARGIN - 11.0), left)


func _text(f: RefCounted, x0: float, col: Array, text: String, y: float, tint := Color.WHITE) -> void:
	if f == null:
		return
	var x := x0 + float(col[1])
	if col[2] == "centre":
		x -= f.measure(text) / 2.0
	else:   # a long name or class is cut to its column
		var room := 164.0 if col[0] == "NAME" else 132.0
		while text.length() > 1 and f.measure(text) > room:
			text = text.left(text.length() - 1)
	f.draw(_root, Vector2(roundf(x), y), text, tint)
