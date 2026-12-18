extends Node
## One network session. The `Net` autoload (net.gd) is the game's session; tests make more of these in one process.
##
## Transport: Godot's SceneMultiplayer over ENet (the original's IPX broadcast / Netgine is an Engine item). The host
## is peer 1 and the star's centre: clients talk to it and it relays what the original broadcast. Every message is a
## `send_bytes` array whose first element is the original's packet type: Chat 2, Status 35,
## PlaceRemotePlayer 37, Seed 38, StartGame 43, TeamName 60; the port's own: the peer table (100), the host's
## keep-alive (101) and a notice (102, booted / left lines). Nothing carries game data: maps go by id and hash.
##
## Joining (0x63B8A, 0x7716C; decided in SceneMultiplayer's auth step): the host says hello with its public settings
## (map id and hash); the joiner answers with the typed password and its own hash of that map; the host accepts with a
## slot or denies with a reason: "started" (joining closes at StartGame, 0x651AC), "full" (8 players, 0x31FA8),
## "version", "data" / "exe" (the converted data differs), "password" (exact match, 0x63B8A), "no_map" / "map". The
## joiner shows MULT04.
##
## Boot (0x63E9C): the host drops a client silent for 2 x 182 ticks; a client whose host is silent for 3 x 182 ticks
## ends its session. Only running time counts: a stall of our own (a level load) isn't silence. The host leaving ends
## the session for everyone (the original migrates the host, 0x76EB4).
##
## LAN discovery (the QUERY / ADVERT pair, 16 games, 0x77728): the browser sends a query to the broadcast address
## every 2 s; a host that is neither full nor started answers with its advert (the info string, port, map id, hash,
## player count). Tests and shots set `loopback_only`: every socket binds 127.0.0.1 and queries go to the loopback.

signal changed                               # the peer table, the team names or the settings changed
signal join_result(ok: bool, reason: String)
signal message(text: String)                 # a top message for this player (chat lines, left, booted)
signal chat(slot: int, audience: int, text: String)
signal started(seed_value: int, places: Dictionary)
signal ended(reason: String)                 # the session is over for this player ("host_left", "host_lost", "left")
signal games_changed                         # the LAN list changed
signal reconnected(slot: int)                # a player who dropped after the start came back (host)
@warning_ignore("unused_signal")   # emitted by server_query.gd, heard by server_announcer.gd
signal master_challenge(nonce: String)       # the master server's UDP challenge reached the query socket (host)
signal kicked(slot: int, why: String, key: String)   # the host removed a player (host checks, a ban)
signal rendezvous(msg: Dictionary, ip: String, port: int)   # a join-code datagram on the query socket (join_code.gd)
signal attempt_failed(reason: String)        # a join failed while `hold_failures` (a join code's direct try)
## in-level traffic once the game has started (net_world.gd): a reliable game message (a Variant array led by its
## packet type, NetCodec.is_game_type) or a binary snapshot (NetCodec, first byte 0xFF), with the sending slot (the
## host's 0 for anything a client receives: relayed messages name their origin inside).
signal game(slot: int, msg: Array)
signal game_fast(slot: int, data: PackedByteArray)
signal bot_inbox(slot: int, msg: Array)          # 8-bots: a host message for a bot's slot (bot_manager.gd)

const NetRules := preload("res://scripts/net_rules.gd")
const MapCatalogue := preload("res://scripts/map_catalogue.gd")
const NetCodec := preload("res://scripts/net_codec.gd")
const BotRoster := preload("res://scripts/bot_roster.gd")
const InstallKey := preload("res://scripts/install_key.gd")
const ServerQuery := preload("res://scripts/server_query.gd")
const MasterClientS := preload("res://scripts/master_client.gd")
const MapTransfer := preload("res://scripts/map_transfer.gd")
const MapCheck := preload("res://scripts/map_check.gd")
const ConverterRunner := preload("res://scripts/converter_runner.gd")

const PROTOCOL := 3
const GAME_PORT := 1370          # the original's socket 0x055A (SPIRE.CFG netsocket, [0xF219B])
const DISCOVERY_PORT := 1371
const GAME_ID := 0xBABA0020      # the Netgine game id ([0xF5174]); queries and adverts must match
const MAX_GAMES := 16            # the Netgine game list (0x779338)
const QUERY_MS := 2000.0
const GAME_EXPIRE_MS := 6500.0   # port: an advert not refreshed for three queries leaves the list
const DENY_DROP_MS := 1000.0     # a refused peer is dropped this long after its answer (it closes first)
const STALL_MS := 1000.0         # a frame gap longer than this was our own stall
const ENET_SLACK := 15
## A person who drops mid-match keeps its slot and score this long for a reconnect; in a bot game the refill bot waits
## for it, and after it a reconnect is a new drop-in. `rejoin_hold_ms`: tests shorten it.
const REJOIN_HOLD_MS := 60000           # ENet's own cap: room for a refused peer to hear why (the game's cap is 8)
enum M { CHAT = 2, STATUS = 35, PLACE = 37, SEED = 38, START = 43, TEAM_NAME = 60, TABLE = 100, KEEP = 101, NOTE = 102, BOOTED = 103, KICKED = 104 }

static var loopback_only := false  # tests and shots: 127.0.0.1 only (no firewall prompt)
static var rejoin_hold_ms := REJOIN_HOLD_MS

var role := ""                   # "" (offline, browsing), "host", "client" (connecting or joined)
var connected := false           # client: accepted and connected
var api: SceneMultiplayer = null
var peer: ENetMultiplayerPeer = null
var settings := {}               # public: name, info, map, hash, file, code, letter, title + the 11-byte block's keys
var password := ""               # host: the game's; client: the typed one
var players := {}                # slot -> {peer, name, sex, race, face, team, status, score, kills}; 8-bots: "bot"
var bot_data := {}               # 8-bots, host: slot -> {carry, class_name, budget} (bot_roster.gd)
var my_slot := -1
var started_game := false
var team_names: Array = []
var team_carry: Array = [0, 0]   # each team's points from players (bots) who left mid-match
var game_seed := 0
var seed_pin := -1               # tests: the next start uses this game seed (bots' profiles and minds then repeat)
var places := {}                 # slot -> ["b" | "r", index]
var port := GAME_PORT
var discovery_port := DISCOVERY_PORT
var client_local_port := 0       # loopback: the client's own port (0 = pick a free one)
var boot_host_ms := NetRules.boot_ms(true)
var boot_other_ms := NetRules.boot_ms(false)
var frozen := false              # tests: stop servicing the connection (a silent peer)
var clock_ms := 0.0              # running time
var query_ms := QUERY_MS          # tests shorten these
var expire_ms := GAME_EXPIRE_MS
var games: Array = []            # LAN adverts: {ip, port, info, map, hash, players, seen}
var map_lookup: Callable = Callable(MapCatalogue, "local_hash")  # map id -> this machine's hash ("" = missing)
var profile := {}                # own lobby record: name, sex, race, face, team, status, score, kills
var last_reason := ""
var _heard := {}                 # peer id -> clock_ms last heard
var _peer_slot := {}             # peer id -> slot
var _deny_at := {}               # peer id -> clock_ms to drop it
var _booted_self := false        # client: the host said we were booted
var _status_due := 0.0
var _listen: PacketPeerUDP = null
var _browse: PacketPeerUDP = null
var _query_due := 0.0
var _last_usec := 0
var _in_poll := false            # the API is mid-poll: closing now would free it under itself
var _after_poll: Array = []      # endings queued during a poll
var bytes_out := {}              # slot -> payload bytes sent to it (a client: slot 0 = the host)
var bytes_in := {}               # slot -> payload bytes received from it
var packets_out := {}            # slot -> packets sent to it
## The game across levels. `started_game` = StartGame seen once (joins closed, 0x651AC); `level_live` = the current
## level runs (in-level messages flow; [0xF21A7], cleared at every level load 0x26B45 and set by StartGame);
## `level_index` counts the levels of this game (0 = the first; LevelAdvance moves every machine on, StartGame carries
## the host's). a client keeps the token the host gave it; a client that dropped after the start may join again with it
## into its old slot and gets the running level's start (the original accepts a known address but resends nothing; the
## resync is net_shared.gd's).
var level_live := false
var level_index := 0
var rejoin_token := ""           # client: the host's token for this game
var rejoin_target := ""          # client: "address:port" the token belongs to
var rejoined := false            # client: this connection is a reconnect (the level asks for the resync)
var _tokens := {}                # host: token -> slot
var _gone := {}                  # host: token -> the record of a player who dropped after the start
var story_put := {}              # host: uid -> index of the story items put down for players who left (net_world.gd)
var _rejoin_peers := {}          # host: peer id -> slot, a reconnect waiting for its connection
var _join_target := ""
var join_label := ""             # the join code this join goes by (join_code.gd): what a reconnect or a follow uses, not the
                                 # address, which differs at every try through the relay
