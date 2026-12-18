extends CanvasLayer
## Port (co-op, CO-OP TALKS = SUBTITLES, the default): a teammate's conversation, followed without a
## window. The creature's voice comes from where it stands (fading with distance, panned by direction, on the dialogue
## bus), and what is said shows as subtitles just above the Command Bar, in their own place: never among the message
## lines at the top, never more than ROWS rows. A long speech is paged in time with its voice. The teammate's pick
## replaces the line; the next line starts at once, its voice never waits. With two conversations near, the nearer one
## has the subtitles and both are heard. The full text goes to the chat history. net_coop.gd feeds it.

const BsFont := preload("res://scripts/bs_font.gd")
const BsText := preload("res://scripts/bs_text.gd")
const Settings := preload("res://scripts/settings.gd")
const MessageLine := preload("res://scripts/message_line.gd")
const ConversationScreen := preload("res://scripts/conversation_screen.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const SoundScript := preload("res://scripts/sound.gd")
const Hud := preload("res://scripts/hud.gd")

const ROWS := 2
const FONT := 8                  # the conversation screen's reply font (9 px, half the message lines')
const WIDTH := 440.0             # the widest row, layout pixels at TEXT SIZE NORMAL
const MAX_WIDTH := 560.0         # and on the screen at any TEXT SIZE (a larger one gives more pages, never more rows)
const ROW_H := 11.0
const PAD := Vector2(8, 5)
const CREATURE_NAME := Color(1.0, 0.5, 0.42)   # a creature's name soft red; a player's is the chat's gold
const GAP := 6.0                 # above the Command Bar
const READ_CPS := 15.0           # a line without a voice: letters a second
const FAST_CPS := 25.0           # a voiced one never goes faster than this
const MIN_PAGE_MS := 1500.0
const LINGER_MS := 1200.0        # the last page stays a little after the voice
const PICK_MS := 2500.0          # the pick is up this long at most once the next line has begun
const NEARER := 150.0            # units: another conversation takes the subtitles over when this much nearer
const LOG_WIDTH := 590.0         # the chat history panel's text width (chat_history.gd)

var coop: Node = null            # net_coop.gd
var talks := {}                  # slot -> the conversation followed (_talk)
var current := -1                # the slot whose conversation has the subtitles
var _view := Control.new()
var _font: RefCounted = null
var _drawn: Array = []


func _ready() -> void:
	layer = 6
	process_mode = Node.PROCESS_MODE_ALWAYS
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_view.draw.connect(_draw_rows)
	add_child(_view)


func _exit_tree() -> void:
	clear()


# --- what net_coop.gd tells ----------------------------------------------------------------------------------------

## A line of `slot`'s conversation with talker `key`: row `index` of script `code`, spoken by creature code `head`.
func line(slot: int, key: String, code: String, index: int, head: String, at: Vector3, ended: bool) -> void:
	var row := _row(code, index)
	var t: Dictionary = talks.get(slot, {})
	if t.is_empty() or str(t["key"]) != key:
		drop(slot)
		t = {"key": key, "at": at, "near": false, "line": {}, "pick": {}, "voice": null, "log": []}
		talks[slot] = t
	t["at"] = at
	_stop(t)
	var text := "" if ended else clean(str(row.get("text", "")))
	t["line"] = {}
	if not (t["pick"] as Dictionary).is_empty():
		t["pick"]["cut"] = true   # its time is short from here
		t["pick"]["since"] = 0.0
	if text == "":
		return
	var wav: String = ConversationScreen.voice_path(str(row.get("say", "")))
	var stream: AudioStreamWAV = SoundScript.load_wav(wav) if wav != "" else null
	t["line"] = _say(name_of(code, head), text, stream.get_length() * 1000.0 if stream != null else 0.0)
	(t["log"] as Array).append(t["line"])
	if stream != null:
		var v := AudioStreamPlayer3D.new()
		v.stream = stream
		v.bus = SoundScript.VOICE_BUS
		v.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED   # the distance is ours (_mix)
		v.attenuation_filter_cutoff_hz = 20500.0
		v.volume_db = -80.0
		add_child(v)
		t["voice"] = v
		_mix(slot, t)
		v.play()


## `slot` picked row `index` of script `code`.
func reply(slot: int, code: String, index: int) -> void:
	var t: Dictionary = talks.get(slot, {})
	var text := clean(str(_row(code, index).get("pc", "")))
	if t.is_empty() or text == "":
		return
	t["line"] = {}   # answered
	t["pick"] = _say(coop.player_name(slot), text, 0.0)
	(t["log"] as Array).append(t["pick"])


## `slot`'s conversation is over: its voice stops as it does for the speaker, the last pick stays to be read.
func end(slot: int) -> void:
	var t: Dictionary = talks.get(slot, {})
	if t.is_empty():
		return
	_stop(t)
	t["line"] = {}
	t["over"] = true


func drop(slot: int) -> void:
	if talks.has(slot):
		_stop(talks[slot])
		talks.erase(slot)


func clear() -> void:
	for slot: int in talks.keys():
		drop(slot)
	current = -1
	_view.queue_redraw()


# --- the words -------------------------------------------------------------------------------------------------------

func _engine() -> Variant:
	var conv: Node = coop.level.get("conversation") if coop != null and coop.level != null else null
	return conv.engine if conv != null else null


func _row(code: String, index: int) -> Dictionary:
	var engine: Variant = _engine()
	var lines: Array = (engine.scripts.get(code, {}) as Dictionary).get("lines", []) if engine != null else []
	return lines[index] if index >= 0 and index < lines.size() else {}


static func clean(t: String) -> String:
	return ConversationScreen.fix_text(" ".join(t.strip_edges().trim_prefix("[[").trim_suffix("]]").replace("$", " ").replace("\n", " ").replace("\r", " ").split(" ", false)))


## The creature's name: the script's, or the speaker's own kind when a script is spoken by another (as the
## conversation screen's title).
func name_of(code: String, head := "") -> String:
	var engine: Variant = _engine()
	var title := str((engine.scripts.get(code, {}) as Dictionary).get("name", "")).strip_edges() if engine != null else ""
	if head != "" and head != code.substr(0, 2) and not Settings.original_talk_data():
		var names := ConversationScreen._creature_names()
		var codes: Array = coop.level.conversation.creature_codes
		var from := codes.find(code.substr(0, 2))
		var to := codes.find(head)
		if from >= 0 and to >= 0 and from < names.size() and to < names.size():
			title = ConversationScreen.retitle(title, str(names[from]), str(names[to]))
	return title


func _small_font() -> RefCounted:
	if _font == null:
		_font = BsFont.white(FONT)
	return _font


func _measure(t: String) -> float:
	var f := _small_font()
	return float(f.measure(t)) if f != null else t.length() * 5.0


static func row_width() -> float:
	return minf(WIDTH, MAX_WIDTH / Settings.text_scale())


## Something said: its pages of at most ROWS rows ("Name:" leads each page) and when each ends (ms). `voice_ms` 0 = read.
func _say(who: String, text: String, voice_ms: float) -> Dictionary:
	var lead := who + ": " if who != "" else ""
	var pages := []
	var rows := []
	var row := lead
	var fresh := true
	var width := row_width()
	for word in text.split(" ", false):
		var trial := row + word if fresh else row + " " + word
		if not fresh and _measure(trial) > width:
			rows.append(row)
			if rows.size() == ROWS:
				pages.append(rows)
				rows = []
			row = (lead if rows.is_empty() else "") + word
		else:
			row = trial
		fresh = false
	rows.append(row)
	pages.append(rows)
	var counts := pages.map(func(p: Array) -> int: return "".join(p).length() - lead.length())
	var total := 0
	for n: int in counts:
		total += n
	var ms := maxf(voice_ms, float(total) / (FAST_CPS if voice_ms > 0.0 else READ_CPS) * 1000.0)
	var ends := []
	var at := 0.0
	for n: int in counts:
		at += maxf(ms * float(n) / maxf(float(total), 1.0), MIN_PAGE_MS if voice_ms <= 0.0 else 0.0)
		ends.append(at)
	ends[-1] += LINGER_MS
	return {"who": who, "text": text, "lead": lead.strip_edges().length(), "pages": pages, "ends": ends, "ms": 0.0}


## The page of `s` up at its time now, [] when it is over.
static func _page(s: Dictionary) -> Array:
	if s.is_empty():
		return []
	for k in (s["ends"] as Array).size():
		if float(s["ms"]) < float(s["ends"][k]):
			return s["pages"][k]
	return []


## The colour of the name leading what `t` shows now.
static func name_colour(t: Dictionary) -> Color:
	return MessageLine.CHAT_GOLD if not _page(t["pick"]).is_empty() else CREATURE_NAME


## What `t` shows now: the pick while it lasts, else the creature's line.
static func _speech(t: Dictionary) -> Dictionary:
	if not _page(t["pick"]).is_empty():
		return t["pick"]
	return t["line"] if not _page(t["line"]).is_empty() else {}


# --- each frame ------------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	tick(delta * 1000.0)


func tick(ms: float) -> void:
	if coop == null or coop.level == null:
		return
	for slot: int in talks.keys():
		var t: Dictionary = talks[slot]
		for s: Dictionary in [t["line"], t["pick"]]:
			if not s.is_empty():
				s["ms"] += ms
		var pick: Dictionary = t["pick"]
		if not pick.is_empty():
			if pick.has("cut"):
				pick["since"] += ms
			# a voiced page is never hidden for more than half its time by the pick before it
			var room := PICK_MS if (t["line"] as Dictionary).is_empty() else minf(PICK_MS, float(t["line"]["ends"][0]) * 0.5)
			if _page(pick).is_empty() or (pick.has("cut") and not (t["line"] as Dictionary).is_empty() and float(pick["since"]) >= room):
				t["pick"] = {}
		if not coop.net.players.has(slot) or (t.has("over") and (t["pick"] as Dictionary).is_empty()):
			drop(slot)
			continue
		t["near"] = coop.in_earshot(slot, t["at"], coop.EARSHOT_LEAVE if t["near"] else coop.EARSHOT)
		if t["near"]:
			for s: Dictionary in t["log"]:
				_log(s)
			t["log"] = []
		elif (t["log"] as Array).size() > 2:
			t["log"] = (t["log"] as Array).slice(-2)   # walking up later: what is being said, not the whole talk
		_mix(slot, t)
	current = _choose()
	var now := shown()
	if now != _drawn:
		_drawn = now
		_view.queue_redraw()


func _choose() -> int:
	var best := -1
	var best_d := INF
	for slot: int in talks:
		if not talks[slot]["near"] or _speech(talks[slot]).is_empty():
			continue
		var d := _distance(slot) - (NEARER if slot == current else 0.0)
		if d < best_d:
			best = slot
			best_d = d
	return best


## Where the creature stands (its figure here; the teammate's place when this machine doesn't know it).
func _place(slot: int) -> Vector3:
	var n: Node = coop.node_of(str(talks[slot]["key"]))
	return (n as Node3D).global_position if n is Node3D and (n as Node3D).is_inside_tree() else talks[slot]["at"] as Vector3


func _distance(slot: int) -> float:
	var p: Node3D = coop.own_player()
	return MonsterMath.dist3d(p.global_position, _place(slot)) if p != null else INF


func _own_talk() -> bool:
	var conv: Node = coop.level.get("conversation")
	return conv != null and conv.visible


## 0..1: how loud the voice of `slot`'s creature is here.
func loudness(slot: int) -> float:
	if _own_talk() or not coop.in_earshot(slot, talks[slot]["at"], coop.EARSHOT_LEAVE):
		return 0.0
	var d := _distance(slot)
	return SoundScript.volume_for(int(d), int(coop.EARSHOT_LEAVE)) / 127.0 if d < coop.EARSHOT_LEAVE else 0.0


func _mix(slot: int, t: Dictionary) -> void:
	var v: AudioStreamPlayer3D = t["voice"]
	if v == null:
		return
	v.global_position = _place(slot) + Vector3(0, 1.5, 0)
	var l := loudness(slot)
	v.volume_db = linear_to_db(l) if l > 0.0 else -80.0


func _stop(t: Dictionary) -> void:
	var v: Variant = t.get("voice")
	if v != null and is_instance_valid(v):
		v.stop()
		v.queue_free()
	t["voice"] = null


## The whole text into the chat history, in rows that fit its panel.
func _log(s: Dictionary) -> void:
	var f1: RefCounted = BsFont.load_font(1)
	var whole := ("%s: %s" % [s["who"], s["text"]]) if str(s["who"]) != "" else str(s["text"])
	var rows: Array = BsText.wrap_words(whole, func(t: String) -> float: return f1.measure("  " + t) if f1 else t.length() * 8.0, int(LOG_WIDTH), false)
	for k in rows.size():
		coop.net._log_line(str(rows[k]) if k == 0 else "  " + str(rows[k]))


# --- drawing ---------------------------------------------------------------------------------------------------------

## The rows on the screen now ([] = none): nothing over the own conversation or the open chat history.
func shown() -> Array:
	if current < 0 or not talks.has(current) or _own_talk():
		return []
	var bar: Variant = coop.level.get("chat_bar")
	if bar != null and is_instance_valid(bar) and bar.visible and bar.history.shown:
		return []
	return _page(_speech(talks[current]))


## [scale, the panel's rect on the screen] for `rows` in a window of `vp`.
func place(vp: Vector2, rows: Array) -> Array:
	var w := 0.0
	for r: String in rows:
		w = maxf(w, _measure(r))
	w += 2.0 * PAD.x
	var k := minf(minf(vp.x / 640.0, vp.y / 480.0) * Settings.text_scale(), vp.x / w)
	var size := Vector2(w, rows.size() * ROW_H + 2.0 * PAD.y - 2.0) * k
	var bottom := vp.y - (Hud.BAR_ROWS + GAP) * Hud.scale_for(vp)   # the bar's top; the same place without the bar
	return [k, Rect2(Vector2((vp.x - size.x) / 2.0, bottom - size.y).round(), size)]


func _draw_rows() -> void:
	if _drawn.is_empty() or not talks.has(current):
		return
	var f := _small_font()
	var p := place(_view.get_viewport_rect().size, _drawn)
	var k: float = p[0]
	var r: Rect2 = p[1]
	_view.draw_set_transform(r.position, 0.0, Vector2(k, k))
	MessageLine.draw_panel(_view, Rect2(Vector2.ZERO, r.size / k))
	if f == null:
		return
	var lead := int(_speech(talks[current]).get("lead", 0))
	for n in _drawn.size():
		var t: String = _drawn[n]
		var at := Vector2(roundf((r.size.x / k - _measure(t)) / 2.0), PAD.y + n * ROW_H)
		f.draw(_view, at + Vector2(1, 1), t, Color.BLACK)
		var head := t.substr(0, lead) if n == 0 else ""
		f.draw(_view, at, head, name_colour(talks[current]))
		f.draw(_view, at + Vector2(_measure(head), 0), t.substr(head.length()), Color.WHITE)
