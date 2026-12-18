extends CanvasLayer
## The conversation screen (GAME.EXE 0x58043-0x5AD2C): the full-screen
## talking-head FLC (640x480: the figure, the parchment strip, the Exit button), the creature's line centred
## at the top (x 320, y 5), the replies centred at x 480 (300 wide) from y 100 with a hover highlight, the
## speaker's name at (80, 80), the history one entry at a time centred on (272, 398). Exit (584,425)-(631,474) works
## only when there are no replies or the script reached its END; COVR00 covers it otherwise.
## Clips: xxTALK00 first, then a random TALK clip while the line is being spoken, else a random WAIT clip; no
## lip sync. Voice: <saycode>.WAV from the CD image; without it a line counts as spoken for 4000 ms.
## The game pauses while it is open (code: monster AI frozen). Text in the game's fonts (line 9, replies 8,
## history 6, name 1). Hotspots and tooltips (0x58043): the table 0xF1800 (the reply area, the history's up and down
## arrows, Exit with Esc) and its four tooltip slots (talk/codes.json "screen"), shown by the menus' rule (tip_box.gd).

const Backdrop := preload("res://scripts/backdrop.gd")
const Dialogue := preload("res://scripts/dialogue.gd")
const TalkFlags := preload("res://scripts/talk_flags.gd")
const Childguard := preload("res://scripts/childguard.gd")
const DialogueActions := preload("res://scripts/dialogue_actions.gd")
const Settings := preload("res://scripts/settings.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const BsText := preload("res://scripts/bs_text.gd")
const TipBox := preload("res://scripts/tip_box.gd")
signal end_frame(record: int)
signal closed(code: String)   # the conversation's script code, when it closes (level_scripts.gd: the "ZZ" timer)
## What a co-op speaker's teammates see: each line shown (the script code, the line's index in its lines, the reply
## rows listed, ended) and each reply picked (its row). Never the text: each machine reads its own.
signal line_shown(code: String, line_index: int, replies: Array, ended: bool)
signal reply_picked(line_index: int)

const LAYOUT := Vector2(640, 480)
const SILENT_LINE_MS := 4000.0       # code: a line with no voice "talks" for 4000 ms
const CLOSE_COOLDOWN_MS := 3000.0    # code: no new conversation for 3000 ms after one closes (not for ZZ)
const REPLY_X := 330.0               # replies centred at x 480, 300 wide (code)
const REPLY_W := 300.0
const REPLY_Y := 100.0
const REPLY_AREA := Rect2(320, 100, 320, 270)   # code: (320,100)-(639,370)
## code (0x5AD2C): the reply under the mouse gets a one-pixel red box (RGB555 0x6000, 0x54D0F) across the whole reply
## area, from 5 above its text to 5 above the next reply's; the text itself doesn't change.
const BOX_RED := Color(198.0 / 255.0, 0.0, 0.0)
const BOX_OVER := 5.0
const EXIT_AREA := Rect2(584, 425, 48, 50)      # code: (584,425)-(631,474)
const HIST_UP := Rect2(537, 386, 22, 42)        # code (table 0xF1800): (537,386)-(558,427), the strip's up arrow ...
const HIST_DOWN := Rect2(537, 432, 22, 41)      # ... and (537,432)-(558,472), the down arrow
const END_TEXT := "[ END OF DIALOG ]"   # the original's end marker; not shown (clicking it did nothing)
const NPC_FONT := 9      # code: fonts selected at 0x5929F / 0x59357 / 0x5940B / 0x5941A
const REPLY_FONT := 8
const HIST_FONT := 6
const NAME_FONT := 1

var engine: Dialogue
var rules: Array = []
var creature_codes: Array = []
var _title_from := ""   # the script's creature name, retitled to _title_to (start: a mismatched spawn)
var _title_to := ""
static var _names_cache: Array = []


static func _creature_names() -> Array:
	if _names_cache.is_empty():
		var d: Variant = Data.read_json(Data.build_dir.path_join("monsters/creatures.json"))
		if d is Array:
			for c: Variant in d:
				_names_cache.append(str((c as Dictionary).get("name", "")) if c is Dictionary else "")
	return _names_cache


## The script's title with its creature's name put to the speaker's ("Herne Oathkin" -> "Clannfear Oathkin"); a
## title without that name is the speaker's own name. Unchanged when `from` is empty.
static func retitle(title: String, from: String, to: String) -> String:
	if from == "" or to == "" or title == "":
		return title
	if title.contains(from):
		return title.replace(from, to)
	return to
var greetings: Array = []     # code (0x487B5, table 0xE82D1): a waiting talker's "%s" greetings, from GAME.EXE
var clip_names: Array = []
var world_items: Node = null
var machinery: Node = null
var monsters_root: Node = null
var spawner: Callable
var nodes: Callable               # () -> the level's node network (dialogue_actions.gd SUMMON spots)
var retarget: Callable            # the level's candidate-list refresh (dialogue_actions.gd PCTEAM)
var item_given: Callable          # co-op: (item) the talk put in the player's pack, for the others' message line
var action_router: Callable       # a co-op game's (net_coop.gd route): creature actions run on the host
var speaker: Node = null
var who: Node = null
var actions: DialogueActions = null
## Watch mode (net_coop.gd): a read-only copy for a co-op teammate within earshot of the speaker: scaled into the
## top-right corner, no input, no pause, no mouse or help changes; the line, the replies, the history, the head, the
## voice.
var watch := false
const WATCH_SCALE := 0.5
## Watch mode: the picked reply keeps its box, the others dimmed, for PICK_MS; the next line, its voice and its history come
## at once (the speaker's own time), only its replies wait for the box. A further pick ends the wait.
const PICK_MS := 1000.0
var _picked := -1              # watch: the picked row of the list shown
var _pick_ms := INF            # watch: how long it has been shown (INF: no pick is being shown)
var _held := false             # watch: the line shown has replies that wait for the box
var _ending := false           # watch: the talk is over, the copy closes after the box
var _asked: Array = []         # watch: the newest line's reply rows, emptied by its one pick
var _asked_code := ""
var _watch_code := ""
var talking: bool:
	get:
		return _voice.playing if _has_voice else _line_ms < SILENT_LINE_MS

var _line := {}
var _ended := false
var _line_ms := 0.0
var _has_voice := false
var _history: Array[String] = []
var _hist_i := -1
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _head := ""
var _clip := {}
var _clip_cache := {}
var _frame := 0
var _frame_ms := 0.0
var _canvas: Image = null
var _tex := ImageTexture.new()
var _rng := RandomNumberGenerator.new()

var _root := Node2D.new()
var _picture := Sprite2D.new()
var _cover := Sprite2D.new()
var _npc_text := ""
var _name_text := ""
var _hist_text := ""
var _replies: Array = []        # {"lines": [String], "rect": Rect2} per visible reply
var _hover := -1
var _text_view := Control.new()
var _voice := AudioStreamPlayer.new()
## The tooltips (tip_box.gd) over the four hotspots, and the lines their slots switch between (talk/codes.json
## "screen" tips). The original's open (0x58043) resets the reply area's slot to "reply"; at END its draw (0x5922C)
## sets that slot to "done" and Exit's to "exit" and, while a line is up, Exit's to none (0x59275). Those writes go to
## the source table, not the copy the open made, so in the original they only took effect at the next conversation
## (Exit's line came and went with how the last one ended, the done line never showed): port fix, the slots follow
## the screen as the code meant, Exit's line whenever Exit can be used.
var tips := TipBox.new()
var _tip_lines := {}
const SPOT_REPLIES := 0
const SPOT_EXIT := 3


const HelpPageScript := preload("res://scripts/help_page.gd")
const HELP_TOPIC := 22   # code (0x5816B, auto only: the screen has no "?")
var help: CanvasLayer = null

func _ready() -> void:
	layer = 8 if watch else 9
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	help = HelpPageScript.new()
	add_child(help)
	_rng.randomize()
	if not watch:   # the watch copy is a corner panel over the play view: no black around it
		Backdrop.add_to(self)   # black bars around the 640x480 screen
	add_child(_root)
	_voice.bus = Sound.VOICE_BUS   # DIALOGUE on SOUND
	add_child(_voice)
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_picture.centered = false
	_root.add_child(_picture)
	_cover.centered = false
	_cover.position = Vector2(573, 409)   # code: COVR00 at (573, 409)
	var cover_png := Data.build_dir.path_join("talk/COVR00_0_0.png")
	if FileAccess.file_exists(cover_png):
		_cover.texture = _solid(Data.load_png(cover_png))
	_root.add_child(_cover)
	_text_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text_view.size = LAYOUT
	_text_view.draw.connect(_draw_text)
	_root.add_child(_text_view)
	add_child(tips)
	tips.set_visible(false)
	_layout()
	get_viewport().size_changed.connect(_layout)


## COVR00 has a few see-through pixels, where the Exit button it covers showed as red dots: black there (not original).
static func _solid(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a < 1.0:
				img.set_pixel(x, y, Color.BLACK)
	return ImageTexture.create_from_image(img)


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)   # full-screen: fitted to the window (port)
	if watch:
		k *= WATCH_SCALE   # a corner panel over the play view
		_root.scale = Vector2(k, k)
		_root.position = Vector2(vp.x - LAYOUT.x * k - 8.0, 8.0)
		return
	_root.scale = Vector2(k, k)
	_root.position = (vp - LAYOUT * k) / 2.0
	tips.place(_root.position, k)


## Where the 640 x 480 layout sits on the screen, and its scale (tests drive the mouse through these).
func layout_origin() -> Vector2:
	return _root.position


func layout_scale() -> float:
	return _root.scale.x


## The level's scripts and tables (build/talk); the flags are the session's.
func load_data() -> void:
	var scripts: Variant = Data.read_json(Data.build_dir.path_join("talk/scripts.json"))
	engine = Dialogue.new(scripts if scripts is Dictionary else {}, TalkFlags.session())
	var r: Variant = Data.read_json(Data.build_dir.path_join("talk/rules.json"))
	rules = r if r is Array else []
	var c: Variant = Data.read_json(Data.build_dir.path_join("talk/codes.json"))
	creature_codes = c.get("creature_codes", []) if c is Dictionary else []
	greetings = c.get("greetings", []) if c is Dictionary else []
	engine.reset_flags = c.get("engine_flags", {}).get("reset", []) if c is Dictionary else []
	engine.rule_names = rules.map(func(x: Dictionary) -> String: return str(x.get("name", ""))).filter(func(rule_name: String) -> bool: return rule_name != "")
	var scr: Variant = c.get("screen", {}) if c is Dictionary else {}
	if scr is Dictionary:
		tips.spots = TipBox.spots_from(scr.get("hotspots", []))
		_tip_lines = scr.get("tips", {})
	var n: Variant = Data.read_json(Data.build_dir.path_join("talk/flc/clips.json"))
	clip_names = n if n is Array else []


## code (0x487B5): one of the greetings at random (rand 0-6) with the creature's name ("" when none were read).
func greeting(creature_name: String, rng: RandomNumberGenerator) -> String:
	if greetings.is_empty():
		return ""
	return str(greetings[rng.randi_range(0, greetings.size() - 1)]).replace("%s", creature_name)


## A screen that would hide a greeting: the conversation or the inventory is open, or the player is dead.
func screen_open(by: Node) -> bool:
	if visible or by == null or by.get("dead"):
		return true
	var inv: Variant = by.get("inventory_screen")
	return (inv is CanvasItem or inv is CanvasLayer) and inv.visible


## Nobody talks while a screen is open, during the close cooldown (+0x2DA), or when dead. (0x495C4, once taken for
## this check, is the weapon's swing-request test: player_combat.gd swing_ready.)
func can_start(by: Node) -> bool:
	if visible or by == null or by.get("dead"):
		return false
	if float(by.get("talk_cooldown_ms")) > 0.0:
		return false
	var inv: Variant = by.get("inventory_screen")
	return not (inv is CanvasItem or inv is CanvasLayer) or not inv.visible


## Open a conversation between `with_speaker` and the player `by`. False if nothing opened (no script, a
## narration line, or a screen already open).
func start(with_speaker: Node, by: Node) -> bool:
	if engine == null or not can_start(by) or with_speaker == null or str(with_speaker.get("talk_code")) == "":
		return false
	var is_monster := with_speaker.has_method("creature_type")
	var type: int = with_speaker.creature_type() if is_monster else -1
	engine.rebuild_flags(rules, by.inventory.items if by.inventory else [], by.sex())
	var sp: Variant = with_speaker.get("spawn")
	var talker_id: int = int(sp.get("id", with_speaker.get_instance_id())) if sp is Dictionary else with_speaker.get_instance_id()
	if not (sp is Dictionary and (sp as Dictionary).has("id")) and int(with_speaker.get("net_id") if with_speaker.get("net_id") != null else 0) > 0:
		talker_id = -1000000 - int(with_speaker.net_id)   # one id on every machine for a creature made in play
	var line := engine.open(str(with_speaker.talk_code), by.sex(), talker_id, type, is_monster)
	if line.is_empty() or line["end"]:
		return false
	if line["narration"]:
		by.message.emit(_clean(line["text"]))   # code: a [[ line goes to the message line, no screen
		# The TALK DATA fix noted the line's own SET1 as it was shown (dialogue.gd say); its own actions run too (the
		# original runs neither: only a clicked reply does, 0x583D1 -> 0x59BFD)
		if not (line.get("line_actions", []) as Array).is_empty():
			var narr := _make_actions(with_speaker, by)
			for a: String in line["line_actions"]:
				narr.run(a)
		return false
	speaker = with_speaker
	who = by
	_session_ended = false
	actions = _make_actions(with_speaker, by)
	_history.clear()
	_hist_i = -1
	_ended = false
	var code := str(with_speaker.talk_code).to_upper()
	# code: monsters use their creature code's clips, other talkers their script code's
	_head = str(creature_codes[type]) if is_monster and type >= 0 and type < creature_codes.size() else code.substr(0, 2)
	_title_from = ""
	_title_to = ""
	if is_monster and _head != code.substr(0, 2) and not Settings.original_talk_data():
		var names := _creature_names()
		var at := creature_codes.find(code.substr(0, 2))
		if at >= 0 and at < names.size() and type < names.size():
			_title_from = str(names[at])
			_title_to = str(names[type])
	visible = true
	tips.reset()
	tips.set_visible(true)
	get_tree().paused = true
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	_play_clip(_head + "TALK00")
	_show(line)
	if _session_ended:
		return true
	help.queue_auto(HELP_TOPIC, 1, by)   # code (0x5816B): the conversation's auto help
	return true


func _make_actions(with_speaker: Node, by: Node) -> DialogueActions:
	var a := DialogueActions.new()
	a.player = by
	a.speaker = with_speaker
	a.world_items = world_items
	a.machinery = machinery
	a.monsters_root = monsters_root
	a.creature_codes = creature_codes
	a.spawner = spawner
	a.nodes = nodes.call() if nodes.is_valid() else null
	a.retarget = retarget
	a.shared = action_router
	a.given = item_given
	return a


## Slips in the written lines put right (Settings.original_text_marks prints them as written).
const TEXT_FIXES := {"Your right.": "You're right."}


## Settings.original_talk_data plays the copies.
const WRONG_VOICES := ["XM1A61", "XM1A71"]


static func voice_path(say: String) -> String:
	say = say.get_file().to_upper()
	if say in WRONG_VOICES and not Settings.original_talk_data():
		return ""
	var p := Data.build_dir.path_join("talk/voice").path_join(say + ".WAV")
	return p if FileAccess.file_exists(p) else ""


static func fix_text(t: String) -> String:
	if not Settings.original_text_marks():
		for k: String in TEXT_FIXES:
			t = t.replace(k, TEXT_FIXES[k])
	return t


func _clean(t: String) -> String:
	t = t.strip_edges()
	if t.begins_with("[["):
		t = t.substr(2)
	if t.ends_with("]]"):
		t = t.substr(0, t.length() - 2)
	return fix_text(t.replace("$", "\n").strip_edges())


func _show(line: Dictionary) -> void:
	_line = line
	_line_ms = 0.0
	if line["end"]:
		_ended = true
	_npc_text = _clean(str(line["text"]))
	_name_text = retitle(str(line["name"]), _title_from, _title_to)
	if _npc_text != "":
		_add_history(_npc_text)
	_voice.stop()
	_has_voice = false
	var wav := voice_path(str(line["say"]))
	if not _ended and wav != "":
		var stream := preload("res://scripts/sound.gd").load_wav(wav)
		if stream:
			_voice.stream = stream
			_voice.play()
			_has_voice = true
	if watch:
		_held = _pick_ms != INF
		if not _held:
			_build_replies()
		return
	_build_replies()
	line_shown.emit(str(engine.code), engine._find(str(line["say"])) if not _ended else -1, (line["replies"] as Array).duplicate(), _ended)
	# a reply-less line's own actions (dialogue.gd say) run as it is shown
	_run_actions(line.get("line_actions", []))


var _session_ended := false


## Run actions in order; an ENDFRAME closes the conversation and ends the session on its record (code 0x5A386).
## Returns true when the session ended.
func _run_actions(acts: Array) -> bool:
	for a: String in acts:
		actions.run(a)
	if actions.end_frame < 0:
		return false
	var rec := end_frame_record(actions.end_frame)
	actions.end_frame = -1
	_session_ended = true
	close()
	end_frame.emit(rec)
	return true


## ENDFRAME n's record. code (0x5A39A): n as written; one script asks for a record the text file lacks (a number
## under 1000 where its other ENDFRAMEs name that number plus 1000: scripts' typo, the record shows no text).
## data fix (TALK DATA, Settings.original_talk_data): that record plus 1000.
func end_frame_record(n: int) -> int:
	if n < 0 or n >= 1000 or Settings.original_talk_data() or engine == null:
		return n
	for l: Dictionary in engine.scripts.get(engine.code, {}).get("lines", []):
		for a: String in Dialogue.split_actions(str(l["action"])):
			if DialogueActions.keyword(a) == "ENDFRAME":
				var ps: PackedStringArray = DialogueActions.params(a)
				if ps.size() >= 1 and ps[0].is_valid_int() and int(ps[0]) == n + 1000:
					return n + 1000
	return n


func _build_replies() -> void:
	_replies.clear()
	_hover = -1
	_picked = -1
	var texts: Array = []
	if not _ended:
		var lines: Array = engine.scripts.get(_watch_code if watch else engine.code, {}).get("lines", [])
		for i: int in _line["replies"]:
			texts.append(_clean(str(lines[i]["pc"])))
	var f: RefCounted = BsFont.load_font(REPLY_FONT)
	var h: float = f.height if f else 9
	var y := REPLY_Y
	for t: String in texts:
		var wrapped := BsText.wrap_words(t.replace("\n", " "), _measure(REPLY_FONT), int(REPLY_W), false)
		var next := y + (wrapped.size() + 1) * h   # code (0x58D13): the last line's y and two line heights
		_replies.append({"lines": wrapped, "rect": Rect2(REPLY_AREA.position.x, y, REPLY_AREA.size.x, next - BOX_OVER - y + 1.0)})
		y = next
	_cover.visible = not can_exit()
	_text_view.queue_redraw()


func _measure(font_n: int) -> Callable:
	var f: RefCounted = BsFont.load_font(font_n)
	return func(t: String) -> int: return f.measure(t) if f else t.length() * 6


## code (0x5922C-0x59448): the line in font 9 centred on x 320 from y 5 (639 wide), the replies in font 8,
## the history in font 6, the speaker's name in font 1 at (80, 80).
func _draw_text() -> void:
	_draw_block(NPC_FONT, _npc_text, 320.0, 5.0, 639)
	var fn: RefCounted = BsFont.load_font(NAME_FONT)
	if fn:
		fn.draw(_text_view, Vector2(80, 80), _name_text)
	var fr: RefCounted = BsFont.load_font(REPLY_FONT)
	for k in _replies.size():
		var r: Dictionary = _replies[k]
		var y: float = (r["rect"] as Rect2).position.y
		if k == _picked:
			_text_view.draw_rect(box_rect(k), Color(BOX_RED, 0.35))
		for l: String in r["lines"]:
			if fr:
				fr.draw(_text_view, Vector2(REPLY_X + REPLY_W / 2.0 - fr.measure(l) / 2.0, y), l,
					Color(0.45, 0.45, 0.45) if _picked >= 0 and k != _picked else Color.WHITE)
			y += fr.height if fr else 9
		if k == _hover or k == _picked:
			_draw_box(box_rect(k), 2.0 if k == _picked else 1.0)
	_draw_block(HIST_FONT, _hist_text, 272.0, 398.0, 456)


## The box round reply row k (both ends included, 0x54D0F).
func box_rect(k: int) -> Rect2:
	var r: Rect2 = _replies[k]["rect"]
	return Rect2(r.position.x, r.position.y - BOX_OVER, r.size.x, r.size.y + BOX_OVER)


func _draw_box(b: Rect2, w: float) -> void:
	_text_view.draw_rect(Rect2(b.position, Vector2(b.size.x, w)), BOX_RED)
	_text_view.draw_rect(Rect2(b.position.x, b.end.y - w, b.size.x, w), BOX_RED)
	_text_view.draw_rect(Rect2(b.position, Vector2(w, b.size.y)), BOX_RED)
	_text_view.draw_rect(Rect2(b.end.x - w, b.position.y, w, b.size.y), BOX_RED)


func _draw_block(font_n: int, text: String, cx: float, top: float, width: int) -> void:
	var f: RefCounted = BsFont.load_font(font_n)
	if f == null or text == "":
		return
	var y := top
	for para in text.split("\n"):
		for l: String in BsText.wrap_words(para, _measure(font_n), width, false):
			f.draw(_text_view, Vector2(cx - f.measure(l) / 2.0, y), l)
			y += f.height + 1


func reply_count() -> int:
	return 0 if _ended else _line.get("replies", []).size()


func current_say() -> String:
	return str(_line.get("say", ""))


func can_exit() -> bool:
	return _ended or reply_count() == 0


## The player picks reply k (0 = top): history, SET1, actions, then GoTo (code order).
func choose_reply(k: int) -> void:
	if not visible or k < 0 or k >= reply_count():
		return
	reply_picked.emit(int(_line["replies"][k]))
	var res: Dictionary = engine.choose(int(_line["replies"][k]))
	if str(res["history"]) != "":
		_add_history(_clean(str(res["history"])))
	if _run_actions(res["actions"]):
		return   # code (0x5A386): the session ends on record n's screen
	var nxt := str(res["next"])
	if nxt == "END":
		_ended = true
		_build_replies()
		return
	_show(engine.say(nxt))


func exit() -> bool:
	if not visible or not can_exit():
		return false
	close()
	return true


func close() -> void:
	if not visible:
		return
	visible = false
	_voice.stop()
	tips.reset()
	tips.set_visible(false)
	if watch:
		_pick_ms = INF
		_held = false
		_ending = false
		return   # a watched copy only hides
	help.close_now()
	get_tree().paused = false
	preload("res://scripts/mouse_mode.gd").set_mode(_mouse_before)
	if actions:
		actions.finish()
	if who and is_instance_valid(who) and not engine.code.begins_with("ZZ"):
		who.talk_cooldown_ms = CLOSE_COOLDOWN_MS
	speaker = null
	closed.emit(str(engine.code) if engine else "")


func _exit_tree() -> void:
	if visible and not watch:
		get_tree().paused = false   # never leave the game paused


func _add_history(t: String) -> void:
	_history.append(t)
	_hist_i = _history.size() - 1
	_hist_text = t
	_text_view.queue_redraw()


func _process(delta: float) -> void:
	if not visible:
		return
	tick(delta * 1000.0)
	if watch:
		watch_tick(delta * 1000.0)
		return
	tips.set_tip(SPOT_REPLIES, str(_tip_lines.get("done" if _ended else "reply", "")))
	tips.set_tip(SPOT_EXIT, str(_tip_lines.get("exit", "")) if can_exit() else "")
	tips.enabled = not help.visible
	tips.advance(delta * 1000.0)
	var at := (get_viewport().get_mouse_position() - _root.position) / _root.scale.x
	var hover := -1
	for k in _replies.size():
		if REPLY_AREA.has_point(at) and (_replies[k]["rect"] as Rect2).has_point(at):
			hover = k
	if hover != _hover:
		_hover = hover
		_text_view.queue_redraw()


## Advance the line timer and the talking head by `ms`.
func tick(ms: float) -> void:
	_line_ms += ms
	if _clip.is_empty():
		return
	_frame_ms += ms
	var speed := maxf(float(_clip["speed_ms"]), 10.0)
	while _frame_ms >= speed:
		_frame_ms -= speed
		_frame += 1
		if _frame >= _clip["frames"].size():
			_next_clip()
			return
		_draw_frame(_frame)


func _clips_of(kind: String) -> Array:
	var prefix := _head + kind
	# the xx??9n variants are only Childguard's replacements (0x5AE03, _play_clip)
	return clip_names.filter(func(n: String) -> bool: return n.begins_with(prefix) and n.length() > prefix.length() and n[prefix.length()] != "9")


func _next_clip() -> void:
	var pool := _clips_of("TALK" if talking else "WAIT")
	if pool.is_empty():
		pool = _clips_of("TALK")
	if pool.is_empty():
		_clip = {}
		return
	_play_clip(str(pool[_rng.randi_range(0, pool.size() - 1)]))


func _play_clip(clip_name: String) -> void:
	clip_name = Childguard.clip(clip_name, clip_names)   # code (0x5AE03)
	var dir := Data.build_dir.path_join("talk/flc").path_join(clip_name)
	if not _clip_cache.has(clip_name):
		var meta: Variant = Data.read_json(dir.path_join("clip.json"))
		if not (meta is Dictionary):
			_clip = {}
			_picture.texture = null
			return
		_clip_cache[clip_name] = {"speed_ms": meta["speed_ms"], "frames": meta["frames"], "dir": dir, "images": {}}
	_clip = _clip_cache[clip_name]
	_frame = 0
	_frame_ms = 0.0
	_draw_frame(0)


func _image(n: int) -> Image:
	var cache: Dictionary = _clip["images"]
	if not cache.has(n):
		var img := Image.load_from_file(str(_clip["dir"]).path_join("%d.png" % n))
		if img:
			img.convert(Image.FORMAT_RGB8)
		cache[n] = img
	return cache[n]


func _draw_frame(n: int) -> void:
	var r: Array = _clip["frames"][n]
	if int(r[2]) == 0:
		return
	var img := _image(n)
	if img == null:
		return
	if n == 0 or _canvas == null or (int(r[2]) == int(LAYOUT.x) and int(r[3]) == int(LAYOUT.y)):
		_canvas = img.duplicate()
	else:
		_canvas.blit_rect(img, Rect2i(0, 0, img.get_width(), img.get_height()), Vector2i(int(r[0]), int(r[1])))
	if _tex.get_image() == null or _tex.get_size() != Vector2(_canvas.get_size()):
		_tex.set_image(_canvas)
	else:
		_tex.update(_canvas)
	_picture.texture = _tex


func _unhandled_input(e: InputEvent) -> void:
	if not visible or watch:
		return
	if e is InputEventMouseMotion:
		tips.mouse_at(((e as InputEventMouseMotion).position - _root.position) / _root.scale.x)
	if not (e is InputEventMouseButton and e.pressed):
		if e is InputEventKey or e is InputEventMouseMotion:
			get_viewport().set_input_as_handled()
		return
	get_viewport().set_input_as_handled()
	tips.hide_tooltip()   # code (0x125BD): any click hides it
	var mb := e as InputEventMouseButton
	var at := (mb.position - _root.position) / _root.scale.x
	if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_scroll_history(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if EXIT_AREA.has_point(at):
		exit()
		return
	if HIST_UP.has_point(at):
		_scroll_history(-1)
		return
	if HIST_DOWN.has_point(at):
		_scroll_history(1)
		return
	if REPLY_AREA.has_point(at) and not _ended:
		for k in _replies.size():
			if (_replies[k]["rect"] as Rect2).has_point(at):
				choose_reply(k)
				return


func _scroll_history(step: int) -> void:
	if _history.is_empty():
		return
	_hist_i = clampi(_hist_i + step, 0, _history.size() - 1)
	_hist_text = _history[_hist_i]
	_text_view.queue_redraw()


# --- Watch mode (net_coop.gd) ---------------------------------------------------------------------------------------

## A teammate's line, read from this machine's own scripts: the script `code`, its line `line_index` (-1: ended), the
## reply rows `replies`, the talking head's clip prefix `head`.
func watch_line(code: String, line_index: int, replies: Array, ended: bool, head: String) -> void:
	if engine == null:
		return
	replies = replies.filter(func(j: Variant) -> bool: return j is int or j is float)
	_asked = replies.duplicate() if not ended else []
	_asked_code = code
	_put_line(code, line_index, replies, ended, head)


func _put_line(code: String, line_index: int, replies: Array, ended: bool, head: String) -> void:
	var s: Dictionary = engine.scripts.get(code, {})
	var lines: Array = s.get("lines", [])
	if not visible or code != _watch_code:
		_history.clear()
		_hist_i = -1
		_hist_text = ""
		_pick_ms = INF   # another conversation: nothing of the last one stays
	_ending = false
	_watch_code = code
	_ended = false
	visible = true
	if head != _head or _clip.is_empty():
		_head = head
		_play_clip(_head + "TALK00")
	var row: Dictionary = lines[line_index] if line_index >= 0 and line_index < lines.size() else {}
	_show({"say": str(row.get("say", "")), "text": str(row.get("text", "")), "name": str(s.get("name", "")),
		"replies": replies.filter(func(j: Variant) -> bool: return int(j) >= 0 and int(j) < lines.size()),
		"narration": false, "end": ended or row.is_empty()})


## The reply the speaker picked: shown boxed, and into the watched history. Its text, "" (and nothing changes) when the
## newest line doesn't offer it or was answered already: one pick a line, however often it is clicked or sent.
func watch_reply(line_index: int) -> String:
	if engine == null or not _asked.any(func(j: Variant) -> bool: return int(j) == line_index):
		return ""
	var lines: Array = engine.scripts.get(_asked_code, {}).get("lines", [])
	if line_index < 0 or line_index >= lines.size():
		return ""
	_asked = []
	var t := _clean(str(lines[line_index].get("pc", "")))
	if visible:
		_put_pick(line_index, t)
	return t


func _put_pick(line_index: int, t: String) -> void:
	if t != "":
		_add_history(t)
	if _held:
		_held = false
		_build_replies()
	var rows: Array = _line.get("replies", [])
	for k in mini(rows.size(), _replies.size()):
		if int(rows[k]) == line_index:
			_picked = k
			_pick_ms = 0.0
			_text_view.queue_redraw()
			return


func watch_tick(ms: float) -> void:
	if _pick_ms == INF:
		return
	_pick_ms += ms
	if _pick_ms < PICK_MS:
		return
	_pick_ms = INF   # the row keeps its box until something takes its place
	if _ending:
		close()
	elif _held:
		_held = false
		_build_replies()


## The speaker's conversation is over: the copy closes once the last pick has been seen.
func watch_end() -> void:
	if _pick_ms == INF:
		close()
	else:
		_ending = true


## How much of the screen's right side the copy covers, in pixels (message_line.gd keeps clear of it).
func covered() -> float:
	return get_viewport().get_visible_rect().size.x - _root.position.x if watch and visible else 0.0


func watched_code() -> String:
	return _watch_code if watch and visible else ""


func watched_text() -> String:
	return _npc_text
