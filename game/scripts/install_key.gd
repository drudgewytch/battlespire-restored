extends RefCounted
## Moderation basics without accounts. Each install makes one anonymous key the first time it is needed (32 hex digits
## from the system's random source, kept in user://install_key.txt) and sends it in the join handshake; a host refuses
## keys on its ban list ("banned"). The key says nothing about the player and is never listed by the master server. The
## ban list is a text file of keys (one per line, # comments): user://bans.txt on any host, or a dedicated server's own
## file (its config's "ban_file"), read again whenever it changes.

const PATH := "user://install_key.txt"
const BANS := "user://bans.txt"

static var path := PATH          # tests: a file of their own
static var override_key := ""     # tests: a key of their own (sessions in one process need different ones)
static var _key := ""


static func key() -> String:
	if override_key != "":
		return override_key
	if _key != "":
		return _key
	if FileAccess.file_exists(path):
		var s := FileAccess.get_file_as_string(path).strip_edges().to_lower()
		if valid(s):
			_key = s
			return _key
	_key = Crypto.new().generate_random_bytes(16).hex_encode()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(_key + "\n")
		f.close()
	return _key


static func valid(s: String) -> bool:
	if s.length() != 32:
		return false
	for c in s:
		if not (c in "0123456789abcdef"):
			return false
	return true


## A ban list file read when it changes: `banned(key)`.
class BanList:
	extends RefCounted
	var path := ""
	var keys := {}
	var addresses := {}   # an operator's line may be an IP address (v4 or v6) instead of a key
	var _mtime := -1

	func _init(p: String) -> void:
		path = p

	static func _valid(s: String) -> bool:
		return s.length() == 32 and s.is_valid_hex_number(false)

	func refresh() -> void:
		if path == "" or not FileAccess.file_exists(path):
			keys.clear()
			addresses.clear()
			_mtime = -1
			return
		var m := FileAccess.get_modified_time(path)
		if m == _mtime:
			return
		_mtime = m
		keys.clear()
		addresses.clear()
		for l: String in FileAccess.get_file_as_string(path).split("\n"):
			var s := l.get_slice("#", 0).strip_edges().to_lower()
			if _valid(s):
				keys[s] = true
			elif s.is_valid_ip_address():
				addresses[s] = true

	func banned(k: String) -> bool:
		refresh()
		return keys.has(k.to_lower())

	func banned_address(a: String) -> bool:
		refresh()
		return addresses.has(a.to_lower()) or (a.begins_with("::ffff:") and addresses.has(a.substr(7)))

	## Add a key (the host's own ban, a dedicated server's repeated kicks): appended to the file.
	func add(k: String, note := "") -> void:
		if not _valid(k.to_lower()) or path == "":
			return
		var f := FileAccess.open(path, FileAccess.READ_WRITE if FileAccess.file_exists(path) else FileAccess.WRITE)
		if f == null:
			return
		f.seek_end()
		f.store_string(k.to_lower() + ("  # " + note.replace("\n", " ") if note != "" else "") + "\n")
		f.close()
		_mtime = -1

