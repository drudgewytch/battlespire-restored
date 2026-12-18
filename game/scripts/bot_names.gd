extends RefCounted
## Neutral bot names, made from syllables of our own (never a real person's). Up to 12 characters (the lobby's
## 16-character field), capitalised; a name already in the game gets the next one.

const FIRST := ["Va", "Te", "Ro", "Mi", "Ka", "Dre", "Sa", "Lo", "Ny", "Ae", "Bru", "Ce", "Fa", "Gi", "Ha", "Il",
	"Jo", "Ku", "Ma", "Ne", "Or", "Pe", "Qui", "Ri", "Su", "Thi", "Ul", "Ve", "Wy", "Ze"]
const MIDDLE := ["", "", "ra", "li", "no", "ve", "da", "ri", "lo", "sa"]
const LAST := ["ros", "liq", "dar", "nis", "vel", "rak", "mon", "tha", "rin", "sel", "vor", "lith", "dum", "ny", "res",
	"gan", "zel", "wen", "tor", "mir"]
const MAX_LEN := 12


static func make(rng: RandomNumberGenerator, taken: Array = []) -> String:
	for i in 50:
		var n: String = FIRST[rng.randi() % FIRST.size()] + MIDDLE[rng.randi() % MIDDLE.size()] + LAST[rng.randi() % LAST.size()]
		n = n.left(MAX_LEN).capitalize()
		if not taken.has(n):
			return n
	return "Bot%d" % (taken.size() + 1)
