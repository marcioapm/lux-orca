payload="$(cat)"
run="$(printf '%s' "$payload" | jq -r '.recipeResult.userData.resourceId // empty')"
if [ -z "$run" ]; then # an interrupted create: find the Run by its label
  runs="$(lux ls -l "orca-instance=$instance" -o json)" || die "could not list Runs"
  run="$(printf '%s' "$runs" | jq -r '[.[] | select(.state != "terminated")][0].id // empty')"
fi
