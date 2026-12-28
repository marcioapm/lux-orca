payload="$(cat)"
run="$(printf '%s' "$payload" | jq -r '.recipeResult.userData.resourceId // empty')"
root="$(printf '%s' "$payload" | jq -r '.recipeResult.userData.projectRoot // empty')"
[ -n "$run" ] || run="$(find_run)" || die "could not list Runs"
