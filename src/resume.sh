[ -n "$run" ] || die "no Run for this workspace"
root="$(lux get "$run" -o json | jq -er '.spec.git.repositories[0].path')" || die "Run $run has no repository"
[ "$(state_of "$run")" != stopping ] || lux wait "$run" --state stopped,failed,succeeded,lost,terminated --timeout 5m >&2 || true
case "$(state_of "$run")" in
  stopped | failed | succeeded | lost) lux resume "$run" --wait >&2 ;;
esac
wait_ready "$run"
trust_host "$run"
emit "$run" "$root"
