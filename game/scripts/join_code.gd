extends Node
## Join codes without port forwarding. Nothing like it is in the original
## (IPX on a LAN, or Mplayer's lobby); JOIN CODES ORIGINAL turns it off.
## - Host: with a master server set, the game asks it for a code ("BS-7Q4K2M") and keeps it (heartbeat 30 s). Every
##   10 s its query socket (the LAN discovery socket) and its game socket (ENet's own, socket_send) greet the master's
##   rendezvous port, so the master knows both public addresses and the query socket's NAT stays open. When a joiner
##   is introduced ("punch" ip port) the game socket punches that address (one address at most once per 10 s, at most
##   20 addresses a minute); when a relay is opened ("relay" port token) it punches the master's relay port with that
##   token (and keeps doing so with the greetings): the token is what binds the relay's host side to this socket.
##   If the master answers "address" (this network sends UDP from another address than HTTPS) join codes can't
##   work here: the host is told once and stops greeting.
## - Joiner (the join list's address field takes a code): resolve the code, ask the rendezvous port to introduce it
##   from a local UDP port, punch the host's game address, then connect with ENet from that same port. No answer in
##   PUNCH_MS: ask for a relay from a fresh port (the master answers a cookie first; asking again with it proves this
##   address), send the relay's token from that port ("bind") and connect to the master's relay port instead. A refusal from the
##   host itself (password, full, ...) ends the try as a normal join does.
## Datagrams are JSON {"bsr": 1, "t": ...} (relay.py's table); the query socket hands them to `on_rendezvous`.

signal code_ready(code: String)
signal joined(ok: bool, why: String)

const MasterClient := preload("res://scripts/master_client.gd")
const NetSession := preload("res://scripts/net_session.gd")

const HELLO_S := 10.0
const HEARTBEAT_S := 30.0
const RETRY_S := 30.0
const PUNCH_MS := 2500.0
const ANSWER_MS := 2000.0
const PUNCHES := 4
const PUNCH := '{"bsr":1,"t":"punch"}'
const ALPHABET := "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
const ADDRESS_LINE := "Join codes don't work on this network (it uses two internet addresses). Turn off any VPN, or let a friend host."
const CODE_LEN := 6
const PUNCH_REPEAT_S := 10.0      # the same address is punched at most once in this long
const PUNCH_TARGETS := 20         # different addresses punched a minute, at most

var session: Node = null
var client: Node = null
var role := ""                    # "host" / "join"
var code := ""
var secret := ""
var master_ip := ""
var rv_port := 0
var state := "off"                # host: asking, ready, error:<x>; join: resolving, punching, connecting, relaying, relayed, done, failed:<x>
var tag := ""                     # host: this code's random value; the master sends it back, a forger can't know it
var tagged := false               # host: the master does that (an older one doesn't)
var relay_tokens := {}            # host: the master's relay ports it punches -> their tokens (kept open with the greetings)
var punched: Array = []           # host: [ip, port] it was asked to punch (tests)
var _punch_log := {}              # host: "ip:port" -> when it was last punched (seconds)
var password := ""
var _hello_due := 0.0
var _hb_due := 0.0
var _retry_due := -1.0
var _udp: PacketPeerUDP = null
var _wait := 0.0
var _ticket := ""                 # joiner: from /v1/resolve; join and relay requests carry it (the master proves our IP by it)
var _last_rv := {}                # joiner: the last relay request, resent once if no answer comes (UDP may lose it)
var _resent := false
var _peer := {}
var _local := 0
var _busy_left := 4               # joiner: how often a full relay is asked again (BUSY_MS apart) before giving up
var _ask_again := -1.0
const BUSY_MS := 1200.0
var sticky := false               # a dedicated server's code: it outlives a map, so players can follow to the next one


static func normal(t: String) -> String:
	return t.strip_edges().to_upper()


## "BS-" and six of the code's letters (no 0 / O / 1 / I), case ignored.
static func is_code(t: String) -> bool:
	var c := normal(t)
	if c.length() != 3 + CODE_LEN or not c.begins_with("BS-"):
		return false
	for ch in c.substr(3):
		if not ALPHABET.contains(ch):
			return false
	return true


static func _make(s: Node, url: String) -> Node:
	var old: Node = s.get_node_or_null("join_code")
	if old != null:
		old.name = "join_code_old"
		old.stop(true)
	var j: Node = (load("res://scripts/join_code.gd") as GDScript).new()
	j.name = "join_code"
	j.session = s
	j.client = MasterClient.new()
	j.client.base = url
	j.add_child(j.client)
	s.add_child(j)
	return j


