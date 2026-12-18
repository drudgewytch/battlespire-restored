extends RefCounted
## MORE OPTIONS' pages (the design notes): which page each row of options_list.gd is on, in the page's order. A row
## with no line here shows on the DEFAULT page, after the rows that have one, so a new one-line row in options_list.gd
## appears at once; give it a page with one line in PAGE: "original_sneak_vignette": "presentation", An entry may also
## carry "group" itself (OptionsList.register callers); that wins over the table. GAME RULES and PRESENTATION have a
## page pair: it sets only the switches on that page.

const OptionsList := preload("res://scripts/options_list.gd")

const DEFAULT := "general"
const HIDDEN_PAGE := "network"   # rows the game setup screen shows (MULT07), never a MORE OPTIONS page

## The pages in tab order. "pair" = the page pair's two words (original, modern); "name" = the pair's message.
const GROUPS := [
	{"id": "general", "label": "GENERAL", "tip": "Saving, inventory order, Childguard, mods and map making."},
	{"id": "display", "label": "DISPLAY", "tip": "The window and the picture: size, smoothing, frame rate."},
	{"id": "input", "label": "INPUT", "tip": "Mouse and key extras (the keys themselves are on CONTROLS)."},
	{"id": "accessibility", "label": "ACCESSIBILITY", "tip": "Text size, contrast, flashing, captions and co-op talks."},
	{"id": "rules", "label": "GAME RULES", "tip": "Switches that change play: original or modern rules.",
		"pair": ["ORIGINAL RULES", "MODERN RULES"], "name": "Game rules",
		"pair_tips": ["Every game rule on this page as in the original game.", "Every game rule on this page to the port's modern default."]},
	{"id": "presentation", "label": "PRESENTATION", "tip": "Switches that change only the look, sound and help.",
		"pair": ["ORIGINAL LOOK", "MODERN LOOK"], "name": "Presentation",
		"pair_tips": ["Every look on this page as in the original game.", "Every look on this page to the port's modern default."]},
	{"id": "network", "label": "NETWORK", "tip": "Network games: the host's rules for the game."},
]

## setting id -> page, in each page's order.
const PAGE := {
	# GENERAL
	"autosave": "general", "sound_levels": "general", "original_save_confirm": "general", "item_sort": "general", "childguard": "general",
	"childguard_pin": "general", "mods_enabled": "general", "map_making": "general", "map_share": "general",
	# DISPLAY
	"window_mode": "display", "resolution": "display", "screen_size": "display", "fov": "display", "crosshair": "display", "hud_size": "display", "smooth_textures": "display", "msaa": "display", "vsync": "display",
	"fps_limit": "display", "brightness": "display",
	# INPUT
	"mouse_reverse": "input", "original_hot_keys": "input", "quick_save_key": "input", "quick_load_key": "input",
	# ACCESSIBILITY
	"text_size": "accessibility", "high_contrast": "accessibility", "reduced_flashing": "accessibility",
	"captions": "accessibility", "coop_talks": "accessibility",
	# GAME RULES: difficulty; magic; moving; items; information
	"difficulty": "rules", "original_spell_effects": "rules", "original_creation_elements": "rules",
	"original_stealth_backstab": "rules", "original_jump_charge": "rules", "original_walk_speed": "rules",
	"original_vehicles": "rules", "original_quick_move": "rules", "original_item_display": "rules",
	"original_wear_warning": "rules", "auto_arrows": "rules", "original_effect_icons": "rules", "automap_facing_line": "rules",
	# PRESENTATION: the view; the world; text and help; sound; the front end
	"original_fog": "presentation", "lighting_mode": "presentation", "atmosphere": "presentation",
	"original_death_view": "presentation", "original_sneak_view": "presentation",
	"original_water_look": "presentation", "original_text_panel": "presentation", "auto_help": "presentation",
	"port_tooltips": "presentation", "original_last_music": "presentation", "original_main_menu": "presentation",
	# NETWORK: the host's values for the game
	"original_coop": "network", "coop_pause": "network", "original_time_limit": "network", "bot_chat": "network",
	"list_games": "network", "host_checks": "network", "drop_in": "network", "friendly_fire": "network", "saved_chars": "network",
	"level_check": "network", "personal_saves": "general", "original_join_codes": "network",
}


static func info(group: String) -> Dictionary:
	for g: Dictionary in GROUPS:
		if g["id"] == group:
			return g
	return {}


static func group_of(e: Dictionary) -> String:
	var g := str(e.get("group", PAGE.get(str(e.get("id", "")), DEFAULT)))
	return g if not info(g).is_empty() else DEFAULT


## The rows on page `group`: those with a line in PAGE in its order, then the rest in options_list.gd's order.
static func entries_in(group: String, all: Variant = null) -> Array:
	var es: Array = all if all is Array else OptionsList.entries()
	var placed := []
	var rest := []
	for e: Dictionary in es:
		if group_of(e) != group:
			continue
		if PAGE.has(str(e["id"])) and not e.has("group"):
			placed.append(e)
		else:
			rest.append(e)
	var keys := PAGE.keys()
	placed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return keys.find(a["id"]) < keys.find(b["id"]))
	return placed + rest


## The page ids that have rows, in tab order.
static func pages(all: Variant = null) -> Array:
	var es: Array = all if all is Array else OptionsList.entries()
	var have := {}
	for e: Dictionary in es:
		have[group_of(e)] = true
	var out := []
	for g: Dictionary in GROUPS:
		if have.has(g["id"]):
			out.append(g["id"])
	return out


static func has_pair(group: String) -> bool:
	return info(group).has("pair")


## The page pair: every switch on `group` to "original" / "modern" (preferences stay). The ids changed.
static func set_group(group: String, mode: String) -> Array:
	return OptionsList.set_some(entries_in(group), mode)


static func mode_of_group(group: String) -> String:
	return OptionsList.mode_of(entries_in(group))
