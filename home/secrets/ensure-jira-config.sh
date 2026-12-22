#!/usr/bin/env bash
# Ask once for Jira Cloud connection details and store them outside the Nix
# store, in ~/.secrets/jira-url, jira-email and jira-api-token (mode 600).
# fish exports them at login as JIRA_URL, JIRA_EMAIL and JIRA_API_TOKEN.
# Pass --force to re-enter the details (Enter keeps the saved URL or email).
set -euo pipefail

secrets_dir="$HOME/.secrets"
url_file="$secrets_dir/jira-url"
email_file="$secrets_dir/jira-email"
token_file="$secrets_dir/jira-api-token"
force=0

if [ "${1:-}" = "--force" ]; then
  force=1
elif [ "$#" -gt 0 ]; then
  echo "usage: $0 [--force]" >&2
  exit 2
fi

read_value() {
  if [ -s "$1" ]; then
    cat "$1"
  fi
}

url="$(read_value "$url_file")"
email="$(read_value "$email_file")"
have_token=0
if [ -s "$token_file" ]; then
  have_token=1
fi

if [ "$force" -eq 0 ] && [ -n "$url" ] && [ -n "$email" ] && [ "$have_token" -eq 1 ]; then
  chmod 600 "$url_file" "$email_file" "$token_file"
  exit 0
fi

if [ ! -t 0 ]; then
  hint="jira-token"
  if [ "$force" -eq 1 ]; then
    hint="$hint --force"
  fi
  echo "jira: connection details are not set in $secrets_dir; run '$hint' from a terminal." >&2
  exit 1
fi

echo "Jira Cloud details are stored in $secrets_dir, outside this repo." >&2

if [ -n "$url" ]; then
  printf 'Jira base URL [%s]: ' "$url" >&2
else
  printf 'Jira base URL (https://yourteam.atlassian.net): ' >&2
fi
if ! IFS= read -r input; then
  echo >&2
  echo "Aborted." >&2
  exit 1
fi
url="${input:-$url}"

if [ -z "$url" ]; then
  echo "A base URL is required." >&2
  exit 1
fi
# Accept a bare host and strip trailing slashes, so REST paths can be appended.
case "$url" in
  http://* | https://*) ;;
  *) url="https://$url" ;;
esac
while [ "${url%/}" != "$url" ]; do
  url="${url%/}"
done

if [ -n "$email" ]; then
  printf 'Jira account email [%s]: ' "$email" >&2
else
  printf 'Jira account email: ' >&2
fi
if ! IFS= read -r input; then
  echo >&2
  echo "Aborted." >&2
  exit 1
fi
email="${input:-$email}"

if [ -z "$email" ]; then
  echo "An account email is required." >&2
  exit 1
fi

printf 'Jira API token (input hidden, create one at https://id.atlassian.com/manage-profile/security/api-tokens): ' >&2
if ! IFS= read -r -s token; then
  echo >&2
  echo "Aborted." >&2
  exit 1
fi
echo >&2

if [ -z "$token" ]; then
  echo "Empty token; nothing saved." >&2
  exit 1
fi

umask 077
mkdir -p "$secrets_dir"
chmod 700 "$secrets_dir"
printf '%s\n' "$url" > "$url_file"
printf '%s\n' "$email" > "$email_file"
printf '%s\n' "$token" > "$token_file"
chmod 600 "$url_file" "$email_file" "$token_file"
unset token

echo "Saved. New fish shells export JIRA_URL, JIRA_EMAIL and JIRA_API_TOKEN; 'jira-token' also exports them in the current one." >&2
