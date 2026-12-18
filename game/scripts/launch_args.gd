extends RefCounted
## The game's launch options (after `--`). A released game takes only the ones meant for players and server hosts; the
## rest (a level to open, a spot to stand at, screenshots, test runs) work in a debug build alone.

const PUBLIC := ["--custom-maps", "--test-map=", "--data=", "--dedicated=", "--master="]


static func current() -> PackedStringArray:
	return allowed(OS.get_cmdline_user_args(), OS.is_debug_build())


## Every option as given: only for the check that refuses a test flag in a release (it says so and quits).
static func unfiltered() -> PackedStringArray:
	return OS.get_cmdline_user_args()


static func allowed(args: PackedStringArray, debug: bool) -> PackedStringArray:
	if debug:
		return args
	var out := PackedStringArray()
	for a: String in args:
		if PUBLIC.any(func(p: String) -> bool: return a == p or (p.ends_with("=") and a.begins_with(p))):
			out.append(a)
	return out
