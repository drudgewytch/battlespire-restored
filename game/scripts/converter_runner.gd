extends RefCounted
## Where the Python is:
##   - a release: <exe dir>/converter/python/python.exe (Windows), its ._pth naming ../app (the bsre package), or
##     .../bin/python3 (Linux; in a macOS app under Contents/Resources)
##   - developers and tests: BSRE_PYTHON (an executable), BSRE_PYTHON_ARGS (arguments before Python's own, a JSON
##     array or words split at spaces) and
##     BSRE_TOOLS (the folder holding bsre; default the source tree's ../tools). The static `override` does the same
##     from code. The module path goes in through a small -c bootstrap, because -I ignores PYTHONPATH.
##
## poll() each frame: the parsed lines since the last poll; `progress` for step lines, `finished` once, with the
## result line (or an error made here when the child ends without one).

signal progress(step: int, of: int, label: String, done: float)
signal finished(result: Dictionary)

## {"python": path, "args": [...], "tools": dir}: set by tests and developer runs; {} = environment, then the bundle.
static var override: Dictionary = {}

const MacApp := preload("res://scripts/mac_app.gd")
const BOOT := "import sys,runpy;t=sys.argv.pop(1);m=sys.argv.pop(1);sys.path.insert(0,t);sys.argv[0]=m;runpy.run_module(m,run_name='__main__',alter_sys=True)"

var pid := -1
var running := false
var exit_code := -1
var result: Dictionary = {}       # the last result line (or the error made when there was none)
var stderr_text := ""             # what the child wrote to stderr (kept short)
var _io: FileAccess = null
var _err: FileAccess = null
var _buf := ""


## The bundled Python for this platform, "" when the package has none. On Windows the game runs pythonw.exe: python.exe
## is a console program (PE subsystem 3), and started from the windowed game it could open a console window;
## pythonw.exe (subsystem 2) opens none, and its stdout / stderr pipes work the same (checked with `version` from a
## headless run). `console` asks for python.exe (TrenchBroom's compile profile shows its output).
static func bundled_python(console := false) -> String:
	var base := MacApp.resources_dir().path_join("converter").path_join("python")
	if OS.get_name() != "Windows":
		var lp := base.path_join("bin").path_join("python3")
		return lp if FileAccess.file_exists(lp) else ""
	for exe: String in (["python.exe"] if console else ["pythonw.exe", "python.exe"]):
		if FileAccess.file_exists(base.path_join(exe)):
			return base.path_join(exe)
	return ""


## The developer override in force: the static `override`, else BSRE_PYTHON / BSRE_PYTHON_ARGS / BSRE_TOOLS.
static func dev_override() -> Dictionary:
	if not override.is_empty():
		return override
	var py := OS.get_environment("BSRE_PYTHON")
	if py == "":
		return {}
	var raw := OS.get_environment("BSRE_PYTHON_ARGS").strip_edges()
	var args: Array = []
	if raw.begins_with("["):
		var j: Variant = JSON.parse_string(raw)
		args = j if j is Array else []
	elif raw != "":
		args = Array(raw.split(" ", false))
	var tools := OS.get_environment("BSRE_TOOLS")
	if tools == "":
		tools = ProjectSettings.globalize_path("res://").path_join("../tools").simplify_path()
	return {"python": py, "args": args, "tools": tools}


## The command that runs `module` (bsre.release, bsre.modkit): [program, arguments...]; [] when there is no Python.
static func command_for(module: String) -> Array:
	var o := dev_override()
	if not o.is_empty():
		return [str(o["python"])] + Array(o.get("args", [])) + ["-I", "-c", BOOT, str(o.get("tools", "")), module]
	var py := bundled_python()
	if py == "":
		return []
	if OS.get_name() == "Windows":
		return [py, "-I", "-m", module]   # the embedded Python's ._pth puts ../app on the path
	# python-build-standalone reads no ._pth: the app folder goes in through the bootstrap
	# -B: no .pyc files written into the game's folder (in a macOS app they would break its signature)
	return [py, "-I", "-B", "-c", BOOT, MacApp.resources_dir().path_join("converter").path_join("app"), module]


