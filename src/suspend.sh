[ -n "$run" ] || die "no Run for this workspace"
lux stop "$run" --wait >&2
