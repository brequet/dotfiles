#!/usr/bin/env bash
# Check downloaded ani-cli episodes for missing/skipped streams.
# Usage: check-episodes.sh <series-dir-or-file>...
set -u

TOL="${TOL:-1.5}"              # max video/audio/subtitle duration difference in seconds
MIN_DURATION="${MIN_DURATION:-900}" # sanity floor in seconds (set 0 to disable)

if command -v ffprobe >/dev/null 2>&1; then
  FFPROBE=(ffprobe)
else
  FFPROBE=(nix shell nixpkgs#ffmpeg -c ffprobe)
fi

if [ "$#" -eq 0 ]; then
  echo "usage: ${0##*/} <series-dir-or-file>..." >&2
  exit 2
fi

files=()
bad=0
for arg in "$@"; do
  if [ -d "$arg" ]; then
    while IFS= read -r -d '' f; do
      files+=("$f")
    done < <(find "$arg" -maxdepth 1 -type f -name '*.mp4' -print0 | sort -zV)
  elif [ -f "$arg" ]; then
    files+=("$arg")
  else
    echo "missing: $arg" >&2
    bad=1
  fi
done

if [ "${#files[@]}" -eq 0 ]; then
  echo "no .mp4 files found" >&2
  exit 2
fi

is_num() { awk -v x="$1" 'BEGIN { exit !(x ~ /^[0-9]+([.][0-9]+)?$/) }'; }
gt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a > b) }'; }
absdiff() { awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = -d; printf "%.3f", d }'; }

ok_count=0
for f in "${files[@]}"; do
  name="$(basename "$f")"
  probe=$("${FFPROBE[@]}" -v error -show_entries stream=codec_type,duration -of csv=p=0 "$f" 2>/dev/null) || {
    echo "$name: FAIL (cannot probe)"
    bad=1
    continue
  }
  vd=$(printf '%s\n' "$probe" | awk -F, '$1 == "video" { print $2; exit }')
  ad=$(printf '%s\n' "$probe" | awk -F, '$1 == "audio" { print $2; exit }')
  sd=$(printf '%s\n' "$probe" | awk -F, '$1 == "subtitle" { print $2; exit }')

  reasons=()
  notes=()

  if ! is_num "${vd:-}"; then
    reasons+=("no video duration")
    vd=0
  fi
  if ! is_num "${ad:-}"; then
    reasons+=("no audio duration")
    ad=0
  fi

  if is_num "${vd:-}" && is_num "${ad:-}"; then
    diff=$(absdiff "$vd" "$ad")
    if gt "$diff" "$TOL"; then
      reasons+=("video/audio differ by ${diff}s")
    fi
  fi

  if is_num "${sd:-}" && [ "$(awk -v s="$sd" 'BEGIN { print (s > 0) ? 1 : 0 }')" = 1 ]; then
    if is_num "${vd:-}"; then
      diff=$(absdiff "$vd" "$sd")
      if gt "$sd" "$vd" && gt "$diff" "$TOL"; then
        reasons+=("video shorter than subs by ${diff}s")
      fi
    fi
    if is_num "${ad:-}"; then
      diff=$(absdiff "$ad" "$sd")
      if gt "$sd" "$ad" && gt "$diff" "$TOL"; then
        reasons+=("audio shorter than subs by ${diff}s")
      fi
    fi
  else
    notes+=("no subtitle track to cross-check")
  fi

  if is_num "${vd:-}" && gt "$MIN_DURATION" "$vd"; then
    reasons+=("video shorter than ${MIN_DURATION}s floor")
  fi
  if is_num "${ad:-}" && gt "$MIN_DURATION" "$ad"; then
    reasons+=("audio shorter than ${MIN_DURATION}s floor")
  fi

  durs="video=${vd:-?}s audio=${ad:-?}s subs=${sd:-none}"
  if [ "${#reasons[@]}" -eq 0 ]; then
    if [ "${#notes[@]}" -gt 0 ]; then
      echo "$name: OK ($durs; ${notes[*]})"
    else
      echo "$name: OK ($durs)"
    fi
    ok_count=$((ok_count + 1))
  else
    echo "$name: FAIL ($durs; ${reasons[*]})"
    bad=1
  fi
done

echo "checked ${#files[@]} file(s): $ok_count OK, $(( ${#files[@]} - ok_count )) FAIL"
exit "$bad"