## This machine's converted data, {"data_version": int, "exe": String}; both sides of a join compare them. Read when
## this machine first hosts or joins (the Data autoload is ready by then); tests set it.
var identity := {}
## Dedicated servers and moderation. A dedicated host has no player of its own: slot 0 stays empty (slot 0 is the
## host's peer on every client): its clients take slots 1-8 (NetRules.SLOTS), so it holds 8 people like a hosted game.
## Each joiner sends its anonymous install key (install_key.gd); the host keeps it to itself (never in the peer table)
## and refuses keys on its ban list. `query` answers the master's challenge and the browser's pings on the discovery
## socket.
var dedicated := false
var max_players := NetRules.MAX_PLAYERS
var min_players := 1             # a dedicated server starts only with at least this many players Ready
var host_checks_forced := -1     # -1 = the HOST CHECKS setting, 0 = off, 1 = on (a dedicated server's config)
var install_key := ""            # this session's own key ("" = the install's; tests give each session its own)
var bans: RefCounted = InstallKey.BanList.new(InstallKey.BANS)
var answer_lan := true           # a dedicated internet server can stay silent to LAN queries (no amplification)
var query: RefCounted = ServerQuery.Responder.new()
var _peer_key := {}              # host: peer id -> install key
var _kicked_self := false        # client: the host said we were removed
var kick_why := ""               # client: the host's reason ("moved", "character", the checks' kind)
## drop-in co-op. A modern co-op game whose host has DROP-IN on (`drop_in` in the settings) takes new players after the
## start: a free slot, Loading, a place of its own, the running level's start and the resync (as a reconnect), its own
## items re-numbered. Every other game keeps the original's "started" (0x651AC).
var dropped_in := false          # client: this connection joined a running game (the level asks for the resync)
## Join codes (join_code.gd). `hold_failures`: a failed join says attempt_failed instead of join_result (the code's
## direct try falls back to the relay quietly). `nat_sim` (tests): the host behaves as behind a strict NAT, taking ENet
## peers only from the relay endpoints it punched (`relay_allowed`, "ip:port").
var hold_failures := false
var nat_sim := false
var relay_allowed := {}
var chat_log: Array = []         # the session's last lines (chat and notices), for CHAT HISTORY
var _creating := {}              # host: drop-in slots still making their character (they don't hold the level end)
## The host's copy of each client's checked character (host_checks.gd accept_character), slot -> the CHARACTER summary
## + what the host handed it since; kept across levels, gone with the player. `game_gate` (net_world.gd, HOST CHECKS
## on): whether a client's game message is let in at all (none before its CHARACTER).
var checked_chars := {}
var game_gate: Callable = Callable()
var _dropin_peers := {}          # host: peer id -> slot, a drop-in waiting for its connection
var _forced_team := {}
## Map download (the design notes): a host serves the mod map of the game it hosts to a joiner who lacks it, inside the
## join handshake (map_transfer.gd). Not original. The host keeps its own auth timeout per pending peer
## (SceneMultiplayer's is one for all): 5 s, lifted while that peer downloads, then 5 s after its last part, each
## `map_wait` (a joiner checking the map) giving it 5 s more, up to MAP_WAIT_MAX_MS. Only peers that download or
## downloaded (at most MAP_SLOTS, `map_per_address` from one address) get more than the 5 s; a map_req carries the
## join's key and password and is refused as the join would be (banned, password).
const AUTH_MS := 5000.0
## A rotation goes on to a map and every player may need it at once, some from one address (a household): it was 2 at
## once and 1 per address, and the second heard map_busy. All of them now share MAP_RATE_ALL, what two took before.
const MAP_SLOTS := 8              # downloads (and checks after them) at once per host; one more hears map_busy
const MAP_RATE_ALL := 2 * MapTransfer.RATE   # bytes a second, every download together
var map_per_address := ADDR_PEERS   # host: of those, from one address
const MAP_PER_HOUR := 12           # downloads started from one address in an hour (3 a player of it)
var _map_hours := {}               # address -> [ms of its downloads this hour]
const MAP_WAIT_MAX_MS := 120000.0
var serve_maps := true           # host: a dedicated server's `serve_maps`
var _served := {}                # host: {"hash": h, "data": the packed bundle ("" bytes when nothing to serve)}
var _transfers := {}             # host: peer id -> {"at": bytes sent, "i": next part, "of": parts, "due": bytes it may have, "last": ms}
var _auth_until := {}            # host: pending peer id -> ms its handshake must finish by
var _auth_cap := {}              # host: peer id -> the latest that map_wait can push _auth_until to
var _map_sent := {}              # host: peer ids that had their download (one per connection)
## The joiner's side: `map_offer` when the host's map isn't here (multi_front asks the player), accept_map /
## decline_map, then `map_progress` and `map_state` ("checking", "installed", "refused:<key>", "stopped"). The download
## goes to downloaded/.incoming-<hash8>/ and becomes downloaded/<folder>-<hash8>/ only after the structural checks
## (map_check.gd) and the check against this machine's install (bsre.modkit check-download, through the bundled Python)
## pass; anything else deletes it. A failed download ends the join with "map_check", "map_game", "map_stopped",
## "map_busy" or "map_converter". the host's match clock (ms; -1 none) goes with its keep-alive, so every machine's
## time left is the host's (net_flow.gd sets it on the host and takes it on the others).
var match_clock := -1.0
signal host_clock(ms: float)
signal map_offer(title: String, bytes: int)
signal map_progress(done: int, total: int)
signal map_state(state: String)
const MAP_STALL_MS := 8000.0      # client: no part for this long = the download stopped
const MAP_WAIT_EVERY_MS := 2000.0 # client: map_wait while the player decides or the map is checked
var map_check_command: Array = [] # tests: a fake converter run instead of bsre.modkit (the check's arguments appended)
var map_install_override := ""   # tests: the install the check reads
var _dl := {}                    # client: the download in progress
var _dl_resume := ""             # client: the map hash DOWNLOAD asked for on a connection that timed out
var _dl_runner: RefCounted = null


## Every top message of the session (chat lines, joins, leaves) into the history, the last 100.
func _log_line(t: String) -> void:
	chat_log.append(t)
	if chat_log.size() > 100:
		chat_log = chat_log.slice(chat_log.size() - 100)


func _init() -> void:
	message.connect(_log_line)
	process_mode = Node.PROCESS_MODE_ALWAYS   # the pre-game room pauses the world, not the session
	team_names = NetRules.default_team_names()
	reset_profile()


func reset_profile() -> void:
	profile = {"name": "", "sex": "M", "race": 0, "face": [0, 1, 1], "team": 0, "status": NetRules.St.JOINING,
		"score": 0, "kills": 0, "level": 0, "class": "", "deaths": 0, "captures": 0}


## A new game starts the own record afresh (status Joining Game, team blue, no score); the name stays until creation
## sends the new one.
func _fresh_profile() -> void:
	var keep := str(profile.get("name", ""))
	reset_profile()
	profile["name"] = keep


## Offline play is "host with no peers": active() is false and every new path stays shut.
func active() -> bool:
	return role != ""


func is_host() -> bool:
	return role == "host"


func _bind_addr() -> String:
	return "127.0.0.1" if loopback_only else "*"


func _query_target() -> String:
	return "127.0.0.1" if loopback_only else "255.255.255.255"


# --- hosting and joining -------------------------------------------------------------------------------------

## Create the game (MULT07's Create, 0x34889 -> 0x77004): the server, the settings and the advert.
func host_game(cfg: Dictionary, pw: String) -> Error:
	close()
	peer = ENetMultiplayerPeer.new()
	peer.set_bind_ip(_bind_addr())
	var err := peer.create_server(port, ENET_SLACK)
	if err != OK:
		peer = null
		return err
	_make_api()
	api.auth_timeout = 0.0   # map download: the host times each pending peer itself (_auth_until)
	_fresh_profile()
	chat_log = []
	if identity.is_empty():
		identity = data_identity()
	role = "host"
	connected = true
	settings = cfg.duplicate(true)
	password = pw
	my_slot = 0
	started_game = false
	level_live = false
	level_index = 0
	_tokens.clear()
	_gone.clear()
	_gone_addr.clear()
	_rejoin_peers.clear()
	story_put.clear()
	relay_allowed.clear()
	team_names = NetRules.default_team_names()
	team_carry = [0, 0]
	players = {} if dedicated else {0: _record(1, profile)}
	_peer_key.clear()
	bot_data.clear()
	BotRoster.apply(self)   # 8-bots: the host's BOTS / FILL setting (deathmatch and team only)
	served_map()   # the map's bundle is built now, before play, not when the first joiner asks mid-match
	_start_listen()
	changed.emit()
	return OK


## Join a game (MULT08's Try, 0x7716C): connect; the answer arrives as join_result.
func join_game(address: String, to_port: int, pw: String) -> Error:
	close()
	peer = ENetMultiplayerPeer.new()
	var err: Error
	if loopback_only:
		peer.set_bind_ip("127.0.0.1")
		err = peer.create_client(address, to_port, 0, 0, 0, client_local_port if client_local_port > 0 else free_udp_port())
	elif client_local_port > 0:
		err = peer.create_client(address, to_port, 0, 0, 0, client_local_port)   # the punched port
	else:
		err = peer.create_client(address, to_port)
	if err != OK:
		peer = null
		return err
	_make_api()
	_fresh_profile()
	var label := join_label if join_label != "" else "%s:%d" % [address, to_port]
	if _join_target != label:
		chat_log = []   # a reconnect to the same game keeps its history
	if identity.is_empty():
		identity = data_identity()
	role = "client"
	connected = false
	password = pw
	my_slot = -1
	started_game = false
	level_live = false
	level_index = 0
	rejoined = false
	team_carry = [0, 0]
	_join_target = label
	players = {}
	return OK


## A datagram from the query socket (join codes: the greeting that keeps its NAT open).
func send_query(ip: String, to_port: int, data: PackedByteArray) -> void:
	if _listen != null:
		_listen.set_dest_address(ip, to_port)
		_listen.put_packet(data)


## A raw datagram from the game socket itself (ENet's), for NAT punches toward a joiner or a relay.
func game_socket_send(ip: String, to_port: int, data: PackedByteArray) -> void:
	if peer != null and peer.host != null and is_host():
		peer.host.socket_send(ip, to_port, data)


## A free loopback UDP port (tests: the ENet client binds 127.0.0.1 only when given its own port).
static func free_udp_port() -> int:
	var u := PacketPeerUDP.new()
	for k in 200:
		var p := 60100 + randi() % 5000   # above the tests' server ports (tests_8a.base_port)
		if u.bind(p, "127.0.0.1") == OK:
			u.close()
			return p
	return 0


func _make_api() -> void:
	api = SceneMultiplayer.new()
	api.auth_callback = _on_auth
	api.auth_timeout = 5.0   # a host turns it off and keeps its own per peer (map download)
	api.server_relay = false
	# raw bytes only (no RPCs), but the API wants a root. An empty node of its own, so a peer's path-cache packets
	# find no node (Godot refuses them) and can't probe the scene tree
	api.root_path = NodePath("/root")
	if is_inside_tree():
		var r: Node = get_node_or_null("ApiRoot")
		if r == null:
			r = Node.new()
			r.name = "ApiRoot"
			add_child(r)
		api.root_path = r.get_path()
	api.peer_authenticating.connect(_on_authenticating)
	api.peer_authentication_failed.connect(_on_auth_failed)
	api.peer_connected.connect(_on_connected)
	api.peer_disconnected.connect(_on_disconnected)
	api.peer_packet.connect(_on_packet)
	api.connection_failed.connect(func() -> void: _join_failed("no_answer"))
	api.server_disconnected.connect(func() -> void: _end(_gone_reason()))
	api.multiplayer_peer = peer
	_heard.clear()
	_peer_slot.clear()
	_addr_of.clear()
	_deny_at.clear()
	_booted_self = false
	_kicked_self = false
	kick_why = ""
	dropped_in = false
	_creating.clear()
	_dropin_peers.clear()
	_forced_team.clear()
	_transfers.clear()
	_auth_until.clear()
	_auth_cap.clear()
	_map_sent.clear()
	clock_ms = 0.0
	_status_due = 0.0
	# the rate buckets and Loading times are on this session's clock, which starts again here: a new game (the next
	# match of a dedicated rotation, a second hosted game) must not keep the last one's (they would refuse a slot's
	# STATUS / chat until the new clock passed the old)
	_buckets.clear()
	_loading_since.clear()
	_addr_over.clear()