## The converter's command ([] when missing): the plan's interface.
static func sidecar_command() -> Array:
	return command_for("bsre.release")


## The Python a TrenchBroom compile profile should call: the bundled one, else the developer's.
static func python_path() -> String:
	var o := dev_override()
	return str(o["python"]) if not o.is_empty() else bundled_python(true)


## Starts `module` with `args`; false when there is no Python or the start failed (result says why).
func start(args: PackedStringArray, module := "bsre.release") -> bool:
	var cmd := command_for(module)
	if cmd.is_empty():
		result = {"result": "error", "code": "no_converter", "message": no_converter_message()}
		return false
	return start_command(cmd + Array(args))


## Starts any command (tests use a fake converter).
func start_command(cmd: Array) -> bool:
	cancel()
	_buf = ""
	result = {}
	exit_code = -1
	stderr_text = ""
	var args := PackedStringArray()
	for a: Variant in cmd.slice(1):
		args.append(str(a))
	var r: Dictionary = OS.execute_with_pipe(str(cmd[0]), args, false)
	if r.is_empty() or int(r.get("pid", -1)) <= 0:
		result = {"result": "error", "code": "no_converter", "message": "The converter could not be started (%s)." % str(cmd[0])}
		return false
	_io = r["stdio"]
	_err = r.get("stderr")
	pid = int(r["pid"])
	running = true
	return true


static func no_converter_message() -> String:
	var where := MacApp.resources_dir().path_join("converter")
	return ("The converter is missing or blocked: %s. Unpack the whole download again, or allow that folder in your "
		+ "antivirus. Developers: python -m bsre.refresh, then start the game with --data=.") % where


## The parsed lines since the last poll. Emits progress for step lines and finished once, at the end.
func poll() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not running:
		return out
	_drain_stderr()
	var chunk := _read(_io)
	if chunk != "":
		out.append_array(feed(chunk))
	if not OS.is_process_running(pid):
		_drain_stderr()
		var rest := _read(_io)   # what it wrote just before it ended
		if rest != "":
			out.append_array(feed(rest))
		if _buf.strip_edges() != "":
			out.append_array(feed("\n"))
		exit_code = OS.get_process_exit_code(pid)
		running = false
		_close()
	for d: Dictionary in out:
		if d.has("result"):
			result = d
		elif d.has("step"):
			progress.emit(int(d["step"]), int(d.get("of", 0)), str(d.get("label", "")), float(d.get("done", 0.0)))
	if not running:
		if result.is_empty():
			var why := stderr_text.strip_edges().get_slice("\n", stderr_text.strip_edges().get_slice_count("\n") - 1)
			result = {"result": "error" if exit_code != 0 else "ok", "code": "internal" if exit_code != 0 else "",
				"message": ("The converter stopped (exit code %d)%s." % [exit_code, (": " + why) if why != "" else ""])
					if exit_code != 0 else ""}
		finished.emit(result)
	return out


## The parser: complete lines of `text` (with what was left from before) as dictionaries. A JSON array (detect)
## becomes {"installs": [...]}; anything that is not JSON becomes an error line.
func feed(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_buf += text
	var lines := _buf.split("\n")
	_buf = lines[lines.size() - 1]
	for k in lines.size() - 1:
		var line := lines[k].strip_edges()
		if line == "":
			continue
		var j: Variant = JSON.parse_string(line)
		if j is Dictionary:
			out.append(j)
		elif j is Array:
			out.append({"installs": j})
		else:
			out.append({"result": "error", "code": "internal", "message": "bad line: " + line.left(200)})
	return out


## Stops the child by its own PID (never by image name). Its staging folder is left; the next run clears it.
func cancel() -> void:
	if running and pid > 0:
		OS.kill(pid)
	running = false
	_close()


func _read(f: FileAccess) -> String:
	if f == null:
		return ""
	var acc := PackedByteArray()
	while true:
		var b := f.get_buffer(65536)
		if b.is_empty():
			break
		acc.append_array(b)
	return acc.get_string_from_utf8()


func _drain_stderr() -> void:
	var t := _read(_err)
	if t != "":
		stderr_text = (stderr_text + t).right(4000)


func _close() -> void:
	_io = null
	_err = null
