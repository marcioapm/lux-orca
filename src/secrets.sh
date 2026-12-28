# Secrets come only from this file, never from whatever Orca's environment holds.
# lux keeps none of them, so every resume supplies them again, by name.
secrets="$conf/secrets.env"
if [ -f "$secrets" ]; then
  case "$(ls -lL "$secrets")" in ????------*) ;; *) die "$secrets is readable by others: chmod 600 it" ;; esac
fi
secret() { # NAME: its value, or nothing
  [ -f "$secrets" ] || return 0
  sed -n "s/^$1=//p" "$secrets" | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"
}
LLMPROXY_API_KEY="$(secret LLMPROXY_API_KEY)"
export LLMPROXY_API_KEY GH_TOKEN='' ORCA_LUX_GIT_TOKEN=''
# URL: set the token for its repository, by owner: GH_TOKEN_<owner>, else the gh
# login github_accounts names for that owner, asked for now, else GH_TOKEN.
github_token() {
  case "$1" in https://github.com/*/*) ;; *) return 0 ;; esac
  owner="${1#https://github.com/}"
  owner="$(printf '%s' "${owner%%/*}" | tr '[:upper:]' '[:lower:]')"
  case "$owner" in *[!a-z0-9_-]*) die "unexpected GitHub owner in $1" ;; esac
  GH_TOKEN="$(secret "GH_TOKEN_$owner")"
  if [ -z "$GH_TOKEN" ] && [ -f "$conf/config.json" ]; then
    account="$(jq -r --arg o "$owner" '.github_accounts // {} | with_entries(.key |= ascii_downcase)[$o] // empty' "$conf/config.json")"
    if [ -n "$account" ]; then
      GH_TOKEN="$(env -u GH_TOKEN -u GITHUB_TOKEN gh auth token --hostname github.com --user "$account")" ||
        die "gh has no token for $account (github_accounts, $owner): run gh auth login"
    fi
  fi
  [ -n "$GH_TOKEN" ] || GH_TOKEN="$(secret GH_TOKEN)"
  # lux keeps a git credential out of the container, so the clone needs its own name.
  ORCA_LUX_GIT_TOKEN="$GH_TOKEN"
}
