extends Node
## The master server's HTTP API. One node makes the
## requests (an HTTPRequest per call) and answers each with `cb.call(code: int, body: Variant)`: code 0 = no answer
## (unreachable, timed out, not JSON). The master's address is the MASTER setting (Settings.master_url, edited on the
## server browser), or `--master=<url>` on the command line (tests, a dedicated server's config overrides both). HTTPS
## in practice (the master runs behind a TLS proxy); plain http only for 127.0.0.1 tests and LAN setups.

const Settings := preload("res://scripts/settings.gd")

const TIMEOUT_S := 8.0
const API := "/v1/"

static var url_override := ""     # --master=, tests

var base := ""                    # this node's master ("" = the setting / override)


## The master in use: the command line's, else the setting's ("" = none set).
static func configured_url() -> String:
	if url_override != "":
		return url_override
	for a: String in preload("res://scripts/launch_args.gd").current():
		if a.begins_with("--master="):
			return clean_url(a.substr(9))
	return clean_url(Settings.master_url())


## The command line's or a test's master, which wins over the setting ("" = none forced).
static func forced_url() -> String:
	if url_override != "":
		return url_override
	for a: String in preload("res://scripts/launch_args.gd").current():
		if a.begins_with("--master="):
			return clean_url(a.substr(9))
	return ""


## "host", "host:port", "https://host/" -> a base URL without the trailing slash ("" = none). A bare name gets https.
static func clean_url(u: String) -> String:
	u = u.strip_edges()
	if u == "":
		return ""
	if not (u.begins_with("http://") or u.begins_with("https://")):
		u = "https://" + u
	while u.ends_with("/"):
		u = u.left(u.length() - 1)
	if u.ends_with("/v1"):
		u = u.left(u.length() - 3)
	return u


func url() -> String:
	return base if base != "" else configured_url()


## One call: GET when `body` is null, else POST with the JSON body.
func call_api(endpoint: String, body: Variant, cb: Callable) -> void:
	var u := url()
	if u == "":
		cb.call(0, {"error": "no_master"})
		return
	var rq := HTTPRequest.new()
	rq.timeout = 0.0   # timed by the clock in _process: HTTPRequest's own timer runs on the frame time (see there)
	rq.use_threads = false
	rq.body_size_limit = 1 << 20   # checked as it comes in, and no being sent elsewhere
	rq.max_redirects = 0
	add_child(rq)
	var done := func(result: int, code: int, data: PackedByteArray) -> void:
		if rq.is_queued_for_deletion():
			return   # answered already (the clock's timeout, then a late reply)
		rq.queue_free()
		var parsed: Variant = null
		if result == HTTPRequest.RESULT_SUCCESS and data.size() <= 1 << 20:
			parsed = JSON.parse_string(data.get_string_from_utf8())
		if result != HTTPRequest.RESULT_SUCCESS or not (parsed is Dictionary):
			cb.call(0, {"error": "unreachable"})
		else:
			cb.call(code, parsed)
	rq.set_meta("deadline_ms", Time.get_ticks_msec() + int(TIMEOUT_S * 1000.0))
	rq.set_meta("done", done)
	rq.request_completed.connect(func(result: int, code: int, _h: PackedStringArray, data: PackedByteArray) -> void:
		done.call(result, code, data), CONNECT_ONE_SHOT)
	var headers := PackedStringArray(["Accept: application/json", "User-Agent: BattlespireRestored"])
	var err: Error
	if body == null:
		err = rq.request(u + API + endpoint, headers, HTTPClient.METHOD_GET)
	else:
		headers.append("Content-Type: application/json")
		err = rq.request(u + API + endpoint, headers, HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		rq.queue_free()
		cb.call(0, {"error": "unreachable"})


## A call's TIMEOUT_S on the clock. HTTPRequest's own timeout counts frame time, and the first frame after a slow start
## (a dedicated server registers as it starts, before its level has loaded) can be longer than all of it: the call
## timed out a third of a second after it went out, and the server stayed off the master's list for a minute.
func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	for c: Node in get_children():
		if c is HTTPRequest and c.has_meta("deadline_ms") and not c.is_queued_for_deletion() and now > int(c.get_meta("deadline_ms")):
			(c as HTTPRequest).cancel_request()
			(c.get_meta("done") as Callable).call(HTTPRequest.RESULT_TIMEOUT, 0, PackedByteArray())
