# shellcheck shell=bash
# Seerr stores the quality profile of each *arr server as an id. declarr
# writes the profile *name* and leaves the id at the placeholder 0: it only
# resolves the id during its own sync, and that runs once, before Seerr is set
# up. A Seerr that was set up earlier (or restored from a backup) keeps 0, and
# every new request then fails in the *arr with
# "'Quality Profile Id' must be greater than '0'".
#
# This resolves the id by name through the *arr API and writes it through
# Seerr's API, which applies it live and saves settings.json itself.

settings=""
seerr_url=""

while [ $# -gt 0 ]; do
  case "$1" in
    --settings)
      settings="${2:-}"
      shift 2
      ;;
    --seerr-url)
      seerr_url="${2:-}"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$settings" ]; then
  echo "usage: --settings FILE --seerr-url URL" >&2
  exit 2
fi

if [ -z "$seerr_url" ]; then
  echo "Seerr has no public URL, skipping the quality profile check"
  exit 0
fi

if [ ! -f "$settings" ]; then
  echo "Seerr has not written $settings yet"
  exit 0
fi

api_key=$(jq -r '.main.apiKey // empty' "$settings")
if [ -z "$api_key" ]; then
  echo "Seerr has no API key yet"
  exit 0
fi

fixed=0
for app in sonarr radarr; do
  entry=$(jq -c --arg app "$app" '.[$app][0] // empty' "$settings")
  [ -n "$entry" ] || continue

  profile_id=$(jq -r '.activeProfileId // 0' <<<"$entry")
  [ "$profile_id" = "0" ] || continue

  profile_name=$(jq -r '.activeProfileName // empty' <<<"$entry")
  arr_url=$(jq -r '.externalUrl // empty' <<<"$entry")
  arr_key=$(jq -r '.apiKey // empty' <<<"$entry")
  if [ -z "$profile_name" ] || [ -z "$arr_url" ] || [ -z "$arr_key" ]; then
    echo "$app: no profile name, URL or API key in Seerr's settings, skipping"
    continue
  fi

  resolved=$(
    curl -fsS -m 20 -H "X-Api-Key: $arr_key" "$arr_url/api/v3/qualityprofile" |
      jq -r --arg name "$profile_name" '[.[] | select(.name == $name)][0].id // empty' || true
  )
  if [ -z "$resolved" ]; then
    echo "$app: no quality profile named '$profile_name'"
    continue
  fi

  body=$(jq -c --argjson id "$resolved" 'del(.id) | .activeProfileId = $id' <<<"$entry")
  code=$(
    curl -sS -m 20 -o /dev/null -w '%{http_code}' -X PUT \
      -H "X-Api-Key: $api_key" -H 'Content-Type: application/json' \
      --data-binary "$body" "$seerr_url/api/v1/settings/$app/0"
  )
  if [ "$code" = "200" ]; then
    echo "$app: quality profile '$profile_name' set to id $resolved"
    fixed=$((fixed + 1))
  else
    echo "$app: Seerr answered $code while setting the quality profile" >&2
  fi
done

if [ "$fixed" = "0" ]; then
  echo "Seerr quality profile ids are fine"
fi
