extends RefCounted
## The SERVER BROWSER, modern menus only (MULT00's third pill; SERVER LIST: ORIGINAL keeps the original's two). One
## list of every game this machine can see: the master server's internet games and the LAN's adverts, on MULT06's
## picture (the join list's), drawn and driven by multi_front.gd, which owns the screen and the join steps after it
## (MULT08 password only when the game has one, MULT03, MULT04 back here).
## - Columns: name, LAN (a LAN game), mode, map, players / max,
##   ping (a live UDP ping to each server's query port, server_query.gd), PASS (a password).
## - Filters on the line under the list (a click cycles one, a right click goes back): mode, map, ping limit, has room,
##   no password.
## - The MASTER field under the filters: the master server's address (Settings.master_url, "" = none; the browser then
##   lists LAN games only and says so). R refreshes; Enter or a double click joins; Esc goes back to MULT00.

const MasterClient := preload("res://scripts/master_client.gd")
const ServerQuery := preload("res://scripts/server_query.gd")
const JoinCode := preload("res://scripts/join_code.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const NetSession := preload("res://scripts/net_session.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const Settings := preload("res://scripts/settings.gd")
const TextField := preload("res://scripts/text_field.gd")

const LIST := Rect2(41, 85, 562, 303)       # MULT06's list box
const LINE := 16.0
const ROWS := 17                            # under the column header row
const BAR := Color8(66, 66, 132)            # the list box's bar (0x16FDB)
const HEADER_AT := Vector2(320, 27)
const DIM := Color(0.62, 0.62, 0.62)
const GOLD := Color8(232, 184, 72)
const OLD := Color(0.55, 0.45, 0.45)        # another version / other data: listed, can't be joined
## Column left edges and widths in the list box (font 1).
const COLS := {"name": [44, 210], "badge": [256, 36], "mode": [294, 70], "map": [368, 56], "players": [428, 56],
	"ping": [488, 52], "pass": [548, 52]}
const FILTER_Y := [413.0]                   # one line between the list box's frame (to y 403) and the master field (435)
const FILTER_SCALE := 0.75                  # smaller than the list's text, clear of Join
const FILTER_LINES := [["mode", "ping", "room", "open"]]
const FILTER_X0 := 44.0
const FILTER_GAP := 14.0
const FILTER_X1 := 500.0                    # left of the Join button (512)
const MASTER_RECT := Rect2(41, 435, 459, 24)
const REFRESH_AT := Vector2(44, 464)   # drawn at FILTER_SCALE
const PING_EVERY_MS := 4000.0
const LIST_EVERY_MS := 30000.0               # the master's own heartbeat period: no sooner, unasked
const MODES := ["", "coop", "deathmatch", "team", "ctf"]
const MODE_NAMES := {"": "ALL MODES", "coop": "CO-OP", "deathmatch": "DEATHMATCH", "team": "TEAM", "ctf": "FLAG"}
const MODE_SHORT := {"coop": "COOP", "deathmatch": "DEATH", "team": "TEAM", "ctf": "FLAG"}
const PINGS := [0, 100, 200, 300]
const TIPS := {"mode": "Show one game type only (click: next, right click: back).",
	"ping": "Hide games slower to answer than this.",
	"room": "Hide full games.", "open": "Hide games that ask for a password.",
	"master": "The master server's address (an internet list of games). Empty: LAN games only.",
	"refresh": "R: ask the master server and the LAN again."}
const MASTER_EMPTY := "[ No master server: type its address ]"
## Status lines (port words; the header when no game is picked, and the message box after a refresh).
const S_NO_MASTER := "No master server set: LAN games only."
const S_ASKING := "Asking the master server..."
const MAX_LISTED := 500   # entries taken from the master
const S_UNREACHABLE := "The master server did not answer: LAN games only."
const S_REFUSED := "The master server refused the request: LAN games only."
const S_NONE := "No games found."
const S_PICK := "Pick a game, then Join."
const S_STARTED := " (playing: joins open after this game)"
const JOIN_TIP := "Join the highlighted game."

static var filters := {"mode": "", "ping": 0, "room": false, "open": false}

var front: Node = null                      # multi_front.gd
var net: Node = null
var client: Node = null                     # master_client.gd
var pinger: RefCounted = ServerQuery.Pinger.new()
var master_field := TextField.new(200)
var internet: Array = []                    # the master's servers (checked fields)
var rows: Array = []                        # the shown, filtered list
var sel := -1
var top := 0
var status := ""
var asking := false
var _ping_due := 0.0
var _list_due := 0.0
var _filter_rects := {}                     # key -> Rect2


func _init(f: Node, session: Node) -> void:
	front = f
	net = session
	client = MasterClient.new()
	client.name = "master_client"
	front.add_child(client)
	if NetSession.loopback_only:
		pinger.bind_ip = "127.0.0.1"


## The screen opens: the LAN query starts (multi_front), the master is asked, pings start.
func enter() -> void:
	master_field.text = MasterClient.forced_url() if MasterClient.forced_url() != "" else Settings.master_url()
	if pinger.sock == null:
		pinger.open()
	refresh()


func leave() -> void:
	pinger.close()


## The screen's buttons: MULT06's Done (join) and Cancel, then the browser's own spots (filters, master, refresh).
func table() -> Array:
	var t: Array = NetRules.table("JOIN").duplicate(true)
	if t.size() >= 1:
		t[0]["tooltip"] = JOIN_TIP
	_layout_filters()
	for k: String in ["mode", "ping", "room", "open"]:
		var r: Rect2 = _filter_rects[k]
		t.append({"rect": [int(r.position.x), int(r.position.y), int(r.end.x), int(r.end.y)], "flags": [35, 0], "key": null,
			"tooltip": TIPS[k]})
	t.append({"rect": [int(MASTER_RECT.position.x), int(MASTER_RECT.position.y), int(MASTER_RECT.end.x), int(MASTER_RECT.end.y)],
		"flags": [35, 0], "key": null, "tooltip": TIPS["master"]})
	var f1: RefCounted = _font()
	var w := int(ceil((f1.measure(refresh_label()) if f1 != null else 120) * FILTER_SCALE))
	t.append({"rect": [int(REFRESH_AT.x) - 3, int(REFRESH_AT.y) - 2, int(REFRESH_AT.x) + w + 3, int(REFRESH_AT.y) + int(ceil(17 * FILTER_SCALE)) + 2],
		"flags": [35, 0], "key": 19, "tooltip": TIPS["refresh"]})   # scancode R
	return t


enum B { JOIN, BACK, MODE, PING, ROOM, OPEN, MASTER, REFRESH }


static func refresh_label() -> String:
	return "R: REFRESH"


func _font() -> RefCounted:
	return load("res://scripts/bs_font.gd").load_font(1)


# --- the data --------------------------------------------------------------------------------------------------------

## Ask the master again (when one is set) and ping everything.
func refresh() -> void:
	var u := MasterClient.forced_url()
	if u == "":
		u = MasterClient.clean_url(master_field.text)
	client.base = u
	_list_due = LIST_EVERY_MS
	if u == "":
		internet = []
		status = S_NO_MASTER
		rebuild()
		return
	asking = true
	status = S_ASKING
	client.call_api("list", null, func(code: int, d: Variant) -> void:
		asking = false
		if code == 200 and d is Dictionary and d.get("servers") is Array:
			internet = []
			for e: Variant in d["servers"]:
				if internet.size() >= MAX_LISTED:
					break   # each one is pinged from here
				var c := check_entry(e)
				if not c.is_empty():
					internet.append(c)
			status = ""
		else:
			internet = []
			status = S_UNREACHABLE if code == 0 else S_REFUSED
			if front != null and front.get("screen") != null:
				front.screen.message(status)
		rebuild()
		_ping_all())
	_ping_all()


## One master entry, field by field (the master checks too, but this game trusts nothing it is told); {} = dropped.
## Fields this game does not use (an older master's "official" token) are ignored.
func check_entry(e: Variant) -> Dictionary:
	if not (e is Dictionary):
		return {}
	var d: Dictionary = e
	var num := func(k: String, lo: int, hi: int) -> int:
		var v: Variant = d.get(k)
		return clampi(int(v), lo, hi) if (v is int or v is float) else lo
	var addr := str(d.get("address", ""))
	if not addr.is_valid_ip_address():
		return {}
	var port: int = num.call("port", 0, 65535)
	var qport: int = num.call("query_port", 0, 65535)
	if port < 1 or qport < 1:
		return {}
	var mode := str(d.get("mode", ""))
	if not MODE_SHORT.has(mode):
		return {}
	var name := _printable(str(d.get("name", "")), 32)
	var r := {"src": "net", "address": addr, "port": port, "qport": qport, "name": name, "mode": mode,
		"map": _printable(str(d.get("map", "")), 48), "map_title": _printable(str(d.get("map_title", "")), 40),
		"players": num.call("players", 0, 8), "max": maxi(num.call("max", 1, 8), 1), "password": d.get("password") == true,
		"bots": num.call("bots", 0, 8),   # computer players besides the people
		"dedicated": d.get("dedicated") == true, "started": d.get("started") == true, "version": num.call("version", 0, 1 << 30),
		"data_version": num.call("data_version", 0, 1 << 30)}
	# the game's join code; it is joined by that, not by its address
	var jc := JoinCode.normal(str(d.get("code", "")).left(16))
	r["code"] = jc if JoinCode.is_code(jc) else ""
	return r


static func _printable(s: String, n: int) -> String:
	var out := ""
	for c in s:
		if c.unicode_at(0) >= 32 and c.unicode_at(0) != 127:
			out += c
	return out.left(n)


## The LAN adverts as rows.
func lan_rows() -> Array:
	var out := []
	for g: Dictionary in net.games:
		var letter := str(g.get("letter", "N"))
		var t := int(g.get("type", NetRules.Type.COOP))
		var mode: String = "ctf" if letter == "C" else {NetRules.Type.DEATHMATCH: "deathmatch", NetRules.Type.TEAM: "team"}.get(t, "coop")
		var name := str(g.get("name", ""))
		if name == "":
			name = NetRules.header_name(str(g.get("info", "")))
		out.append({"src": "lan", "address": str(g["ip"]), "port": int(g["port"]), "qport": int(g.get("qport", int(g["port"]) + 1)),
			"name": name, "mode": mode, "map": str(g.get("map", "")), "map_title": "", "players": int(g.get("players", 0)),
			"bots": clampi(int(g.get("bots", 0)), 0, 8),
			"max": int(g.get("max", NetRules.MAX_PLAYERS)), "password": bool(g.get("pw", false)), "dedicated": false, "started": false,
			"version": NetSession.PROTOCOL, "data_version": my_data_version()})
	return out


## Every game (internet first, then LAN; a LAN game also listed by the master shows once, as the master's), filtered.
func all_rows() -> Array:
	var out := internet.duplicate()
	var seen := {}
	for r: Dictionary in out:
		seen["%s:%d" % [r["address"], r["port"]]] = true
	for r: Dictionary in lan_rows():
		if not seen.has("%s:%d" % [r["address"], r["port"]]):
			out.append(r)
	for r: Dictionary in out:
		var p: Dictionary = pinger.result(str(r["address"]), int(r["qport"]))
		r["ping"] = int(p["ms"]) if not p.is_empty() else -1
		if not p.is_empty():
			r["players"] = clampi(int(p.get("p", r["players"])), 0, 8)   # the server's own live count
			r["password"] = bool(p.get("pw", r["password"]))
	return out


## The players column: "people/max", or "people + N bots" when the game has bots.
static func players_text(r: Dictionary) -> String:
	var b := int(r.get("bots", 0))
	if b > 0:
		return "%d + %d bot%s" % [int(r.get("players", 0)), b, "" if b == 1 else "s"]
	return "%d/%d" % [int(r.get("players", 0)), int(r.get("max", NetRules.MAX_PLAYERS))]


## Full counts people only: a bot always gives up its place to a person.
static func is_full(r: Dictionary) -> bool:
	return int(r.get("players", 0)) >= int(r.get("max", NetRules.MAX_PLAYERS))


func passes(r: Dictionary) -> bool:
	if str(filters["mode"]) != "" and str(r["mode"]) != str(filters["mode"]):
		return false
	var lim := int(filters["ping"])
	if lim > 0 and (int(r.get("ping", -1)) < 0 or int(r["ping"]) > lim):
		return false
	if bool(filters["room"]) and is_full(r):
		return false
	if bool(filters["open"]) and bool(r["password"]):
		return false
	return true


func rebuild() -> void:
	var was: Variant = rows[sel] if sel >= 0 and sel < rows.size() else null
	rows = all_rows().filter(passes)
	# by ping (unknown last), then by name
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a["ping"]) if int(a["ping"]) >= 0 else 1 << 20
		var pb := int(b["ping"]) if int(b["ping"]) >= 0 else 1 << 20
		if pa != pb:
			return pa < pb
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	sel = -1
	if was != null:
		for k in rows.size():
			if rows[k]["address"] == was["address"] and rows[k]["port"] == was["port"] and str(rows[k].get("code", "")) == str(was.get("code", "")):
				sel = k
	top = clampi(top, 0, maxi(rows.size() - ROWS, 0))
	if front != null:
		front._over.queue_redraw()


