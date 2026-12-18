extends RefCounted
## The original's text rules (GAME.EXE addresses there). Pure functions: widths come from a `measure` Callable (a
## bs_font.gd font's measure, or a stand-in in tests). mode3: riddles (0x3C3DC): 0xFC / 0xFD break lines, 0xFB tab + a
## parameter, 0xF9 / 0xFA skip a parameter
##          0xF8 skipped, 0x00 / 0xFE / 0xFF end; no macros.
##   mode2: plaques (0x3C4E5): macros expanded, CR / LF dropped, a tab drops two bytes, wrapped at the width at
##          the last space; control bytes stay (drawn as blanks); a 0x00 ends the text (faithful cut-off).
##   book_lines / pages: books (0x3CAFE): a single CRLF is a space, CRLF CRLF a blank line, ^ and $ break the
##          line (with a following CRLF also a blank line), 22 lines a page, wrapped at 480 px.

const BOOK_WIDTH := 480        # code: a line stops when 80 + width >= 560
const BOOK_LINES := 22         # code: y from 53 while < 394, 16 px apart
const MACROS := ["PCN", "PCF", "APF", "APS"]
const NUL := 0xE000            # a 0x00 byte in TEXT.RSC (exported as U+E000)


static func mode3(s: String) -> Array:
	var out := ""
	var i := 0
	while i < s.length():
		var c := s.unicode_at(i)
		if c == 0 or c == NUL or c == 0xFE or c == 0xFF:
			break
		if c == 0xFC or c == 0xFD:
			out += "\n"
		elif c == 0xFB:
			out += "\t"
			i += 1
		elif c == 0xF9 or c == 0xFA:
			i += 1   # the parameter byte (may be the 0x00 marker) is skipped
		elif c == 0xF8:
			pass
		else:
			out += s[i]
		i += 1
	var lines := []
	for l in out.split("\n"):
		lines.append(l)
	return lines


## %XXX: always four characters, matched on the three letters after % (0x3CEDF); unknown ones expand to "".
static func expand(s: String, names: Dictionary) -> String:
	var out := ""
	var i := 0
	while i < s.length():
		if s[i] == "%" and i + 3 < s.length():
			out += str(names.get(s.substr(i + 1, 3).to_upper(), ""))
			i += 4
		else:
			out += s[i]
			i += 1
	return out


static func mode2(s: String, measure: Callable, width: int, names: Dictionary) -> Array:
	var cut := s.find(char(NUL))
	if cut >= 0:
		s = s.substr(0, cut)
	s = expand(s, names)
	var clean := ""
	var i := 0
	while i < s.length():
		var ch := s[i]
		if ch == "\r" or ch == "\n":
			i += 1
			continue
		if ch == "\t":
			i += 2
			continue
		clean += ch
		i += 1
	return wrap_words(clean, measure, width, false)


## Greedy word wrap at the last space; `inclusive` stops when the width is reached (books), else when passed.
static func wrap_words(text: String, measure: Callable, width: int, inclusive: bool) -> Array:
	var lines := []
	var line := ""
	for word in text.split(" "):
		var trial := word if line == "" else line + " " + word
		var w: int = measure.call(trial)
		if line != "" and (w >= width if inclusive else w > width):
			lines.append(line)
			line = word
		else:
			line = trial
	lines.append(line)
	return lines


static func book_lines(raw: String, measure: Callable, width := BOOK_WIDTH) -> Array:
	var s := raw.replace("\r\n\r\n", char(1)).replace("^\r\n", char(1)).replace("$\r\n", char(1))
	s = s.replace("^", char(2)).replace("$", char(2)).replace("\r\n", " ").replace("\n", " ")
	var out := []
	var paras := s.split(char(1))
	for k in paras.size():
		for seg in paras[k].split(char(2)):
			out.append_array(wrap_words(seg.strip_edges(), measure, width, true))
		if k < paras.size() - 1:
			out.append("")
	# Port bug fixed: a text ending in breaks (the opening letter's "$\r\n" after its last line) gave blank lines at
	# the end, which could spill onto an empty last page
	while out.size() > 1 and str(out[-1]).strip_edges() == "":
		out.pop_back()
	return out


static func pages(lines: Array) -> Array:
	var out := []
	for i in range(0, lines.size(), BOOK_LINES):
		out.append(lines.slice(i, i + BOOK_LINES))
	if out.is_empty():
		out.append([])
	return out


## code (0x3CDCA): split at commas, skip leading whitespace, exact case-insensitive compare.
static func answer_ok(typed: String, answers: String) -> bool:
	var t := typed.strip_edges(true, false)
	for a in answers.split(","):
		if a.strip_edges(true, false).to_lower() == t.to_lower():
			return true
	# the typed text keeps its trailing spaces in the original; tolerate them (assumed: the input line trims)
	for a in answers.split(","):
		if a.strip_edges().to_lower() == t.strip_edges().to_lower():
			return true
	return false
