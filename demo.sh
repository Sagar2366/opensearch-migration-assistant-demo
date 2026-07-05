#!/bin/bash
# ══════════════════════════════════════════════════════════════
#  OpenSearch Migration Assistant — LIVE DEMO DRIVER
#  Usage: ./demo.sh            (interactive menu)
#         ./demo.sh 3          (run a single step and exit)
#
#  Each step prints WHAT we're doing, the COMMAND, then the OUTPUT.
#  Prereq: Kind cluster 'ma' deployed (see DEMO-RUNBOOK.md Part 0).
# ══════════════════════════════════════════════════════════════

CTX="kind-ma"
NS="ma"
POD="migration-console-0"
CONFIG_FILE="$(cd "$(dirname "$0")" && pwd)/demo-workflow-config.yaml"

BOLD=$(tput bold 2>/dev/null); DIM=$(tput dim 2>/dev/null)
GREEN=$(tput setaf 2 2>/dev/null); CYAN=$(tput setaf 6 2>/dev/null)
YELLOW=$(tput setaf 3 2>/dev/null); RESET=$(tput sgr0 2>/dev/null)

say()  { echo; echo "${BOLD}${CYAN}▶ $1${RESET}"; }
cmd()  { echo "${DIM}\$ $1${RESET}"; }
con()  { kubectl --context "$CTX" -n "$NS" exec "$POD" -- "$@"; }

step_0() {
  say "Pre-flight: is the whole Migration Assistant running on this laptop?"
  cmd "kubectl -n ma get pods"
  kubectl --context "$CTX" -n "$NS" get pods
}

step_1() {
  say "Enter the command center: console version"
  cmd "console --version"
  con console --version
  say "Can the console reach both clusters?"
  cmd "console clusters connection-check"
  con console clusters connection-check
}

step_2() {
  say "PRE-STAGE (run before the talk, not live): load workflow config + credentials"
  cmd "kubectl -n ma cp demo-workflow-config.yaml $POD:/tmp/demo-config.yaml"
  kubectl --context "$CTX" -n "$NS" cp "$CONFIG_FILE" "$POD:/tmp/demo-config.yaml"
  cmd "workflow configure edit --stdin < /tmp/demo-config.yaml"
  kubectl --context "$CTX" -n "$NS" exec -i "$POD" -- bash -c 'workflow configure edit --stdin < /tmp/demo-config.yaml' || true
  cmd "workflow configure credentials create --stdin source-creds / target-creds (admin:admin)"
  kubectl --context "$CTX" -n "$NS" exec -i "$POD" -- bash -c '
    echo "admin:admin" | workflow configure credentials create --stdin source-creds 2>/dev/null
    echo "admin:admin" | workflow configure credentials create --stdin target-creds 2>/dev/null
    workflow configure credentials list'
}

step_3() {
  say "Show the DECLARED migration: this source, this target, snapshot to S3"
  cmd "workflow configure view   (active lines only)"
  kubectl --context "$CTX" -n "$NS" exec "$POD" -- bash -c \
    "workflow configure view | grep -vE '^\s*#' | grep -v '^$'"
}

step_4() {
  say "Seed 1000 documents on the SOURCE (built-in generator — no live JSON typing)"
  cmd "console clusters generate-data --cluster source --index-name products --num-docs 1000"
  con console clusters generate-data --cluster source --index-name products --num-docs 1000
}

step_5() {
  say "The 'BEFORE' photo: source has data, target is empty"
  cmd "console clusters cat-indices --refresh"
  con console clusters cat-indices --refresh
}

step_6() {
  # Guard: stale Completed resources from a previous run make submit a
  # silent no-op (Argo sees "already done" and skips everything).
  if con workflow reset --list 2>/dev/null | grep -q "(Completed)"; then
    echo "${YELLOW}⚠ Found COMPLETED migration resources from a previous run —"
    echo "  submitting now would be a no-op. Cleaning them first...${RESET}"
    con workflow reset --all --cascade
    kubectl --context "$CTX" -n "$NS" delete workflow migration-workflow 2>/dev/null || true
  fi
  say "🚀 THE ONE COMMAND: hand the whole migration to Argo"
  cmd "workflow submit"
  con workflow submit
}

step_7() {
  say "Watch Argo do the work (re-run this step as it progresses)"
  cmd "workflow status"
  con workflow status
}

step_8() {
  phase=$(con workflow status 2>/dev/null | grep "Phase:" | head -1 | awk '{print $2}')
  if [ "$phase" = "Running" ]; then
    echo "${YELLOW}⚠ Migration is still RUNNING (takes ~6 min total)."
    echo "  Re-run step 7 until Phase: Succeeded, then come back to step 8.${RESET}"
    return
  fi
  say "The 'AFTER' photo: verify the migration on the TARGET"
  cmd "console clusters cat-indices --refresh"
  con console clusters cat-indices --refresh
  cmd "console clusters curl target /products/_count"
  con console clusters curl target /products/_count
  echo
  cmd "console clusters curl target /products/_search?size=1"
  con console clusters curl target /products/_search?size=1
}