## Leave the game (Quit on MULT10, 0x5CE63; or the end of the session). Frees the ports at once.
func close() -> void:
	_dl_cleanup()   # map download: a download in progress goes with the connection
	var jc: Node = get_node_or_null("join_code")
	if jc != null and str(jc.get("role")) == "host" and not bool(jc.get("sticky")):
		jc.name = "join_code_done"
		jc.stop(true)   # the host's code goes with its game (dropped on the master, then the node)
	if peer != null:
		peer.close()
	if api != null:
		api.multiplayer_peer = null
	peer = null
	api = null
	role = ""
	connected = false
	players = {}
	bot_data.clear()
	checked_chars = {}
	my_slot = -1
	started_game = false
	level_live = false
	match_clock = -1.0
	places = {}
	_stop_listen()


func leave() -> void:
	var was := role
	close()
	if was != "":
		ended.emit("left")


func _end(reason: String) -> void:
	if role == "":
		return
	if _in_poll:
		_after_poll.append(_end.bind(reason))
		return
	last_reason = reason
	var was_connected := connected
	close()
	if not was_connected:
		join_result.emit(false, reason)
	ended.emit(reason)


func _join_failed(reason: String) -> void:
	if role != "client" or connected:
		return
	if _in_poll:
		_after_poll.append(_join_failed.bind(reason))
		return
	last_reason = reason
	close()
	if hold_failures:
		hold_failures = false
		attempt_failed.emit(reason)
		return
	join_result.emit(false, reason)


static func _pack(v: Variant) -> PackedByteArray:
	return var_to_bytes(v)


static func _unpack(b: PackedByteArray) -> Variant:
	if b.size() < 4 or b.size() > 65536 or b[0] >= TYPE_MAX:
		return null   # a stray packet (not a Variant) is dropped quietly, not an engine error
	return bytes_to_var(b)   # objects are never decoded


## A pending peer went away (its auth timed out, or it closed after the answer): a slot reserved for it goes silently;
## a client whose host never finished the hello hears "no answer".
func _on_auth_failed(id: int) -> void:
	_deny_at.erase(id)
	_addr_of.erase(id)
	_end_auth(id)
	if is_host():
		if _peer_slot.has(id):
			players.erase(_peer_slot[id])
			_peer_slot.erase(id)
			_heard.erase(id)
			_broadcast_table()
	elif map_phase() == "offer":
		if _in_poll:
			_after_poll.append(_offer_lost)   # the player is still reading the offer: DOWNLOAD connects again
		else:
			_offer_lost()
	elif map_phase() in ["receiving", "checking"]:
		_dl_fail("map_stopped")   # the host went while its map came or was checked
	else:
		_dl = {}
		_join_failed("no_answer")


## A connection from an address that is banned, has ADDR_PEERS players joined or pending already (a household or a LAN
## party behind one connection; a reconnect may still take over its own old connection, `_take_over`), or opened more
## than CONNECT_BURST connections in the last CONNECT_WINDOW_MS is dropped at once (before the hello). Loopback is
## exempt unless `limit_loopback` (tests). A firewall should still rate-limit UDP (ENet's connects that never finish
## never reach here).
const ADDR_PEERS := 4
const CONNECT_BURST := 8
const CONNECT_WINDOW_MS := 10000.0
var limit_loopback := false
var refused_connects := 0
var _connects := {}               # address -> [ms of its recent connections]
var _gone_addr := {}              # host: token -> the address a held record left from (never in the record or the table)
var _addr_of := {}                # peer id -> its address, from its connect (_peer_address)
var _addr_over := {}              # peer id -> true: over its address's ADDR_PEERS, let in only as a reconnect (_take_over)


func _addr_exempt(addr: String) -> bool:
	return not limit_loopback and addr in ["127.0.0.1", "::1", "::ffff:127.0.0.1"]


func connection_refusal(id: int) -> String:
	var addr := _peer_address(id)
	if addr == "":
		return ""
	if bans != null and bans.banned_address(addr):
		return "banned"
	if _addr_exempt(addr):
		return ""
	var now := float(Time.get_ticks_msec())
	var times: Array = (_connects.get(addr, []) as Array).filter(func(t: float) -> bool: return now - t < CONNECT_WINDOW_MS)
	times.append(now)
	_connects[addr] = times
	if _connects.size() > 4096:
		_connects.clear()   # memory: a flood of addresses forgets them all
	if times.size() > CONNECT_BURST:
		return "rate"
	var same := 0
	for other: int in _peer_slot.keys() + _auth_until.keys():
		if other != id and _peer_address(other) == addr:
			same += 1
	return "address" if same >= ADDR_PEERS else ""


func _on_authenticating(id: int) -> void:
	if is_host() and peer != null:
		var why := connection_refusal(id)
		if why == "address":
			_addr_over[id] = true   # decided at its join: only a reconnect into its own slot gets in (_take_over)
		elif why != "":
			refused_connects += 1
			_addr_of.erase(id)
			peer.disconnect_peer(id, true)
			return
	if is_host() and nat_sim and peer != null:
		var pp: ENetPacketPeer = peer.get_peer(id)
		if pp == null or not relay_allowed.has("%s:%d" % [pp.get_remote_address(), pp.get_remote_port()]):
			peer.disconnect_peer(id, true)   # a strict NAT drops what it never sent to: no answer at all
			return
	if peer != null:
		var b := boot_host_ms if is_host() else boot_other_ms
		peer.get_peer(id).set_timeout(32, int(b) + 40000, int(b) + 70000)   # ENet's own, well after ours (a loading player)
		# ENet's packet throttle drops unreliable packets at random when the round trip jitters (a frame's poll delay
		# is enough); snapshots are small and absolute, so the throttle never slows down
		peer.get_peer(id).throttle_configure(5000, 2, 0)
	if is_host():
		_auth_until[id] = Time.get_ticks_msec() + AUTH_MS
		var n := served_map().size()
		api.send_auth(id, _pack({"t": "hello", "v": PROTOCOL, "game": settings, "data": identity, "map_bytes": n}))


func _on_auth(id: int, data: PackedByteArray) -> void:
	var d: Variant = _unpack(data)
	if not (d is Dictionary):
		return
	if is_host():
		if str(d.get("t", "")) in ["map_req", "map_wait"] and not _deny_at.has(id) and not _peer_slot.has(id):
			_map_request(id, d)
			return
		if str(d.get("t", "")) != "join" or _deny_at.has(id) or _peer_slot.has(id):
			return
		if _addr_over.has(id):
			_addr_over.erase(id)
			if not _take_over(id, str(d.get("token", ""))):
				refused_connects += 1
				_end_auth(id)
				_addr_of.erase(id)
				peer.disconnect_peer(id, true)   # its address has ADDR_PEERS players already
				return
		var back := rejoin_slot(d)
		var team := BotRoster.joiner_team(self) if started_game or bot_server() else -1
		var freed := -1   # a bot that leaves for this joiner gives it its slot (lobby box)
		if back < 0 and join_refusal(d, true) == "":
			freed = BotRoster.make_room(self, team)
		var reason := join_refusal(d)
		if reason == "full" and back < 0 and not BotRoster.bots(self).is_empty():
			# A room full of bots turned a joiner away as "full" when another check failed (a bot only makes room for
			# a join that passes the rest): say the real reason (map, version, password, ...)
			var other := join_refusal(d, true)
			if other != "":
				reason = other
		if reason != "" and back < 0:
			api.send_auth(id, _pack({"t": "deny", "reason": reason}))
			_deny_at[id] = clock_ms + DENY_DROP_MS
			return
		var drop := back < 0 and (started_game or bot_server())   # join_refusal let it in, so drop-in is on
		if drop and freed < 0:
			freed = BotRoster.give_way(self, team)   # FILL lets a bot go for this joiner: now, so its slot is free
		var slot := back if back >= 0 else (freed if freed >= 0 else _free_slot())
		var tok := str(d.get("token", "")) if back >= 0 else _new_token()
		_peer_slot[id] = slot
		var key := str(d.get("key", "")).to_lower().left(32)
		_peer_key[id] = key if key.length() == 32 and key.is_valid_hex_number(false) else ""
		_own_slot(slot, tok)
		_tokens[tok] = slot
		if back >= 0:
			var rec: Dictionary = _gone[tok]
			_gone.erase(tok)
			rec["peer"] = id
			rec["status"] = NetRules.St.LOADING
			players[slot] = rec
			_rejoin_peers[id] = slot
		elif drop:
			players[slot] = _record(id, {"status": NetRules.St.JOINING, "level": level_index, "team": maxi(team, 0)})
			places[slot] = dropin_place(places, slot, "r" if int(settings.get("type", -1)) == NetRules.Type.TEAM and team == 1 else "b")
			_creating[slot] = true
			_dropin_peers[id] = slot
			if BotRoster.allowed(settings):
				_forced_team[slot] = maxi(team, 0)   # its team is the host's choice (even teams)
				if started_game:
					BotRoster.refill(self, team)   # FILL: a bot leaves for the joiner (its team's newest)
				else:
					BotRoster.apply(self)   # a bot server's level is not live yet
		else:
			players[slot] = _record(id, {})
			BotRoster.apply(self)   # 8-bots: FILL lets one bot go for the joiner
		_heard[id] = clock_ms
		api.send_auth(id, _pack({"t": "accept", "slot": slot, "token": tok, "rejoin": back >= 0, "dropin": drop,
			"team": int(players[slot].get("team", 0))}))
		api.complete_auth(id)
		return
	match str(d.get("t", "")):
		"hello":
			if d.get("game") is Dictionary:
				settings = d["game"]
			var want := str(settings.get("hash", ""))
			var mod := str(settings.get("map", "")).begins_with("mod:")
			if mod and want != "" and not MapCatalogue.by_hash(want).is_empty():
				_send_join(id, want)   # this machine has the game's copy (its own or a download)
				return
			var n := int(d.get("map_bytes", 0))
			var resume := _dl_resume
			_dl_resume = ""
			if mod and want != "" and n > 0 and n <= MapCheck.MAX_BYTES + 65536 and int(d.get("v", 0)) == PROTOCOL:
				_dl = {"phase": "offer", "id": id, "bytes": n, "hash": want, "buf": PackedByteArray(), "i": 0,
					"title": map_title(settings), "last_ms": float(Time.get_ticks_msec()), "wait_ms": 0.0}
				api.auth_timeout = 0.0   # the player decides, the map comes and is checked: watched here instead
				if resume == want:
					accept_map()   # the player already said DOWNLOAD (the first connection timed out meanwhile)
				else:
					map_offer.emit(str(_dl["title"]), n)
				return
			var h := ""
			if map_lookup.is_valid():
				h = str(map_lookup.call(str(settings.get("map", ""))))
			_send_join(id, h)
		"map_part":
			_map_part(d)
		"map_busy":
			if str(_dl.get("phase", "")) == "receiving":
				_dl_fail("map_busy")
		"accept":
			_dl = {}
			my_slot = int(d.get("slot", -1))
			dropped_in = bool(d.get("dropin", false))
			rejoined = bool(d.get("rejoin", false)) or dropped_in   # a drop-in asks for the resync as a reconnect
			rejoin_token = str(d.get("token", ""))
			rejoin_target = _join_target
			if dropped_in and BotRoster.allowed(settings) and d.get("team") is int:
				profile["team"] = clampi(int(d["team"]), 0, 1)   # the host put it on a team
			api.complete_auth(id)
		"deny":
			_join_failed(str(d.get("reason", "")))


