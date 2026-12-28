#!/bin/sh
# Builds recipes/lux.json: Orca runs recipe commands from the user's
# repository, not the plugin's folder, so the scripts are inlined.
set -eu
cd "$(dirname "$0")/src"
for s in "common.sh create.sh" "common.sh lifecycle.sh suspend.sh" "common.sh lifecycle.sh resume.sh" "common.sh lifecycle.sh destroy.sh"; do
  # shellcheck disable=SC2086
  cat $s | sh -n
done
jq -n --rawfile c common.sh --rawfile l lifecycle.sh --rawfile create create.sh \
  --rawfile suspend suspend.sh --rawfile resume resume.sh --rawfile destroy destroy.sh '{
  schemaVersion: 1, id: "lux", name: "Lux",
  description: "An isolated container on lux, stopped while the workspace sleeps.",
  create: ($c + $create), suspend: ($c + $l + $suspend),
  resume: ($c + $l + $resume), destroy: ($c + $l + $destroy) }' > ../recipes/lux.json
