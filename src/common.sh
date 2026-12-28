# lux recipe for Orca. POSIX sh; stdout is only the result JSON.
set -eu
PATH="$PATH:$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin"
die() { echo "lux: $*" >&2; exit 1; }
for tool in lux jq ssh ssh-keygen git; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is not installed or not on PATH"
done
conf="${XDG_CONFIG_HOME:-$HOME/.config}/lux-orca"
key="$conf/id_ed25519"
setting() { # NAME DEFAULT: a key of config.json, else the default
  if [ -f "$conf/config.json" ]; then
    jq -r --arg k "$1" --arg d "$2" '.[$k] // $d' "$conf/config.json"
  else printf '%s\n' "$2"; fi
}
# An operator key must name the tenant new Runs belong to.
tenant="$(setting tenant "${LUX_TENANT:-}")"
[ -z "$tenant" ] || export LUX_TENANT="$tenant"
instance="${ORCA_VM_INSTANCE_ID:?missing}"
# Secrets come only from this file, never from whatever Orca's environment holds.
# lux keeps none of them, so every resume supplies them again, by name.
secrets="$conf/secrets.env"
LLMPROXY_API_KEY='' GH_TOKEN='' ORCA_LUX_GIT_TOKEN=''
if [ -f "$secrets" ]; then
  open="$(find -L "$secrets" \( -perm -040 -o -perm -020 -o -perm -010 -o -perm -004 -o -perm -002 -o -perm -001 \))" ||
    die "could not check the permissions of $secrets"
  [ -z "$open" ] || die "$secrets is readable by others: chmod 600 it"
  secret() { sed -n "s/^$1=//p" "$secrets" | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"; }
  LLMPROXY_API_KEY="$(secret LLMPROXY_API_KEY)"
  GH_TOKEN="$(secret GH_TOKEN)"
  ORCA_LUX_GIT_TOKEN="$GH_TOKEN"
  export LLMPROXY_API_KEY GH_TOKEN ORCA_LUX_GIT_TOKEN
fi
state_of() { lux get "$1" -o json | jq -r .state; }
wait_ready() { # RUN: running, with sshd's configuration written
  lux wait "$1" --state running,stopped,failed,succeeded,lost,terminated --timeout 15m >&2 || true
  state="$(state_of "$1")"
  if [ "$state" != running ]; then
    lux logs "$1" 2>/dev/null | tail -n 40 >&2 || true
    die "Run $1 is $state: $(lux get "$1" -o json | jq -r '.stateReason // "no reason given"')"
  fi
  n=0
  until lux exec -T "$1" -- test -s /tmp/lux-orca/sshd_config </dev/null >/dev/null 2>&1; do
    n=$((n + 1))
    if [ "$n" -ge 30 ]; then
      lux logs "$1" 2>/dev/null | tail -n 40 >&2 || true
      die "Run $1 did not become ready"
    fi
    sleep 2
  done
}
emit() { # RUN ROOT: the recipe result
  jq -n --arg run "$1" --arg root "$2" --arg key "$key" --arg lux "$(command -v lux)" '{
    schemaVersion: 1,
    connection: { type: "ssh", projectRoot: $root, target: {
      label: ("lux " + $run), host: $run, port: 22, username: "agent",
      identityFile: $key, identitiesOnly: true,
      proxyCommand: ("\u0027" + $lux + "\u0027 exec -T " + $run +
        " -- /usr/sbin/sshd -i -f /tmp/lux-orca/sshd_config") } },
    userData: { provider: "lux", resourceId: $run } }'
}
known="$HOME/.ssh/known_hosts"
forget_host() { # RUN
  [ -f "$known" ] || return 0
  ssh-keygen -F "$1" -f "$known" >/dev/null 2>&1 || return 0
  ssh-keygen -R "$1" -f "$known" >/dev/null 2>&1
}
trust_host() { # RUN: record its host key, read through lux rather than off the wire
  pub="$(lux exec -T "$1" -- cat /home/agent/.lux-orca/host.pub </dev/null | cut -d' ' -f1,2)"
  case "$pub" in ssh-ed25519\ *) ;; *) die "could not read the host key of $1" ;; esac
  if [ -f "$known" ] && ssh-keygen -F "$1" -f "$known" 2>/dev/null | grep -qF "${pub#* }"; then return 0; fi
  forget_host "$1"
  mkdir -p "$HOME/.ssh"
  if [ -s "$known" ] && [ -n "$(tail -c 1 "$known")" ]; then echo >> "$known"; fi
  printf '%s %s\n' "$1" "$pub" >> "$known"
}