func _ping_all() -> void:
	_ping_due = PING_EVERY_MS
	for r: Dictionary in internet + lan_rows():
		pinger.ping(str(r["address"]), int(r["qport"]))


func process(delta: float) -> void:
	if pinger.poll():
		rebuild()
	_ping_due -= delta * 1000.0
	if _ping_due <= 0.0:
		_ping_all()
	_list_due -= delta * 1000.0
	if _list_due <= 0.0 and not asking and client.base != "":
		refresh()


func on_lan_changed() -> void:
	rebuild()
	_ping_all()


## A row can be joined: the same protocol and converted data as this machine.
func compatible(r: Dictionary) -> bool:
	return int(r["version"]) == NetSession.PROTOCOL and int(r["data_version"]) == my_data_version()


## This install's converted-data version. The session fills `identity` only when it hosts or joins, so on a fresh
## launch it is empty and every real server (data_version 1) read as from another converter: read the manifest then.
var _own_data_version := -1
func my_data_version() -> int:
	if net.identity is Dictionary and not (net.identity as Dictionary).is_empty():
		return int(net.identity.get("data_version", 0))
	if _own_data_version < 0:
		_own_data_version = int(NetSession.data_identity().get("data_version", 0))
	return _own_data_version


# --- the filters -------------------------------------------------------------------------------------------------------

