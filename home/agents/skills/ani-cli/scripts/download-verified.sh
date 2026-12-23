#!/usr/bin/env bash
# Download episodes with ani-cli, verify them, and automatically retry failures.
# Usage: download-verified.sh --dir DIR [--attempts N] [--timeout SECONDS] <ani-cli args...>
# Requires an explicit -e/--episode/--range selector in the ani-cli args.
set -o pipefail

usage() {
  cat <<'EOF'
usage: download-verified.sh --dir DIR [--attempts N] [--timeout SECONDS] <ani-cli args...>

Downloads with ani-cli, runs check-episodes.sh on DIR, deletes broken files and
retries the failed episodes automatically.

  -o, --dir DIR        series folder (default: $ANI_CLI_DOWNLOAD_DIR)
  --attempts N         max attempts per episode (default: 3)
  --timeout SECONDS    per-attempt timeout (default: 1800)
  ANI_CLI_BIN          ani-cli executable path (default: ~/Projects/ani-cli/ani-cli)
  ANI_CLI_VERIFIED_LOG log file (default: /tmp/ani-cli-verified-<timestamp>.log)

Example:
  download-verified.sh --dir "$HOME/Downloads/ani-cli/Fool Night" \
    -S 1 -e 3-12 -d "Fool Night"
EOF
}

DIR="${ANI_CLI_DOWNLOAD_DIR:-}"
ATTEMPTS="${DL_ATTEMPTS:-3}"
DL_TIMEOUT="${DL_TIMEOUT:-1800}"
ANI_CLI="${ANI_CLI_BIN:-$HOME/Projects/ani-cli/ani-cli}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="${CHECKER:-$HERE/check-episodes.sh}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    -o | --dir)
      [ "$#" -ge 2 ] || { echo "missing value for $1" >&2; exit 2; }
      DIR="$2"
      shift 2
      ;;
    --attempts)
      [ "$#" -ge 2 ] || { echo "missing value for $1" >&2; exit 2; }
      ATTEMPTS="$2"
      shift 2
      ;;
    --timeout)
      [ "$#" -ge 2 ] || { echo "missing value for $1" >&2; exit 2; }
      DL_TIMEOUT="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) break ;;
  esac
done

[ -n "$DIR" ] || { echo "--dir DIR (or ANI_CLI_DOWNLOAD_DIR) is required" >&2; exit 2; }
[ "$#" -gt 0 ] || { usage >&2; exit 2; }
[ -x "$CHECKER" ] || { echo "checker not executable: $CHECKER" >&2; exit 2; }
[ -x "$ANI_CLI" ] || { echo "ani-cli not executable: $ANI_CLI" >&2; exit 2; }
mkdir -p "$DIR"

ANI_ARGS=("$@")

# Always use download mode.
has_dl=0
for a in "${ANI_ARGS[@]}"; do
  case "$a" in
    -d | --download) has_dl=1 ;;
  esac
done
[ "$has_dl" -eq 1 ] || ANI_ARGS+=(-d)

