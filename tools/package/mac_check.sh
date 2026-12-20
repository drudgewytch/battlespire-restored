#!/usr/bin/env bash
# Tries a macOS disk image on a build machine: copied to Applications, started without the original game, given its
# icon, started again. Pictures of the screen go to build/mac-check (they need a screen, so they don't fail it).
set -euo pipefail
dmg=$1; out=build/mac-check; mkdir -p "$out"
user="$HOME/Library/Application Support/Battlespire Restored"
hdiutil attach "$dmg" -nobrowse -mountpoint "/Volumes/Battlespire Restored" >/dev/null
ls -la "/Volumes/Battlespire Restored"
ondisk="/Volumes/Battlespire Restored/Battlespire Restored.app/Contents/MacOS/Battlespire Restored"
"$ondisk" --headless --quit-after 120 > "$out/image.log" 2>&1 || true
ditto "/Volumes/Battlespire Restored/Battlespire Restored.app" "/Applications/Battlespire Restored.app"
app="/Applications/Battlespire Restored.app"; exe="$app/Contents/MacOS/Battlespire Restored"
lipo -archs "$exe"; du -sh "$app"

"$exe" --headless --quit-after 600 > "$out/first.log" 2>&1
cat "$out/first.log"
grep -q "^DATA: missing" "$out/first.log"; grep -q "^SETUP: missing" "$out/first.log"
! grep -E "SCRIPT ERROR|Parse Error" "$out/first.log"
codesign --verify --deep --strict "$app"; echo "still sealed after a run"

shot() { (screencapture -x "$out/$1.png" || true); }
"$exe" > "$out/window.log" 2>&1 & pid=$!
sleep 15; shot setup; kill $pid || true; wait $pid || true
tail -5 "$out/window.log"

# the icon: any picture stands in for the one setup makes from the player's copy
mkdir -p "$user/converted/branding"
py="$app/Contents/Resources/converter/python/bin/python3"
"$py" -I -B -c 'import sys; from PIL import Image, ImageDraw; i = Image.new("RGBA", (256, 256)); ImageDraw.Draw(i).ellipse((8, 8, 248, 248), (230, 180, 40, 255)); i.save(sys.argv[1])' "$user/converted/branding/icon.png"
"$exe" --headless --quit-after 300 > "$out/icon.log" 2>&1
sleep 8
ls -la "$app"
test -e "$app/"$'Icon\r' && echo "icon: set" || { echo "icon: NOT set"; exit 1; }
osascript -l JavaScript -e 'ObjC.import("AppKit");function run(a){$.NSWorkspace.sharedWorkspace.iconForFile(a[0]).TIFFRepresentation.writeToFileAtomically(a[1],true)}' "$app" "$PWD/$out/shown.tiff"
"$py" -I -B -c 'import sys; from PIL import Image; i = Image.open(sys.argv[1]).convert("RGBA"); p = i.getpixel((i.width // 2, i.height // 2)); print("the icon macOS shows:", i.size, p); sys.exit(not (p[0] > 180 and p[2] < 110))' "$out/shown.tiff"
"$exe" --headless --quit-after 60 > "$out/after-icon.log" 2>&1; echo "starts with the icon set"
codesign --verify "$app" && echo "seal: fine" || echo "seal: changed by the icon"
open "$app"; sleep 10; pgrep -f "Battlespire Restored.app/Contents/MacOS" && echo "opens from Finder's side too"
shot opened; pkill -f "$exe" || true
open -R "$app"; sleep 4; shot finder

# the video workers start, and end with the converter
conv="$app/Contents/Resources/converter"
cat > "$out/workers.py" <<'P'
import multiprocessing, os, signal, subprocess, sys, time
sys.path.insert(0, sys.argv[1])
from bsre.smacker import _end_with_parent
from concurrent.futures import ProcessPoolExecutor
if __name__ == "__main__":
    ctx = multiprocessing.get_context("spawn")
    with ProcessPoolExecutor(2, mp_context=ctx, initializer=_end_with_parent, initargs=(os.getpid(),)) as p:
        print("worker says", p.submit(pow, 2, 5).result(), flush=True)
        if len(sys.argv) > 2:
            for _ in range(2): p.submit(time.sleep, 60)
            time.sleep(1); os.kill(os.getpid(), signal.SIGKILL)
P
"$conv/python/bin/python3" -I -B "$out/workers.py" "$conv/app"
"$conv/python/bin/python3" -I -B "$out/workers.py" "$conv/app" kill || true
sleep 4; ! pgrep -fl "multiprocessing.spawn" ; echo "no workers left behind"

# a file that is not GOG's installer is turned down in plain words
head -c 100000 /dev/urandom > "$out/setup_x.exe"
boot='import sys,runpy;t=sys.argv.pop(1);m=sys.argv.pop(1);sys.path.insert(0,t);sys.argv[0]=m;runpy.run_module(m,run_name="__main__",alter_sys=True)'
"$conv/python/bin/python3" -I -B -c "$boot" "$conv/app" bsre.release unpack "$out/setup_x.exe" "$user/gog-unpacked" | tee "$out/unpack.txt" || true
grep -q not_installer "$out/unpack.txt"; test ! -e "$user/gog-unpacked"; rm "$out/setup_x.exe"
codesign --verify --deep --strict "/Volumes/Battlespire Restored/Battlespire Restored.app" && echo "the image's app is sealed"
hdiutil detach "/Volumes/Battlespire Restored" >/dev/null