func filter_text(k: String) -> String:
	match k:
		"mode":
			return MODE_NAMES[str(filters["mode"])]
		"ping":
			return "ANY PING" if int(filters["ping"]) == 0 else "PING < %d" % int(filters["ping"])
		"room":
			return "HAS ROOM" if filters["room"] else "FULL TOO"
		"open":
			return "NO PASSWORD" if filters["open"] else "LOCKED TOO"
	return ""


func _layout_filters() -> void:
	var f1: RefCounted = _font()
	for line in FILTER_LINES.size():
		# One line, spread evenly over the list's width (each spot as wide as its widest text)
		var ws: Array = (FILTER_LINES[line] as Array).map(func(k: String) -> float: return (float(f1.measure(_widest(k))) if f1 != null else 80.0) * FILTER_SCALE)
		var used: float = ws.reduce(func(a: float, b: float) -> float: return a + b, 0.0)
		var gap := maxf(FILTER_GAP, (FILTER_X1 - FILTER_X0 - used) / maxf(ws.size() - 1, 1))
		var x := FILTER_X0
		for i in ws.size():
			_filter_rects[FILTER_LINES[line][i]] = Rect2(x - 3, float(FILTER_Y[line]), ws[i] + 6, ceilf(16.0 * FILTER_SCALE) + 1)
			x += ws[i] + gap


