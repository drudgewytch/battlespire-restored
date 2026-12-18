extends CanvasLayer
## It fills the whole SCREEN SIZE view rect (level_viewer.view_rect, 0x3EC12), the sides of the Command Bar included
## (it used to stop at the bar's top edge), on a canvas layer under the view frame and the fist (4), the HUD (5) and
## the messages (6), so the bar itself stays clear. The original shows only SNEK00 on the HUD (0x12E47, hud.gd), which
## stays. Settings.original_sneak_view() (original mode) turns the vignette off. Black, with no hue (not to be taken
## for the hit flash, poison or water). It follows the meter both ways, so it creeps in faint, grows darker and tighter
## toward an empty meter and fades back out over the refill; never a jump (SPRINT_RATE caps how fast it moves). Unlike
## the sneak vignette (a fixed, light ellipse darkest in the corners) it is a frame that hugs all four sides of the
## view (a squarish ramp, EXHAUST_SHAPE) and its clear middle shrinks with the meter. Sneaking with a low meter shows
## both: the frame lies over the vignette, darker still. Earlier versions greyed only the outer rim from 30%, starting
## from nothing, and vanished the moment the meter ran dry (the sprint stops there): in play it showed for about a
## second, too faintly to see.

const Settings := preload("res://scripts/settings.gd")
const LAYER := 3
const EDGE_ALPHA := 0.45   # assumed ("subtle"): the darkest, in the corners; the middle stays clear
const HIDDEN_ALPHA := 0.65 # the corners while cloaked (the rect's modulate scales the ramp up)
## The radial fill's radius in texture units: the edge midpoints sit at 0.8 of it, the corners past it.
const RADIUS := 0.5 / 0.8

var level: Node = null          # level_viewer.gd (view_rect)
var hud: CanvasLayer = null     # hud.gd (panel_rect; hidden with it)
var player: Node = null
var gradient := Gradient.new()
var _rect := TextureRect.new()
const SPRINT_FROM := 0.6        # the meter under which the darkness creeps in
const SPRINT_CURVE := 1.15      # strength = ((SPRINT_FROM - meter) / SPRINT_FROM) ^ this: faint first, darker toward empty
const SPRINT_RATE := 2.0        # strength per second at most, either way
const EXHAUST_SHAPE := 3.0      # the ramp's norm: 2 an ellipse (as the sneak vignette), higher hugs the view's sides
const EXHAUST_FAR := 0.85       # the ramp's inner edge at no strength (the view's half-size = 1: only the corners)...
const EXHAUST_NEAR := 0.1       # ...and at full strength (well into the view)
const EXHAUST_SOFT := 0.7       # the ramp's width from clear to its darkest
const EXHAUST_DARK := 0.95      # the darkest it gets, at full strength
const EXHAUST_SHADER := """
shader_type canvas_item;
uniform float strength = 0.0;
uniform float shape = 3.0;
uniform float far = 0.85;
uniform float near = 0.1;
uniform float soft = 0.7;
uniform float dark = 0.95;
void fragment() {
	vec2 d = abs(UV - vec2(0.5)) * 2.0;
	float r = pow(pow(d.x, shape) + pow(d.y, shape), 1.0 / shape);
	float inner = mix(far, near, strength);
	COLOR = vec4(0.0, 0.0, 0.0, smoothstep(inner, inner + soft, r) * dark * min(strength * 3.0, 1.0));
}
"""
var sprint_alpha := 0.0         # the exhaustion's strength now, 0-1
var _sprint_rect := ColorRect.new()


func _init() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	gradient = _ramp(_rect, Color(0, 0, 0), EDGE_ALPHA)
	var sh := Shader.new()
	sh.code = EXHAUST_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("shape", EXHAUST_SHAPE)
	mat.set_shader_parameter("far", EXHAUST_FAR)
	mat.set_shader_parameter("near", EXHAUST_NEAR)
	mat.set_shader_parameter("soft", EXHAUST_SOFT)
	mat.set_shader_parameter("dark", EXHAUST_DARK)
	_sprint_rect.material = mat
	_sprint_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sprint_rect.visible = false
	add_child(_sprint_rect)


## The vignette's radial ramp in `col` (clear in the middle, `edge` alpha in the corners) on `r`, added as a child.
func _ramp(r: TextureRect, col: Color, edge: float) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 0.75, 1.0])
	g.colors = PackedColorArray([Color(col, 0), Color(col, 0), Color(col, edge / 3.0), Color(col, edge)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.5) + Vector2.ONE * RADIUS / sqrt(2.0)
	tex.width = 256
	tex.height = 256
	r.texture = tex
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE   # an ellipse over the view's own shape
	r.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.visible = false
	add_child(r)
	return g


## The exhaustion's target strength for the player's meter now: 0 at SPRINT_FROM and over, 1 at empty.
func sprint_target() -> float:
	if player == null or player.get("dead") == true or player.get("stamina") == null:
		return 0.0
	var m := float(player.get("stamina"))
	return pow(clampf((SPRINT_FROM - m) / SPRINT_FROM, 0.0, 1.0), SPRINT_CURVE)


## The middle of the view's left edge, for edge_dark (tests).
const EDGE_UV := Vector2(0.06, 0.5)


## The darkness (alpha) EXHAUST_SHADER lays at `uv` at `strength`. Kept in step with the shader's fragment().
static func edge_dark(strength: float, uv := EDGE_UV) -> float:
	var d := ((uv - Vector2(0.5, 0.5)) * 2.0).abs()
	var r := pow(pow(d.x, EXHAUST_SHAPE) + pow(d.y, EXHAUST_SHAPE), 1.0 / EXHAUST_SHAPE)
	var inner := lerpf(EXHAUST_FAR, EXHAUST_NEAR, strength)
	return smoothstep(inner, inner + EXHAUST_SOFT, r) * EXHAUST_DARK * minf(strength * 3.0, 1.0)


func sprint_shown() -> bool:
	return _sprint_rect.visible and sprint_alpha > 0.0


## The corners' darkness now (tests): EDGE_ALPHA sneaking, HIDDEN_ALPHA cloaked.
func corner_alpha() -> float:
	return EDGE_ALPHA * _rect.modulate.a


func shown() -> bool:
	return _rect.visible and _rect.size.x > 0.0 and _rect.size.y > 0.0


## The vignette's window rect (tests).
func rect() -> Rect2:
	return Rect2(_rect.position, _rect.size)


func _process(delta: float) -> void:
	var target := sprint_target()
	sprint_alpha = move_toward(sprint_alpha, target, SPRINT_RATE * delta)
	var cloaked: bool = player != null and int(player.stats.get("cloak", 0)) != 0
	var on: bool = player != null and (bool(player.stats.get("sneak", false)) or cloaked) and not Settings.original_sneak_view()
	_rect.modulate.a = HIDDEN_ALPHA / EDGE_ALPHA if cloaked else 1.0   # alpha over 1 scales the whole ramp up
	if on and hud != null:
		on = hud.visible
	if on:
		_place()
	_rect.visible = on
	var tired: bool = sprint_alpha > 0.001 and (hud == null or hud.visible)
	if tired:
		_place_rect(_sprint_rect)
		(_sprint_rect.material as ShaderMaterial).set_shader_parameter("strength", sprint_alpha)
	_sprint_rect.visible = tired


func _place() -> void:
	_place_rect(_rect)


func _place_rect(t: Control) -> void:
	var win := get_viewport().get_visible_rect().size
	var r: Rect2 = level.view_rect(win) if level != null else Rect2(Vector2.ZERO, win)
	t.position = r.position
	t.size = r.size
