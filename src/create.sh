mkdir -p "$conf"
if [ ! -f "$key" ]; then
  # Two first creates may run at once: ln keeps whichever key is in place first.
  new="$(mktemp -d "$conf/key.XXXXXX")"
  ssh-keygen -q -t ed25519 -N '' -C lux-orca -f "$new/key"
  ln "$new/key" "$key" 2>/dev/null || [ -f "$key" ] || die "could not write $key"
  rm -rf "$new"
fi
pub="$(ssh-keygen -y -f "$key" </dev/null)" || die "could not read $key"
url="$(git -C "${ORCA_REPO_PATH:?missing}" remote get-url origin)" || die "the repository has no origin remote"
# lux clones over HTTPS only: turn an SSH remote into its HTTPS form.
dest=''
case "$url" in
  https://* | http://*) url="$(printf '%s' "$url" | sed -E 's#^(https?://)[^/@]*@#\1#')" ;;
  ssh://*/*) path="${url#ssh://*/}"; dest="${url%"/$path"}" ;;
  *://* | /* | .*) die "cannot clone $url: use an HTTPS or SSH remote" ;;
  *:*) path="${url#*:}"; dest="${url%%:*}" ;;
  *) die "cannot clone $url: use an HTTPS or SSH remote" ;;
esac
if [ -n "$dest" ]; then
  host="$(ssh -G -- "$dest" | sed -n 's/^hostname //p')" # resolves aliases in ~/.ssh/config
  [ "$host" != ssh.github.com ] || host=github.com
  url="https://$host/${path#/}"
fi
# The GitHub token goes to GitHub only.
case "$url" in https://github.com/*) ;; *) ORCA_LUX_GIT_TOKEN='' ;; esac
name="$(basename "$url" .git)"
root="/workspace/repos/$name"
# The Run's workload. sshd is not a daemon here: lux exec starts one per connection.
start='set -eu
umask 077
d=/tmp/lux-orca
mkdir -p "$d" "$HOME/.lux-orca"
[ -f "$HOME/.lux-orca/host" ] || ssh-keygen -q -t ed25519 -N "" -f "$HOME/.lux-orca/host"
# /etc/machine-id links here. Orca will not start over the lock of a server it
# cannot place, so the identity has to follow the home volume between hosts.
[ -s "$HOME/.lux-orca/machine-id" ] || tr -d - < /proc/sys/kernel/random/uuid > "$HOME/.lux-orca/machine-id"
printf "%s\n" "$ORCA_LUX_PUBLIC_KEY" > "$d/authorized_keys"
if [ -n "${GH_TOKEN:-}" ]; then
  git config --global --replace-all credential.https://github.com.helper "!gh auth git-credential"
fi
[ -z "$ORCA_LUX_GIT_NAME" ] || git config --global --replace-all user.name "$ORCA_LUX_GIT_NAME"
[ -z "$ORCA_LUX_GIT_EMAIL" ] || git config --global --replace-all user.email "$ORCA_LUX_GIT_EMAIL"
if [ -n "${ANTHROPIC_BASE_URL:-}" ]; then
  # Every agent takes its key from the environment; none is written to the home.
  export ANTHROPIC_AUTH_TOKEN="$LLMPROXY_API_KEY" AGY_LLM_GATEWAY_API_KEY="$LLMPROXY_API_KEY"
  mkdir -p "$HOME/.codex"
  [ -f "$HOME/.codex/config.toml" ] || printf "%s\n" "model_provider = \"llmproxy\"" "" "[model_providers.llmproxy]" \
    "name = \"LLM Proxy\"" "base_url = \"$ANTHROPIC_BASE_URL/v1\"" "env_key = \"LLMPROXY_API_KEY\"" "wire_api = \"responses\"" \
    > "$HOME/.codex/config.toml"
  [ -f "$HOME/.claude.json" ] || echo "{\"hasCompletedOnboarding\":true}" > "$HOME/.claude.json"
