extends Node
## Frame-rate log (the frame rate dropped with bots). While a level is loaded, one line every PERIOD_S to the game's
## log (user://logs): frames a second, the slowest frames, and where a frame's time went. Nothing is drawn; the log is
## how a slow match on the player's own machine is measured. Ctrl+F (overlays don't attach to the game): an fps counter
## in the top-right corner, frames a second and the slowest frame of the last quarter second; under it the average
## since it was turned on. Off at start; anywhere in the game.

const PERIOD_S := 5.0
var _frames: Array[float] = []
var _t := 0.0
var _measuring := false
var counter: Label = null
var _c_frames := 0
var _c_t := 0.0
var _c_worst := 0.0
var _avg_frames := 0
var _avg_t := 0.0
# Any frame over SPIKE_MS gets its own SPIKE line with what changed in it, to tell shader compiles, loads mid-match
# and one-off logic apart.
const SPIKE_MS := 15.0
## ... but a frame is slow only against the PC's own usual one: on a 60 Hz screen every frame takes 16.7 ms, and a line for
## each filled the log with some 70 MB an hour. And no more than SPIKES_MAX lines a period; FRAMES counts the rest.
const SPIKE_OVER := 1.75
const SPIKES_MAX := 5
var _usual_ms := 0.0      # the last period's middle frame
var _spikes := 0          # slow frames this period
## The SPIKE and FRAMES lines go to the log only when this is on (a normal game: on; a dedicated server: its config's
## perf_log, off by default, so they don't flood the server's log).
static var log_lines := true
var _last_phys := -1
var _last_nodes := 0
var _last_res := 0
var _last_pipes := [0, 0, 0, 0, 0]
const PIPES := [Performance.PIPELINE_COMPILATIONS_CANVAS, Performance.PIPELINE_COMPILATIONS_MESH,
	Performance.PIPELINE_COMPILATIONS_SURFACE, Performance.PIPELINE_COMPILATIONS_DRAW, Performance.PIPELINE_COMPILATIONS_SPECIALIZATION]
static var compiles_total := 0   # pipelines compiled while a level was up (the warm-up's measure)
static var _notes: Array[String] = []
# a frame's timeline (usec): where a spike's time went, including what the engine monitors don't count
var _tl := {}       # the frame being built
var _tl_prev := {}  # the last finished frame (start of process -> after its draw)


class _Tail extends Node:
	var frame_log: Node
	func _process(_d: float) -> void:
		frame_log._tl["proc_end"] = Time.get_ticks_usec()
	func _physics_process(_d: float) -> void:
		frame_log._tl["phys_end"] = Time.get_ticks_usec()
		frame_log._tl["phys_n"] = int(frame_log._tl.get("phys_n", 0)) + 1