func _send_join(id: int, h: String) -> void:
	var tok := rejoin_token if rejoin_target == _join_target else ""
	api.send_auth(id, _pack({"t": "join", "v": PROTOCOL, "password": password, "hash": h, "token": tok, "data": identity,
		"key": my_key()}))


# --- map download (joiner) ----------------------------------------------------------------------------------

## The name the offer shows: the host's title for the map, else its code, else its file.
static func map_title(s: Dictionary) -> String:
	for k: String in ["title", "code", "file"]:
		var t := str(s.get(k, "")).strip_edges()
		if t != "":
			return t.left(40)
	return "the map"


## Whether a download is being offered, received or checked.
func map_busy() -> bool:
	return not _dl.is_empty()


func map_phase() -> String:
	return str(_dl.get("phase", ""))


## DOWNLOAD: ask the host for its map.
func accept_map() -> void:
	if map_phase() != "offer":
		return
	if api == null:
		_resume_offer()
		return
	_dl["phase"] = "receiving"
	_dl["last_ms"] = float(Time.get_ticks_msec())
	api.send_auth(int(_dl["id"]), _pack({"t": "map_req", "key": my_key(), "password": password}))
	map_progress.emit(0, int(_dl["bytes"]))


## A host gives a pending peer that isn't downloading its 5 s only, so a player who reads the offer longer loses that
## connection (the offer stays up, `_offer_lost`); DOWNLOAD then connects again and asks for the map at once when the
## host still offers the same one.
func _offer_lost() -> void:
	var keep := _dl.duplicate()
	var target := _join_target
	var pw := password
	_dl = {}
	close()
	_dl = keep
	_dl["target"] = target
	_dl["password"] = pw


func _resume_offer() -> void:
	var at := str(_dl.get("target", "")).rsplit(":", true, 1)
	var want := str(_dl.get("hash", ""))
	var jc: GDScript = load("res://scripts/join_code.gd")
	if jc.is_code(str(_dl.get("target", ""))):   # joined by a code: the same way again (a relay is gone by now)
		var pw := str(_dl.get("password", ""))
		var c := str(_dl["target"])
		_dl = {}
		jc.join(self, c, pw, MasterClientS.configured_url())
		_dl_resume = want
		return
	if at.size() != 2 or join_game(at[0], int(at[1]), str(_dl.get("password", ""))) != OK:
		_dl = {}
		map_state.emit("stopped")
		join_result.emit(false, "map_stopped")
		return
	_dl_resume = want


## CANCEL (the offer, the download or the check): nothing is kept and the connection closes quietly.
func decline_map() -> void:
	_dl_cleanup()
	_dl_resume = ""
	if _in_poll:
		_after_poll.append(close)   # called from map_offer (the auth step, mid-poll): close after the poll
		return
	close()


func _map_part(d: Dictionary) -> void:
	if map_phase() != "receiving" or not (d.get("data") is PackedByteArray):
		return
	var data: PackedByteArray = d["data"]
	var buf: PackedByteArray = _dl["buf"]
	if int(d.get("i", -1)) != int(_dl["i"]) or data.size() > MapTransfer.CHUNK or buf.size() + data.size() > int(_dl["bytes"]):
		_dl_fail("map_check")   # not what the host announced
		return
	buf.append_array(data)
	_dl["buf"] = buf
	_dl["i"] = int(_dl["i"]) + 1
	_dl["last_ms"] = float(Time.get_ticks_msec())
	map_progress.emit(buf.size(), int(_dl["bytes"]))
	if int(d.get("i", -1)) >= int(d.get("of", 0)) - 1:
		if buf.size() != int(_dl["bytes"]):
			_dl_fail("map_check")
		else:
			_dl_received()


## Every part is here: the structural checks, then the files to the incoming folder and the install check.
func _dl_received() -> void:
	var b := MapTransfer.unpack_bundle(_dl["buf"])
	_dl["buf"] = PackedByteArray()
	if b.is_empty() or MapCheck.check_bundle(b) != "" or MapCheck.bundle_hash(b) != str(_dl["hash"]):
		_dl_fail("map_check")
		return
	var man: Dictionary = JSON.parse_string((b["manifest"] as PackedByteArray).get_string_from_utf8())
	var stem := str(man["file"])
	var h8 := str(_dl["hash"]).left(8)
	var folder := RegEx.create_from_string("[^a-z0-9_]").sub(str(b.get("folder", "")).to_lower(), "_", true).left(32)
	if folder.strip_edges().trim_prefix("_") == "":
		folder = stem.to_lower()
	var inc := MapCatalogue.downloaded_dir().path_join(".incoming-" + h8)
	_rm_tree(inc)
	DirAccess.make_dir_recursive_absolute(inc)
	_dl["incoming"] = inc
	_dl["final"] = MapCatalogue.downloaded_dir().path_join("%s-%s" % [folder, h8])
	var files := {"manifest.json": b["manifest"], stem + ".glb": b["glb"], stem + ".json": b["json"]}
	for z: String in b["interiors"]:
		files[z + ".glb"] = b["interiors"][z]["glb"]
		files[z + ".json"] = b["interiors"][z]["json"]
	for t: String in b["textures"]:
		files["textures/" + t.get_basename().to_upper() + ".png"] = b["textures"][t]
	if not (b["textures"] as Dictionary).is_empty():
		DirAccess.make_dir_recursive_absolute(inc.path_join("textures"))
	for fname: String in files:
		var f := FileAccess.open(inc.path_join(fname), FileAccess.WRITE)
		if f == null:
			_dl_fail("map_check")
			return
		f.store_buffer(files[fname])
		f.close()
	_dl["phase"] = "checking"
	_dl["wait_ms"] = 0.0
	map_state.emit("checking")
	var install := map_install_override if map_install_override != "" else str(Data.location_install())
	if install == "":
		install = OS.get_environment("BATTLESPIRE_DIR")
	var args := ["check-download", ProjectSettings.globalize_path(inc), "--game", install, "--build",
		ProjectSettings.globalize_path(Data.build_dir), "--json"]
	_dl_runner = ConverterRunner.new()
	var ok := false
	if not map_check_command.is_empty():
		ok = _dl_runner.start_command(map_check_command + args)
	elif install != "":
		ok = _dl_runner.start(PackedStringArray(args), "bsre.modkit")
	if not ok:
		_dl_fail("map_converter")


## Each frame while a download is on: the stall watch, map_wait to the host, and the install check's answer.
func _dl_poll() -> void:
	if _dl.is_empty() or api == null:
		return
	var now := float(Time.get_ticks_msec())
	var ph := map_phase()
	if ph == "receiving" and now - float(_dl["last_ms"]) > MAP_STALL_MS:
		_dl_fail("map_stopped")
		return
	if ph in ["offer", "checking"] and now - float(_dl["wait_ms"]) > MAP_WAIT_EVERY_MS:
		_dl["wait_ms"] = now
		api.send_auth(int(_dl["id"]), _pack({"t": "map_wait"}))
	if ph == "joining" and now - float(_dl["last_ms"]) > AUTH_MS * 2:
		_dl = {}
		_join_failed("no_answer")
		return
	if ph != "checking" or _dl_runner == null:
		return
	_dl_runner.poll()
	if _dl_runner.running:
		return
	var r: Dictionary = _dl_runner.result
	_dl_runner = null
	match str(r.get("result", "")):
		"ok":
			var fin := str(_dl["final"])
			_rm_tree(fin)
			if DirAccess.rename_absolute(str(_dl["incoming"]), fin) != OK:
				_dl_fail("map_check")
				return
			var h := str(_dl["hash"])
			_dl = {"phase": "joining", "last_ms": now}
			map_state.emit("installed")
			_send_join(1, h)
		"refused":
			_dl_fail("map_game")
		_:
			_dl_fail("map_converter" if str(r.get("code", "")) in ["no_converter", "no_install", "no_build"] else "map_check")


func _dl_fail(reason: String) -> void:
	_dl_cleanup()
	map_state.emit("stopped" if reason == "map_stopped" else "refused:" + reason.trim_prefix("map_"))
	_join_failed(reason)


## Stops the check (by its own PID) and deletes what came in.
func _dl_cleanup() -> void:
	if _dl_runner != null:
		_dl_runner.cancel()
		_dl_runner = null
	if _dl.has("incoming"):
		_rm_tree(str(_dl["incoming"]))
	_dl = {}


static func _rm_tree(dir: String) -> void:
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		return
	for sub: String in DirAccess.get_directories_at(dir):
		_rm_tree(dir.path_join(sub))
	for f: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


# --- map download (host) ------------------------------------------------------------------------------------

## The packed bundle of the hosted game's map (map_transfer.gd), built once per map hash; empty for an original
## level, `serve_maps` off, a map whose files here aren't the game's (hash), or one that fails its own checks.
func served_map() -> PackedByteArray:
	if not serve_maps or not str(settings.get("map", "")).begins_with("mod:"):
		return PackedByteArray()
	var h := str(settings.get("hash", ""))
	if str(_served.get("hash", "-")) == h:
		return _served["data"]
	var data := PackedByteArray()
	var row: Dictionary = MapCatalogue.find(str(settings["map"]))
	if not row.is_empty() and MapCatalogue.content_hash(row) == h:
		var b := MapTransfer.bundle_for(row)
		if not b.is_empty() and MapCheck.check_bundle(b) == "":
			data = MapTransfer.pack_bundle(b)
	_served = {"hash": h, "data": data}
	return data


