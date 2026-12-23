#!/usr/bin/env bash
# =============================================================================
# seed-store-data.sh — load one sample store into the endpoint setup-capella.sh made.
#
# Run it AFTER setup-capella.sh has finished:
#
#   source provision.env && ./seed-store-data.sh              # load, or refresh the dates
#   source provision.env && ./seed-store-data.sh --dry-run    # print what it would send, send nothing
#   source provision.env && ./seed-store-data.sh --no-proposals
#
# What it does, through the App Services Admin REST API (no cluster database user needed):
#   1. Gives 'bob' the 'stores' channel, so his phone gets products, bays and trucks.
#   2. Creates the 'driver' role and the driver 'marcus' (truck TRK-101), for the cold-chain flow.
#   3. Writes capella/seed/store-001.json: 11 products, 11 stock records, 10 bays, 2 trucks,
#      1 delivery, and 4 sample proposals of the kind an agent workflow would write after approval.
#
# SAFE TO RE-RUN: every document is written by id, replacing the previous copy. Delivery ETA,
# truck pings and proposal dates are relative to now, so re-run it to make the data current.
# It only writes the ids in the seed file; phone counts and anything else are left alone.
#
# Needs: jq, curl, and provision.env as setup-capella.sh left it (it holds the resolved project,
# cluster and App Service ids and the generated Admin Credential password).
# =============================================================================

set -euo pipefail

dry_run=false
with_proposals=true
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=true ;;
    --no-proposals) with_proposals=false ;;
    -h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

_seed_dir="$(cd "$(dirname "$0")" && pwd)"
seed_file="${SEED_FILE:-${_seed_dir}/../capella/seed/store-001.json}"
[[ -f "$seed_file" ]] || { echo "❌ Seed file not found: $seed_file" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "❌ jq is required: brew install jq" >&2; exit 1; }

# Dates relative to now, worked out in jq so macOS and Linux behave the same.
stamped=$(jq '
  (now | floor) as $n
  | { "@@NOW@@":      ($n | todate),
      "@@PING@@":     ($n - 180 | todate),
      "@@HOUR_AGO@@": ($n - 3600 | todate),
      "@@PICKED@@":   ($n - 5400 | todate),
      "@@CREATED@@":  ($n - 7200 | todate),
      "@@ETA@@":      ($n + 10800 | todate),
      "@@TODAY@@":    ($n | strflocaltime("%Y-%m-%d")) } as $t
  | del(._about)
  | walk(if type == "string"
         then reduce ($t | to_entries[]) as $e (.; gsub($e.key; $e.value))
         else . end)
' "$seed_file")

collections="catalog counts locations trucks shipments"
$with_proposals && collections="$collections proposals"

if $dry_run; then
  echo "Dry run: nothing is sent." >&2
  for coll in $collections; do
    n=$(jq --arg c "$coll" '.[$c] | length' <<<"$stamped")
    echo "── inventory.${coll}: ${n} documents" >&2
    jq -c --arg c "$coll" '.[$c][]' <<<"$stamped"
  done
  exit 0
fi

# Reuse setup-capella.sh's configuration and its api() helper without running its main().
_SOURCED_FOR_TEARDOWN=true
# shellcheck source=./setup-capella.sh
source "${_seed_dir}/setup-capella.sh"
trap - ERR
validate_config

project_id="${RESOLVED_PROJECT_ID:-${CB_PROJECT_ID:-}}"
cluster_id="${RESOLVED_CLUSTER_ID:-${CB_CLUSTER_ID:-}}"
app_service_id="${RESOLVED_APP_SERVICE_ID:-}"
if [[ -z "$project_id" || -z "$cluster_id" || -z "$app_service_id" ]]; then
  echo "❌ provision.env has no RESOLVED_PROJECT_ID / RESOLVED_CLUSTER_ID / RESOLVED_APP_SERVICE_ID." >&2
  echo "   Run 'source provision.env && ./setup-capella.sh' to the end first, then" >&2
  echo "   'source provision.env' again (setup writes those ids into the file) and re-run this." >&2
  exit 1
fi
if [[ -z "${APPSVC_ADMIN_PASS:-}" ]]; then
  echo "❌ APPSVC_ADMIN_PASS is empty. Run 'source provision.env' again: setup-capella.sh" >&2
  echo "   generated it and saved it to the file after your shell had read the blank value." >&2
  exit 1
fi

org_id=$(get_org_id)
endpoint_path="/organizations/${org_id}/projects/${project_id}/clusters/${cluster_id}/appservices/${app_service_id}/appEndpoints/${CB_ENDPOINT_NAME}"
endpoint=$(api GET "$endpoint_path")
admin_url=$(jq -r '.adminURL // empty' <<<"$endpoint")
state=$(jq -r '.state // "unknown"' <<<"$endpoint")
if [[ -z "$admin_url" ]]; then
  echo "❌ App Endpoint '${CB_ENDPOINT_NAME}' has no admin URL. Is setup-capella.sh finished?" >&2
  exit 1
fi
admin_url="${admin_url%/}"
admin_root="${admin_url%/*}"          # https://<host>:<port>, without the endpoint name
scope="${COLLECTIONS%%/*}"            # every pair shares one scope, e.g. inventory
echo "Endpoint '${CB_ENDPOINT_NAME}' is ${state}. Admin REST API: ${admin_url}"

# admin METHOD URL [BODY] → prints "<http code>\t<body>"
admin() {
  local method="$1" url="$2" body="${3:-}" raw
  local args=(-s -X "$method" "$url" -u "${APPSVC_ADMIN_USER}:${APPSVC_ADMIN_PASS}" -H "Accept: application/json")
  [[ -n "$body" ]] && args+=(-H "Content-Type: application/json" -d "$body")
  raw=$(curl "${args[@]}" -w $'\nHTTPSTATUS:%{http_code}') || true
  local out="${raw%$'\n'HTTPSTATUS:*}"
  printf '%s\t%s' "${raw##*HTTPSTATUS:}" "${out//$'\n'/}"
}

collection_access() {   # collection_access CHANNELS_JSON [only these collections...]
  local channels="$1"; shift
  local only=" $* " ca="{}" pair coll
  for pair in $COLLECTIONS; do
    coll="${pair##*/}"
    [[ "$only" != "  " && "$only" != *" $coll "* ]] && continue
    ca=$(jq --arg s "${pair%%/*}" --arg c "$coll" --argjson ch "$channels" '.[$s][$c].admin_channels = $ch' <<<"$ca")
  done
  echo "$ca"
}

# ── 1. bob: add the 'stores' channel ─────────────────────────────────────────
echo ""
echo "👥 Users and roles"
res=$(admin GET "${admin_url}/_user/bob")
if [[ "${res%%$'\t'*}" != "200" ]]; then
  echo "❌ App User 'bob' not found (HTTP ${res%%$'\t'*}). Run setup-capella.sh first." >&2
  exit 1
fi
bob_body=$(jq -n --argjson ca "$(collection_access '["bob","crew-a","store-001","stores"]')" '{name:"bob", collection_access:$ca}')
res=$(admin PUT "${admin_url}/_user/bob" "$bob_body")
echo "   bob: channels bob, crew-a, store-001, stores — HTTP ${res%%$'\t'*}"

# ── 2. driver role and marcus ────────────────────────────────────────────────
res=$(admin POST "${admin_url}/_role/" '{"name":"driver"}')
case "${res%%$'\t'*}" in
  201) echo "   role driver: created" ;;
  409) echo "   role driver: already there" ;;
  *)   echo "   ⚠️  role driver: HTTP ${res%%$'\t'*} ${res#*$'\t'}" ;;
