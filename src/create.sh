umask 077
mkdir -p "$conf"
[ -f "$key" ] || ssh-keygen -q -t ed25519 -N '' -C lux-orca -f "$key"
url="$(git -C "${ORCA_REPO_PATH:?missing}" remote get-url origin)" || die "the repository has no origin remote"
# lux clones over HTTPS only: turn an SSH remote into its HTTPS form.
case "$url" in
  https://* | http://*) url="$(printf '%s' "$url" | sed -E 's#^(https?://)[^/@]*@#\1#')" ;;
  ssh://*/* | [!/.]*:*)
    case "$url" in
      ssh://*) rest="${url#ssh://}"; path="${rest#*/}"; host="${rest%%/*}"; host="${host##*@}"; host="${host%%:*}" ;;
      *://*) die "cannot clone $url: use an HTTPS or SSH remote" ;;
      *) path="${url#*:}"; host="${url%%:*}"; host="${host##*@}" ;;
    esac
    host="$(ssh -G -- "$host" | sed -n 's/^hostname //p')" # an alias in ~/.ssh/config
    [ "$host" != ssh.github.com ] || host=github.com
    url="https://$host/${path#/}" ;;
  *) die "cannot clone $url: use an HTTPS or SSH remote" ;;
esac
# The GitHub token goes to GitHub only.
case "$url" in https://github.com/*) git_token="$GH_TOKEN" ;; *) git_token='' ;; esac
name="$(basename "$url" .git)"
root="/workspace/repos/$name"
# Runs as the container's workload: sshd is started per connection by lux exec.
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
  git config --global credential.https://github.com.helper "!gh auth git-credential"
