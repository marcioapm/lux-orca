# Secrets come only from this file, never from whatever Orca's environment holds.
# lux keeps none of them, so every resume supplies them again, by name.
secrets="$conf/secrets.env"
export LLMPROXY_API_KEY='' GH_TOKEN='' ORCA_LUX_GIT_TOKEN=''
if [ -f "$secrets" ]; then
  case "$(ls -lL "$secrets")" in ????------*) ;; *) die "$secrets is readable by others: chmod 600 it" ;; esac
  secret() { sed -n "s/^$1=//p" "$secrets" | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"; }
  LLMPROXY_API_KEY="$(secret LLMPROXY_API_KEY)"
  GH_TOKEN="$(secret GH_TOKEN)"
  # lux keeps a git credential out of the container, so the clone needs its own name.
  ORCA_LUX_GIT_TOKEN="$GH_TOKEN"
fi
