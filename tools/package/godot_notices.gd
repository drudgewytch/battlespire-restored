extends SceneTree
## Prints the engine's licence and its third-party copyright and licence texts (Engine.get_license_text(),
## get_copyright_info(), get_license_info()) for THIRD-PARTY-NOTICES.txt. Run by package_release.py:
## godot --headless --script godot_notices.gd


func _init() -> void:
	var out := PackedStringArray()
	out.append("Godot Engine " + Engine.get_version_info()["string"])
	out.append("")
	out.append(Engine.get_license_text())
	out.append("")
	out.append("Third-party components of Godot Engine")
	out.append("")
	for c: Dictionary in Engine.get_copyright_info():
		out.append("- " + str(c["name"]))
		for p: Dictionary in c["parts"]:
			for line: String in p["copyright"]:
				out.append("  Copyright " + line)
			out.append("  License: " + str(p["license"]))
	out.append("")
	var lic: Dictionary = Engine.get_license_info()
	var names := lic.keys()
	names.sort()
	for n: String in names:
		out.append("License " + n)
		out.append("")
		out.append(str(lic[n]))
		out.append("")
	print("BEGIN-NOTICES")
	print("\n".join(out))
	print("END-NOTICES")
	quit(0)
