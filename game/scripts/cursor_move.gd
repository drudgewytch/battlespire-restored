extends RefCounted
## The cursor-based interface (manual pg 34: CONTROLS' MOVEMENT CURSOR). (GAME.EXE; "code" = read from the
## disassembly):
## - The view above the Command Bar is cut into a 3 x 3 grid once a frame (0x41AA7, from 0x3FE0E): h = 479 in the
##   Full Screen View, else the bar's top (PANEL.BSI y 380); rows y < h x 35/100, y < h - h x 25/100, the rest;
##   below h = 100 (the pointer is over the bar). Columns are fixed pixels, x <= 250, <= 390, the rest. SCREEN SIZE's
##   view rect isn't used (code).
## - frame = row x 3 + column is the DIREC frame drawn, its top-left at the pointer (hot spot 0,0; 0x124E9-0x1251D):
##   0 forward + turn left, 1 forward, 2 forward + turn right, 3 turn left, 4 X, 5 turn right, 6 slide left, 7 back,
##   8 slide right (DIREC0-8.BSI, loaded at 0x41A41).
## - Movement only while the LEFT mouse button is held (0x41C32 tests the raw button, not the SELECT binding);
##   hovering only changes the arrow. Region 4 (the X) and the bar do nothing; SELECT newly pressed in region 4 uses
##   what is under the pointer (0x410AF, the same pick as the "+" cursor, 0x4CDDB).
## - Turning: +-(turn rate) x 4 x frac per second, frac = (250 - x) / 250 or (x - 390) / 250 (linear to the edge):
##   at most 2/3 of the turn keys' rate x 6 (code).
## - No mouselook in this mode (0x3F37D skips 0x3F3FA-0x3F45D); the look keys still pitch; the swing drag, jump and
##   special moves are unchanged; holding CURSOR (Enter) shows the "+" and stops the keys but not this movement.
## Port simplification (labelled): the original's cursor speeds (forward Spd + 200, back and slides Spd + 100
## units/s) differ a little from its keys'; the port walks every direction at its one walk speed (the
## call), so the cursor moves as the matching keys do. Window coordinates map to the 640-wide screen by x x 640 / W,
## and h = the window height above the Command Bar (100 layout px x the HUD scale), the whole window in the Full
## Screen View.

const OVER_BAR := 100
const LEFT_MAX := 250.0
const RIGHT_MIN := 390.0
const TURN_SHARE := 4.0 / 6.0   # code: the cursor turns at rate x 4 x frac, the keys at rate x 6
const HOT_SPOT := Vector2.ZERO


## The DIREC frame (0-8) for a window point, or OVER_BAR. win = the window size, bar_h = the Command Bar's height in
## window pixels (0 in the Full Screen View).
static func region(p: Vector2, win: Vector2, bar_h: float) -> int:
	var h := win.y - bar_h
	if p.y > h:
		return OVER_BAR
	var row := 0 if p.y < h * 35.0 / 100.0 else (1 if p.y < h - h * 25.0 / 100.0 else 2)
	var x := x640(p, win)
	var col := 0 if x <= LEFT_MAX else (1 if x <= RIGHT_MIN else 2)
	return row * 3 + col


static func x640(p: Vector2, win: Vector2) -> float:
	return p.x * 640.0 / maxf(win.x, 1.0)


## The turn share for a point (+ = left, the turn intent's sign), 0 in the centre column.
static func turn_frac(x: float) -> float:
	if x <= LEFT_MAX:
		return clampf((LEFT_MAX - x) / LEFT_MAX, 0.0, 1.0)
	if x > RIGHT_MIN:
		return -clampf((x - RIGHT_MIN) / LEFT_MAX, 0.0, 1.0)
	return 0.0


## The intents a held left button gives in a region: move (x right, y forward, as the keys' Vector2) and turn
## (in turn-key units, + left, before the turn rate).
static func intent(r: int, x: float) -> Dictionary:
	var move := Vector2.ZERO
	var turn := 0.0
	match r:
		0, 2:
			move = Vector2(0, 1)
			turn = turn_frac(x) * TURN_SHARE
		1:
			move = Vector2(0, 1)
		3, 5:
			turn = turn_frac(x) * TURN_SHARE
		6:
			move = Vector2(-1, 0)
		7:
			move = Vector2(0, -1)
		8:
			move = Vector2(1, 0)
	return {"move": move, "turn": turn}


static var _arrows: Array = []


## DIREC0-8 from the install's own art (extract/png), null when missing.
static func arrow(frame: int) -> Texture2D:
	if _arrows.is_empty():
		for i in 9:
			var path := Data.textures_dir().path_join("GAMEDATA/BSI/DIREC%d.png" % i)
			_arrows.append(Data.load_png(path) if FileAccess.file_exists(path) else null)
	return _arrows[frame] if frame >= 0 and frame < _arrows.size() else null