fi
[ -z "${ORCA_LUX_GIT_NAME:-}" ] || git config --global user.name "$ORCA_LUX_GIT_NAME"
[ -z "${ORCA_LUX_GIT_EMAIL:-}" ] || git config --global user.email "$ORCA_LUX_GIT_EMAIL"
if [ -n "${LLMPROXY_API_KEY:-}" ] && [ -n "${ORCA_LUX_LLM_URL:-}" ]; then
  # Every agent takes its key from the environment; none is written to the home.
  export ANTHROPIC_BASE_URL="$ORCA_LUX_LLM_URL" ANTHROPIC_AUTH_TOKEN="$LLMPROXY_API_KEY"
  export AGY_LLM_GATEWAY_URL="$ORCA_LUX_LLM_URL" AGY_LLM_GATEWAY_API_KEY="$LLMPROXY_API_KEY"
  export AGY_LLM_GATEWAY_WIRE_PROTOCOL=genai AGY_LLM_GATEWAY_MODELS="$ORCA_LUX_AGY_MODELS"
  export OPENCODE_CONFIG_CONTENT="$(jq -nc --arg u "$ORCA_LUX_LLM_URL/v1" "{enabled_providers: [\"anthropic\", \"openai\"],
    provider: ([\"anthropic\", \"openai\"] | map({(.): {options: {baseURL: \$u, apiKey: \"{env:LLMPROXY_API_KEY}\"}}}) | add)}")"
  mkdir -p "$HOME/.codex"
  [ -f "$HOME/.codex/config.toml" ] || printf "%s\n" "model_provider = \"llmproxy\"" "" "[model_providers.llmproxy]" \
    "name = \"LLM Proxy\"" "base_url = \"$ORCA_LUX_LLM_URL/v1\"" "env_key = \"LLMPROXY_API_KEY\"" "wire_api = \"responses\"" \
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
  printf "SetEnv \"PATH=%s\"" "$PATH"
  for v in XDG_CACHE_HOME NPM_CONFIG_CACHE UV_CACHE_DIR DISABLE_AUTOUPDATER DISABLE_TELEMETRY DISABLE_ERROR_REPORTING OPENCODE_DISABLE_AUTOUPDATE \
    GH_TOKEN LLMPROXY_API_KEY ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN OPENCODE_CONFIG_CONTENT \
    AGY_LLM_GATEWAY_URL AGY_LLM_GATEWAY_API_KEY AGY_LLM_GATEWAY_WIRE_PROTOCOL AGY_LLM_GATEWAY_MODELS; do
    eval "x=\${$v:-}"
    [ -z "$x" ] || printf " \"%s=%s\"" "$v" "$(printf %s "$x" | sed "s/[\\\\\"]/\\\\&/g")"
  done
  echo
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
containerfile="FROM $(setting image ghcr.io/marcioapm/luxmux:0.4.0)
USER root
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server && rm -rf /etc/ssh/ssh_host_* /var/lib/apt/lists/* && ln -sfn /home/agent/.lux-orca/machine-id /etc/machine-id
USER agent"
spec="$(jq -n --arg name "orca/${ORCA_WORKSPACE_NAME:-$name}" --arg instance "$instance" \
    --arg cf "$containerfile" --arg start "$start" --arg stop "$stop" --arg pub "$(cat "$key.pub")" \
    --arg llm "${LLMPROXY_API_KEY:+$(setting llm_url '')}" --arg agy "$(setting agy_models 'claude-haiku-4-5,gemini-3.1-flash-lite')" \
    --arg gitname "$(git -C "$ORCA_REPO_PATH" config user.name || true)" \
    --arg gitemail "$(git -C "$ORCA_REPO_PATH" config user.email || true)" \
    --argjson hasllm "$([ -n "${LLMPROXY_API_KEY:-}" ] && echo true || echo false)" \
    --argjson clone "$([ -n "$git_token" ] && echo true || echo false)" \
    --argjson hasgh "$([ -n "${GH_TOKEN:-}" ] && echo true || echo false)" \
    --arg url "$url" --arg root "$root" \
    --arg pool "$(setting pool ondemand-amd64)" --arg size "$(setting size od-2-amd64)" \
    --arg egress "$(setting egress 'github.com *.github.com *.githubusercontent.com registry.npmjs.org nodejs.org *.ubuntu.com deb.debian.org *.anthropic.com claude.ai *.openai.com chatgpt.com')" '{
      name: $name[0:200], labels: { app: "lux-orca", "orca-instance": $instance },
      image: { build: { containerfile: $cf } },
      workload: { adapter: "generic", command: ["sh", "-c", $start],
        beforeStop: { command: ["sh", "-c", $stop], timeout: "10s" } },
      env: { ORCA_LUX_PUBLIC_KEY: $pub, ORCA_LUX_LLM_URL: ($llm | rtrimstr("/")), ORCA_LUX_AGY_MODELS: $agy,
             ORCA_LUX_GIT_NAME: $gitname, ORCA_LUX_GIT_EMAIL: $gitemail },
      # Names only: lux run reads the values from its environment, so no argv holds one.
      secrets: ((if $hasllm then [{ name: "LLMPROXY_API_KEY", value: "${LLMPROXY_API_KEY}", as: "env" }] else [] end)
        + (if $hasgh then [{ name: "GH_TOKEN", value: "${GH_TOKEN}", as: "env" }] else [] end)
        + (if $clone then [{ name: "ORCA_LUX_GIT_TOKEN", value: "${ORCA_LUX_GIT_TOKEN}", as: "none" }] else [] end)),
      git: { repositories: [{ name: "repo", url: $url, path: $root }
        + (if $clone then { credential: "ORCA_LUX_GIT_TOKEN" } else {} end)] },
      volumes: [ { name: "workspace", path: "/workspace", kind: "state" },
                 { name: "home", path: "/home/agent", kind: "state" } ],
      resources: { size: $size }, placement: { pool: $pool }, resumePolicy: "auto",
      network: { egress: (($egress | split(" ")) + [$llm | capture("^https?://(?<h>[^/:]+)").h]
        | map(select(. != "")) | unique | map({ host: . })) } }')"
# Orca gives every create its own instance id, so the key only guards a resend.
run="$(printf '%s' "$spec" | lux run -f - --idempotency-key "orca-$instance" -o json | jq -r '.id // empty')"
[ -n "$run" ] || die "lux did not return a Run"
echo "lux: Run $run" >&2
wait_ready "$run"
trust_host "$run"
emit "$run" "$root"