## Host: ask the master for a code for this session's game.
static func host(s: Node, url := "", keep := false) -> Node:
	var was: Node = s.get_node_or_null("join_code")
	if keep and was != null and bool(was.sticky) and str(was.state) != "error:address" and was.client != null and str(was.client.base) == url:
		was.relay_tokens.clear()   # the last map's players come back through relays of their own
		was._hello_due = 0.0
		return was
	var j := _make(s, url)
	j.role = "host"
	j.sticky = keep
	j._ask()
	return j


## Joiner: join the game behind `c` with password `pw`; the session's join_result answers as for any join.
static func join(s: Node, c: String, pw: String, url := "") -> Node:
	var j := _make(s, url)
	j.role = "join"
	j.code = normal(c)
	j.password = pw
	j._resolve()
	return j


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## Stop: a host's code is dropped on the master (the node frees itself once the master answered when `free_after`).
func stop(free_after := false) -> void:
	var dropping := role == "host" and code != "" and secret != "" and client != null and state == "ready"
	state = "off"
	_close_udp()
	if session != null and is_instance_valid(session):
		if session.rendezvous.is_connected(on_rendezvous):
			session.rendezvous.disconnect(on_rendezvous)
		session.hold_failures = false
	if dropping:
		client.call_api("code/drop", {"code": code, "secret": secret}, func(_c: int, _b: Variant) -> void:
			if free_after:
				queue_free())
		get_tree().create_timer(MasterClient.TIMEOUT_S + 1.0, true).timeout.connect(func() -> void:
			if free_after and is_instance_valid(self) and not is_queued_for_deletion():
				queue_free())
	elif free_after:
		queue_free()


func _exit_tree() -> void:
	_close_udp()


static func host_ip(url: String) -> String:
	var h := url
	for p: String in ["https://", "http://"]:
		if h.begins_with(p):
			h = h.substr(p.length())
	var slash := h.find("/")
	if slash >= 0:
		h = h.left(slash)
	if h.begins_with("["):
		return h.substr(1, h.find("]") - 1)
	if h.count(":") == 1:
		h = h.left(h.find(":"))
	if h.is_valid_ip_address():
		return h
	return IP.resolve_hostname(h, IP.TYPE_IPV4)


# --- host ------------------------------------------------------------------------------------------------------------

func _ask() -> void:
	state = "asking"
	client.call_api("code", {"proto": 1, "game": "battlespire-remastered", "version": NetSession.PROTOCOL,
		"port": int(session.port), "query_port": int(session.discovery_port)}, _on_code)


func _on_code(c: int, body: Variant) -> void:
	if not is_instance_valid(session) or not session.is_host():
		return
	if c != 200 or not (body is Dictionary) or not is_code(str(body.get("code", ""))):
		state = "error:%s" % (str(body.get("error", c)) if body is Dictionary else str(c))
		_retry_due = RETRY_S
		return
	code = str(body["code"])
	secret = str(body.get("secret", ""))
	rv_port = int(body.get("rendezvous", 0))
	master_ip = host_ip(client.url())
	tag = Crypto.new().generate_random_bytes(16).hex_encode()
	tagged = body.get("tagged") == true
	state = "ready"
	if not session.rendezvous.is_connected(on_rendezvous):
		session.rendezvous.connect(on_rendezvous)
	_hello()
	_hb_due = HEARTBEAT_S
	code_ready.emit(code)


func _hello() -> void:
	if master_ip == "" or rv_port <= 0:
		return
	var greet := {"bsr": 1, "code": code, "secret": secret, "n": tag}
	greet["t"] = "host"
	session.send_query(master_ip, rv_port, JSON.stringify(greet).to_utf8_buffer())
	greet["t"] = "game"
	session.game_socket_send(master_ip, rv_port, JSON.stringify(greet).to_utf8_buffer())
	for p: int in relay_tokens:
		session.game_socket_send(master_ip, p, _relay_punch(p))
	_hello_due = HELLO_S


func _relay_punch(p: int) -> PackedByteArray:
	return JSON.stringify({"bsr": 1, "t": "punch", "token": str(relay_tokens[p])}).to_utf8_buffer()


