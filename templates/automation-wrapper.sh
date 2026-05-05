#!/usr/bin/env bash
set -euo pipefail

AUTOMATION_NAME="{{AUTOMATION_NAME}}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG_DIR="$ROOT_DIR/tmp"
LOG_FILE="$LOG_DIR/${AUTOMATION_NAME}-$(date '+%Y%m%d-%H%M%S').log"

mkdir -p "$LOG_DIR"

log() {
  printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOG_FILE" >&2
}

run_step() {
  local label="$1"
  shift

  log "starting: $label"
  "$@" 2>&1 | tee -a "$LOG_FILE"
  local exit_code="${PIPESTATUS[0]}"

  if [[ "$exit_code" -ne 0 ]]; then
    log "failed: $label exited with $exit_code"
    return "$exit_code"
  fi

  log "finished: $label"
}

main() {
  log "automation started: $AUTOMATION_NAME"

  # Replace this example with the commands you want to automate.
  run_step "print current directory" pwd
  run_step "list files" ls -la

  log "automation finished: $AUTOMATION_NAME"
}

main "$@"
