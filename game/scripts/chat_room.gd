extends Node
## Opened by the level after it loads in a network game; the world waits under it, the session keeps running.
## - 4 x 2 slots (column centres 101 / 246 / 389 / 534, rows 168 / 369; slot k in column k & 3): the face built from
##   the creation parts in a 128 x 128 window (face_crop), under the team frame (BLUETEAM / REDTEAM) at (cx - 64, cy - 140);
##   NEWPLAY.BSI instead while the player is still making the face or the class; the name (font 1) centred at
##   (cx, cy), the status (font 4) at (cx, cy + 20). Empty slots show the picture's own empty frames.
## - A click on your own face swaps the team colour ("That is not your player!" on any other slot).
## - Team games: "Blue Team: %s" (font 6) at (160, 214) and "Red Team: %s" (font 7) at (480, 214); a click on either
##   box edits that name (31 characters, Enter sends it); Tab cycles the chat audience all / blue / red with an
##   outline (28,428)-(508,463) in the team's colour.
## - The chat line at (40, 438), 64 characters, is always open; Enter sends "name: text" (the top-message queue).
## - Begin = Ready (status 11); the host starts once every used slot is Ready, and the LOADING card (FREEZE.BSI)
##   shows until the level takes over. Quit asks ARE YOU SURE and leaves the game (`quit`).

signal quit
signal class_requested   # CLASS on the ready screen (deathmatch, team and flag games; never co-op)
signal done(reason: int)   # the in-game room's Return (reasons 1 C key, 2 death; 3 is the start's)

const MenuScreen := preload("res://scripts/menu_screen.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const TextField := preload("res://scripts/text_field.gd")
const Portrait := preload("res://scripts/portrait.gd")
const ConfirmDialog := preload("res://scripts/confirm_dialog.gd")
const NetPeek := preload("res://scripts/net_peek.gd")
const ChatHistory := preload("res://scripts/chat_history.gd")
const ButtonWord := preload("res://scripts/button_word.gd")
const OptionsArt := preload("res://scripts/options_art.gd")
## The red Cancel ball reads Quit (in the room before the game it already quits; in the room in play, after the C key
## or a death, it asks "Are you sure you want to quit?" and leaves the game for SELECT SCENARIO).
const QUIT_WORD := "Quit"
const READY_WORD := "Ready"   # the green ball reads Ready on this screen
const READY_RECT := Rect2i(526, 441, 41, 11)   # MULT10 Done lettering: x 533-559, y 443-449
const QUIT_ASK := "Are you sure you want to quit?"
const B_GAME_QUIT := 9                    # MULT10G's second Return, the red ball
static var _quit_art: Texture2D = null
var quit_to_menu := false                 # the Quit came from the room in play: SELECT SCENARIO, not MULT00
## in deathmatch, team and flag games the ready screen has CLASS (top right, a pill in the menu lettering): the
## class flow of this game (YOUR CHARACTERS, the class list, NEW CLASS under the host's budget), then back here. In
## the room before the game and between maps the new class applies at once; in the room after a death, at the
## respawn (level_viewer.gd class change). Not in co-op, not in the C key's room (the player is alive in the match).
const CLASS_RECT := Rect2(512, 1, 118, 26)
const CLASS_WORD := "CLASS"
const CLASS_TIP := "Change your class for this game."
var class_index := -1                     # CLASS's index in the screen's table, -1 when the room has none

const CX := [101, 246, 389, 534]          # table 0x31B40
const CY := [168, 369]
const FACE := Vector2i(128, 128)
const FACE_COLUMN_M := 32                # 0x3554D: the face window's first column in the male body
const FACE_COLUMN_F := 64                # ... and in the female body
const LINE_AT := Vector2(40, 438)         # the chat editor
const CODE_AT := Vector2(12, 6)           # the host's join code, top left (port words)
const CODE_LABEL := "Join Code: "   # "Join Code: CODE", the code in gold
const CODE_GOLD := Color(1.0, 0.82, 0.35)   # message_line.gd CHAT_GOLD: the chat names' gold on this screen
const AUDIENCE_RECT := Rect2(28, 428, 480, 35)   # (28,428)-(508,463)
const TEAM_COLOURS := [Color8(0, 0, 248), Color8(248, 0, 0)]   # RGB555 0x001F blue / 0x7C00 red
const TEAM_LABEL_AT := [Vector2(160, 214), Vector2(480, 214)]
const TEAM_ENTRY_AT := [Vector2(84, 220), Vector2(404, 220)]  # assumed: inside each name box (80,213) / (400,213)
const B_BLUE_NAME := 8
const B_RED_NAME := 9
const B_BEGIN := 10
const B_QUIT := 11

var net: Node = null
var screen: CanvasLayer = null
var confirm: CanvasLayer = null
var line := TextField.new(NetRules.CHAT_MAX)
var team_field := TextField.new(NetRules.TEAM_NAME_MAX)
var team_edit := -1                       # 0 blue / 1 red while a team name is being typed
var audience := 0                         # [0xF2257]: 0 all, 1 blue, 2 red
var starting := false                     # the LOADING card is up
var _over := Node2D.new()
var _clock := 0.0
var _faces := {}                          # slot -> {key, texture}
## The in-game room (open 0x35A70, per frame 0x35E5A, close 0x35BE9; table MULT10G 0xEE496): reason 1 the C key (status
## 12 Chatting), 2 a death (13 Dead), 3 the level end (14 Finished, in the next level before its start). Each face
## shows the kills (font 2, cy - 50) and the score (font 5, cy - 32); team games the team totals "%s: %d".
var in_game := false
var reason := 0
var history: RefCounted = ChatHistory.new()   # PgUp / PgDn and the wheel (CHAT HISTORY modern)
var peek: SubViewport = null              # the partner's live view while it shows in its face box
const REASON_STATUS := {1: NetRules.St.CHATTING_GAME, 2: NetRules.St.DEAD, 3: NetRules.St.FINISHED}


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	if net == null:
		net = get_node_or_null("/root/Net")
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.pressed.connect(_on_pressed)
	screen.other_key.connect(_on_key)
	screen.wheel.connect(func(step: int) -> void:
		if is_open() and not starting:
			history.scroll(step, (net.chat_log as Array).size())
			_over.queue_redraw())
	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)
	screen.root.move_child(_over, screen.root.get_child_count() - 3)
	confirm = ConfirmDialog.new()
	confirm.image = "SURE00"
	add_child(confirm)
	confirm.layer = 16
	confirm.answered.connect(func(yes: bool) -> void:
		if yes:
			quit.emit()
		else:
			quit_to_menu = false)
	net.changed.connect(_over.queue_redraw)
	net.message.connect(_on_message)


