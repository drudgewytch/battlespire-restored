extends Node2D
## The manual says "the compass indicates the direction of anything currently being magically detected; an information
## bar below the compass tells you what is being detected". GAME.EXE has neither (detect_overlay.gd: Detect Enemy only
## draws names). While a Detect spell runs, a small pointer on the compass rim points toward the nearest detected thing
## and a short bar under the compass names what is being detected. The pointer turns with the
## player: up = straight ahead, down = behind. The names over heads (detect_overlay.gd) stay as they are. Drawn in code in the compass's own colours (COMP00/COMP01: its red, gold and
## black) and the game's 9 px font 8; no new art. What each spell detects (what it already reveals in the port):
## - Detect Enemy: every living actor but the player within the level's activation radius (the names' set,
##   detect_overlay.gd).
## - Detect Invisibility: a living actor that is invisible or cloaked (monster.gd draws those only with it).
## - Detect Spell: a Delayed Damage trap not of the player's own (spell_projectile.gd draws those only with it).
## The HUD (hud.gd) puts one under the panel's COMP00 and one under the Full Screen View's COMP01; there the globe
## sits at the bottom edge, so the bar goes above it (no room below).

const Spells := preload("res://scripts/spells.gd")
const Settings := preload("res://scripts/settings.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const DetectOverlay := preload("res://scripts/detect_overlay.gd")

const FONT := 8                                  # the game's 9 px yellow font
const RED := Color8(164, 32, 32)                 # the compass's own red (COMP00's eye)
const BLACK := Color8(8, 8, 8)
const GOLD := Color8(180, 139, 65)               # the compass ring
const GOLD_LIGHT := Color8(230, 180, 139)
const BAR_FILL := Color8(41, 24, 0)              # font 10's dark brown
const BAR_H := 13.0
const PAD := 4.0
## [flag, the bar's word]
const KINDS := [[Spells.F_DETECT_ENEMY, "Enemies"], [Spells.F_DETECT_INVISIBILITY, "Invisible"],
	[Spells.F_DETECT_SPELL, "Magic"]]

var player: Node = null
var centre := Vector2.ZERO      # the globe's centre in the parent's layout
var radius := 30.0              # the pointer's tip, from the centre
var bar_top := 0.0              # the bar's top edge (layout y)
var bar_limit := 640.0          # the layout's right edge the bar keeps inside
## Read by tests: what was drawn last frame.
var shown_text := ""
var shown_angle := NAN          # the pointer's angle (radians, 0 = up = straight ahead, + = to the right); NAN without a pointer
var shown_target: Node = null


func _process(_delta: float) -> void:
	refresh()
	queue_redraw()


## What the pointer and the bar show now (shown_text, shown_angle, shown_target).
func refresh() -> void:
	shown_text = ""
	shown_angle = NAN
	shown_target = null
	var flags := _flags()
	shown_text = bar_text(flags)
	if shown_text == "" or not (player is Node3D):
		return
	var t := nearest(player, flags)
	if t != null:
		shown_angle = wrapf(bearing((player as Node3D).global_position, t.global_position) + float(player.get("yaw")), -PI, PI)
		shown_target = t


## The bar's text for these effect flags ("" without a Detect spell).
static func bar_text(flags: int) -> String:
	var words: Array[String] = []
	for k: Array in KINDS:
		if flags & int(k[0]):
			words.append(str(k[1]))
	return "" if words.is_empty() else "Detecting: " + ", ".join(words)


static func _alive(a: Node) -> bool:
	return a is Node3D and a.get("dead") != true and (a as Node3D).is_inside_tree()


## The detected things for these flags around `p`.
static func targets(p: Node, flags: int) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if p == null or not p.is_inside_tree():
		return out
	if flags & (Spells.F_DETECT_ENEMY | Spells.F_DETECT_INVISIBILITY):
		for a: Node in p.get_tree().get_nodes_in_group("actors"):
			if a == p or not _alive(a):
				continue
			if flags & Spells.F_DETECT_ENEMY and (a as Node3D).visible and DetectOverlay.in_range(p, a) \
					and not DetectOverlay.hidden_player(a, flags):
				out.append(a as Node3D)
				continue
			var st: Variant = a.get("stats")
			if flags & Spells.F_DETECT_INVISIBILITY and st is Dictionary \
					and (int((st as Dictionary).get("flags", 0)) & Spells.F_INVISIBILITY or int((st as Dictionary).get("cloak", 0)) != 0):
				out.append(a as Node3D)
	if flags & Spells.F_DETECT_SPELL:
		for s: Node in p.get_tree().get_nodes_in_group("spell_projectile"):
			if s is Node3D and s.get("trap") == true and s.get("caster") != p and (s as Node3D).is_inside_tree():
				out.append(s as Node3D)
	return out


## The nearest detected thing, or null.
static func nearest(p: Node, flags: int) -> Node3D:
	var best: Node3D = null
	var bd := INF
	var at := (p as Node3D).global_position if p is Node3D and p.is_inside_tree() else Vector3.ZERO
	for t: Node3D in targets(p, flags):
		var d := at.distance_squared_to(t.global_position)
		if d < bd:
			bd = d
			best = t
	return best


## The direction of a thing at `to` seen from `from`: the heading (hud.gd heading_of) of the yaw that faces it, in
## radians, clockwise.
static func bearing(from: Vector3, to: Vector3) -> float:
	var d := to - from
	var heading := posmod(int(roundf(-atan2(-d.x, -d.z) * 2048.0 / TAU)), 2048)   # hud.gd heading_of (no preload: hud.gd loads this)
	return wrapf(float(heading) * TAU / 2048.0, -PI, PI)


func _flags() -> int:
	if player == null or not is_instance_valid(player) or Settings.original_detect_compass():
		return 0
	var st: Variant = player.get("stats")
	return int((st as Dictionary).get("flags", 0)) if st is Dictionary else 0


func _draw() -> void:
	if shown_text == "":
		return
	if not is_nan(shown_angle):
		_draw_pointer(shown_angle)
	_draw_bar(shown_text)


## A small red wedge on the rim, its tip outward along `ang`.
func _draw_pointer(ang: float) -> void:
	var out := Vector2(sin(ang), -cos(ang))
	var side := Vector2(-out.y, out.x)
	var tip := centre + out * radius
	var base := centre + out * (radius - 6.0)
	var pts := PackedVector2Array([tip, base + side * 3.5, base - side * 3.5])
	var edge := PackedVector2Array([tip + out * 1.2, base + side * 4.7 - out * 0.8, base - side * 4.7 - out * 0.8])
	draw_colored_polygon(edge, BLACK)
	draw_colored_polygon(pts, RED)
	draw_line(tip, base + side * 3.5, GOLD_LIGHT, 1.0)   # a lit edge, as the ring's highlights


func _draw_bar(text: String) -> void:
	var f: RefCounted = BsFont.load_font(FONT)
	var w := float(f.measure(text)) if f else text.length() * 5.0
	var bw := w + PAD * 2.0
	var x := clampf(centre.x - bw / 2.0, 0.0, maxf(0.0, bar_limit - bw))
	var r := Rect2(roundf(x), bar_top, roundf(bw), BAR_H)
	draw_rect(r, BLACK)
	draw_rect(r.grow(-1.0), GOLD)
	draw_rect(r.grow(-2.0), BAR_FILL)
	if f:
		f.draw(self, Vector2(r.position.x + PAD, r.position.y + 2.0), text)
	else:
		draw_string(ThemeDB.fallback_font, Vector2(r.position.x + PAD, r.position.y + 10.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 9)