# Find the requested episode selector so we can retry individual episodes.
EP_VALUE=""
for ((i = 0; i < ${#ANI_ARGS[@]}; i++)); do
  case "${ANI_ARGS[$i]}" in
    -e | --episode | -r | --range)
      if [ $((i + 1)) -ge ${#ANI_ARGS[@]} ]; then
        echo "missing episode value after ${ANI_ARGS[$i]}" >&2
        exit 2
      fi
      EP_VALUE="${ANI_ARGS[$((i + 1))]}"
      break
      ;;
  esac
done
if [ -z "$EP_VALUE" ]; then
  echo "an explicit -e/--episode/--range value is required" >&2
  exit 2
fi

# Numeric single episode or numeric range: verify each requested file exists.
EXPECTED=()
if [[ "$EP_VALUE" =~ ^[0-9]+$ ]]; then
  EXPECTED=("$EP_VALUE")
elif [[ "$EP_VALUE" =~ ^([0-9]+)-([0-9]+)$ ]]; then
  s="${BASH_REMATCH[1]}"
  e="${BASH_REMATCH[2]}"
  if [ "$s" -le "$e" ]; then
    for ((n = s; n <= e; n++)); do EXPECTED+=("$n"); done
  fi
fi

# Use global tools when present; otherwise provide yt-dlp/ffmpeg via nix shell.
if command -v ffmpeg >/dev/null 2>&1 && command -v yt-dlp >/dev/null 2>&1; then
  RUN_PREFIX=()
else
  RUN_PREFIX=(nix shell nixpkgs#yt-dlp nixpkgs#ffmpeg -c)
fi

LOG="${ANI_CLI_VERIFIED_LOG:-/tmp/ani-cli-verified-$(date +%Y%m%d-%H%M%S).log}"
: >"$LOG"
echo "log: $LOG"

run_ani() {
  local desc="$1"
  shift
  echo "=== $desc ===" >>"$LOG"
  (
    export ANI_CLI_DOWNLOAD_DIR="$DIR"
    export ANI_CLI_HIST_DIR="${ANI_CLI_HIST_DIR:-/tmp/ani-cli-hist-verified-$$}"
    timeout --kill-after=10s "$DL_TIMEOUT" "${RUN_PREFIX[@]}" "$ANI_CLI" "$@"
  ) >>"$LOG" 2>&1
  local rc=$?
  echo "$desc: exit=$rc"
  return "$rc"
}

CHECK_OUT=""
check_now() {
  CHECK_OUT="$("$CHECKER" "$DIR" 2>&1)"
  printf '%s\n' "$CHECK_OUT"
}

FAILED_FILES=()
NEED_RETRY_EPS=()

get_failed() {
  FAILED_FILES=()
  local -a eps=()
  local line name ep found x seen
  while IFS= read -r line; do
    case "$line" in
      *": FAIL ("*)
        name="${line%%: FAIL (*}"
        FAILED_FILES+=("$name")
        ep="${name##* Episode }"
        ep="${ep%.mp4}"
        if [[ "$ep" =~ ^[0-9]+$ ]]; then
          eps+=("$ep")
        else
          echo "cannot map failed file to an episode number: $name" >&2
        fi
        ;;
    esac
  done <<<"$CHECK_OUT"

  # Catch episodes that produced no file at all.
  for ep in "${EXPECTED[@]}"; do
    found="$(find "$DIR" -maxdepth 1 -type f -name "*Episode $ep.mp4" -print -quit)"
    [ -n "$found" ] || eps+=("$ep")
  done

  NEED_RETRY_EPS=()
  for ep in "${eps[@]}"; do
    seen=0
    for x in "${NEED_RETRY_EPS[@]}"; do
      [ "$x" = "$ep" ] && seen=1
    done
    [ "$seen" -eq 0 ] && NEED_RETRY_EPS+=("$ep")
  done
}

delete_failed_files() {
  local name
  for name in "${FAILED_FILES[@]}"; do
    rm -f -- "$DIR/$name" "$DIR/${name%.mp4}.vtt"
    echo "deleted broken: $name"
  done
  FAILED_FILES=()
}

build_retry_args() {
  local ep="$1"
  RETRY_ARGS=()
  local i=0 a
  while [ "$i" -lt "${#ANI_ARGS[@]}" ]; do
    a="${ANI_ARGS[$i]}"
    case "$a" in
      -e | --episode | -r | --range)
        RETRY_ARGS+=("$a" "$ep")
        i=$((i + 2))
        ;;
      *)
        RETRY_ARGS+=("$a")
        i=$((i + 1))
        ;;
    esac
  done
}

declare -A TRIES=()

# Initial batch download.
run_ani "initial download (-e $EP_VALUE)" "${ANI_ARGS[@]}"
check_now
get_failed
for ep in "${NEED_RETRY_EPS[@]}"; do
  TRIES["$ep"]=1
done

while [ "${#NEED_RETRY_EPS[@]}" -gt 0 ]; do
  delete_failed_files

  retryable=()
  for ep in "${NEED_RETRY_EPS[@]}"; do
    tries="${TRIES[$ep]:-1}"
    if [ "$tries" -lt "$ATTEMPTS" ]; then
      retryable+=("$ep")
    else
      echo "episode $ep: still failing after $tries attempt(s)" >&2
    fi
  done

  if [ "${#retryable[@]}" -eq 0 ]; then
    break
  fi

  for ep in "${retryable[@]}"; do
    TRIES["$ep"]=$(( ${TRIES[$ep]:-1} + 1 ))
    echo "--- retrying episode $ep (attempt ${TRIES[$ep]}/$ATTEMPTS) ---"
    build_retry_args "$ep"
    run_ani "episode $ep attempt ${TRIES[$ep]}" "${RETRY_ARGS[@]}"
  done

  check_now
  get_failed
  for ep in "${NEED_RETRY_EPS[@]}"; do
    : "${TRIES[$ep]:=1}"
  done
done

# Never leave broken files behind after exhausting attempts.
delete_failed_files

if [ "${#NEED_RETRY_EPS[@]}" -eq 0 ]; then
  echo "all requested episodes verified OK"
  exit 0
fi

echo "FAILED after $ATTEMPTS attempt(s) for episode(s): ${NEED_RETRY_EPS[*]}" >&2
echo "broken files were deleted; see log: $LOG" >&2
exit 1
