#!/usr/bin/env bash
# Tries a Linux download on a build machine: extracted into a folder with a space in its name, started without the
# original game (no % in the name: GNOME cannot start entries with one), given its menu entry, started from it. Needs xvfb, a software Vulkan driver and desktop-file-utils.
set -euo pipefail
tgz=$(realpath "$1"); out=$PWD/build/linux-check; mkdir -p "$out"
export HOME=$(mktemp -d); unset XDG_DATA_HOME
user="$HOME/.local/share/Battlespire Restored"; place="$HOME/My \$Games"; mkdir -p "$place"
tar xzf "$tgz" -C "$place"; app="$place/BattlespireRestored"; exe="$app/BattlespireRestored.x86_64"
ls -la "$app"; du -sh "$app"; find "$app" -type f | sort | xargs -d '\n' sha256sum > "$out/before.txt"
cd /

"$exe" --headless --quit-after 600 > "$out/first.log" 2>&1
cat "$out/first.log"
grep -q "^DATA: missing" "$out/first.log"; grep -q "^SETUP: missing" "$out/first.log"
! grep -E "SCRIPT ERROR|Parse Error" "$out/first.log"
test ! -e "$HOME/.local/share/applications"; echo "no menu entry before setup"

shot() { import -window root "$out/$1.png" || true; }
export DISPLAY=:77; Xvfb :77 -screen 0 1280x800x24 >/dev/null 2>&1 & xv=$!
sleep 2
# started three times; each time the setup screen has to appear (no graphics card here, so it can take a while)
drawn() { "$app/converter/python/bin/python3" -I -B -c 'import sys; from PIL import Image; c = Image.open(sys.argv[1]).convert("RGB").getcolors(1 << 20) or []; print(len(c)); sys.exit(len(c) < 50)' "$1"; }
for n in 1 2 3; do
  "$exe" --verbose > "$out/window$n.log" 2>&1 & pid=$!
  seen=""
  for t in $(seq 3 3 60); do
    sleep 3; shot "setup$n"
    if drawn "$out/setup$n.png" >/dev/null; then seen=$t; break; fi
    kill -0 $pid 2>/dev/null || { echo "start $n: the game ended by itself"; break; }
  done
  echo "start $n: setup screen after ${seen:-more than 60} s"
  kill $pid 2>/dev/null || true; wait $pid || true
  test -n "$seen" || { grep -v ALSA "$out/window$n.log" | tail -40; exit 1; }
done

# a Steam copy is found by itself: an empty stand-in is looked at and turned down, never taken for the game
conv="$app/converter"; py="$conv/python/bin/python3"
boot='import sys,runpy;t=sys.argv.pop(1);m=sys.argv.pop(1);sys.path.insert(0,t);sys.argv[0]=m;runpy.run_module(m,run_name="__main__",alter_sys=True)'
"$py" -I -B -c "$boot" "$conv/app" bsre.release detect
head -c 100000 /dev/urandom > "$HOME/setup_x.exe"
"$py" -I -B -c "$boot" "$conv/app" bsre.release unpack "$HOME/setup_x.exe" "$user/gog-unpacked" | tee "$out/unpack.txt" || true
grep -q not_installer "$out/unpack.txt"; test ! -e "$user/gog-unpacked"

# the menu entry: any picture stands in for the one setup makes from the player's copy
mkdir -p "$user/converted/branding"
"$py" -I -B -c 'import sys; from PIL import Image, ImageDraw; i = Image.new("RGBA", (256, 256)); ImageDraw.Draw(i).ellipse((8, 8, 248, 248), (230, 180, 40, 255)); i.save(sys.argv[1])' "$user/converted/branding/icon.png"
"$exe" --headless --quit-after 300 > "$out/icon.log" 2>&1
entry="$HOME/.local/share/applications/battlespire-restored.desktop"
cat "$entry"; desktop-file-validate "$entry"; echo "menu entry: valid"
icon=$(sed -n 's/^Icon=//p' "$entry"); test -f "$icon"; echo "menu entry: its icon exists"
gio launch "$entry" > "$out/launched.log" 2>&1 & sleep 20
pgrep -f "BattlespireRestored.x86_64" >/dev/null || { cat "$out/launched.log"; echo "does NOT start from the menu entry"; exit 1; }
echo "starts from the menu entry"
shot menu; pkill -f "BattlespireRestored.x86_64" || true
rm "$entry"; "$exe" --headless --quit-after 120 >/dev/null 2>&1; test ! -e "$entry"; echo "a removed entry stays removed"

find "$app" -type f | sort | xargs -d '\n' sha256sum | diff "$out/before.txt" -; echo "the game's folder is unchanged by running"
kill $xv || true
