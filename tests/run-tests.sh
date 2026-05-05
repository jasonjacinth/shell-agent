#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="$ROOT_DIR/bin/shell-agent"
TEST_TMP="$ROOT_DIR/tmp/tests"

pass_count=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  pass_count=$((pass_count + 1))
  printf 'PASS: %s\n' "$*"
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"

  [[ "$haystack" == *"$needle"* ]] || fail "$label: expected to find '$needle'"
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"

  [[ "$haystack" != *"$needle"* ]] || fail "$label: did not expect to find '$needle'"
}

setup() {
  rm -rf "$TEST_TMP"
  mkdir -p "$TEST_TMP"
  rm -rf "$ROOT_DIR/tmp/logs"
  rm -rf "$ROOT_DIR/tmp/lock"
}

# ---------------------------------------------------------------------------
# Existing tests
# ---------------------------------------------------------------------------

test_help_and_version() {
  local output
  output="$("$CLI" help)"
  assert_contains "$output" "project-commit" "help output"
  assert_contains "$output" "logs extract" "help output"
  assert_contains "$output" "--timeout" "help output: --timeout flag"
  assert_contains "$output" "--retry" "help output: --retry flag"
  assert_contains "$output" "logs stats" "help output: logs stats"
  assert_contains "$output" "logs clean" "help output: logs clean"
  assert_contains "$output" "sysinfo" "help output: sysinfo"

  output="$("$CLI" version)"
  assert_contains "$output" "shell-agent" "version output"
  pass "help and version"
}

test_monitored_run_and_extract() {
  local output logs extract

  output="$("$CLI" run --name smoke --keyword failed -- bash -c 'echo ok; echo "failed item"; exit 0')"
  assert_contains "$output" "failed item" "run output"

  logs="$("$CLI" logs list)"
  assert_contains "$logs" "smoke-" "logs list"

  extract="$("$CLI" logs extract latest failed)"
  assert_contains "$extract" "failed item" "logs extract"
  pass "monitored run and keyword extraction"
}

test_template_generation() {
  local target="$TEST_TMP/generated-task.sh"
  local output

  output="$("$CLI" template new generated-task "$target" 2>&1)"
  assert_contains "$output" "created automation template" "template output"
  [[ -x "$target" ]] || fail "generated template should be executable"
  assert_contains "$(<"$target")" "generated-task" "generated template content"
  pass "template generation"
}

test_project_commit_dry_run() {
  command -v git >/dev/null 2>&1 || {
    printf 'SKIP: project-commit dry run requires git\n'
    return 0
  }

  local repo="$TEST_TMP/git-repo"
  local output

  mkdir -p "$repo"
  git -C "$repo" init >/dev/null 2>&1
  printf 'demo\n' > "$repo/demo.txt"

  output="$(cd "$repo" && "$CLI" project-commit --message "Add demo" --no-push --yes --dry-run 2>&1)"
  assert_contains "$output" "git add -A" "project-commit dry run"
  assert_contains "$output" "git commit -m" "project-commit dry run"
  pass "project-commit dry run"
}

# ---------------------------------------------------------------------------
# run: log header and footer
# ---------------------------------------------------------------------------

test_run_log_header_footer() {
  "$CLI" run --name footer-test -- bash -c 'echo hello' >/dev/null 2>&1

  local log_file content
  log_file="$("$CLI" logs list 2>/dev/null | grep 'footer-test' | tail -1)"
  [[ -n "$log_file" ]] || fail "footer test: no log file found"

  content="$(cat "$log_file")"
  assert_contains "$content" "starting run" "log: start marker present"
  assert_contains "$content" "run ended"   "log: end marker present"
  pass "run log header and footer"
}

# ---------------------------------------------------------------------------
# run: --timeout
# ---------------------------------------------------------------------------

test_run_timeout() {
  local combined exit_code

  # A command that sleeps longer than the timeout should produce exit code 124.
  combined="$("$CLI" run --name timeout-test --timeout 1 -- bash -c 'sleep 10' 2>&1)" || exit_code="$?"
  assert_contains "$combined" "timed out" "timeout: diagnostic message"
  [[ "${exit_code:-0}" -eq 124 ]] || fail "timeout: expected exit code 124, got ${exit_code:-0}"
  pass "run --timeout"
}

# ---------------------------------------------------------------------------
# run: --retry
# ---------------------------------------------------------------------------

