#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

container="${HEKA_CONTAINER_CLI:-$(command -v container || true)}"
if [[ -z "$container" && -x /usr/local/bin/container ]]; then container=/usr/local/bin/container; fi
if [[ -z "$container" || ! -x "$container" ]]; then
  echo "error: Apple's container CLI is missing. Install it from https://github.com/apple/container/releases, then run this script again." >&2
  exit 1
fi

output=Tests/fixtures/container
image="${1:-docker.io/library/debian:bookworm-slim}"
name="heka-fixture-$(uuidgen | cut -c1-8 | tr '[:upper:]' '[:lower:]')"
mkdir -p "$output"

cleanup() {
  "$container" stop "$name" >/dev/null 2>&1 || true
  "$container" delete --force "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT

"$container" --version > "$output/version.txt"
"$container" system version --format json > "$output/system-version.json"
"$container" system status --format json > "$output/system-status.json"

"$container" create --name "$name" --label heka.environment=fixture "$image" \
  /bin/sh -c "trap 'exit 0' TERM INT HUP; while :; do sleep 3600 & wait \$!; done" >/dev/null
"$container" start "$name" >/dev/null

"$container" list --all --format json > "$output/ls.json"
"$container" inspect "$name" > "$output/inspect.json"

echo "Recorded $("$container" --version) fixtures in $output. Remove the UNVERIFIED note from $output/README.md, then run ./Tests/run.sh."
