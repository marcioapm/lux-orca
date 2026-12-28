# lux recipe for Orca. POSIX sh; stdout is only the result JSON.
set -eu
umask 077
PATH="$PATH:$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin:/home/linuxbrew/.linuxbrew/bin"
die() { echo "lux: $*" >&2; exit 1; }
for tool in lux jq ssh ssh-keygen git; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is not installed or not on PATH"
done
conf="${XDG_CONFIG_HOME:-$HOME/.config}/lux-orca"
key="$conf/id_ed25519"
known="$HOME/.ssh/known_hosts"
setting() { # NAME DEFAULT: a key of config.json, else the default
  if [ -f "$conf/config.json" ]; then
    jq -r --arg k "$1" --arg d "$2" '.[$k] // $d' "$conf/config.json"
  else printf '%s\n' "$2"; fi
}
# An operator key must name the tenant new Runs belong to.
tenant="$(setting tenant "${LUX_TENANT:-}")"
[ -z "$tenant" ] || export LUX_TENANT="$tenant"
settle() { # RUN: wait until it runs or rests; sets got (the Run) and state
  got="$(lux wait "$1" --state running,stopped,failed,succeeded,lost,terminated --timeout 15m -o json)" ||
    got="$(lux get "$1" -o json)"
  state="$(printf '%s' "$got" | jq -r .state)"
}
give_up() { # RUN WHY
  lux logs "$1" 2>/dev/null | tail -n 40 >&2 || true
  die "Run $1 $2"
}
wait_ready() { # RUN: running, with sshd's configuration written; pins its host key
  settle "$1"
  [ "$state" = running ] || give_up "$1" "is $state: $(printf '%s' "$got" | jq -r '.stateReason // "no reason given"')"
  n=0
  # The host key is read through lux rather than off the wire.
  until pub="$(lux exec -T "$1" -- sh -c 'n=0
    until [ -s /tmp/lux-orca/sshd_config ]; do n=$((n + 1)); [ "$n" -lt 10 ] || exit 1; sleep 0.2; done
    cut -d" " -f1,2 /home/agent/.lux-orca/host.pub' </dev/null 2>/dev/null)"; do
    n=$((n + 1))
    [ "$n" -lt 30 ] || give_up "$1" "did not become ready"
    sleep 1
  done
  case "$pub" in ssh-ed25519\ *) ;; *) die "could not read the host key of $1" ;; esac
  # A Run's id and host key never change, so an entry is only ever added.
  ssh-keygen -F "$1" -f "$known" >/dev/null 2>&1 && return 0
  mkdir -p "$HOME/.ssh"
  if [ -s "$known" ] && [ -n "$(tail -c 1 "$known")" ]; then echo >> "$known"; fi
  printf '%s %s\n' "$1" "$pub" >> "$known"
}
emit() { # RUN ROOT: the recipe result
  jq -n --arg run "$1" --arg root "$2" --arg key "$key" --arg lux "$(command -v lux)" '{
    schemaVersion: 1,
    connection: { type: "ssh", projectRoot: $root, target: {
      label: ("lux " + $run), host: $run, port: 22, username: "agent",
      identityFile: $key, identitiesOnly: true,
      proxyCommand: (($lux | @sh) + " exec -T " + $run +
        " -- /usr/sbin/sshd -i -f /tmp/lux-orca/sshd_config") } },
    userData: { provider: "lux", resourceId: $run } }'
}
