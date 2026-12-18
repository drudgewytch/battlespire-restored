extends RefCounted
## Rows of the list widget (GAME.EXE 0x16CFE) fitted to their parchment: a modern default
## (Settings.original_list_overflow() = the original). The original draws each row from the region's x0 and never clips
## (0x17036), so long rows run past the scroll's right edge and the first letters can sit left of its torn edge.
## Modern: the text starts at x0 + an inset measured from each list's art, and a row wider than the room is first
## squeezed across (down to 80%), then cut with "..." before a trailing "[X]" tag, which stays. The bitmap fonts have
## no ellipsis glyph (characters 0x21-0x7F), so the cut is three full stops.

const Settings := preload("res://scripts/settings.gd")

const MIN_SQUEEZE := 0.8
const CUT := "..."

static var record := false     # tests: keep what each draw_row drew
static var drawn: Array = []   # {text, at, sx, end_x}


static func modern() -> bool:
	return not Settings.original_list_overflow()


## How `text` fits `width` layout pixels in font `f`: {"text", "sx"} (sx = the squeeze, 1 = none).
static func fit(f: RefCounted, text: String, width: float) -> Dictionary:
	var w := float(f.measure(text))
	if w <= width:
		return {"text": text, "sx": 1.0}
	if w * MIN_SQUEEZE <= width:
		return {"text": text, "sx": width / w}
	var tag := ""
	var body := text
	var m := RegEx.create_from_string("\\s*\\[[^\\]]*\\]$").search(text)
	if m != null:
		tag = text.substr(m.get_start())
		body = text.substr(0, m.get_start())
	while body.length() > 0:
		body = body.left(-1).strip_edges(false, true)
		var t := body + CUT + tag
		var tw := float(f.measure(t))
		if tw * MIN_SQUEEZE <= width:
			return {"text": t, "sx": minf(1.0, width / tw)}
	var last := CUT + tag
	return {"text": last, "sx": clampf(width / maxf(float(f.measure(last)), 1.0), MIN_SQUEEZE, 1.0)}


## Where and how a row is drawn: modern from `left` fitted up to `right` (inclusive); original at `orig_at` as is.
static func layout(f: RefCounted, text: String, orig_at: Vector2, left: float, right: float) -> Dictionary:
	if not modern():
		return {"text": text, "at": orig_at, "sx": 1.0, "end_x": orig_at.x + f.measure(text)}
	var r := fit(f, text, right - left + 1.0)
	var at := Vector2(left, orig_at.y)
	return {"text": r["text"], "at": at, "sx": r["sx"], "end_x": at.x + roundf(f.measure(r["text"]) * float(r["sx"]))}


static func draw_row(ci: CanvasItem, f: RefCounted, text: String, orig_at: Vector2, left: float, right: float,
		tint := Color.WHITE) -> void:
	var l := layout(f, text, orig_at, left, right)
	f.draw_scaled(ci, l["at"], l["text"], float(l["sx"]), tint)
	if record:
		drawn.append(l)
