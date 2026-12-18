extends CanvasLayer
## The SYNCHRONIZING NETWORK picture. Made with the other network nodes when a network level opens
## its room. The original freezes its frame and draws synch00 (256 x 256 at 192, 112) from the second attempt of a
## critical send that is not yet acked (~1 s, callback 9, 0x63FB5) and while a client waits for a host grant (PickItem
## 0x67812, Enter 0x68114, CaptureFlag 0x68D3E, Summon 0x69172). The port never freezes: the picture shows while a
## request has waited over 1 s or, in a running level, a peer has been silent over 1 s (the port's stand-in for the
## unacked critical send: every peer streams 20 snapshots a second, so a second of silence means the link stalled).
## Modern: small, in the top-right corner of the view; SYNCH PICTURE original: centred, full size.

const MenuScreen := preload("res://scripts/menu_screen.gd")
const Hud := preload("res://scripts/hud.gd")
const Settings := preload("res://scripts/settings.gd")

const SHOW_AFTER_MS := 1000.0
const LAYOUT := Vector2(640, 480)
const CORNER_SCALE := 0.375                 # 256 -> 96 px of the 640 x 480 frame
const CORNER_AT := Vector2(534, 80)         # right edge (10 px margin), under the flag icon's place (566, 10)

var level: Node = null
var net: Node = null
var shown := false
var centred := false
var _root := Node2D.new()


func setup(lv: Node, session: Node) -> void:
	level = lv
	net = session
	name = "net_synch"
	layer = 6
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_root.draw.connect(_draw)
	add_child(_root)
	visible = false
	lv.set("net_synch", self)


## The longest a request of this machine has waited, or a peer has been silent, in ms (0 = nothing waits).
func waiting_ms() -> float:
	if net == null or not net.active() or not net.level_live:
		return 0.0
	var w := 0.0
	var ns: Node = level.get("net_shared")
	if ns != null:
		w = maxf(w, float(ns.longest_wait_ms()))
	var fl: Node = level.get("net_flags")
	if fl != null and int(fl.pending) >= 0:
		w = maxf(w, float(fl.pending_ms))
	return maxf(w, float(net.silent_ms()))


func _process(_delta: float) -> void:
	var want_show := waiting_ms() > SHOW_AFTER_MS
	var mode := Settings.original_synch()
	if want_show != shown or mode != centred:
		shown = want_show
		centred = mode
		visible = want_show
		_root.queue_redraw()
	if shown:
		var vp := get_viewport().get_visible_rect().size
		var k := float(Hud.scale_for(vp))
		_root.scale = Vector2(k, k)
		_root.position = Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), vp.y - LAYOUT.y * k)


## Where the picture goes in the 640 x 480 frame: [position, scale].
func placement() -> Array:
	if centred:
		return [MenuScreen.offset_of("SYNCH00"), 1.0]   # (192, 112), as the original
	return [CORNER_AT, CORNER_SCALE]


func _draw() -> void:
	var tex := MenuScreen.texture("SYNCH00", 0)
	if tex == null:
		return
	var pl := placement()
	_root.draw_texture_rect(tex, Rect2(pl[0], tex.get_size() * float(pl[1])), false)
