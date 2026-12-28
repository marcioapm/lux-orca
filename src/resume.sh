[ -n "$run" ] || die "no Run for this workspace"
state="$(lux get "$run" -o json | jq -r .state)"
[ "$state" = running ] || lux resume "$run" --wait >&2
wait_ready "$run"
trust_host "$run"
emit "$run" "$root"