func _map_request(id: int, d: Dictionary) -> void:
	var now := float(Time.get_ticks_msec())
	if str(d.get("t", "")) == "map_wait":   # the joiner is checking the map it got: 5 s more, up to the cap
		if _map_sent.has(id) and _auth_cap.has(id) and not _transfers.has(id):
			_auth_until[id] = minf(now + AUTH_MS, float(_auth_cap[id]))
		return
	if _transfers.has(id) or _map_sent.has(id):
		return   # one download per connection
	var data := served_map()
	if data.is_empty():
		return
	var why := map_refusal(d)
	if why != "":
		api.send_auth(id, _pack({"t": "deny", "reason": why}))
		_deny_at[id] = clock_ms + DENY_DROP_MS
		return
	var addr := _peer_address(id)
	if not _addr_exempt(addr):   # MAP_PER_HOUR downloads an hour from one address
		var hist: Array = (_map_hours.get(addr, []) as Array).filter(func(t: float) -> bool: return now - t < 3600000.0)
		if hist.size() >= MAP_PER_HOUR:
			api.send_auth(id, _pack({"t": "map_busy"}))
			_deny_at[id] = clock_ms + DENY_DROP_MS
			return
		hist.append(now)
		_map_hours[addr] = hist
		if _map_hours.size() > 4096:
			_map_hours.clear()
	var holders := _transfers.keys() + _map_sent.keys()
	var same := holders.filter(func(h: int) -> bool: return _peer_address(h) == addr).size()
	if holders.size() >= MAP_SLOTS or same >= map_per_address:
		api.send_auth(id, _pack({"t": "map_busy"}))
		return
	_transfers[id] = {"at": 0, "i": 0, "of": maxi(1, ceili(float(data.size()) / MapTransfer.CHUNK)), "last": now, "due": 0.0}
	_auth_until[id] = now + AUTH_MS
	_pump_maps()


## Sends the parts that are due (RATE bytes a second each, MAP_RATE_ALL shared when there are more) and drops pending peers whose time
## is up.
func _pump_maps() -> void:
	var now := float(Time.get_ticks_msec())
	var rate := minf(MapTransfer.RATE, float(MAP_RATE_ALL) / maxi(1, _transfers.size()))
	for id: int in _transfers.keys():
		var xfer: Dictionary = _transfers[id]
		xfer["due"] = float(xfer["due"]) + (now - float(xfer["last"])) * rate / 1000.0
		xfer["last"] = now
		var data: PackedByteArray = _served.get("data", PackedByteArray())
		while int(xfer["i"]) < int(xfer["of"]) and float(xfer["at"]) <= float(xfer["due"]):
			var a: int = xfer["at"]
			var part := data.slice(a, mini(a + MapTransfer.CHUNK, data.size()))
			api.send_auth(id, _pack({"t": "map_part", "i": xfer["i"], "of": xfer["of"], "data": part}))
			xfer["at"] = a + part.size()
			xfer["i"] = int(xfer["i"]) + 1
			_auth_until[id] = now + AUTH_MS
		if int(xfer["i"]) >= int(xfer["of"]):
			_transfers.erase(id)
			_map_sent[id] = true
			_auth_cap[id] = now + MAP_WAIT_MAX_MS
	for id: int in _auth_until.keys():
		if now > float(_auth_until[id]) and not _transfers.has(id):
			_end_auth(id)
			if peer != null:
				peer.disconnect_peer(id)   # its handshake took too long (SceneMultiplayer's own auth timeout)


## The checks a join would fail before anything about the game is sent (empty = it may download): the ban, then the
## password (the map_req carries the join's key and password).
func map_refusal(d: Dictionary) -> String:
	if bans != null and bans.banned(str(d.get("key", ""))):
		return "banned"
	if str(d.get("password", "")) != password:
		return "password"
	return ""


## A peer's address, cached at its first lookup (its connect is checked before the hello): at its disconnect the ENet
## peer is already gone, and asking it then printed an engine error.
func _peer_address(id: int) -> String:
	if _addr_of.has(id):
		return _addr_of[id]
	if peer == null:
		return ""
	var pp: ENetPacketPeer = peer.get_peer(id)
	if pp == null or not pp.is_active():
		return ""
	var a := pp.get_remote_address()
	# everyone on the master's relay comes from the master's address: each relay (its port) counts as an address of its own
	# (a newer master says who is behind it: that address then, for the bans and the limits)
	var via: Variant = relay_allowed.get("%s:%d" % [a, pp.get_remote_port()])
	if via != null:
		a = str(via) if via is String and str(via) != "" else "%s:%d" % [a, pp.get_remote_port()]
	_addr_of[id] = a
	return a


## Over its address's limit, a join gets in only as a reconnect of that address: its token names a slot held for a
## reconnect from there, or one still connected from there (the old connection, not timed out yet, is dropped now and
## the new one takes its place). False: refused.
func _take_over(id: int, tok: String) -> bool:
	var addr := _peer_address(id)
	if tok == "" or addr == "":
		return false
	if _gone.has(tok):
		return str(_gone_addr.get(tok, "")) == addr
	if not _tokens.has(tok):
		return false
	for other: int in _peer_slot.keys():
		if other != id and int(_peer_slot[other]) == int(_tokens[tok]) and _peer_address(other) == addr:
			_on_disconnected(other)   # its slot is held for this reconnect (after the start), freed before it
			if peer != null:
				peer.disconnect_peer(other, true)
			return true
	return false


func _end_auth(id: int) -> void:
	_addr_over.erase(id)
	_transfers.erase(id)
	_auth_until.erase(id)
	_auth_cap.erase(id)
	_map_sent.erase(id)


## The host's answer to a join (empty = accepted): started, full, version, password, then the map. `skip_full`: every
## check but the room (whether a bot should make room for this join).
func join_refusal(d: Dictionary, skip_full := false) -> String:
	if bans != null and bans.banned(str(d.get("key", ""))):
		return "banned"   # before anything else, so a banned player learns nothing about the game
	if started_game and not drop_in_open():
		return "started"
	if not skip_full and players.size() >= mini(max_players, NetRules.MAX_PLAYERS):
		return "full"
	if int(d.get("v", -1)) != PROTOCOL:
		return "version"
	var why := identity_refusal(d.get("data"))
	if why != "":
		return why
	if str(d.get("password", "")) != password:
		return "password"
	var h := str(d.get("hash", ""))
	if h == "":
		return "no_map"
	if h != str(settings.get("hash", "")):
		return "map"
	return ""


## Whether this host takes players into its running game: DROP-IN on and either a modern co-op game or a deathmatch /
## team game with the original MP join rule off. A settings block without the rule (an older host) stays closed, as the
## original (0x651AC).
func drop_in_open() -> bool:
	if not started_game or not bool(settings.get("drop_in", false)):
		return false
	if int(settings.get("type", NetRules.Type.COOP)) == NetRules.Type.COOP:
		return not bool(settings.get("original_coop", true))
	return not bool(settings.get("original_mp_join", true))


## A drop-in's start place: the next team start after those in use (bstart; the level wraps the index). A drop-in's
## start place: the next unused one on its list ("r" for a red player in a team game, as start_places: it was always
## the blue list).
static func dropin_place(table: Dictionary, slot: int, list := "b") -> Array:
	var n := 0
	for s: Variant in table:
		if int(s) != slot and table[s] is Array and str(table[s][0]) == list:
			n = maxi(n, int(table[s][1]) + 1)
	return [list, n]


## The slot a reconnecting player takes back (its token, the game started, the slot still free), or -1.
func rejoin_slot(d: Dictionary) -> int:
	var tok := str(d.get("token", ""))
	if not started_game or tok == "" or not _gone.has(tok) or int(d.get("v", -1)) != PROTOCOL \
			or (bans != null and bans.banned(str(d.get("key", "")))) \
			or str(d.get("password", "")) != password or str(d.get("hash", "")) != str(settings.get("hash", "")) \
			or identity_refusal(d.get("data")) != "":
		return -1
	var slot := int(_gone[tok].get("slot", -1))
	return slot if slot >= 0 and not players.has(slot) else -1


## The converted data's identity from the converter's manifest.json in the data folder: data_version (0 = no manifest)
## and game_exe_sha256 ("" = unknown).
static func data_identity() -> Dictionary:
	var m: Variant = null
	var path := Data.build_dir.path_join("manifest.json") if Data.build_dir != "" else ""
	if path != "" and FileAccess.file_exists(path):
		m = Data.read_json(path)
	if not (m is Dictionary):
		return {"data_version": 0, "exe": ""}
	return {"data_version": int(m.get("data_version", 0)) if (m.get("data_version") is int or m.get("data_version") is float) else 0,
		"exe": str(m.get("game_exe_sha256", "")).to_lower()}


## The data check of a join (empty = the same data): a different data_version ("data": converted by another version
## of the converter, or one side has no manifest), or two known GAME.EXE hashes that differ ("exe").
func identity_refusal(theirs: Variant) -> String:
	var t: Dictionary = theirs if theirs is Dictionary else {}
	var tv := int(t.get("data_version", 0)) if (t.get("data_version") is int or t.get("data_version") is float) else 0
	if tv != int(identity.get("data_version", 0)):
		return "data"
	var te := str(t.get("exe", ""))
	var me := str(identity.get("exe", ""))
	if te != "" and me != "" and te != me:
		return "exe"
	return ""


## This session's install key.
func my_key() -> String:
	return install_key if install_key != "" else InstallKey.key()


## Host: the install key a slot's player joined with ("" when unknown or offline).
func slot_key(slot: int) -> String:
	var id := slot_peer(slot)
	return str(_peer_key.get(id, "")) if is_host() else ""


func _new_token() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return "%08x%08x" % [rng.randi(), rng.randi()]


func _free_slot() -> int:
	var held := held_slots() if started_game else []   # a slot kept for a reconnect is the last choice
	var top := NetRules.SLOTS if dedicated else NetRules.MAX_PLAYERS   # dedicated clients take 1-8
	for s in range(1, top):
		if not players.has(s) and not held.has(s):
			return s
	for s in range(1, top):
		if not players.has(s):
			return s
	return -1


func _record(id: int, p: Dictionary) -> Dictionary:
	var r := {"peer": id, "name": "", "sex": "M", "race": 0, "face": [0, 1, 1], "team": 0,
		"status": NetRules.St.JOINING, "score": 0, "kills": 0, "level": 0, "class": "", "deaths": 0, "captures": 0, "ping": 0}
	for k: String in p:
		if r.has(k) and k != "peer":
			r[k] = p[k]
	return r


func _on_connected(id: int) -> void:
	_heard[id] = clock_ms
	_end_auth(id)
	if is_host():
		_broadcast_table()
		if _rejoin_peers.has(id):
			var slot: int = _rejoin_peers[id]
			_rejoin_peers.erase(id)
			_notify(NetRules.text("reconnected", "A player has reconnected..."))   # 0x63E0C
			if level_live:
				_send(id, [M.START, game_seed, places, team_names, level_index])   # the running level, to it alone
			reconnected.emit(slot)
		elif _dropin_peers.has(id):
			_dropin_peers.erase(id)
			_notify(JOINED_LINE)   # port words; its name follows in the table once it has made its character
			if level_live:
				_send(id, [M.START, game_seed, places, team_names, level_index])
	elif id == 1:
		connected = true
		_send_status()
		join_result.emit(true, "dropin" if dropped_in else ("rejoin" if rejoined else ""))


