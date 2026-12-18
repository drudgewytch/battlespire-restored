extends RefCounted
## The JSON query packets on a host's query socket (its LAN discovery socket, the game port + 1 by default; ENet owns
## the game port itself and Godot can't read foreign packets there). LAN packets are Godot var_to_bytes and never start
## with "{", so one socket serves both.
## - challenge (master -> host): {"bsq": 1, "t": "challenge", "nonce": hex32}. The host's announcer sends the nonce
##   back in its next heartbeat at once; nothing goes back over UDP.
## - ping (browser -> host): {"bsq": 1, "t": "ping", "n": int, "pad": ...} padded to PING_MIN bytes; the answer
##   {"bsq": 1, "t": "pong", "n", "p": players, "m": max, "pw": password} is never larger than the request (no
##   amplification for spoofed sources) and each source gets at most REPLIES_PER_S answers a second.

const BotRoster := preload("res://scripts/bot_roster.gd")
const PING_MIN := 96
const REPLIES_PER_S := 20
const NONCE_LEN := 32


## JSON from a stranger: null when it isn't any. (JSON.parse_string prints an engine error each time.)
static func quiet_json(pkt: PackedByteArray) -> Variant:
	for b in pkt:
		if b < 0x20 or b > 0x7E:
			return null   # ours is plain ASCII (the text decoder prints an error for bad UTF-8)
	var j := JSON.new()
	return j.data if j.parse(pkt.get_string_from_ascii()) == OK else null


static func parse(pkt: PackedByteArray) -> Dictionary:
	if pkt.size() < 2 or pkt.size() > 512 or pkt[0] != 0x7B:
		return {}
	var d: Variant = quiet_json(pkt)
	if not (d is Dictionary) or not (d.get("bsq") is float or d.get("bsq") is int) or int(d["bsq"]) != 1 or not (d.get("t") is String):
		return {}
	return d


static func encode(d: Dictionary) -> PackedByteArray:
	return JSON.stringify(d).to_utf8_buffer()


static func ping_packet(n: int) -> PackedByteArray:
	var d := {"bsq": 1, "t": "ping", "n": n, "pad": ""}
	var b := encode(d)
	d["pad"] = "x".repeat(maxi(PING_MIN - b.size(), 0))
	return encode(d)


static func valid_nonce(s: String) -> bool:
	return s.length() == NONCE_LEN and s.is_valid_hex_number(false)


## The host side, one per session.
class Responder:
	extends RefCounted
	var _window := {}       # source ip -> [second, replies]
	var challenges := 0     # tests: challenges seen
	var pongs := 0          # tests: pongs sent

	func handle(session: Node, sock: PacketPeerUDP, pkt: PackedByteArray, ip: String, port: int) -> void:
		var d := ServerQueryS.parse(pkt)
		if d.is_empty() or not session.is_host():
			return
		match str(d["t"]):
			"challenge":
				var nonce := str(d.get("nonce", ""))
				if ServerQueryS.valid_nonce(nonce):
					challenges += 1
					session.master_challenge.emit(nonce)
			"ping":
				if not _allow(ip):
					return
				var pw := str(session.password) != ""
				var back := ServerQueryS.encode({"bsq": 1, "t": "pong", "n": int(d.get("n", 0)) if (d.get("n") is float or d.get("n") is int) else 0,
					"p": BotRoster.humans(session), "m": mini(int(session.max_players), 8), "pw": pw})
				if back.size() > pkt.size():
					return   # an unpadded request gets nothing (no amplification)
				sock.set_dest_address(ip, port)
				sock.put_packet(back)
				pongs += 1

	func _allow(ip: String) -> bool:
		var sec := Time.get_ticks_msec() / 1000
		var w: Array = _window.get(ip, [sec, 0])
		if int(w[0]) != sec:
			w = [sec, 0]
		if int(w[1]) >= ServerQueryS.REPLIES_PER_S:
			return false
		w[1] = int(w[1]) + 1
		_window[ip] = w
		if _window.size() > 4096:
			_window.clear()
		return true


## The browser side: pings each server's query port and keeps the round trip (ms) and the live counts.
class Pinger:
	extends RefCounted
	var sock: PacketPeerUDP = null
	var results := {}       # "ip:qport" -> {ms, p, m, pw, at}
	var _sent := {}         # n -> [key, usec]
	var _n := 0
	var bind_ip := "*"

	func open() -> Error:
		close()
		sock = PacketPeerUDP.new()
		var e := sock.bind(0, bind_ip)
		if e != OK:
			sock = null
		return e

	func close() -> void:
		if sock != null:
			sock.close()
		sock = null

	func ping(ip: String, qport: int) -> void:
		if sock == null or ip == "" or qport <= 0:
			return
		_n += 1
		_sent[_n] = ["%s:%d" % [ip, qport], Time.get_ticks_usec()]
		sock.set_dest_address(ip, qport)
		sock.put_packet(ServerQueryS.ping_packet(_n))
		if _sent.size() > 1024:
			_sent.clear()

	## Read the answers; true when any result changed.
	func poll() -> bool:
		var changed := false
		while sock != null and sock.get_available_packet_count() > 0:
			var pkt := sock.get_packet()
			var d := ServerQueryS.parse(pkt)
			if d.is_empty() or str(d["t"]) != "pong":
				continue
			var n := int(d.get("n", -1)) if (d.get("n") is float or d.get("n") is int) else -1
			if not _sent.has(n):
				continue
			var s: Array = _sent[n]
			_sent.erase(n)
			results[s[0]] = {"ms": int((Time.get_ticks_usec() - int(s[1])) / 1000), "p": int(d.get("p", 0)),
				"m": int(d.get("m", 0)), "pw": bool(d.get("pw", false)), "at": Time.get_ticks_msec()}
			changed = true
		return changed

	func result(ip: String, qport: int) -> Dictionary:
		return results.get("%s:%d" % [ip, qport], {})


const ServerQueryS := preload("res://scripts/server_query.gd")
