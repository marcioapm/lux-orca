[ -n "$run" ] || die "no Run for this workspace"
settle "$run"
root="$(printf '%s' "$got" | jq -er '.spec.git.repositories[0].path')" || die "Run $run has no repository"
case "$state" in
  stopped | failed | succeeded | lost) lux resume "$run" >&2 ;;
esac
wait_ready "$run"
emit "$run" "$root"