func is_open() -> bool:
	return screen != null and screen.is_open


## The room opens (0x34BDC): status 9 Chatting, the line ready for typing.
func open_room() -> void:
	in_game = false
	reason = 0
	screen.setup("MULT10", NetRules.table("MULT10"))
	_quit_ball()
	_class_button()
	screen.open()
	line.start(true)
	starting = false
	net.set_status(NetRules.St.CHATTING)
	_over.queue_redraw()


## The in-game room (0x35A70): the sparkle wipe in (clip 0:47:41), the status for the reason, the line ready.
func open_game(why: int) -> void:
	in_game = true
	reason = why
	screen.setup("MULT10", NetRules.table("MULT10G"))
	_quit_ball()
	if screen.buttons.size() > B_GAME_QUIT:
		screen.buttons[B_GAME_QUIT]["tooltip"] = game_quit_tip()
	_class_button()
	screen.open()
	line.start(true)
	starting = false
	net.set_status(int(REASON_STATUS.get(why, NetRules.St.CHATTING_GAME)))
	_over.queue_redraw()


## Done or Cancel, "Return to network game." (0x35CCF): at the level end, Ready (a second press: "Waiting for others
## to finish the level...", 0x35CF8); after the C key or a death, Going Back (10), and the level takes it from there.
func return_pressed() -> void:
	if reason == 3:
		if net.my_status() == NetRules.St.READY:
			screen.message(NetRules.text("waiting_others", "Waiting for others to finish the level..."))
		else:
			net.set_status(NetRules.St.READY)
		return
	net.set_status(NetRules.St.GOING_BACK)
	done.emit(reason)


## The quit ball's tooltip in the room in play: MULT10's own quit tooltip (0xE88A9, the room before the game), as the
## ball quits here too.
static func game_quit_tip() -> String:
	for b: Dictionary in NetRules.table("MULT10"):
		if str(b.get("tooltip_addr", "")) == "0xe88a9":
			return str(b.get("tooltip", ""))
	return ""


