payload="$(cat)"
run="$(printf '%s' "$payload" | jq -r '.recipeResult.userData.resourceId // empty')"
if [ -z "$run" ]; then # create never returned: its Run, if any, has the instance's label
  instance="$(printf '%s' "$payload" | jq -er .instanceId)" || die "Orca named no workspace"
  runs="$(lux ls -l "orca-instance=$instance" -o json)" || die "could not list Runs"
  run="$(printf '%s' "$runs" | jq -r '.[0].id // empty')"
fi