fi
{
  echo "HostKey $HOME/.lux-orca/host"
  echo "AuthorizedKeysFile $d/authorized_keys"
  echo "UsePAM no"
  echo "PasswordAuthentication no"
  echo "KbdInteractiveAuthentication no"
  echo "StrictModes no"
  echo "PidFile none"
  echo "Subsystem sftp internal-sftp"
  # sshd gives a session none of its own environment: pass the Run'"'"'s on.
  jq -rn "env | del(.HOME, .PWD, .OLDPWD, .SHLVL, ._, .TERM) | to_entries
    | map(\"\(.key)=\(.value)\" | tojson) | \"SetEnv \" + join(\" \")"
} > "$d/sshd_config.new"
/usr/sbin/sshd -t -f "$d/sshd_config.new"
mv "$d/sshd_config.new" "$d/sshd_config"
exec sleep infinity'
# Before every stop: let Orca's server exit cleanly, releasing its lock.
stop='for l in "$HOME"/.orca*/orcad.lock; do
  [ -f "$l" ] || continue
  p="$(jq -r .pid "$l")"
  kill -TERM "$p" 2>/dev/null || continue
  n=0
  while kill -0 "$p" 2>/dev/null && [ "$n" -lt 40 ]; do n=$((n + 1)); sleep 0.2; done
done'
containerfile="FROM $(setting image ghcr.io/marcioapm/luxmux:0.5.0)
USER root
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server && rm -rf /etc/ssh/ssh_host_* /var/lib/apt/lists/* && ln -sfn /home/agent/.lux-orca/machine-id /etc/machine-id
USER agent"
spec="$(jq -n --arg name "orca/${ORCA_WORKSPACE_NAME:-$name}" --arg instance "${ORCA_VM_INSTANCE_ID:?missing}" \
  --arg cf "$containerfile" --arg start "$start" --arg stop "$stop" --arg pub "$pub" \
  --arg llm "${LLMPROXY_API_KEY:+$(setting llm_url '')}" --arg agy "$(setting agy_models 'claude-haiku-4-5,gemini-3.1-flash-lite')" \
  --arg gitname "$(git -C "$ORCA_REPO_PATH" config user.name || true)" \
  --arg gitemail "$(git -C "$ORCA_REPO_PATH" config user.email || true)" \
  --arg url "$url" --arg root "$root" \
  --arg pool "$(setting pool ondemand-amd64)" --arg size "$(setting size od-2-amd64)" \
  --arg egress "$(setting egress 'github.com *.github.com *.githubusercontent.com registry.npmjs.org nodejs.org *.ubuntu.com deb.debian.org *.anthropic.com claude.ai *.openai.com chatgpt.com')" '
  ($llm | rtrimstr("/")) as $llm | {
    name: $name[0:50], labels: { app: "lux-orca", "orca-instance": $instance },
    image: { build: { containerfile: $cf } },
    workload: { adapter: "generic", command: ["sh", "-c", $start],
      beforeStop: { command: ["sh", "-c", $stop], timeout: "10s" } },
    env: ({ ORCA_LUX_PUBLIC_KEY: $pub, ORCA_LUX_GIT_NAME: $gitname, ORCA_LUX_GIT_EMAIL: $gitemail }
      + if $llm == "" then {} else {
          ANTHROPIC_BASE_URL: $llm, AGY_LLM_GATEWAY_URL: $llm,
          AGY_LLM_GATEWAY_WIRE_PROTOCOL: "genai", AGY_LLM_GATEWAY_MODELS: $agy,
          OPENCODE_CONFIG_CONTENT: ({ options: { baseURL: ($llm + "/v1"), apiKey: "{env:LLMPROXY_API_KEY}" } }
            | { enabled_providers: ["anthropic", "openai"], provider: { anthropic: ., openai: . } } | tojson) } end),
    # Names only: lux run reads the values from its environment, so no argv holds one.
    secrets: ["LLMPROXY_API_KEY", "GH_TOKEN", "ORCA_LUX_GIT_TOKEN" | select(env[.] != "")
      | { name: ., value: "${\(.)}", as: (if . == "ORCA_LUX_GIT_TOKEN" then "none" else "env" end) }],
    git: { repositories: [{ name: "repo", url: $url, path: $root }
      + if env.ORCA_LUX_GIT_TOKEN == "" then {} else { credential: "ORCA_LUX_GIT_TOKEN" } end] },
    volumes: [ { name: "workspace", path: "/workspace", kind: "state" },
               { name: "home", path: "/home/agent", kind: "state" } ],
    resources: { size: $size }, placement: { pool: $pool }, resumePolicy: "auto",
    network: { egress: (($egress | split(" ")) + [$llm | capture("^https?://(?<h>[^/:]+)").h]
      | map(select(. != "")) | unique | map({ host: . })) } }')"
run="$(printf '%s' "$spec" | lux run -f - --idempotency-key "orca-$ORCA_VM_INSTANCE_ID" -o json | jq -r '.id // empty')"
[ -n "$run" ] || die "lux did not return a Run"
echo "lux: Run $run" >&2
wait_ready "$run"
emit "$run" "$root"