func _on_disconnected(id: int) -> void:
	_heard.erase(id)
	_deny_at.erase(id)
	_end_auth(id)
	if is_host():
		if not _peer_slot.has(id):
			_addr_of.erase(id)
			return
		var who := str(players.get(_peer_slot[id], {}).get("name", ""))
		var slot: int = _peer_slot[id]
		_forget_peer(id)
		if started_game and drop_in_open() and BotRoster.target(self) > 0:
			_end_hold(slot)   # it said goodbye (a lost player is booted for silence): no hold, a bot now
		_notify(NetRules.text("left", "%s has left the game...") % who)   # 0x63E2F
		BotRoster.apply(self)   # 8-bots: FILL brings a bot back before the start
		BotRoster.refill(self)   # mid-match, once the leaver's rejoin hold is over
		_broadcast_table()
		_addr_of.erase(id)
	elif id == 1:
		_end(_gone_reason())


## Slot `slot` belongs to `tok` alone from now on (an earlier player's token brought it back into a later player's
## place). "" = to nobody.
func _own_slot(slot: int, tok: String) -> void:
	for t: String in _tokens.keys():
		if int(_tokens[t]) == slot and t != tok:
			_tokens.erase(t)
			_gone.erase(t)
			_gone_addr.erase(t)


## Host: a peer's slot is freed (a leave or a boot). After the start its record waits under its token for a reconnect;
## before the start the token is no use.
func _forget_peer(id: int) -> void:
	var slot: int = _peer_slot[id]
	_peer_slot.erase(id)
	_rejoin_peers.erase(id)
	_dropin_peers.erase(id)
	_creating.erase(slot)
	_forced_team.erase(slot)
	checked_chars.erase(slot)   # the next player of this slot starts unchecked
	_loading_since.erase(id)
	for k: String in _buckets.keys():
		if k.begins_with("%d:" % slot):
			_buckets.erase(k)
	for tok: String in _tokens.keys():
		if int(_tokens[tok]) == slot:
			if started_game:
				var rec: Dictionary = players.get(slot, {}).duplicate(true)
				rec["slot"] = slot
				rec["gone_ms"] = Time.get_ticks_msec()   # the rejoin hold
				_gone_addr[tok] = _peer_address(id)   # a reconnect from there may come back over the address limit
				_gone[tok] = rec
			else:
				_tokens.erase(tok)
	players.erase(slot)


# --- messages ------------------------------------------------------------------------------------------------

func _send(to: int, msg: Array) -> void:
	if api == null or peer == null or (to != 0 and to != 1 and not _peer_slot.has(to)):
		return
	var b := _pack(msg)
	for id: int in (_peer_slot.keys() if to == 0 else [to]):
		if _can_send(id):
			_put(b, id, MultiplayerPeer.TRANSFER_MODE_RELIABLE)


## One packet to one peer, counted (the soak test's bandwidth per peer).
func _put(b: PackedByteArray, id: int, mode: int) -> void:
	if frozen:
		return   # tests: a silent peer sends nothing either (ENet would flush a queued packet on its own)
	api.send_bytes(b, id, mode, 0)
	var slot: int = _peer_slot.get(id, 0) if is_host() else 0
	bytes_out[slot] = int(bytes_out.get(slot, 0)) + b.size()
	packets_out[slot] = int(packets_out.get(slot, 0)) + 1


func reset_counters() -> void:
	bytes_out.clear()
	bytes_in.clear()
	packets_out.clear()


# --- The game channel -----------------------------------------------------------------------------------------------

## The peer id of a slot (0 for none or the host itself).
func slot_peer(slot: int) -> int:
	if not is_host():
		return 1 if slot == 0 else 0
	for id: int in _peer_slot:
		if _peer_slot[id] == slot:
			return id
	return 0


## The peer ids a host message for `to_slot` goes to (-1: every client), skipping `except_slot`.
func _game_targets(to_slot: int, except_slot := -1) -> Array:
	if api == null or peer == null or not level_live:
		return []
	if not is_host():
		return [1] if connected else []
	var ids := []
	for id: int in _peer_slot:
		var sl: int = _peer_slot[id]
		if (to_slot < 0 or sl == to_slot) and sl != except_slot and _can_send(id):
			ids.append(id)
	return ids


## A reliable game message: a client's goes to the host; the host's to `to_slot` (-1 = every client). 8-bots: the
## host's message for a bot's slot goes to its manager.
func send_game(msg: Array, to_slot := -1) -> void:
	if to_slot >= 0 and is_host() and bool(players.get(to_slot, {}).get("bot", false)):
		bot_inbox.emit(to_slot, msg)
		return
	var b := _pack(msg)
	for id: int in _game_targets(to_slot):
		_put(b, id, MultiplayerPeer.TRANSFER_MODE_RELIABLE)


## A binary snapshot, unreliable and ordered (the original's unreliable LocalData / MonsterMove).
func send_fast(data: PackedByteArray, to_slot := -1) -> void:
	for id: int in _game_targets(to_slot):
		_put(data, id, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)


## Host: what a client sent, on to every other client (the star relaying the original's broadcast).
func relay_game(from_slot: int, msg: Array) -> void:
	if not is_host():
		return
	var b := _pack(msg)
	for id: int in _game_targets(-1, from_slot):
		_put(b, id, MultiplayerPeer.TRANSFER_MODE_RELIABLE)


func relay_fast(from_slot: int, data: PackedByteArray) -> void:
	if not is_host():
		return
	for id: int in _game_targets(-1, from_slot):
		_put(data, id, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)


## A peer that is still connected at both levels (one leaving or booted in the same frame is skipped).
func _can_send(id: int) -> bool:
	if not api.get_peers().has(id):
		return false
	var pp: ENetPacketPeer = peer.get_peer(id)
	return pp != null and pp.get_state() == ENetPacketPeer.STATE_CONNECTED


func _on_packet(id: int, data: PackedByteArray) -> void:
	_heard[id] = clock_ms
	var from := 0
	if is_host():
		if not _peer_slot.has(id):
			return
		from = _peer_slot[id]
	elif id != 1:
		return
	bytes_in[from] = int(bytes_in.get(from, 0)) + data.size()
	if data.size() >= 2 and data[0] == NetCodec.MARK:
		if level_live and (not is_host() or not game_gate.is_valid() or game_gate.call(from, int(data[1]))):
			game_fast.emit(from, data)
		return
	var m: Variant = _unpack(data)
	if not (m is Array) or (m as Array).is_empty():
		return
	var a: Array = m
	if (a[0] is int) and NetCodec.is_game_type(int(a[0])):
		# A pick-up granted just before the level ended still reaches the level being left (the item is already out of
		# the world everywhere)
		if is_host() and game_gate.is_valid() and not game_gate.call(from, int(a[0])):
			return   # HOST CHECKS take nothing from a client before its checked CHARACTER
		if level_live or (started_game and int(a[0]) == NetCodec.T.PICK_ITEM):
			game.emit(from, a)
		return
	if is_host():
		_host_packet(id, a)
	elif id == 1:
		_client_packet(a)


func _host_packet(id: int, a: Array) -> void:
	if not _peer_slot.has(id):
		return
	var slot: int = _peer_slot[id]
	match int(a[0]):
		M.STATUS:
			if a.size() >= 2 and a[1] is Dictionary and rate_ok(slot, "status", 10, 250.0):
				var r: Dictionary = players.get(slot, {})
				var was := r.duplicate(true)
				var rec := clean_profile(a[1])
				if server_tallies():
					for k: String in SERVER_TALLIES:
						rec.erase(k)   # the host keeps these itself (net_flow.gd server_score)
				r.merge(rec, true)
				if _forced_team.has(slot):
					r["team"] = int(_forced_team[slot])   # the host's team for a drop-in stands
				players[slot] = r
				if _creating.has(slot) and int(r.get("status", 0)) >= NetRules.St.LOADING:
					_creating.erase(slot)   # the drop-in has its character; from now on it is a player like any
				if r != was:
					_broadcast_table()   # a status that changes nothing sends nothing
		M.CHAT:
			if a.size() >= 3 and (a[1] is int) and rate_ok(slot, "chat", CHAT_BURST, CHAT_EVERY_MS):
				_relay_chat(slot, int(a[1]), str(a[2]))   # a burst, then one a second
		M.TEAM_NAME:
			if a.size() >= 3 and (a[1] is int) and rate_ok(slot, "team", 2, 1000.0):
				_set_team_name(int(a[1]), str(a[2]))


## A token bucket per slot and kind of message: `burst` at once, then one every `every_ms`. Over it, the message is
## dropped.
const CHAT_BURST := 5
const CHAT_EVERY_MS := 1000.0
var _buckets := {}                 # "slot:kind" -> [tokens, clock_ms]


func rate_ok(slot: int, kind: String, burst: int, every_ms: float) -> bool:
	var k := "%d:%s" % [slot, kind]
	var b: Array = _buckets.get(k, [float(burst), clock_ms])
	if float(b[1]) > clock_ms:
		b = [float(burst), clock_ms]   # a bucket from an earlier clock (a new game) starts full
	var tokens := minf(float(burst), float(b[0]) + (clock_ms - float(b[1])) / every_ms)
	if tokens < 1.0:
		_buckets[k] = [tokens, clock_ms]
		return false
	_buckets[k] = [tokens - 1.0, clock_ms]
	return true


## Text from the wire (chat, names, team names, a log line) without control characters, line breaks or the direction
## marks that could fake a line.
static func plain(s: String) -> String:
	var out := ""
	for i in s.length():
		var c := s.unicode_at(i)
		if c < 32 or (c >= 127 and c < 160) or c in [0x2028, 0x2029, 0x200E, 0x200F, 0xFEFF] or (c >= 0x202A and c <= 0x202E) \
				or (c >= 0x2066 and c <= 0x2069):
			continue
		out += char(c)
	return out


## With HOST CHECKS on (dedicated servers) a client's Status never sets its own score, kills, deaths or captures: the
## host keeps them from what it sees (net_flow.gd server_score). Checks off: the original's trust.
const SERVER_TALLIES := ["score", "kills", "deaths", "captures"]


func server_tallies() -> bool:
	return is_host() and load("res://scripts/host_checks.gd").wanted(self)