test_run_retry() {
  local attempt_file="$TEST_TMP/retry-attempts.txt"
  printf '0\n' > "$attempt_file"

  # The command increments a counter on each attempt and succeeds on attempt 3.
  local output
  output="$(
    "$CLI" run --name retry-test --retry 2 -- bash -c "
      count=\$(cat '$attempt_file')
      count=\$((count + 1))
      printf '%s\n' \"\$count\" > '$attempt_file'
      if [[ \"\$count\" -lt 3 ]]; then
        printf 'attempt %s failed\n' \"\$count\"
        exit 1
      fi
      printf 'attempt %s succeeded\n' \"\$count\"
    " 2>&1
  )" || true

  assert_contains "$output" "succeeded" "retry: command eventually succeeded"
  assert_contains "$output" "will retry" "retry: retry message in stderr"

  local final_count
  final_count="$(cat "$attempt_file")"
  [[ "$final_count" -eq 3 ]] || fail "retry: expected 3 total attempts, got $final_count"
  pass "run --retry"
}

# ---------------------------------------------------------------------------
# run: --retry-delay (smoke only; no real sleep to keep suite fast)
# ---------------------------------------------------------------------------

test_run_retry_delay_flag_accepted() {
  # Verify the flag is parsed without error; use delay 0 so no real sleep occurs.
  "$CLI" run --name retry-delay-smoke --retry 1 --retry-delay 0 -- bash -c 'exit 0' >/dev/null 2>&1
  pass "run --retry-delay flag accepted"
}

# ---------------------------------------------------------------------------
# run: flock mutual exclusion
# ---------------------------------------------------------------------------

test_flock_mutex() {
  command -v flock >/dev/null 2>&1 || {
    printf 'SKIP: flock mutual exclusion test requires flock\n'
    return 0
  }

  # Start a slow instance that holds the lock, then attempt a second instance
  # with the same name; the second should fail immediately.
  "$CLI" run --name mutex-test -- bash -c 'sleep 3' >/dev/null 2>&1 &
  local bg_pid="$!"

  # Give the first instance time to acquire the lock.
  sleep 0.5

  local second_output second_exit
  second_exit=0
  second_output="$("$CLI" run --name mutex-test -- bash -c 'echo should-not-run' 2>&1)" \
    || second_exit="$?"

  assert_contains "$second_output" "already running" "flock: second instance rejected"
  [[ "$second_exit" -ne 0 ]] || fail "flock: second instance should have exited non-zero"

  wait "$bg_pid" 2>/dev/null || true
  pass "flock mutual exclusion"
}

# ---------------------------------------------------------------------------
# logs stats
# ---------------------------------------------------------------------------

test_logs_stats() {
  # Generate a log that contains known keywords, then inspect the stats table.
  "$CLI" run --name stats-test -- bash -c \
    'echo "error: something went wrong"; echo "warn: low disk"; echo "normal line"' \
    >/dev/null 2>&1 || true

  local output
  output="$("$CLI" logs stats latest 2>&1)"

  assert_contains "$output" "keyword" "stats: header row"
  assert_contains "$output" "count"   "stats: count column"
  assert_contains "$output" "error:"  "stats: error row"
  assert_contains "$output" "warn:"   "stats: warn row"
  pass "logs stats"
}

# ---------------------------------------------------------------------------
# logs clean
# ---------------------------------------------------------------------------

test_logs_clean_dry_run() {
  # Ensure dry-run completes without error even when no old logs are present.
  local output
  output="$("$CLI" logs clean --older-than 9999 --dry-run 2>&1)"
  assert_contains "$output" "dry run" "logs clean: dry-run message"
  pass "logs clean --dry-run"
}

test_logs_clean_deletes() {
  local old_log
  old_log="$(sa_logs_dir 2>/dev/null || printf '%s/logs\n' "$ROOT_DIR/tmp")"

  # Create a log file and backdate it by 2 days using touch -d.
  mkdir -p "$old_log"
  local fake_log="$old_log/old-test-19700101-000000.log"
  printf 'stale log\n' > "$fake_log"
  touch -d '2 days ago' "$fake_log" 2>/dev/null || touch -t 197001010000 "$fake_log"

  local output
  output="$("$CLI" logs clean --older-than 1 2>&1)"
  assert_contains "$output" "deleted" "logs clean: deleted message"
  [[ ! -f "$fake_log" ]] || fail "logs clean: stale log was not removed"
  pass "logs clean deletes old logs"
}

# ---------------------------------------------------------------------------
# sysinfo
# ---------------------------------------------------------------------------

test_sysinfo() {
  local output
  output="$("$CLI" sysinfo 2>&1)"

  assert_contains "$output" "kernel:"   "sysinfo: kernel line"
  assert_contains "$output" "hostname:" "sysinfo: hostname line"
  assert_contains "$output" "disk (/):" "sysinfo: disk line"
  assert_contains "$output" "memory:"   "sysinfo: memory line"
  pass "sysinfo"
}

# ---------------------------------------------------------------------------
# Helper used by test_logs_clean_deletes
# ---------------------------------------------------------------------------

sa_logs_dir() {
  printf '%s/tmp/logs\n' "$ROOT_DIR"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

main() {
  setup

  test_help_and_version
  test_monitored_run_and_extract
  test_template_generation
  test_project_commit_dry_run
  test_run_log_header_footer
  test_run_timeout
  test_run_retry
  test_run_retry_delay_flag_accepted
  test_flock_mutex
  test_logs_stats
  test_logs_clean_dry_run
  test_logs_clean_deletes
  test_sysinfo

  printf '%s tests passed\n' "$pass_count"
}

main "$@"