## MULT10 with its red ball re-lettered Quit and its green ball Ready.
func _quit_ball() -> void:
	if _quit_art == null:
		var src := OptionsArt.source("MULT10")
		if src != null:
			var img := ButtonWord.relabel(src, QUIT_WORD)
			_quit_art = ImageTexture.create_from_image(ButtonWord.relabel(img, READY_WORD, READY_RECT))
	if _quit_art != null:
		screen.art.texture = _quit_art


## Whether this room offers CLASS: a deathmatch, team or flag game, before the game, after a death or between maps.
func class_allowed() -> bool:
	if net == null or int(net.settings.get("type", NetRules.Type.COOP)) == NetRules.Type.COOP:
		return false
	return not in_game or reason == 2 or reason == 3


func _class_button() -> void:
	class_index = -1
	if class_allowed():
		class_index = screen.buttons.size()
		screen.buttons.append({"rect": CLASS_RECT, "key": null, "flags": 0x23, "tooltip": CLASS_TIP})


func close_room() -> void:
	history.reset()
	stop_peek()
	line.stop()
	team_field.stop()
	team_edit = -1
	confirm.visible = false
	screen.close()


func team_game() -> bool:
	return int(net.settings.get("type", NetRules.Type.COOP)) == NetRules.Type.TEAM


func _process(delta: float) -> void:
	_clock += delta * 1000.0
	if not is_open():
		return
	_over.queue_redraw()   # the caret blinks
	if net.is_host() and not starting and (not in_game or reason == 3) and net.everyone_ready():
		net.start_game()   # 0x34EE5: the host fires the start once every used slot is Ready


func _on_message(t: String) -> void:
	if is_open():
		var colon := t.find(": ")
		var chat: bool = net != null and t != "" and str(net.get("chat_line")) == t and colon > 0
		screen.messages.add(t, colon + 1 if chat else 0)   # chat names gold, as in play


## The level's start arrived: the LOADING card (FREEZE.BSI, 0x354C5) over the room until the level takes over.
func show_loading() -> void:
	starting = true
	line.stop()
	_over.queue_redraw()


func _on_pressed(i: int) -> void:
	if confirm.visible or starting:
		return
	if i == class_index and class_index >= 0:
		class_requested.emit()
		return
	if in_game:
		if i == B_GAME_QUIT:
			quit_to_menu = true   # Quit asks, then leaves the game for SELECT SCENARIO
			screen.message(QUIT_ASK)
			confirm.ask()
		elif i == 8 or i == 9:
			return_pressed()
		elif i < 8:
			_peek(slot_of_box(i))
		_over.queue_redraw()
		return
	if i < 8:
		_face_clicked(slot_of_box(i))
	elif i == B_BLUE_NAME or i == B_RED_NAME:
		if team_game():
			team_edit = 0 if i == B_BLUE_NAME else 1
			team_field.start(true)
			line.stop()
			screen.message(NetRules.text("team_name_prompt", "Enter the name of the team and hit enter."))
	elif i == B_BEGIN:
		net.set_status(NetRules.St.READY)   # 0x34E6E
	elif i == B_QUIT:
		confirm.ask()   # 0x34EA0: SURE00
	_over.queue_redraw()


## 0x35D35 "See what this player sees.": the own face is Return; deathmatch "Sorry, not in deathmatch mode!"; another
## team "No peeking at the enemy!"; a partner or teammate while the level runs: its live view in its face box
## (net_peek.gd); a click on the face showing it, or the room closing, ends it.
func _peek(k: int) -> void:
	if k == net.my_slot:
		return_pressed()
		return
	if not net.players.has(k):
		return
	var type := int(net.settings.get("type", NetRules.Type.COOP))
	if type == NetRules.Type.DEATHMATCH:
		screen.message(NetRules.text("no_dm_peek", "Sorry, not in deathmatch mode!"))
	elif type == NetRules.Type.TEAM and int(net.players[k].get("team", 0)) != net.my_team():
		screen.message(NetRules.text("no_peeking", "No peeking at the enemy!"))
	elif peek != null and peek.slot == k:
		stop_peek()
	elif net.level_live:
		var nw: Node = get_tree().get_first_node_in_group("net_world")
		var fig: Variant = nw.figures.get(k) if nw != null else null
		if fig is Node3D and is_instance_valid(fig):
			stop_peek()
			peek = NetPeek.new()
			add_child(peek)
			peek.start(fig, k, get_viewport().world_3d)


