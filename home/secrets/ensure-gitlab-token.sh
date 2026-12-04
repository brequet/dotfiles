#!/usr/bin/env bash
# Ask once for a GitLab personal access token and store it outside the Nix
# store, in ~/.secrets/gitlab-token (mode 600). fish exports it at login as
# GITLAB_TOKEN, which glab reads. Pass --force to replace an existing token.
set -euo pipefail

key_file="$HOME/.secrets/gitlab-token"
force=0

if [ "${1:-}" = "--force" ]; then
  force=1
elif [ "$#" -gt 0 ]; then
  echo "usage: $0 [--force]" >&2
  exit 2
fi

if [ -s "$key_file" ] && [ "$force" -eq 0 ]; then
  chmod 600 "$key_file"
  exit 0
fi

if [ ! -t 0 ]; then
  hint="gitlab-token"
  if [ "$force" -eq 1 ]; then
    hint="$hint --force"
  fi
  echo "gitlab: run '$hint' from a terminal to set the token at $key_file." >&2
  exit 1
fi

if [ "$force" -eq 1 ] && [ -s "$key_file" ]; then
  prompt="New GitLab personal access token (replacing the saved one)"
else
  prompt="GitLab personal access token (scopes: api, write_repository)"
fi

printf '%s, input hidden, stored at %s: ' "$prompt" "$key_file" >&2
if ! IFS= read -r -s key; then
  echo >&2
  echo "Aborted." >&2
  exit 1
fi
echo >&2

if [ -z "$key" ]; then
  echo "Empty token; nothing saved." >&2
  exit 1
fi

umask 077
mkdir -p "$(dirname "$key_file")"
chmod 700 "$(dirname "$key_file")"
printf '%s\n' "$key" > "$key_file"
chmod 600 "$key_file"
unset key

echo "Saved. New fish shells export GITLAB_TOKEN; 'gitlab-token' also exports it in the current one." >&2