step_r() {
  say "RESET for rehearsal: wipe migration state + indices on both clusters"
  echo "${YELLOW}This clears the demo data. Type y to continue:${RESET}"
  read -r ans
  if [ "$ans" != "y" ] && [ "$ans" != "Y" ]; then
    echo "${YELLOW}✗ NOT reset (you must type 'y'). Demo state is unchanged.${RESET}"
    return
  fi
  cmd "workflow reset --all --cascade"
  con workflow reset --all --cascade
  cmd "console clusters clear-indices --cluster source/target --acknowledge-risk"
  con console clusters clear-indices --cluster source --acknowledge-risk
  con console clusters clear-indices --cluster target --acknowledge-risk
  cmd "kubectl -n ma delete workflow migration-workflow"
  kubectl --context "$CTX" -n "$NS" delete workflow migration-workflow 2>/dev/null || echo "(no workflow object — already clean)"
  echo "${GREEN}Reset complete. Demo starts fresh from step 4.${RESET}"
}

step_f() {
  say "FIX after Docker/laptop restart: restore registry /etc/hosts on kind nodes"
  for node in ma-control-plane ma-worker ma-worker2; do
    gw=$(docker exec "$node" sh -c "ip route show default | awk '/default/ {print \$3}'")
    docker exec "$node" sh -c "grep -q docker-registry /etc/hosts || echo \"$gw docker-registry\" >> /etc/hosts"
    echo "  $node -> $(docker exec "$node" grep docker-registry /etc/hosts)"
  done
  echo "${GREEN}Done. Delete any ImagePullBackOff pods so they retry.${RESET}"
}

step_s() {
  say "ONE-TIME SETUP: clone repo, create Kind cluster, build images, install everything"
  echo "${YELLOW}First run takes ~30 min (image builds). Continue? [y/N]${RESET}"
  read -r ans; [ "$ans" = "y" ] || { echo "Skipped."; return; }

  DEMO_DIR="$HOME/opensearch-migration-demo"
  # This machine's gotchas (see DEMO-RUNBOOK.md):
  #  - Datadog squats on ports 5000-5002 -> registry on 5010
  #  - Helm 4 hangs on this chart -> force Helm 3
  export EXTERNAL_REGISTRY_PORT="${EXTERNAL_REGISTRY_PORT:-5010}"
  export PATH="/opt/homebrew/opt/helm@3/bin:$PATH"

  for c in docker kind kubectl helm java; do
    command -v "$c" >/dev/null || { echo "❌ $c not found (brew install $c)"; return; }
  done
  docker info >/dev/null 2>&1 || { echo "❌ Docker daemon not running. Start Docker Desktop."; return; }
  helm version --short 2>/dev/null | grep -q "^v3" || { echo "❌ Helm 3 not found (brew install helm@3)"; return; }

  cmd "git clone opensearch-project/opensearch-migrations -> $DEMO_DIR"
  [ -d "$DEMO_DIR" ] || git clone --depth 1 \
    https://github.com/opensearch-project/opensearch-migrations.git "$DEMO_DIR"

  cmd "EXTERNAL_REGISTRY_PORT=$EXTERNAL_REGISTRY_PORT bash kindTesting.sh   (Helm 3 forced via PATH)"
  ( cd "$DEMO_DIR/deployment/k8s" && bash kindTesting.sh )

  say "Waiting for the migration console"
  kubectl --context "$CTX" -n "$NS" rollout status statefulset/migration-console --timeout=10m
  kubectl --context "$CTX" -n "$NS" get pods
  echo "${GREEN}Setup complete. Next: ./demo.sh 2  (load config + credentials)${RESET}"
}

menu() {
  echo
  echo "${BOLD}══ OpenSearch Migration Assistant — Demo Steps ══${RESET}"
  echo "  0) Pre-flight: show all pods"
  echo "  1) Console version + connection check"
  echo "  2) PRE-STAGE: load config + credentials   ${DIM}(before the talk)${RESET}"
  echo "  3) Show the declared migration config"
  echo "  4) Generate 1000 docs on source"
  echo "  5) BEFORE: cat-indices (source full, target empty)"
  echo "  6) 🚀 workflow submit"
  echo "  7) Watch: workflow status                 ${DIM}(re-run as it goes)${RESET}"
  echo "  8) AFTER: verify target (indices, count, search)"
  echo "  r) Reset demo (between rehearsals)"
  echo "  f) Fix registry after Docker restart"
  echo "  s) One-time SETUP: build the whole environment ${DIM}(~30 min first run)${RESET}"
  echo "  q) Quit"
  echo
}

run_step() {
  case "$1" in
    0|1|2|3|4|5|6|7|8) "step_$1" ;;
    r|R) step_r ;;
    f|F) step_f ;;
    s|S) step_s ;;
    q|Q) exit 0 ;;
    *) echo "Unknown option: $1" ;;
  esac
}

if [ $# -ge 1 ]; then
  run_step "$1"
  exit 0
fi

while true; do
  menu
  printf "${BOLD}Step> ${RESET}"
  read -r choice
  run_step "$choice"
  echo
  printf "${DIM}(press Enter for menu)${RESET}"
  read -r _
done