func stop_peek() -> void:
	if peek != null and is_instance_valid(peek):
		peek.queue_free()
	peek = null


const NO_TEAM_SWAP := "You can't change teams now."   # teams are picked before a team match starts


## 0x34D2E: only your own slot; the team colour swaps (the original: any game type, any time). only in a team
## game's room before the match starts.
func _face_clicked(k: int) -> void:
	if k != net.my_slot:
		screen.message(NetRules.text("not_your_player", "That is not your player!"))
		return
	if in_game or not team_game():
		screen.message(NO_TEAM_SWAP)
		return
	var t: int = 1 - int(net.my_team())
	net.set_profile({"team": t})
	screen.message(NetRules.text("now_red" if t == 1 else "now_blue"))


func _on_key(e: InputEventKey) -> void:
	if confirm.visible or starting:
		return
	if history.key(e, (net.chat_log as Array).size()):
		_over.queue_redraw()
		return
	var f: RefCounted = team_field if team_edit >= 0 else line
	var r: String = f.key(e)
	match r:
		"enter":
			var text: String = f.text.strip_edges()
			if team_edit >= 0:
				net.set_team_name(team_edit, text)   # TeamName 60 instead of chat
				team_edit = -1
				team_field.stop()
				line.start(false)   # the half-typed chat line stays
			else:
				if text != "":
					net.send_chat(text, audience)
				line.start(true)   # the editor restarts
		"tab":
			if team_game() and team_edit < 0:
				audience = NetRules.next_audience(audience)
		"esc":
			if team_edit >= 0:
				team_edit = -1
				team_field.stop()
				line.start(false)
	_over.queue_redraw()


## A dedicated server's room has no host box: its people (slots 1-8) fill the 8 boxes (0-7).
func box_of(slot: int) -> int:
	return slot - 1 if net != null and net.settings.get("dedicated") == true else slot


func slot_of_box(i: int) -> int:
	return i + 1 if net != null and net.settings.get("dedicated") == true else i


## The slot's place: column k & 3, row k >> 2.
static func slot_centre(k: int) -> Vector2:
	return Vector2(CX[k & 3], CY[k >> 2])


static func face_origin(k: int) -> Vector2:
	return slot_centre(k) - Vector2(64, 140)


## The 128 x 128 window of the composed doll (screen coordinates) the face box shows. 0x3554D copies the body's
## rows from column 32 (male) or 64 (female) of its own image (the female art sits further right), and 0x356ED
## draws the parts shifted left by the same amount, so the face lands centred in the box for every race.
static func face_crop(sex: String, race: int) -> Rect2i:
	var body := Portrait.rect_of(Portrait.file_name(sex, race, "body", 1))
	return Rect2i(Vector2i(body.position) + Vector2i(FACE_COLUMN_F if sex.to_upper() == "F" else FACE_COLUMN_M, 0), FACE)


## The face (0x356ED): face_crop's window of the body with the eyes, mouth and hair at their BSI offsets (as on
## FACE00); made once per look (0x3554D's cache).
func face_texture(p: Dictionary) -> Texture2D:
	var sex := str(p.get("sex", "M"))
	var race := int(p.get("race", 0))
	var face: Array = p.get("face", [0, 1, 1])
	var key := "%s|%d|%s" % [sex, race, str(face)]
	var slot_key := str(p.get("peer", "")) + key
	if _faces.has(slot_key):
		return _faces[slot_key]
	var img := Portrait.compose(sex, race, face)
	if img == null:
		return null
	var r := face_crop(sex, race).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var tex := ImageTexture.create_from_image(img.get_region(r))
	_faces[slot_key] = tex
	return tex


## What a used slot shows: "NEWPLAY" while the face or class is being made (0x34EE5), else "face".
func slot_art(k: int) -> String:
	var below := NetRules.newplay_below(int(net.settings.get("type", NetRules.Type.COOP)), str(net.settings.get("letter", "N")),
		int(net.settings.get("play", 1)))
	return "NEWPLAY" if int(net.players.get(k, {}).get("status", 0)) < below else "face"