func _client_packet(a: Array) -> void:
	match int(a[0]):
		M.TABLE:
			if a.size() >= 3 and a[1] is Dictionary and a[2] is Array:
				players = {}
				for k: Variant in a[1]:
					if (k is int) and int(k) >= 0 and int(k) < NetRules.SLOTS and a[1][k] is Dictionary:
						var r := clean_profile(a[1][k])
						r["peer"] = int(a[1][k].get("peer", 0)) if a[1][k].get("peer") is int else 0
						var pg: Variant = a[1][k].get("ping")   # the scoreboard: the host's measure, in the table only
						r["ping"] = clampi(int(pg), 0, 99999) if (pg is int or pg is float) else 0
						if bool(a[1][k].get("bot", false)):
							r["bot_row"] = true   # the scoreboard's "(bot)" (not "bot": a client keeps treating the figure as a person's)
						players[int(k)] = r
				_take_team_names(a[2])
				team_carry = [0, 0]   # a table from an older build has no carry
				if a.size() >= 4 and a[3] is Array and (a[3] as Array).size() == 2:
					team_carry = [NetRules._carry_of(a[3], 0), NetRules._carry_of(a[3], 1)]
				changed.emit()
		M.CHAT:
			if a.size() >= 4:
				_show_chat(int(a[1]), int(a[2]), str(a[3]))
		M.START:
			if a.size() >= 3 and a[2] is Dictionary:
				game_seed = int(a[1])
				places = a[2]
				if a.size() >= 4 and a[3] is Array:
					_take_team_names(a[3])
				if a.size() >= 5 and a[4] is int:
					level_index = int(a[4])
				started_game = true
				level_live = true
				started.emit(game_seed, places)
		M.NOTE:
			if a.size() >= 2:
				message.emit(str(a[1]))
		M.KEEP:
			if a.size() >= 2 and (a[1] is float or a[1] is int) and is_finite(float(a[1])) and float(a[1]) >= 0.0 and level_live:
				host_clock.emit(float(a[1]))   # an older host's has no clock
		M.BOOTED:
			_booted_self = true
		M.KICKED:
			_booted_self = true
			_kicked_self = true
			kick_why = str(a[1]) if a.size() >= 2 else ""


## A lobby record from the wire, checked field by field (the host relays it to everyone).
static func clean_profile(d: Dictionary) -> Dictionary:
	var face := [0, 1, 1]
	if d.get("face") is Array and (d["face"] as Array).size() == 3:
		face = (d["face"] as Array).map(func(v: Variant) -> int: return clampi(int(v), 0, 99) if (v is int or v is float) else 0)
	var num := func(k: String, lo: int, hi: int, dflt: int) -> int:
		var v: Variant = d.get(k)
		return clampi(int(v), lo, hi) if (v is int or v is float) else dflt
	return {"name": plain(str(d.get("name", "")).left(NetRules.NAME_MAX * 4)).left(NetRules.NAME_MAX), "sex": "F" if str(d.get("sex", "M")) == "F" else "M",
		"race": num.call("race", 0, 5, 0), "face": face, "team": num.call("team", 0, 1, 0),
		"status": num.call("status", 0, NetRules.St.FINISHED, NetRules.St.JOINING), "level": num.call("level", 0, 255, 0),
		"score": num.call("score", -2147483647, 2147483647, 0), "kills": num.call("kills", 0, 65535, 0),
		"class": plain(str(d.get("class", "")).left(NetRules.NAME_MAX * 4)).left(NetRules.NAME_MAX), "deaths": num.call("deaths", 0, 65535, 0),
		"captures": num.call("captures", 0, 65535, 0)}   # the scoreboard's; "ping" is the host's own


func _take_team_names(v: Array) -> void:
	if v.size() == 2:
		team_names = [plain(str(v[0])).left(NetRules.TEAM_NAME_MAX), plain(str(v[1])).left(NetRules.TEAM_NAME_MAX)]


func _broadcast_table() -> void:
	if is_host():
		_send(0, [M.TABLE, players, team_names, team_carry])
		changed.emit()


func _notify(text: String) -> void:
	message.emit(text)
	_send(0, [M.NOTE, text])


## The own lobby record changed (Status 35, 0x654EB): the host applies it, a client sends it.
func set_profile(p: Dictionary) -> void:
	for k: String in p:
		profile[k] = p[k]
	if is_host():
		if not dedicated:
			players[0] = _record(1, profile)
		_broadcast_table()
	elif connected:
		_send_status()


func set_status(code: int) -> void:
	set_profile({"status": code})


func my_status() -> int:
	return int(profile.get("status", NetRules.St.JOINING))


func my_team() -> int:
	return int(profile.get("team", 0))


func _send_status() -> void:
	_send(1, [M.STATUS, profile])


var chat_line := ""   # the last chat line emitted, so the play view can tell chat from other notices


## A chat line (Enter on the room line or the chat bar, 0x6653E): "name: text" to the top-message queue,
## the own copy at once (local echo); the receivers filter by team (0x607E3).
func send_chat(text: String, audience := 0) -> void:
	text = text.strip_edges().left(NetRules.CHAT_MAX)
	if text == "" or not active():
		return
	chat_line = "%s: %s" % [str(profile.get("name", "")), text]   # shown in gold in play (level_viewer)
	message.emit(chat_line)
	chat.emit(my_slot, audience, text)
	if is_host():
		_send(0, [M.CHAT, my_slot, audience, text])
	else:
		_send(1, [M.CHAT, audience, text])