## Whether the host may punch `ip:port` now (finding 5: forged joins must not turn hosts into a flood).
func _may_punch(ip: String, port: int) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	for k: String in _punch_log.keys():
		if now - float(_punch_log[k]) >= 60.0:
			_punch_log.erase(k)
	var key := "%s:%d" % [ip, port]
	if _punch_log.has(key) and now - float(_punch_log[key]) < PUNCH_REPEAT_S:
		return false
	if not _punch_log.has(key) and _punch_log.size() >= PUNCH_TARGETS:
		return false
	_punch_log[key] = now
	return true


## A datagram from the master on the query socket (net_session.gd hands every {"bsr": ...} packet here).
func on_rendezvous(d: Dictionary, ip: String, port: int) -> void:
	if role != "host" or ip != master_ip or port != rv_port or (tagged and str(d.get("n", "")) != tag):
		return
	match str(d.get("t", "")):
		"punch":
			var to_ip := str(d.get("ip", ""))
			var to_port := int(d.get("port", 0))
			if to_ip.is_valid_ip_address() and to_port > 0 and to_port < 65536 and _may_punch(to_ip, to_port):
				punched.append([to_ip, to_port])
				for k in PUNCHES:
					session.game_socket_send(to_ip, to_port, PUNCH.to_utf8_buffer())
		"relay":
			var p := int(d.get("port", 0))
			var tok := str(d.get("token", ""))
			if p > 0 and p < 65536 and tok.length() == 32:
				relay_tokens[p] = tok   # a port reused for a newer relay gets the newer token
				var who := str(d.get("ip", ""))
				session.relay_allowed["%s:%d" % [master_ip, p]] = who if who.is_valid_ip_address() else ""
				for k in PUNCHES:
					session.game_socket_send(master_ip, p, _relay_punch(p))
		"error":
			if str(d.get("code", "")) == "address" and state == "ready":
				state = "error:address"   # _process stops greeting and heartbeating; the code lapses on the master
				session.message.emit(ADDRESS_LINE)


# --- joiner ----------------------------------------------------------------------------------------------------------

func _resolve() -> void:
	state = "resolving"
	client.call_api("resolve?code=" + code, null, _on_resolved)


func _on_resolved(c: int, body: Variant) -> void:
	if state != "resolving":
		return
	if c != 200 or not (body is Dictionary):
		_finish(false, "code_unknown" if c == 404 or c == 400 else ("no_master" if body is Dictionary and str(body.get("error", "")) == "no_master" else "no_answer"))
		return
	master_ip = host_ip(client.url())
	rv_port = int(body.get("rendezvous", 0))
	_peer = {"ip": str(body.get("address", "")), "port": int(body.get("port", 0))}
	_ticket = str(body.get("ticket", ""))
	if not _open_udp():
		_finish(false, "connect")
		return
	_send_rv({"t": "join", "code": code, "ticket": _ticket})
	state = "punching"
	_wait = ANSWER_MS


func _open_udp() -> bool:
	_close_udp()
	_udp = PacketPeerUDP.new()
	var bind := "127.0.0.1" if NetSession.loopback_only else "*"
	var p := NetSession.free_udp_port() if NetSession.loopback_only else 0
	if _udp.bind(p, bind) != OK:
		_udp = null
		return false
	_local = _udp.get_local_port()
	return true


func _close_udp() -> void:
	if _udp != null:
		_udp.close()
	_udp = null


## A relay request (with or without the cookie): sent now, and once more if no answer has come halfway through ANSWER_MS.
func _relay_ask(msg: Dictionary) -> void:
	_last_rv = msg.duplicate()
	_resent = false
	_wait = ANSWER_MS
	_send_rv(msg)


func _send_rv(msg: Dictionary) -> void:
	if _udp == null:
		return
	msg["bsr"] = 1
	_udp.set_dest_address(master_ip, rv_port)
	_udp.put_packet(JSON.stringify(msg).to_utf8_buffer())


## The master's answer on the joiner's UDP port, or {}.
func _answer() -> Dictionary:
	while _udp != null and _udp.get_available_packet_count() > 0:
		var pkt := _udp.get_packet()
		if _udp.get_packet_ip() != master_ip or int(_udp.get_packet_port()) != rv_port:
			continue   # the host's punch (or anything else) on this port
		var d: Variant = preload("res://scripts/server_query.gd").quiet_json(pkt)
		if d is Dictionary and d.get("bsr") is float and int(d["bsr"]) == 1:
			return d
	return {}