func _centred(f: RefCounted, at: Vector2, text: String) -> void:
	if f != null:
		f.draw(_over, Vector2(roundf(at.x - f.measure(text) / 2.0), at.y), text)


func _draw_over() -> void:
	if net == null:
		return
	if class_index >= 0 and not starting:
		_draw_class_pill()
	var f1: RefCounted = BsFont.load_font(1)
	var f4: RefCounted = BsFont.load_font(4)
	for k: int in net.players:
		var b := box_of(k)
		if b < 0 or b >= NetRules.MAX_PLAYERS:
			continue
		var p: Dictionary = net.players[k]
		var at := face_origin(b)
		var status := int(p.get("status", 0))
		var pic: Texture2D = MenuScreen.texture("NEWPLAY") if slot_art(k) == "NEWPLAY" else face_texture(p)
		if peek != null and is_instance_valid(peek) and peek.slot == k:
			if not peek.follow():
				stop_peek.call_deferred()   # the partner left
			else:
				pic = peek.get_texture()   # 0x36A3D: the live view instead of the portrait
		if pic != null:
			_over.draw_texture(pic, at)
		var frame := MenuScreen.texture("REDTEAM" if int(p.get("team", 0)) == 1 else "BLUETEAM")
		if frame != null:
			_over.draw_texture(frame, at)
		var c := slot_centre(b)
		_centred(f1, c, str(p.get("name", "")))
		_centred(f4, c + Vector2(0, 20), NetRules.status_text(status))
		if in_game:   # kills over the score on the face
			_centred(BsFont.load_font(2), c - Vector2(0, 50), "%d" % int(p.get("kills", 0)))
			_centred(BsFont.load_font(5), c - Vector2(0, 32), "%d" % int(p.get("score", 0)))
	if team_game() and in_game:
		var tot := [0, 0]
		for k: int in net.players:
			tot[clampi(int(net.players[k].get("team", 0)), 0, 1)] += int(net.players[k].get("score", 0))
		for t in 2:
			_centred(BsFont.load_font(6 + t), TEAM_LABEL_AT[t], "%s: %d" % [str(net.team_names[t]), tot[t]])
	elif team_game():
		for t in 2:
			var ft: RefCounted = BsFont.load_font(6 + t)
			var label := NetRules.text("blue_team" if t == 0 else "red_team", "%s") % str(net.team_names[t])
			if t == team_edit:
				if ft != null:
					ft.draw(_over, TEAM_ENTRY_AT[t], team_field.shown(_clock))
			else:
				_centred(ft, TEAM_LABEL_AT[t], label)
		if audience > 0:
			_over.draw_rect(AUDIENCE_RECT, TEAM_COLOURS[audience - 1], false, 1.0)
	if f1 != null:
		f1.draw(_over, LINE_AT, line.shown(_clock) if team_edit < 0 else line.text)
	history.draw(_over, net.chat_log, 20.0, 620.0, LINE_AT.y - 6.0)   # over the faces, above the chat line
	var jc: Node = net.get_node_or_null("join_code")
	if jc != null and str(jc.get("role")) == "host" and str(jc.get("code")) != "" and f1 != null:
		f1.draw(_over, CODE_AT, CODE_LABEL)   # the host's join code
		f1.draw(_over, CODE_AT + Vector2(f1.measure(CODE_LABEL), 0), str(jc.get("code")), CODE_GOLD)
	if starting:
		var card := MenuScreen.texture("FREEZE")
		if card != null:   # centred (0x354C5: (320 - w / 2, 240 - h / 2))
			_over.draw_texture(card, (Vector2(320, 240) - Vector2(card.get_size()) / 2.0).floor())


## CLASS: SCREEN00's DONE pill (blank) scaled into CLASS_RECT, the word in the menu lettering.
func _draw_class_pill() -> void:
	var p: Texture2D = OptionsArt.texture_of("short_blank", OptionsArt.short_pill(true, 0))
	if p != null:
		_over.draw_texture_rect(p, CLASS_RECT, false)
	var w := OptionsArt.word(CLASS_WORD)
	var t: Texture2D = OptionsArt.texture_of("w" + CLASS_WORD, w)
	var k := minf(1.0, (CLASS_RECT.size.y - 6.0) / float(w.get_height()))
	var size := Vector2(w.get_size()) * k
	_over.draw_texture_rect(t, Rect2((CLASS_RECT.get_center() - size / 2.0).round(), size), false)
