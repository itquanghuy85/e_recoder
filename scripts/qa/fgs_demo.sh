#!/usr/bin/env bash
# Records the demo video for the Play Console foreground-service declaration on a phone where
# `adb shell screenrecord` is blocked (ColorOS): the screen is captured as screenshots (~2 per second)
# and put together into an mp4 with their real timing.
#
#   bash scripts/qa/fgs_demo.sh <udid> <out.mp4>
#
# What the video shows: start a recording with the microphone (Android's capture consent), work in another
# app, the recording notification with Pause / Resume / Stop, then the export with its progress
# notification. Clear the notification shade first: everything on screen ends up in the video.
# The notification buttons are found with `maestro hierarchy` and tapped with adb (Maestro's own taps on
# that card, which redraws every second, pressed the card instead on ColorOS).
set -euo pipefail
UDID="${1:?udid}"
OUT="${2:?out.mp4}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"; command -v cygpath >/dev/null && WORK="$(cygpath -m "$WORK")"  # ffmpeg.exe reads these paths
A=(adb -s "$UDID")

# Centre "x y" of the on-screen element whose text is $1; with $2=expand: the expand arrow of the
# notification whose title is $1 (the arrow sits in its header, just above the title).
# pick_xy reads the screen saved by dump_ui (one dump takes ~15 s).
dump_ui() {
  JAVA_TOOL_OPTIONS="-Dfile.encoding=UTF-8 -Dstdout.encoding=UTF-8" maestro.bat --device "$UDID" hierarchy 2>/dev/null \
    | grep -v "Picked up" > "$WORK/h.json"
}
pick_xy() {
  PYTHONIOENCODING=utf-8 python - "$WORK/h.json" "$1" "${2:-}" <<'PY'
import json, re, sys
nodes = []
def walk(n):
    a = n.get("attributes", {})
    m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", a.get("bounds", ""))
    if m: nodes.append((a.get("text", ""), a.get("resource-id", ""), tuple(map(int, m.groups()))))
    for c in n.get("children", []): walk(c)
walk(json.loads(open(sys.argv[1], "rb").read().decode("utf-8")))
hits = [b for t, _, b in nodes if t == sys.argv[2]]
if not hits: sys.exit(1)
b = hits[0]
if sys.argv[3] == "expand":
    arrows = [a for _, r, a in nodes if r == "android:id/expand_button" and a[3] <= b[1]]
    if not arrows: sys.exit(1)
    b = max(arrows, key=lambda a: a[3])
print((b[0] + b[2]) // 2, (b[1] + b[3]) // 2)
PY
}
find_xy() { dump_ui; pick_xy "$@"; }

title() { "${A[@]}" shell dumpsys notification --noredact | grep -A30 "id=4201" | grep -m1 "android.title=" | sed 's/.*(\(.*\))/\1/'; }

# Not filmed: back to the home screen, settings reset, microphone on.
maestro.bat --device "$UDID" test "$ROOT/maestro/store_fgs_demo.yaml"

mkdir -p "$WORK/f"
( while [ ! -f "$WORK/STOP" ]; do
    "${A[@]}" exec-out screencap -p > "$WORK/f/$(date +%s%3N).png"
  done ) &
GRAB=$!
trap 'touch "$WORK/STOP"; wait $GRAB 2>/dev/null || true' EXIT
sleep 2

maestro.bat --device "$UDID" test "$ROOT/maestro/store_fgs_demo_a.yaml"

"${A[@]}" shell cmd statusbar expand-notifications; sleep 2
[ "$(title)" = "Đang quay màn hình" ] || { echo "not recording"; exit 1; }
# ColorOS shows our card collapsed when it is not alone in the shade.
for _ in 1 2 3; do
  dump_ui
  PAUSE="$(pick_xy "Tạm dừng")" && break
  XY="$(pick_xy "Đang quay màn hình" expand)" || { echo "no recording card"; exit 1; }
  "${A[@]}" shell input tap $XY; sleep 2
done
[ -n "${PAUSE:-}" ] || { echo "no Pause button"; exit 1; }
STOP="$(pick_xy "Dừng")"
# Resume takes the place of Pause, and Stop is back where it was once recording goes on.
"${A[@]}" shell input tap $PAUSE; sleep 4
[ "$(title)" = "Đã tạm dừng" ] || { echo "pause did not take"; exit 1; }
"${A[@]}" shell input tap $PAUSE; sleep 3
[ "$(title)" = "Đang quay màn hình" ] || { echo "resume did not take"; exit 1; }
"${A[@]}" shell input tap $STOP

maestro.bat --device "$UDID" test "$ROOT/maestro/store_fgs_demo_b.yaml"
# The export runs in its own foreground service: show its progress notification, then wait for the result.
"${A[@]}" shell cmd statusbar expand-notifications; sleep 5
"${A[@]}" shell cmd statusbar collapse
for _ in $(seq 120); do
  "${A[@]}" shell dumpsys notification | grep -q "id=4202" || break   # progress gone = export over
  sleep 1
done
sleep 3
touch "$WORK/STOP"; wait $GRAB || true

# The recording must have sound: the video also stands for FOREGROUND_SERVICE_MICROPHONE.
REC="$("${A[@]}" shell "ls -t '/sdcard/Movies/E Screen Recorder/'ESR_2*.mp4" | head -1 | tr -d '\r')"
MSYS_NO_PATHCONV=1 "${A[@]}" pull "$REC" "$WORK/rec.mp4" >/dev/null
ffprobe -v error -show_entries stream=codec_type -of csv=p=0 "$WORK/rec.mp4" | grep -q audio \
  || { echo "the recording has no sound: $REC"; exit 1; }

# Each screenshot is shown until the next one was taken (ffmpeg concat list with durations).
cd "$WORK/f"
ls *.png | sort -n > ../list
prev=""; : > ../concat.txt
while read -r f; do
  t="${f%.png}"
  if [ -n "$prev" ]; then
    printf "file '%s'\nduration %s\n" "$WORK/f/$prev.png" "$(awk "BEGIN{print ($t-$prev)/1000}")" >> ../concat.txt
  fi
  prev="$t"
done < ../list
printf "file '%s'\nduration 2\nfile '%s'\n" "$WORK/f/$prev.png" "$WORK/f/$prev.png" >> ../concat.txt
ffmpeg -loglevel error -y -f concat -safe 0 -i ../concat.txt -vf "fps=30,scale=720:-2,format=yuv420p" \
  -c:v libx264 -crf 20 -movflags +faststart "$OUT"
echo "saved $OUT"
