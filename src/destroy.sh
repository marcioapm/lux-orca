[ -n "$run" ] || { echo "lux: nothing to remove" >&2; exit 0; }
lux terminate "$run" >&2
forget_host "$run"