func _connect(ip: String, port: int, quiet: bool) -> void:
	_close_udp()
	session.hold_failures = quiet
	if quiet and not session.attempt_failed.is_connected(_on_attempt_failed):
		session.attempt_failed.connect(_on_attempt_failed)
	if not session.join_result.is_connected(_on_join_result):
		session.join_result.connect(_on_join_result)
	session.client_local_port = _local
	session.join_label = code
	var err: Error = session.join_game(ip, port, password)
	session.join_label = ""
	session.client_local_port = 0
	if err != OK:
		_finish(false, "connect")


func _on_join_result(ok: bool, why: String) -> void:
	if state in ["connecting", "relayed"]:
		state = "done" if ok else "failed:%s" % why
		session.hold_failures = false
		joined.emit(ok, why)


## The direct try failed quietly: no answer means the NAT (relay next); any real refusal is the host's answer.
func _on_attempt_failed(why: String) -> void:
	if state != "connecting":
		return
	if why in ["no_answer", "connect"]:
		_relay()
	else:
		_finish(false, why)


func _relay() -> void:
	session.close()
	session.hold_failures = false
	if not _open_udp():
		_finish(false, "connect")
		return
	_relay_ask({"t": "relay", "code": code, "ticket": _ticket})
	state = "relaying"
	_wait = ANSWER_MS


func _finish(ok: bool, why: String) -> void:
	_close_udp()
	state = "done" if ok else "failed:%s" % why
	session.hold_failures = false
	if not ok:
		session.join_result.emit(false, why)
	joined.emit(ok, why)


func _process(delta: float) -> void:
	if session == null or not is_instance_valid(session):
		return
	var ms := delta * 1000.0
	if role == "host":
		if _retry_due >= 0.0:
			_retry_due -= delta
			if _retry_due < 0.0 and session.is_host():
				_ask()
		if state != "ready" or not session.is_host():
			return
		_hello_due -= delta
		if _hello_due <= 0.0:
			_hello()
		_hb_due -= delta
		if _hb_due <= 0.0:
			_hb_due = HEARTBEAT_S
			client.call_api("code/heartbeat", {"code": code, "secret": secret}, func(c: int, _b: Variant) -> void:
				if c == 404 and is_instance_valid(session) and session.is_host():
					_ask())   # the master forgot it (a restart): a new code, announced again
		return
	match state:
		"punching":
			var a := _answer()
			if str(a.get("t", "")) == "peer":
				_peer = {"ip": str(a.get("ip", _peer.get("ip", ""))), "port": int(a.get("port", _peer.get("port", 0)))}
			elif str(a.get("t", "")) == "error":
				_finish(false, "code_unknown")
				return
			_wait -= ms
			if not a.is_empty() or _wait <= 0.0:
				for k in PUNCHES:   # punch the host's game address (opens our NAT toward it)
					_udp.set_dest_address(str(_peer["ip"]), int(_peer["port"]))
					_udp.put_packet(PUNCH.to_utf8_buffer())
				state = "connecting"
				_wait = PUNCH_MS
				_connect(str(_peer["ip"]), int(_peer["port"]), true)
		"connecting":
			_wait -= ms
			if _wait <= 0.0 and not session.connected and session.map_phase() == "":   # a map offer: the host was reached
				_relay()
		"relaying":
			if _ask_again > 0.0:
				_ask_again -= ms
				if _ask_again <= 0.0:
					_relay_ask({"t": "relay", "code": code, "ticket": _ticket})
				return
			var a := _answer()
			if str(a.get("t", "")) == "cookie":
				_relay_ask({"t": "relay", "code": code, "ticket": _ticket, "cookie": str(a.get("cookie", ""))})   # same socket: proves the address
			elif str(a.get("t", "")) == "relay":
				var rp := int(a.get("port", 0))
				var bind := JSON.stringify({"bsr": 1, "t": "bind", "token": str(a.get("token", ""))}).to_utf8_buffer()
				for k in PUNCHES:   # from the port ENet will use: binds the relay's joiner side to it
					_udp.set_dest_address(master_ip, rp)
					_udp.put_packet(bind)
				state = "relayed"
				_connect(master_ip, rp, false)
			elif str(a.get("t", "")) == "error":
				if str(a.get("code", "")) == "busy" and _busy_left > 0:
					_busy_left -= 1   # several friends at once: the others' relays are bound in a moment
					_ask_again = BUSY_MS
				else:
					_finish(false, "relay_busy")
			else:
				_wait -= ms
				if not _resent and _wait <= ANSWER_MS / 2.0:
					_resent = true
					_send_rv(_last_rv.duplicate())   # one lost datagram shouldn't end the join
				if _wait <= 0.0:
					_finish(false, "no_answer")

