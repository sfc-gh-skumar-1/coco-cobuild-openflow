#!/bin/bash
# Deploy or update one pod's Openflow MySQL CDC connector from pods/<pod>/pod.yaml.
#   deploy_pod.sh pods/pod02/pod.yaml [--dry-run | --offline]
#   --dry-run : print the SQL; only read-only SHOW runs against Snowflake
#   --offline : print the SQL with no Snowflake connection at all (used by PR checks in CI)
# New connector : CREATE FROM DEFINITION -> wait -> PUT -> COMMIT -> wait -> START -> wait
# Existing      : ADD LIVE VERSION FROM LAST -> wait -> PUT -> COMMIT -> wait -> START -> wait
# A real deploy only runs from a clean `main` that matches origin/main, i.e. after the PR
# was reviewed and merged. ALLOW_UNREVIEWED=1 bypasses this for break-glass fixes.
set -euo pipefail
POD_YAML=${1:?usage: deploy_pod.sh pods/<pod>/pod.yaml [--dry-run|--offline]}
MODE=${2:-}
DRY=""; [[ "$MODE" == "--dry-run" || "$MODE" == "--offline" ]] && DRY=1
HERE=$(cd "$(dirname "$0")" && pwd)
R="python3 $HERE/render_config.py $POD_YAML"
get() { $R --get "$1"; }

POD=$(get pod_id); CONN=$(get connection); DB=$(get of_db); SC=$(get of_schema)
RT=$(get runtime); DEF=$(get connector_definition); NAME=$(get connector_name)
DISPLAY=$(get display_name); JAR=$(get driver_jar)
FQ="$DB.$SC.$NAME"
[[ "$NAME" =~ ^[A-Za-z0-9_]+$ ]] || { echo "bad connector_name: $NAME"; exit 1; }
BUILD="build/$POD"; mkdir -p "$BUILD"
$R "$BUILD/config.json" >/dev/null

if [[ -z "$DRY" && "${ALLOW_UNREVIEWED:-}" != "1" ]]; then
  BRANCH=$(git rev-parse --abbrev-ref HEAD)
  [[ "$BRANCH" == "main" ]] || { echo "!! deploy from main after the PR is merged (on '$BRANCH'). Use --dry-run to preview."; exit 1; }
  git fetch -q origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "!! local main differs from origin/main: git pull first"; exit 1; }
  git ls-files --error-unmatch "$POD_YAML" >/dev/null 2>&1 || { echo "!! $POD_YAML is not committed: open a PR for it first"; exit 1; }
  git diff --quiet HEAD -- "$POD_YAML" || { echo "!! $POD_YAML has uncommitted edits: open a PR for them first"; exit 1; }
fi

JAR_PATH=""
for d in "$(dirname "$POD_YAML")" pods/pod01; do [[ -f "$d/$JAR" ]] && { JAR_PATH="$d/$JAR"; break; }; done
if [[ -z "$JAR_PATH" ]]; then
  [[ "$MODE" == "--offline" ]] || { echo "driver JAR $JAR not found in $(dirname "$POD_YAML") or pods/pod01"; exit 1; }
  JAR_PATH="pods/pod01/$JAR"   # JARs are gitignored, so CI only checks the name
fi

run() {
  echo ">> $1"
  [[ -n "$DRY" ]] || snow sql -c "$CONN" -q "$1" >/dev/null
}
wait_stable() { run "SELECT SYSTEM\$WAIT_FOR_STABLE_OPENFLOW_CONNECTORS(600, '$FQ')"; }

if [[ "$MODE" == "--offline" ]]; then
  EXISTS=unknown
else
  EXISTS=$(snow sql -c "$CONN" --format JSON -q "SHOW OPENFLOW CONNECTORS LIKE '$NAME' IN SCHEMA $DB.$SC" \
    | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')
fi

if [[ "$EXISTS" == "0" ]]; then
  echo "== $NAME is new: creating from definition $DEF"
  run "CREATE OPENFLOW CONNECTOR IF NOT EXISTS $FQ IN RUNTIME $DB.$SC.$RT FROM DEFINITION $DEF DISPLAY_NAME = '${DISPLAY//\'/}'"
elif [[ "$EXISTS" == "unknown" ]]; then
  echo "== offline: the deploy picks CREATE FROM DEFINITION if $NAME is new, else:"
  run "ALTER OPENFLOW CONNECTOR $FQ ADD LIVE VERSION FROM LAST"
else
  echo "== $NAME exists: starting a new live version"
  run "ALTER OPENFLOW CONNECTOR $FQ ADD LIVE VERSION FROM LAST"
fi
wait_stable   # PUT before stable fails with "Live version cannot be modified"

DEST="snow://openflow_connector/$FQ/versions/live/"   # directory, not the file
run "PUT 'file://$PWD/$JAR_PATH' '$DEST' AUTO_COMPRESS = FALSE OVERWRITE = TRUE"
run "PUT 'file://$PWD/$BUILD/config.json' '$DEST' AUTO_COMPRESS = FALSE OVERWRITE = TRUE"

trap 'echo "!! failed before COMMIT. To discard: ALTER OPENFLOW CONNECTOR '"$FQ"' ABORT;"' ERR
run "ALTER OPENFLOW CONNECTOR $FQ COMMIT"
trap - ERR
wait_stable
run "ALTER OPENFLOW CONNECTOR $FQ START"
run "SELECT SYSTEM\$WAIT_FOR_OPENFLOW_CONNECTOR_STATUS(900, 'RUNNING', '$FQ')"

[[ -n "$DRY" ]] && { echo "(${MODE#--}: nothing executed)"; exit 0; }
snow sql -c "$CONN" -q "SHOW OPENFLOW CONNECTORS LIKE '$NAME' IN SCHEMA $DB.$SC ->> SELECT \"name\", \"status\" FROM \$1"
