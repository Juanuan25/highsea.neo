# shellcheck shell=bash
# declarr installs TRaSH-style quality profiles whose "Banned Groups" custom
# format also bans releases that have no release group (a negated "." spec).
# Some shows only have such releases, so the operator can keep them eligible.
# This removes that one spec after every sync and leaves the named banned
# groups in place. Idempotent: it says so when there is nothing to change.

config=""

while [ $# -gt 0 ]; do
  case "$1" in
    --config)
      config="${2:-}"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$config" ]; then
  echo "usage: --config FILE" >&2
  exit 2
fi

if [ ! -f "$config" ]; then
  echo "no $config"
  exit 1
fi

for app in sonarr radarr; do
  url=$(jq -r --arg app "$app" '.[$app].declarr.url // empty' "$config")
  key=$(jq -r --arg app "$app" '.[$app].config.host.apiKey // empty' "$config")
  if [ -z "$url" ] || [ -z "$key" ]; then
    continue
  fi

  formats=$(curl -fsS -m 30 -H "X-Api-Key: $key" "$url/api/v3/customformat" || true)
  if [ -z "$formats" ]; then
    echo "$app: could not read the custom formats"
    continue
  fi

  id=$(jq -r '[.[] | select(.name == "Banned Groups")][0].id // empty' <<<"$formats")
  if [ -z "$id" ]; then
    echo "$app: no Banned Groups custom format"
    continue
  fi

  format=$(jq -c --argjson id "$id" '.[] | select(.id == $id)' <<<"$formats")
  no_group=$(jq -r '[.specifications[] | select(.negate == true and ([.fields[] | select(.name == "value") | .value] | index(".")))] | length' <<<"$format")
  if [ "$no_group" = "0" ]; then
    echo "$app: releases without a group are already allowed"
    continue
  fi

  body=$(jq -c 'del(.specifications[] | select(.negate == true and ([.fields[] | select(.name == "value") | .value] | index("."))))' <<<"$format")
  code=$(
    curl -sS -m 30 -o /dev/null -w '%{http_code}' -X PUT \
      -H "X-Api-Key: $key" -H 'Content-Type: application/json' \
      --data-binary "$body" "$url/api/v3/customformat/$id"
  )
  if [ "$code" = "200" ] || [ "$code" = "202" ]; then
    echo "$app: releases without a group are now allowed"
  else
    echo "$app: the *arr answered $code while updating the custom format" >&2
  fi
done
