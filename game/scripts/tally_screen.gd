extends Node
## Shown on every machine at a co-op level end (after jump.smk, before the advance sheet) and at the end of a
## deathmatch or a C-row game.
## - The headline font 1 centred at (320, 20): co-op "Level complete.", deathmatch "Winner: %s", team the totals.
## - "Score" (font 4) centred at (320, 73), "Monster Kills" (co-op) or "Player Kills" at (480, 73).
## - One row per player from y 100, each the font's height + 8 below the last, sorted by score (ties in slot order):
##   the name at x 50 in font 5 (team 0) or 2 (team 1), the score centred at 320, the kills centred at 480.
## - One button (512,416)-(575,479), "End the game." (Enter): `closed`.
## - a dedicated server's game: "Next match in N seconds" under the rows and the character screens' red Exit (Esc) in
##   place of Done: it leaves the server; staying through the countdown carries the player into the next match.

signal closed

const MenuScreen := preload("res://scripts/menu_screen.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const NetRules := preload("res://scripts/net_rules.gd")

const ENTER := 28
const ESC := 1
const EXIT_RECT := [590, 427, 634, 473]   # the character screens' Exit (creation.json, role "exit")
const HEAD_AT := Vector2(320, 20)
const SCORE_AT := Vector2(320, 73)
const KILLS_AT := Vector2(480, 73)
const ROW_Y := 100
const NAME_X := 50

var screen: CanvasLayer = null
var rows: Array = []
var headline := ""
var type := NetRules.Type.COOP
var _over := Node2D.new()
var server_wait := false          # a dedicated server's tally: a countdown, and the button leaves it
var countdown_ms := -1.0          # the server's wait left (-1: an older server that doesn't say)
var _shown_s := -1


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	screen = MenuScreen.new()
	screen.place = MenuScreen.Place.FULL
	add_child(screen)
	screen.pressed.connect(func(_i: int) -> void: finish())

	_over.draw.connect(_draw_over)
	screen.root.add_child(_over)


## Show the tally for the session's table (`players`: slot -> record with name, team, score, kills).
func open_tally(players: Dictionary, game_type: int, team_names: Array, carry := [0, 0]) -> void:
	type = game_type as NetRules.Type
	rows = NetRules.tally_rows(players)
	headline = NetRules.tally_headline(game_type, rows, team_names, carry)
	screen.setup("TALY00", [{"rect": [512, 416, 575, 479], "flags": [1, 0], "key": ENTER,
		"tooltip": NetRules.text("end_game", "End the game.")}])
	screen.open()
	_over.queue_redraw()


## The rows again from the session's table (a late score), the headline with them.
func refresh(players: Dictionary, team_names: Array, carry := [0, 0]) -> void:
	rows = NetRules.tally_rows(players)
	headline = NetRules.tally_headline(type, rows, team_names, carry)
	_over.queue_redraw()


## A dedicated server's tally. The server goes on to its next match after `seconds` (< 0: not known); staying through
## the countdown carries the player into it, the button leaves the server.
func wait_for_server(seconds: float) -> void:
	server_wait = true
	countdown_ms = seconds * 1000.0 if seconds > 0.0 else -1.0
	if screen != null:
		var art: Texture2D = exit_art()
		if art != null:
			screen.art.texture = art
		# the character screens' red Exit (their rect, Esc), in place of the tally's green Done
		screen.buttons = [{"rect": Rect2(EXIT_RECT[0], EXIT_RECT[1], EXIT_RECT[2] - EXIT_RECT[0], EXIT_RECT[3] - EXIT_RECT[1]),
			"key": ESC, "flags": 35, "tooltip": NetRules.text("leave_server", "Leave server")}]
	_over.queue_redraw()


## TALY00 with the Done button painted over by the stone beside it and CHARMAKER's red Exit (CHAR13) at its place.
static var _exit_art: Texture2D = null
static func exit_art() -> Texture2D:
	if _exit_art != null:
		return _exit_art
	var taly: Texture2D = MenuScreen.texture("TALY00")
	var char13: Texture2D = MenuScreen.texture("CHAR13")
	if taly == null or char13 == null:
		return null
	var img := taly.get_image()
	var ex := char13.get_image()
	if img == null or ex == null or img.get_size() != Vector2i(640, 480) or ex.get_size() != Vector2i(640, 480):
		return null
	img.convert(Image.FORMAT_RGBA8)
	ex.convert(Image.FORMAT_RGBA8)
	img.blit_rect(img, Rect2i(440, 414, 66, 66), Vector2i(510, 414))   # the stone left of the button over Done
	img.blit_rect(ex, Rect2i(EXIT_RECT[0] - 4, EXIT_RECT[1] - 4, EXIT_RECT[2] - EXIT_RECT[0] + 9, EXIT_RECT[3] - EXIT_RECT[1] + 7),
		Vector2i(EXIT_RECT[0] - 4, EXIT_RECT[1] - 4))
	_exit_art = ImageTexture.create_from_image(img)
	return _exit_art


func _process(delta: float) -> void:
	if not server_wait or countdown_ms < 0.0:
		return
	countdown_ms = maxf(countdown_ms - delta * 1000.0, 0.0)
	var s := ceili(countdown_ms / 1000.0)
	if s != _shown_s:
		_shown_s = s
		_over.queue_redraw()


## The line under the rows while a dedicated server's tally is up.
func wait_line() -> String:
	if countdown_ms < 0.0:
		return NetRules.text("next_match_wait", "Waiting for the next match...")
	var s := ceili(countdown_ms / 1000.0)
	if s <= 0:
		return NetRules.text("next_match_now", "The next match is starting...")
	if s == 1:
		return NetRules.text("next_match_1", "Next match in 1 second")
	return NetRules.text("next_match_in", "Next match in %d seconds") % s


func is_open() -> bool:
	return screen != null and screen.is_open


func finish() -> void:
	if not is_open():
		return
	screen.close()
	closed.emit()


func _centred(f: RefCounted, at: Vector2, text: String) -> void:
	if f != null:
		f.draw(_over, Vector2(roundf(at.x - f.measure(text) / 2.0), at.y), text)


func _draw_over() -> void:
	var f1: RefCounted = BsFont.load_font(1)
	var f4: RefCounted = BsFont.load_font(4)
	_centred(f1, HEAD_AT, headline)
	_centred(f4, SCORE_AT, NetRules.text("score", "Score"))
	_centred(f4, KILLS_AT, NetRules.text("monster_kills" if type == NetRules.Type.COOP else "player_kills", "Kills"))
	var y := float(ROW_Y)
	for r: Dictionary in rows:
		var fn: RefCounted = BsFont.load_font(2 if int(r["team"]) == 1 else 5)
		if fn != null:
			fn.draw(_over, Vector2(NAME_X, y), str(r["name"]))
		_centred(f1, Vector2(320, y), "%d" % int(r["score"]))
		_centred(f1, Vector2(480, y), "%d" % int(r["kills"]))
		y += float(fn.height if fn != null else 16) + 8.0
	if server_wait:
		_centred(f4, Vector2(320, 440), wait_line())