esac
marcus_pass="${MARCUS_PASS:-${BOB_PASS:-Password1!}}"
marcus_body=$(jq -n --arg p "$marcus_pass" --argjson ca "$(collection_access '["truck-TRK-101"]' coldchain trucks)" \
  '{name:"marcus", password:$p, admin_roles:["driver"], collection_access:$ca}')
res=$(admin POST "${admin_url}/_user/" "$marcus_body")
if [[ "${res%%$'\t'*}" == "409" ]]; then
  res=$(admin PUT "${admin_url}/_user/marcus" "$marcus_body")
fi
echo "   marcus: role driver, channel truck-TRK-101 on coldchain and trucks — HTTP ${res%%$'\t'*}"

# ── 3. documents ─────────────────────────────────────────────────────────────
failed=0
for coll in $collections; do
  keyspace="${admin_root}/${CB_ENDPOINT_NAME}.${scope}.${coll}"
  total=$(jq --arg c "$coll" '.[$c] | length' <<<"$stamped")
  ok=0
  echo ""
  echo "📦 ${scope}.${coll}: ${total} documents"
  # One jq call per collection: three lines per document (id, URL-encoded id, body without _id).
  while IFS= read -r id && IFS= read -r id_uri && IFS= read -r body; do
    url="${keyspace}/${id_uri}"
    res=$(admin PUT "$url" "$body")
    code="${res%%$'\t'*}"
    if [[ "$code" == "409" ]]; then   # already there: replace the current revision
      res=$(admin GET "$url")
      if [[ "${res#*$'\t'}" =~ \"_rev\":\"([^\"]+)\" ]]; then
        res=$(admin PUT "${url}?rev=${BASH_REMATCH[1]}" "$body")
        code="${res%%$'\t'*}"
      fi
    fi
    if [[ "$code" == "200" || "$code" == "201" ]]; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
      echo "   ⚠️  ${id}: HTTP ${code} ${res#*$'\t'}"
    fi
  done < <(jq -r --arg c "$coll" '.[$c][] | ._id, (._id | @uri), (del(._id) | tojson)' <<<"$stamped")
  echo "   ✅ ${ok} of ${total} written"
done

echo ""
if (( failed > 0 )); then
  echo "❌ ${failed} document(s) were refused. A 403 names the access rule that refused it;"
  echo "   a 404 on every document of one collection means the endpoint does not link it"
  echo "   (check COLLECTIONS in provision.env, then re-run setup-capella.sh)."
  exit 1
fi
echo "Done. In the app: Model & sync → sign in as bob, set the crew to store-001."
echo "Driver view: sign in as marcus, crew truck-TRK-101."