## The widest text a filter can show (its spot doesn't move as it cycles).
func _widest(k: String) -> String:
	match k:
		"mode":
			return "DEATHMATCH"
		"ping":
			return "PING < 300"
		"room":
			return "HAS ROOM"
		"open":
			return "NO PASSWORD"
	return ""


## Next (step +1) or previous value of a filter.
func cycle(k: String, step := 1) -> void:
	match k:
		"mode":
			filters["mode"] = MODES[posmod(MODES.find(str(filters["mode"])) + step, MODES.size())]
		"ping":
			filters["ping"] = PINGS[posmod(PINGS.find(int(filters["ping"])) + step, PINGS.size())]
		"room", "open":
			filters[k] = not bool(filters[k])
	rebuild()


## The map's short name: this machine's catalogue code for the id (Dm1, Cf2, Lv1; a mod map's title), else the code
## the server sent.
func map_name(id: String, sent: String) -> String:
	var r: Dictionary = MapCatalogue.find(id) if id != "" else {}
	if not r.is_empty():
		return str(r.get("code", "")) if str(r.get("source", "")) != "mod" and str(r.get("code", "")) != "" else MapCatalogue.label(r)
	return sent if sent != "" else id


# --- input (from multi_front.gd) ---------------------------------------------------------------------------------------

