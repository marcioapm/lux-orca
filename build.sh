#!/bin/sh
# Builds recipes/lux.json: Orca runs recipe commands from the user's
# repository, not the plugin's folder, so the scripts are inlined.
set -eu
cd "$(dirname "$0")/src"
new="$(mktemp)"
trap 'rm -f "$new"' EXIT
jq -n --rawfile c common.sh --rawfile s secrets.sh --rawfile l lifecycle.sh --rawfile create create.sh \
  --rawfile suspend suspend.sh --rawfile resume resume.sh --rawfile destroy destroy.sh '{
  schemaVersion: 1, id: "lux", name: "Lux",
  description: "An isolated container on lux, stopped while the workspace sleeps.",
  create: ($c + $s + $create), suspend: ($c + $l + $suspend),
  resume: ($c + $s + $l + $resume), destroy: ($c + $l + $destroy) }' > "$new"
for step in create suspend resume destroy; do jq -r ".$step" "$new" | sh -n; done
cat "$new" > ../recipes/lux.json