func _relay_chat(slot: int, audience: int, text: String) -> void:
	text = plain(text.left(NetRules.CHAT_MAX * 4)).strip_edges().left(NetRules.CHAT_MAX)
	if text == "":
		return
	for id: int in _peer_slot:
		if _peer_slot[id] != slot and _can_send(id):
			_put(_pack([M.CHAT, slot, audience, text]), id, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	_show_chat(slot, audience, text)


func _show_chat(slot: int, audience: int, text: String) -> void:
	if not NetRules.chat_visible(audience, my_team()):
		return
	var who := str(players.get(slot, {}).get("name", ""))
	text = plain(text)
	chat_line = "%s: %s" % [who, text]
	message.emit(chat_line)
	chat.emit(slot, audience, text)


## A team name (TeamName 60, 0x68B61): anyone may rename either team.
func set_team_name(team: int, nm: String) -> void:
	nm = nm.strip_edges().left(NetRules.TEAM_NAME_MAX)
	if nm == "" or team < 0 or team > 1:
		return
	if is_host():
		_set_team_name(team, nm)
	else:
		_send(1, [M.TEAM_NAME, team, nm])


func _set_team_name(team: int, nm: String) -> void:
	nm = plain(nm.left(NetRules.TEAM_NAME_MAX * 4)).strip_edges().left(NetRules.TEAM_NAME_MAX)
	if nm == "" or team < 0 or team > 1 or team_names[team] == nm:
		return
	team_names[team] = nm
	_broadcast_table()


## Every used slot is Ready (11) (0x34EE5's start test).
func everyone_ready() -> bool:
	if bot_server():
		return true   # a dedicated bot server starts at once; people drop in
	if players.is_empty() or (dedicated and BotRoster.humans(self) < min_players):   # bots never count
		return false
	for s: int in players:
		if _creating.has(s):
			continue   # a drop-in still making its character doesn't hold the level end
		if int(players[s].get("status", 0)) != NetRules.St.READY:
			return false
		if started_game and int(players[s].get("level", 0)) != level_index:
			return false   # a Ready from the level before (its Finished not here yet) doesn't count
	return true


## A dedicated server running bots in a game that takes drop-ins (it starts when its level is live, and a person who
## joins before that is a drop-in too).
func bot_server() -> bool:
	return dedicated and is_host() and int(settings.get("bot_fill", 0)) > 0 and BotRoster.allowed(settings) \
		and bool(settings.get("drop_in", false)) and not bool(settings.get("original_mp_join", true))


## The host's start (0x34EE5 -> 0x5DC9B, 0x66628, 0x68B61, 0x651AC): start spots (red team -> rstart, everyone
## else -> bstart, distinct, in slot order), the seed, the team names, StartGame; the game closes to new players.
func start_game() -> bool:
	if not is_host() or level_live or not everyone_ready():
		return false
	BotRoster.before_start(self)   # 8-bots: team games even out the teams with the bots
	started_game = true   # later joins are refused in the auth step with the reason "started"
	level_live = true
	# The query socket stays open after the start (pings, the master's challenge); adverts stop (not started_game)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	game_seed = rng.randi() if seed_pin < 0 else seed_pin
	places = start_places(players, int(settings.get("type", NetRules.Type.COOP)), str(settings.get("letter", "N")))
	_send(0, [M.START, game_seed, places, team_names, level_index])
	started.emit(game_seed, places)
	return true


## The level is over on this machine (LevelAdvance, 0x628ED -> 0x268A1): in-level messages stop until the next
## StartGame, the own status says Finished (14) for the next level.
func next_level() -> void:
	level_live = false
	level_index += 1
	if is_host():
		for s: int in _creating.keys():
			kick(s, "moved")   # it would load the old map; it joins again into the new one
	if is_host():
		BotRoster.on_next_level(self)   # 8-bots: bots are Ready for the next level at once
	set_profile({"status": NetRules.St.FINISHED, "level": level_index})


## Start spots (0x5DC9B with the initial flag): in team games each colour uses its own list, otherwise bstart.
static func start_places(table: Dictionary, type: int, _letter: String) -> Dictionary:
	var out := {}
	var next := {"b": 0, "r": 0}
	var slots := table.keys()
	slots.sort()
	for s: int in slots:
		var list := "r" if type == NetRules.Type.TEAM and int(table[s].get("team", 0)) == 1 else "b"
		out[s] = [list, next[list]]
		next[list] += 1
	return out


# --- discovery -----------------------------------------------------------------------------------------------

func _start_listen() -> void:
	_stop_listen()
	_listen = PacketPeerUDP.new()
	if _listen.bind(discovery_port, _bind_addr()) != OK:
		_listen = null   # another host on this machine has it: the game is still reachable by address


func _stop_listen() -> void:
	if _listen != null:
		_listen.close()
	_listen = null


## The advert (Netgine type 2): the info string the join list shows, and the port's fields.
func advert() -> Dictionary:
	return {"a": GAME_ID, "info": str(settings.get("info", "")), "port": port, "map": str(settings.get("map", "")),
		"hash": str(settings.get("hash", "")), "players": BotRoster.humans(self), "bots": BotRoster.bots(self).size(), "max": mini(max_players, NetRules.MAX_PLAYERS),
		"name": str(settings.get("name", "")), "type": int(settings.get("type", NetRules.Type.COOP)),
		"letter": str(settings.get("letter", "N")), "pw": password != ""}   # the browser's columns


## The join list is open: query the LAN every 2 s (0x7712C) and collect the adverts.
func start_browse() -> Error:
	stop_browse()
	_browse = PacketPeerUDP.new()
	var err := _browse.bind(0, _bind_addr())
	if err != OK:
		_browse = null
		return err
	if not loopback_only:
		_browse.set_broadcast_enabled(true)
	games.clear()
	_query_due = 0.0
	return OK


func stop_browse() -> void:
	if _browse != null:
		_browse.close()
	_browse = null


func browsing() -> bool:
	return _browse != null


## The whole of a LAN query (the same bytes from every build): anything else is dropped unread, so junk can't fill the log.
var _lan_query := _pack({"q": GAME_ID})
const QUERIES_A_FRAME := 256


func _poll_discovery(dt: float) -> void:
	if _listen != null:
		var most := QUERIES_A_FRAME   # a flood waits for the next frame (the socket drops what doesn't fit)
		while _listen.get_available_packet_count() > 0 and most > 0:
			most -= 1
			var pkt := _listen.get_packet()
			var ip := _listen.get_packet_ip()
			var from := _listen.get_packet_port()
			if pkt.size() > 6 and pkt[0] == 0x7B and pkt.slice(0, 6).get_string_from_ascii() == '{"bsr"':
				var d: Variant = ServerQuery.quiet_json(pkt) if pkt.size() <= 1024 else null
				if d is Dictionary and is_host():
					rendezvous.emit(d, ip, from)   # the master's join-code rendezvous
				continue   # not a lobby query (it fell through to _unpack, an engine error each time)
			elif pkt.size() > 0 and pkt[0] == 0x7B:   # "{": the JSON query packets (the master's challenge, pings)
				query.handle(self, _listen, pkt, ip, from)
				continue
			if pkt == _lan_query and is_host() and (not started_game or drop_in_open()) and answer_lan \
					and BotRoster.humans(self) < NetRules.MAX_PLAYERS:   # a full or started game stays silent (Netgine type 1; bots give way)
				_listen.set_dest_address(ip, from)
				_listen.put_packet(_pack(advert()))
	if _browse == null:
		return
	_query_due -= dt
	if _query_due <= 0.0:
		_query_due = query_ms
		_browse.set_dest_address(_query_target(), discovery_port)
		_browse.put_packet(_pack({"q": GAME_ID}))
	var list_changed := false
	while _browse.get_available_packet_count() > 0:
		var pkt := _browse.get_packet()
		var ip := _browse.get_packet_ip()
		var qport := _browse.get_packet_port()
		var a: Variant = _unpack(pkt)
		if not (a is Dictionary) or int(a.get("a", 0)) != GAME_ID:
			continue
		var e := {"ip": ip, "port": int(a.get("port", GAME_PORT)), "info": str(a.get("info", "")).left(64),
			"map": str(a.get("map", "")), "hash": str(a.get("hash", "")), "players": int(a.get("players", 0)),
			"bots": clampi(int(a.get("bots", 0)), 0, 8) if (a.get("bots") is int) else 0,
			"seen": clock_ms, "qport": qport, "max": clampi(int(a.get("max", NetRules.MAX_PLAYERS)), 1, NetRules.MAX_PLAYERS),
			"name": str(a.get("name", "")).left(32), "type": int(a.get("type", NetRules.Type.COOP)),
			"letter": str(a.get("letter", "N")).left(1), "pw": a.get("pw", false) == true}
		var found := false
		for g: Dictionary in games:
			if g["ip"] == e["ip"] and g["port"] == e["port"]:
				if g["info"] != e["info"] or g["players"] != e["players"]:
					list_changed = true
				g.merge(e, true)
				found = true
		if not found and games.size() < MAX_GAMES:
			games.append(e)
			list_changed = true
	var before := games.size()
	games = games.filter(func(g: Dictionary) -> bool: return clock_ms - float(g["seen"]) <= expire_ms)
	if list_changed or games.size() != before:
		games_changed.emit()


# --- the frame -----------------------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var dt := 0.0 if _last_usec == 0 else (now - _last_usec) / 1000.0
	_last_usec = now
	if dt > STALL_MS:
		for id: int in _heard:   # our own stall, not their silence
			_heard[id] = clock_ms
		dt = 0.0
	clock_ms += dt
	if frozen:
		return
	_poll_discovery(dt)
	if api == null:
		return
	_in_poll = true
	api.poll()
	_in_poll = false
	if not _after_poll.is_empty():
		var q := _after_poll
		_after_poll = []
		for f: Callable in q:
			f.call()
	if api == null:
		return   # the poll ended the session
	for id: int in _deny_at.keys():
		if clock_ms >= float(_deny_at[id]):
			_deny_at.erase(id)
			_drop(id)
	if is_host():
		_pump_maps()
	else:
		_dl_poll()
		if api == null:
			return
	_ping_due -= dt
	if _ping_due <= 0.0 and is_host():
		_ping_due = PING_MS
		update_pings()
		_roster_tick()
	_status_due -= dt
	if _status_due <= 0.0:
		_status_due = NetRules.status_ms()   # Status (35) every 36 ticks; the host's keep-alive
		if is_host():
			_send(0, [M.KEEP, match_clock] if level_live and match_clock >= 0.0 else [M.KEEP])
		elif connected:
			_send_status()
	_check_silence()


## The scoreboard's ping: about once a second the host reads each client's ENet round trip into its lobby record and
## sends the table (the existing state sync); the host's own row shows 0, a bot's has none (BOT).
const PING_MS := 1000.0
var _ping_due := PING_MS


## Slots kept for people who dropped mid-match and may reconnect (their rejoin hold not over).
func held_slots() -> Array:
	var out := []
	var now := Time.get_ticks_msec()
	for tok: String in _gone:
		var rec: Dictionary = _gone[tok]
		var s := int(rec.get("slot", -1))
		if s >= 0 and not players.has(s) and now - int(rec.get("gone_ms", now)) < rejoin_hold_ms:
			out.append(s)
	return out


## The rejoin hold of a slot ends: its token goes, so coming back is a new drop-in and a bot may fill the place.
func _end_hold(slot: int) -> void:
	for tok: String in _gone.keys():
		if int(_gone[tok].get("slot", -1)) == slot:
			_gone.erase(tok)
			_tokens.erase(tok)
			_gone_addr.erase(tok)


## Other games keep their reconnects as before.
func _roster_tick() -> void:
	if not started_game or not drop_in_open() or BotRoster.target(self) <= 0 and BotRoster.bots(self).is_empty():
		return
	var now := Time.get_ticks_msec()
	for tok: String in _gone.keys():
		if now - int(_gone[tok].get("gone_ms", now)) >= rejoin_hold_ms:
			_gone.erase(tok)
			_tokens.erase(tok)
	BotRoster.refill(self)


func update_pings() -> void:
	if not is_host() or peer == null:
		return
	var did_change := false
	for id: int in _peer_slot:
		var slot: int = _peer_slot[id]
		if not players.has(slot):
			continue
		var pp: ENetPacketPeer = peer.get_peer(id)
		var ms := int(pp.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)) if pp != null else 0
		if int(players[slot].get("ping", -1)) != ms:
			players[slot]["ping"] = ms
			did_change = true
	if did_change and level_live:
		_broadcast_table()


var loading_max_ms := 120000.0   # the longest a peer may stay Loading (tests shorten it)
var _loading_since := {}           # host: peer id -> clock_ms it was first seen Loading


func _check_silence() -> void:
	if is_host():
		for id: int in _peer_slot.keys():
			if int(players.get(_peer_slot[id], {}).get("status", 0)) == NetRules.St.LOADING:
				_heard[id] = clock_ms   # a player loading the map can't answer (a slow first load)
				if not _loading_since.has(id):
					_loading_since[id] = clock_ms
				elif clock_ms - float(_loading_since[id]) > loading_max_ms:
					_loading_since.erase(id)
					_boot(id)   # a slot can't be held by a "loading" forever (its token is kept)
				continue
			_loading_since.erase(id)
			if clock_ms - float(_heard.get(id, clock_ms)) > boot_host_ms:
				_boot(id)
	elif connected and int(players.get(0, {}).get("status", 0)) == NetRules.St.LOADING:
		pass   # a loading host can't answer either (ENet's own timeout still ends a dead one)
	elif connected and clock_ms - float(_heard.get(1, clock_ms)) > boot_other_ms:
		_end("host_lost")


## While a level runs, the longest any connected peer has been silent (a client: its host), in ms. Peers loading the
## map don't count (they can't answer, as in the boot rule). net_synch.gd shows the picture past 1 s.
func silent_ms() -> float:
	if api == null or not level_live or not connected:
		return 0.0
	if not is_host():
		return clock_ms - float(_heard.get(1, clock_ms))
	var w := 0.0
	for id: int in _peer_slot:
		if int(players.get(_peer_slot[id], {}).get("status", 0)) == NetRules.St.LOADING:
			continue
		w = maxf(w, clock_ms - float(_heard.get(id, clock_ms)))
	return w


## The boot (0x63E9C -> 0x63C17): the message, the slot removed, the connection dropped. after the start the booted
## player's token is kept like a leaver's, so a player whose network came back can reconnect.
func _boot(id: int) -> void:
	var slot: int = _peer_slot.get(id, -1)
	var who := str(players.get(slot, {}).get("name", ""))
	_send(id, [M.BOOTED])   # it hears why, then goes (the deny path's delay)
	_forget_peer(id)
	_heard.erase(id)
	_deny_at[id] = clock_ms + DENY_DROP_MS
	_notify(NetRules.text("booted", "%s has been booted from the game...") % who)
	_broadcast_table()


## Why the host's connection went: kicked by its checks, booted for silence, or the host left.
func _gone_reason() -> String:
	if _kicked_self and kick_why in ["moved", "character", "idle", "admin", "ban"]:
		return kick_why   # the game moved on under a drop-in's creation; the host refused the character; a server's own (server_admin.gd)
	return "kicked" if _kicked_self else ("booted" if _booted_self else "host_left")


## A top message for one player (the host).
func tell(slot: int, text: String) -> void:
	var id := slot_peer(slot)
	if is_host() and id > 1:
		_send(id, [M.NOTE, text])


## The host removes a player (its checks, or a ban added in play). Unlike the boot, the token goes too: a kicked player
## can't reconnect into its slot. `ban` adds its install key to the host's ban list.
func kick(slot: int, why: String, ban := false) -> void:
	var id := slot_peer(slot)
	if not is_host() or id == 0 or not _peer_slot.has(id):
		return
	var who := str(players.get(slot, {}).get("name", ""))
	var key := str(_peer_key.get(id, ""))
	if ban and bans != null:
		bans.add(key, "%s: %s" % [who, why])
	_send(id, [M.KICKED, why])
	_forget_peer(id)
	for tok: String in _gone.keys():
		if int(_gone[tok].get("slot", -1)) == slot:
			_gone.erase(tok)
	_own_slot(slot, "")
	_heard.erase(id)
	_peer_key.erase(id)
	_deny_at[id] = clock_ms + DENY_DROP_MS
	_notify(NetRules.text("booted") % who)   # the host's kick says the original's boot line (0xE8A25)
	_broadcast_table()
	kicked.emit(slot, why, key)


const JOINED_LINE := "A player has joined the game."     # port words (drop-in)


func _drop(id: int) -> void:
	if api != null and peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		api.disconnect_peer(id)


func _exit_tree() -> void:
	close()
	stop_browse()