func pressed(i: int) -> void:
	match i:
		B.JOIN:
			join_selected()
		B.BACK:
			front.browser_back()
		B.MODE:
			cycle("mode")
		B.PING:
			cycle("ping")
		B.ROOM:
			cycle("room")
		B.OPEN:
			cycle("open")
		B.MASTER:
			front._edit(master_field, false)
		B.REFRESH:
			net.start_browse()   # a fresh LAN query too
			refresh()


func right_pressed(i: int) -> void:
	var k: Variant = {B.MODE: "mode", B.PING: "ping", B.ROOM: "room", B.OPEN: "open"}.get(i)
	if k != null:
		cycle(str(k), -1)


## The MASTER field's Enter: saved, then the list asked again.
func commit_master() -> void:
	var u := MasterClient.clean_url(master_field.text)
	master_field.text = u
	Settings.set_master_url(u)
	refresh()


func row_at(p: Vector2) -> int:
	var body := Rect2(LIST.position + Vector2(0, LINE), Vector2(LIST.size.x, LINE * ROWS))
	if not body.has_point(p):
		return -1
	var k := top + int((p.y - body.position.y) / LINE)
	return k if k < rows.size() else -1


func select(k: int) -> void:
	if rows.is_empty():
		return
	sel = clampi(k, 0, rows.size() - 1)
	if sel < top:
		top = sel
	elif sel >= top + ROWS:
		top = sel - ROWS + 1
	front._over.queue_redraw()


func scroll(step: int) -> void:
	top = clampi(top + step, 0, maxi(rows.size() - ROWS, 0))
	front._over.queue_redraw()


## Done / Enter / a double click: the picked game's join (its password asked only when it has one).
func join_selected() -> void:
	if sel < 0 or sel >= rows.size():
		front.screen.message(NetRules.text("no_game_selected", S_PICK))
		return
	var r: Dictionary = rows[sel]
	if bool(r.get("started", false)):
		front.screen.message(front.REASONS["started"])   # joins close at the start (faithful, 0x651AC)
		return
	if not compatible(r):
		front.screen.message(front.REASONS["version"] if int(r["version"]) != NetSession.PROTOCOL else front.REASONS["data"])
		return
	var t := {"ip": str(r["address"]), "port": int(r["port"])}
	if str(r.get("code", "")) != "":
		t = {"code": str(r["code"]), "ip": "", "port": 0}
	front.join_from_browser(t, bool(r["password"]))


func header() -> String:
	if sel >= 0 and sel < rows.size():
		return str(rows[sel]["name"]) + (S_STARTED if bool(rows[sel].get("started", false)) else "")
	if status != "":
		return status
	return S_PICK if not rows.is_empty() else S_NONE


