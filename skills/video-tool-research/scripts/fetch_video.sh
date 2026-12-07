#!/usr/bin/env bash
# Usage: fetch_video.sh <youtube-url> <out-dir> <log-dir>
# Preflight → download (best ≤1080p) → subtitles → transcript.txt → scene frames → contact.png → meta.txt
set -uo pipefail
URL="$1"; OUT="$2"; LOG="$3"
mkdir -p "$OUT/frames" "$LOG"
OUT="$(cd "$OUT" && pwd)"; LOG="$(cd "$LOG" && pwd)"   # absolute: the script cd's into OUT below
LOGF="$LOG/fetch_$(date +%Y%m%d_%H%M%S).log"

# --- preflight: fail loudly with the exact repair command instead of silently degrading
fail=0
command -v yt-dlp >/dev/null || { echo "PREFLIGHT FAIL: yt-dlp missing → brew install yt-dlp (or pip install -U yt-dlp)"; fail=1; }
command -v node   >/dev/null || { echo "PREFLIGHT FAIL: node missing (yt-dlp needs a JS runtime) → brew install node"; fail=1; }
if ! ffmpeg -version >/dev/null 2>&1; then
  echo "PREFLIGHT FAIL: ffmpeg missing or broken (often a dyld/libx265 mismatch after brew upgrades) → brew upgrade ffmpeg || brew reinstall ffmpeg"; fail=1
fi
gh auth status >/dev/null 2>&1 || echo "PREFLIGHT WARN: gh not authenticated → repo_stats.py will be rate-limited (gh auth login)"
[ $fail = 1 ] && exit 2

cd "$OUT" || exit 2
yt-dlp --js-runtimes node --write-info-json -f "bv*[height<=1080]+ba/b" \
  -o "video.%(ext)s" "$URL" >"$LOGF" 2>&1 || { echo "DOWNLOAD FAIL — see $LOGF"; tail -5 "$LOGF"; exit 3; }
# subtitles separately: YouTube often 429s one language, which must not abort the video download
for langs in "ko-orig,ko" "en-orig,en"; do
  yt-dlp --js-runtimes node --skip-download --write-auto-subs --write-subs --sleep-subtitles 2 \
    --sub-langs "$langs" -o "video.%(ext)s" "$URL" >>"$LOGF" 2>&1 || echo "WARN: subtitles $langs failed (see log)"
  ls video.*.vtt >/dev/null 2>&1 && break
done

VID=$(ls video.*.mp4 video.*.webm video.mp4 video.webm 2>/dev/null | while read f; do
  ffprobe -v error -select_streams v -show_entries stream=height -of csv=p=0 "$f" 2>/dev/null | grep -q . && echo "$f"; done | head -1)
[ -z "$VID" ] && { echo "NO VIDEO STREAM FOUND"; exit 3; }

# transcript: prefer original-language auto subs
SUB=$(ls video.ko-orig.vtt video.ko.vtt video.en-orig.vtt video.en.vtt 2>/dev/null | head -1)
if [ -n "$SUB" ]; then
  grep -v -E '^(WEBVTT|Kind|Language|$|[0-9:. ]+-->)' "$SUB" | sed 's/<[^>]*>//g' | awk '!seen[$0]++' > transcript.txt
else
  echo "(no subtitles available)" > transcript.txt
fi

# frames: one per scene change; fall back to 1 frame / 2 s when the video has few cuts
rm -f frames/*.png
ffmpeg -loglevel error -i "$VID" -vf "select='gt(scene,0.25)',scale=720:-2" -fps_mode vfr frames/s%03d.png >>"$LOGF" 2>&1
if [ "$(ls frames | wc -l)" -lt 6 ]; then
  rm -f frames/*.png
  ffmpeg -loglevel error -i "$VID" -vf "fps=1/2,scale=720:-2" frames/s%03d.png >>"$LOGF" 2>&1
fi
N=$(ls frames | wc -l | tr -d ' ')
ffmpeg -loglevel error -y -pattern_type glob -i 'frames/s*.png' \
  -filter_complex "scale=240:-2,tile=8x$(( (N+7)/8 )):padding=4" -frames:v 1 contact.png >>"$LOGF" 2>&1

python3 -I - "$VID" <<'PY' > meta.txt
import json, subprocess, sys
d = json.load(open('video.info.json'))
res = subprocess.run(['ffprobe','-v','error','-select_streams','v','-show_entries','stream=width,height',
                      '-of','csv=p=0',sys.argv[1]],capture_output=True,text=True).stdout.strip()
for k in ('title','channel','upload_date','duration','view_count','like_count','webpage_url'):
    print(f"{k}: {d.get(k)}")
print(f"resolution: {res}")
print("description:\n" + (d.get('description') or ''))
PY
cat meta.txt
echo "---"
echo "video=$VID frames=$N subtitle=${SUB:-none} log=$LOGF"