func _ready() -> void:
	process_priority = -100000
	process_physics_priority = -100000
	var t := _Tail.new()
	t.frame_log = self
	t.process_priority = 100000
	t.process_physics_priority = 100000
	t.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(t)
	RenderingServer.frame_pre_draw.connect(func() -> void: _tl["draw_start"] = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(_after_draw)


## A frame ends after its draw: the next record starts there (its physics steps, then its process, then its draw).
func _after_draw() -> void:
	var now := Time.get_ticks_usec()
	_tl["draw_end"] = now
	_tl_prev = _tl
	_tl = {"start": now}


func _physics_process(_d: float) -> void:
	if not _tl.has("phys_start"):
		_tl["phys_start"] = Time.get_ticks_usec()


## Where the time since the last process start went (ms): that frame's process, its wait for the draw, its draw,
## then this frame's wait, physics steps and the way to this process start.
func _timeline_text(now: int) -> String:
	var p := _tl_prev
	var c := _tl
	var f := func(d: Dictionary, a: String, b: String) -> String:
		return "%.1f" % ((int(d[b]) - int(d[a])) / 1000.0) if d.has(a) and d.has(b) else "-"
	var to_proc := "%.1f" % ((now - int(c.get("phys_end", c.get("start", now)))) / 1000.0)
	var wall := "%.1f" % ((now - int(p.get("proc_start", now))) / 1000.0)
	var head := "earlier: idle %s physics x%d %s to process %s | " % [f.call(p, "start", "phys_start") if p.has("phys_start") else "-",
		int(p.get("phys_n", 0)), f.call(p, "phys_start", "phys_end"), f.call(p, "phys_end", "proc_start") if p.has("phys_end") else f.call(p, "start", "proc_start")]
	return head + "wall " + wall + " timeline process %s > to draw %s > draw %s > idle %s > physics x%d %s > to process %s" % [
		f.call(p, "proc_start", "proc_end"), f.call(p, "proc_end", "draw_start"), f.call(p, "draw_start", "draw_end"),
		f.call(c, "start", "phys_start") if c.has("phys_start") else "-", int(c.get("phys_n", 0)),
		f.call(c, "phys_start", "phys_end"), to_proc]


static func is_spike(ms: float, usual_ms: float) -> bool:
	return ms >= maxf(SPIKE_MS, usual_ms * SPIKE_OVER)


## Whether a slow frame still gets its line this period.
func _spike_line(ms: float) -> bool:
	if not is_spike(ms, _usual_ms):
		return false
	_spikes += 1
	return _spikes <= SPIKES_MAX


## Game code may tag a frame with what it did (a level event, a spawn); a SPIKE line lists the tags since the last frame.
static func note(tag: String) -> void:
	if _notes.size() < 16:
		_notes.append(tag)


func _spike_check(delta: float, timeline := "") -> void:
	var phys := Engine.get_physics_frames()
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var res := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var pipes := []
	var new_pipes := 0
	for k in PIPES.size():
		var v := int(Performance.get_monitor(PIPES[k]))
		pipes.append(v - int(_last_pipes[k]))
		_last_pipes[k] = v
	if _last_phys >= 0:
		for k in [2, 3]:   # surface and draw pipelines: compiled on the spot (specializations build in the background)
			new_pipes += int(pipes[k])
		compiles_total += new_pipes
	if log_lines and _last_phys >= 0 and _spike_line(delta * 1000.0):
		var rid := get_viewport().get_viewport_rid()
		print("SPIKE %.1f ms | physics steps %d (%.1f ms) process %.1f ms | render cpu %.1f gpu %.1f | new pipelines canvas %d mesh %d surface %d draw %d special %d | nodes %+d resources %+d | %s | %s" % [
			delta * 1000.0, phys - _last_phys, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			RenderingServer.viewport_get_measured_render_time_cpu(rid), RenderingServer.viewport_get_measured_render_time_gpu(rid),
			pipes[0], pipes[1], pipes[2], pipes[3], pipes[4], nodes - _last_nodes, res - _last_res, timeline, ", ".join(_notes)])
	_last_phys = phys
	_last_nodes = nodes
	_last_res = res
	_notes.clear()


func _input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k != null and k.pressed and not k.echo and k.ctrl_pressed and not k.shift_pressed and not k.alt_pressed \
			and k.keycode == KEY_F:
		toggle_counter()


func toggle_counter() -> void:
	if counter == null:
		var layer := CanvasLayer.new()
		layer.layer = 120
		add_child(layer)
		counter = Label.new()
		counter.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
		counter.offset_left = -260.0
		counter.offset_right = -8.0
		counter.offset_top = 6.0
		counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		counter.add_theme_font_size_override("font_size", 18)
		counter.add_theme_color_override("font_outline_color", Color.BLACK)
		counter.add_theme_constant_override("outline_size", 5)
		counter.mouse_filter = Control.MOUSE_FILTER_IGNORE
		counter.visible = false
		layer.add_child(counter)
	counter.visible = not counter.visible
	counter.text = "fps"
	_c_frames = 0
	_c_t = 0.0
	_c_worst = 0.0
	_avg_frames = 0
	_avg_t = 0.0


func _count(delta: float) -> void:
	_c_frames += 1
	_c_t += delta
	_c_worst = maxf(_c_worst, delta)
	_avg_frames += 1
	_avg_t += delta
	if _c_t >= 0.25:
		counter.text = "%d fps   worst %.1f ms\navg %d fps" % [roundi(_c_frames / _c_t), _c_worst * 1000.0, roundi(_avg_frames / _avg_t)]
		_c_frames = 0
		_c_t = 0.0
		_c_worst = 0.0


func _process(delta: float) -> void:
	var now := Time.get_ticks_usec()
	var timeline := _timeline_text(now) if delta * 1000.0 >= SPIKE_MS else ""
	_tl["proc_start"] = now
	if counter != null and counter.visible:
		_count(delta)
	var lighting := get_tree().get_first_node_in_group("level_lighting")
	if lighting == null or get_tree().paused:
		_frames.clear()
		_t = 0.0
		_last_phys = -1
		return
	if not _measuring:
		_measuring = true
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_spike_check(delta, timeline)
	_frames.append(delta * 1000.0)
	_t += delta
	if _t < PERIOD_S:
		return
	if not log_lines:
		_frames.clear()
		_t = 0.0
		return
	var s := _frames.duplicate()
	s.sort()
	var n := s.size()
	_usual_ms = s[n / 2]
	var slow := _spikes
	_spikes = 0
	var rid := get_viewport().get_viewport_rid()
	var actors := get_tree().get_nodes_in_group("actors").size()
	print("FRAMES fps %d | frame ms p50 %.1f p99 %.1f max %.1f | physics %.1f process %.1f | render cpu %.1f gpu %.1f | draws %d objects %d | actors %d lighting %s | bodies %d pairs %d islands %d | pipelines compiled %d | slow frames %d" % [
		roundi(n / _t), s[n / 2], s[mini(int(n * 0.99), n - 1)], s[n - 1],
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		RenderingServer.viewport_get_measured_render_time_cpu(rid), RenderingServer.viewport_get_measured_render_time_gpu(rid),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		actors, str(lighting.get("mode")), int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)), int(Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)), compiles_total, slow])
	_frames.clear()
	_t = 0.0