# --- drawing -----------------------------------------------------------------------------------------------------------

func _fit(f1: RefCounted, t: String, w: float) -> String:
	if f1.measure(t) <= w:
		return t
	while t.length() > 1 and f1.measure(t + ".") > w:
		t = t.left(t.length() - 1)
	return t + "."


func draw(ci: CanvasItem, f1: RefCounted, editing: RefCounted, clock_ms: float) -> void:
	var h := header()
	f1.draw(ci, Vector2(roundf(HEADER_AT.x - f1.measure(h) / 2.0), HEADER_AT.y), h)
	var y0 := LIST.position.y
	var heads := {"name": "NAME", "badge": "", "mode": "MODE", "map": "MAP", "players": "PLAY", "ping": "PING", "pass": "PASS"}
	for k: String in heads:
		f1.draw(ci, Vector2(COLS[k][0], y0), heads[k], DIM)
	for k in range(top, mini(top + ROWS, rows.size())):
		var r: Dictionary = rows[k]
		var y := y0 + LINE * (1 + k - top)
		if k == sel:
			ci.draw_rect(Rect2(LIST.position.x, y, LIST.size.x + 1, LINE), BAR)
		var tint := Color.WHITE if compatible(r) and not bool(r.get("started", false)) else OLD
		f1.draw(ci, Vector2(COLS["name"][0], y), _fit(f1, str(r["name"]), COLS["name"][1]), tint)
		if str(r["src"]) == "lan":
			f1.draw(ci, Vector2(COLS["badge"][0], y), "LAN", DIM)
		f1.draw(ci, Vector2(COLS["mode"][0], y), MODE_SHORT.get(str(r["mode"]), "?"), tint)
		f1.draw(ci, Vector2(COLS["map"][0], y), _fit(f1, map_name(str(r["map"]), str(r["map_title"])), COLS["map"][1]), tint)
		f1.draw(ci, Vector2(COLS["players"][0], y), _fit(f1, players_text(r), COLS["players"][1]), tint)
		f1.draw(ci, Vector2(COLS["ping"][0], y), str(int(r["ping"])) if int(r["ping"]) >= 0 else "-", tint)
		if bool(r["password"]):
			f1.draw(ci, Vector2(COLS["pass"][0], y), "YES", tint)
	for k: String in _filter_rects:
		var on := filter_text(k) != filter_text_default(k)
		var fr: Rect2 = _filter_rects[k]
		var txt := filter_text(k)
		var fat := Vector2(fr.position.x + (fr.size.x - f1.measure(txt) * FILTER_SCALE) / 2.0, fr.position.y + 1)
		ci.draw_set_transform(fat, 0.0, Vector2(FILTER_SCALE, FILTER_SCALE))
		f1.draw(ci, Vector2.ZERO, txt, GOLD if on else Color.WHITE)
		ci.draw_set_transform(Vector2.ZERO)
	ci.draw_rect(MASTER_RECT, Color(0, 0, 0, 0.55))
	ci.draw_rect(MASTER_RECT, Color8(74, 106, 106), false, 1.0)
	var at := MASTER_RECT.position + Vector2(8, 4)
	if master_field == editing or master_field.text != "":
		f1.draw(ci, at, _fit(f1, master_field.shown(clock_ms), MASTER_RECT.size.x - 16) if master_field != editing else master_field.shown(clock_ms).right(52))
	else:
		f1.draw(ci, at, MASTER_EMPTY, Color(1, 1, 1, 0.55))
	ci.draw_set_transform(REFRESH_AT, 0.0, Vector2(FILTER_SCALE, FILTER_SCALE))   # the filters' size
	f1.draw(ci, Vector2.ZERO, refresh_label(), DIM)
	ci.draw_set_transform(Vector2.ZERO)


func filter_text_default(k: String) -> String:
	var keep: Variant = filters[k]
	filters[k] = {"mode": "", "ping": 0, "room": false, "open": false}[k]
	var t := filter_text(k)
	filters[k] = keep
	return t
