#!/usr/bin/env bash

# Shared functions for shell-agent. Keep this file dependency-light so the CLI
# stays useful on fresh machines with Bash, Git, and common Unix tools.

SA_VERSION="0.2.0"

# ---------------------------------------------------------------------------
# Error and info helpers
# ---------------------------------------------------------------------------

sa_die() {
  printf 'shell-agent: error: %s\n' "$*" >&2
  return 1
}

sa_info() {
  printf 'shell-agent: %s\n' "$*" >&2
}

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------

sa_usage() {
  cat <<'USAGE'
shell-agent - small Bash automation helpers

Usage:
  shell-agent help
  shell-agent version
  shell-agent project-commit [--message TEXT] [--push|--no-push] [--yes] [--dry-run]
  shell-agent run [--name NAME] [--keyword WORD]... [--timeout SECS]
                  [--retry N] [--retry-delay SECS] -- COMMAND [ARG...]
  shell-agent logs list
  shell-agent logs show [latest|LOG_FILE]
  shell-agent logs extract [latest|LOG_FILE] [KEYWORD...]
  shell-agent logs stats [latest|LOG_FILE]
  shell-agent logs clean [--older-than DAYS] [--dry-run]
  shell-agent sysinfo
  shell-agent template new NAME [PATH]

Examples:
  shell-agent project-commit
  shell-agent project-commit --message "Add log monitor" --push
  shell-agent run --name tests --keyword failed -- bash tests/run-tests.sh
  shell-agent run --name slow-job --timeout 30 -- ./slow-script.sh
  shell-agent run --name flaky --retry 3 --retry-delay 5 -- curl https://api.example.com/health
  shell-agent logs extract latest error failed timeout
  shell-agent logs stats latest
  shell-agent logs clean --older-than 7 --dry-run
  shell-agent sysinfo
  shell-agent template new backup-db scripts/backup-db.sh
USAGE
}

# ---------------------------------------------------------------------------
# Path helpers
# ---------------------------------------------------------------------------

sa_project_root() {
  if [[ -n "${SHELL_AGENT_PROJECT_ROOT:-}" ]]; then
    printf '%s\n' "$SHELL_AGENT_PROJECT_ROOT"
    return 0
  fi

  if [[ -n "${SA_ROOT:-}" ]]; then
    printf '%s\n' "$SA_ROOT"
    return 0
  fi

  pwd
}

sa_tmp_dir() {
  local root
  root="$(sa_project_root)"
  printf '%s/tmp\n' "$root"
}

sa_logs_dir() {
  printf '%s/logs\n' "$(sa_tmp_dir)"
}

sa_ensure_logs_dir() {
  mkdir -p "$(sa_logs_dir)" || return 1
}

sa_timestamp() {
  date '+%Y%m%d-%H%M%S'
}

sa_slug() {
  local value="${1:-run}"
  value="${value// /-}"
  value="$(printf '%s' "$value" | tr -cd 'A-Za-z0-9._-')"
  if [[ -z "$value" ]]; then
    value="run"
  fi
  printf '%s\n' "$value"
}

# ---------------------------------------------------------------------------
# Interactive helpers
# ---------------------------------------------------------------------------

sa_prompt() {
  local prompt="$1"
  local default="${2:-}"
  local reply

  if [[ -n "$default" ]]; then
    printf '%s [%s]: ' "$prompt" "$default" >&2
  else
    printf '%s: ' "$prompt" >&2
  fi

  if ! IFS= read -r reply; then
    return 1
  fi

  if [[ -z "$reply" ]]; then
    printf '%s\n' "$default"
  else
    printf '%s\n' "$reply"
  fi
}

sa_confirm() {
  local prompt="$1"
  local default="${2:-n}"
  local reply

  while true; do
    if [[ "$default" == "y" ]]; then
      printf '%s [Y/n]: ' "$prompt" >&2
    else
      printf '%s [y/N]: ' "$prompt" >&2
    fi

    if ! IFS= read -r reply; then
      return 1
    fi

    if [[ -z "$reply" ]]; then
      reply="$default"
    fi

    case "${reply,,}" in
      y|yes) return 0 ;;
      n|no)  return 1 ;;
      *)     sa_info "please answer yes or no" ;;
    esac
  done
}

sa_require_command() {
  command -v "$1" >/dev/null 2>&1 || sa_die "required command not found: $1"
}

# ---------------------------------------------------------------------------
# Git helpers
# ---------------------------------------------------------------------------

sa_git_has_staged_changes() {
  ! git diff --cached --quiet --exit-code
}

sa_git_has_any_changes() {
  [[ -n "$(git status --porcelain)" ]]
}

# ---------------------------------------------------------------------------
# project-commit
# ---------------------------------------------------------------------------

sa_project_commit() {
  local message=""
  local push_mode="ask"
  local assume_yes="false"
  local dry_run="false"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --message|-m)
        if [[ $# -lt 2 ]]; then
          sa_die "--message requires text"
          return 1
        fi
        message="$2"
        shift 2
        ;;
      --push)
        push_mode="yes"
        shift
        ;;
      --no-push)
        push_mode="no"
        shift
        ;;
      --yes|-y)
        assume_yes="true"
        shift
        ;;
      --dry-run)
        dry_run="true"
        shift
        ;;
      --help|-h)
        sa_usage
        return 0
        ;;
      *)
        sa_die "unknown project-commit option: $1"
        return 1
        ;;
    esac
  done

  sa_require_command git || return 1
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
    sa_die "project-commit must run inside a Git repository"
    return 1
  }

  if ! sa_git_has_any_changes; then
    sa_info "working tree has no changes to commit"
    return 0
  fi

  sa_info "current Git status:"
  git status --short >&2

  if ! sa_git_has_staged_changes; then
    if [[ "$assume_yes" == "true" ]] || sa_confirm "No staged changes found. Stage all changes with git add -A?" "y"; then
      if [[ "$dry_run" == "true" ]]; then
        printf 'git add -A\n'
      else
        git add -A || return 1
      fi
    else
      sa_die "nothing staged; stage files manually or allow shell-agent to stage them"
      return 1
    fi
  fi

  if [[ -z "$message" ]]; then
    message="$(sa_prompt "Commit message")" || return 1
  fi

  if [[ -z "$message" ]]; then
    sa_die "commit message cannot be empty"
    return 1
  fi

  if [[ "$dry_run" == "true" ]]; then
    printf 'git commit -m %q\n' "$message"
  else
    git commit -m "$message" || return 1
  fi

  case "$push_mode" in
    yes)
      if [[ "$dry_run" == "true" ]]; then
        printf 'git push\n'
      else
        git push || return 1
      fi
      ;;
    no)
      sa_info "skipping git push"
      ;;
    ask)
      if [[ "$assume_yes" == "true" ]] || sa_confirm "Push this commit now?" "n"; then
        if [[ "$dry_run" == "true" ]]; then
          printf 'git push\n'
        else
          git push || return 1
        fi
      else
        sa_info "commit created; push skipped"
      fi
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Keyword helpers
# ---------------------------------------------------------------------------

sa_default_keywords() {
  printf '%s\n' error warn failed failure exception traceback denied timeout
}

sa_keyword_regex() {
  local keywords=("$@")
  local regex=""
  local keyword

  if [[ ${#keywords[@]} -eq 0 ]]; then
    mapfile -t keywords < <(sa_default_keywords)
  fi

  for keyword in "${keywords[@]}"; do
    [[ -n "$keyword" ]] || continue
    if [[ -z "$regex" ]]; then
      regex="$keyword"
    else
      regex="$regex|$keyword"
    fi
  done

  printf '%s\n' "$regex"
}

sa_scan_log() {
  local log_file="$1"
  shift || true
  local regex

  [[ -f "$log_file" ]] || {
    sa_die "log file not found: $log_file"
    return 1
  }

  regex="$(sa_keyword_regex "$@")"
  if [[ -z "$regex" ]]; then
    sa_die "no keywords provided"
    return 1
  fi

  grep -Ein "$regex" "$log_file" || true
}

# ---------------------------------------------------------------------------
# run: EXIT trap handler
#
# This function must live at module scope because local variables do not
# survive past the function's return when an EXIT trap fires on process exit.
# _SA_RUN_LOG_FILE is set by sa_run_monitored before the trap is installed
# and cleared once the command completes normally.
# ---------------------------------------------------------------------------

_SA_RUN_LOG_FILE=""

_sa_run_exit_handler() {
  local code="$?"
  if [[ -n "$_SA_RUN_LOG_FILE" && -f "$_SA_RUN_LOG_FILE" ]]; then
    printf '[%s] shell-agent: run ended (exit: %s)\n' \
      "$(date '+%Y%m%d-%H%M%S')" "$code" >> "$_SA_RUN_LOG_FILE" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# run
# ---------------------------------------------------------------------------

sa_run_monitored() {
  local name="run"
  local keywords=()
  local timeout_secs=""
  local retry_count=0
  local retry_delay=0

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name)
        if [[ $# -lt 2 ]]; then
          sa_die "--name requires a value"
          return 1
        fi
        name="$2"
        shift 2
        ;;
      --keyword|-k)
        if [[ $# -lt 2 ]]; then
          sa_die "--keyword requires a value"
          return 1
        fi
        keywords+=("$2")
        shift 2
        ;;
      --timeout|-t)
        if [[ $# -lt 2 ]]; then
          sa_die "--timeout requires a value in seconds"
          return 1
        fi
        timeout_secs="$2"
        shift 2
        ;;
      --retry|-r)
        if [[ $# -lt 2 ]]; then
          sa_die "--retry requires a count"
          return 1
        fi
        retry_count="$2"
        shift 2
        ;;
      --retry-delay)
        if [[ $# -lt 2 ]]; then
          sa_die "--retry-delay requires a value in seconds"
          return 1
        fi
        retry_delay="$2"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      --help|-h)
        sa_usage
        return 0
        ;;
      *)
        break
        ;;
    esac
  done

  [[ $# -gt 0 ]] || {
    sa_die "run requires a command after --"
    return 1
  }

  sa_ensure_logs_dir || return 1

  local slug log_file lock_fd exit_code attempt
  slug="$(sa_slug "$name")"
  log_file="$(sa_logs_dir)/${slug}-$(sa_timestamp).log"
  lock_fd=""

  # Acquire an exclusive flock on a per-name lock file so two concurrent
  # invocations with the same --name cannot run simultaneously.
  # flock(1) is part of util-linux and standard on Linux; skip gracefully
  # on systems (e.g. macOS without brew util-linux) where it is absent.
  if command -v flock >/dev/null 2>&1; then
    local lock_dir lock_file_path
    lock_dir="$(sa_tmp_dir)/lock"
    lock_file_path="$lock_dir/${slug}.lock"
    mkdir -p "$lock_dir" || return 1
    # Open the lock file on an auto-allocated fd (Bash 4.1+), then attempt
    # a non-blocking exclusive lock.  If the lock is held, fail immediately.
    exec {lock_fd}>"$lock_file_path"
    if ! flock -n "$lock_fd"; then
      exec {lock_fd}>&-
      sa_die "another instance of '$name' is already running (lock: $lock_file_path)"
      return 1
    fi
  else
    sa_info "flock not available on this system; skipping mutual exclusion"
  fi

  # Register a module-level EXIT handler so the log always gets a footer,
  # even when the process is killed by SIGINT or SIGTERM.
  # INT and TERM are mapped to specific exit codes (130 and 143 respectively)
  # so that $? inside _sa_run_exit_handler is meaningful.
  _SA_RUN_LOG_FILE="$log_file"
  trap '_sa_run_exit_handler' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  sa_info "logging command output to $log_file"
  printf '[%s] shell-agent: starting run: %s\n' "$(sa_timestamp)" "$name" >> "$log_file"

  # Retry loop: attempt the command up to (retry_count + 1) times total.
  exit_code=0
  attempt=0

  while true; do
    attempt=$(( attempt + 1 ))

    if [[ "$attempt" -gt 1 ]]; then
      sa_info "retry attempt $((attempt - 1)) of $retry_count (delay: ${retry_delay}s)"
      printf '[%s] shell-agent: retry attempt %d of %d\n' \
        "$(sa_timestamp)" "$((attempt - 1))" "$retry_count" >> "$log_file"
      [[ "$retry_delay" -gt 0 ]] && sleep "$retry_delay"
    fi

    # Wrap with timeout(1) when requested; exit code 124 signals a timeout.
    if [[ -n "$timeout_secs" ]]; then
      timeout "$timeout_secs" "$@" 2>&1 | tee -a "$log_file"
    else
      "$@" 2>&1 | tee -a "$log_file"
    fi
    exit_code="${PIPESTATUS[0]}"

    if [[ "$exit_code" -eq 0 ]]; then
      break
    fi

    if [[ "$exit_code" -eq 124 && -n "$timeout_secs" ]]; then
      sa_info "command timed out after ${timeout_secs}s"
      printf '[%s] shell-agent: command timed out after %ss\n' \
        "$(sa_timestamp)" "$timeout_secs" >> "$log_file"
    fi

    # If retries remain and the command failed, loop again; otherwise stop.
    if [[ "$attempt" -le "$retry_count" && "$exit_code" -ne 0 ]]; then
      sa_info "command failed (exit $exit_code); will retry..."
    else
      break
    fi
  done

  sa_info "keyword summary:"
  sa_scan_log "$log_file" "${keywords[@]}" >&2 || true

  # Remove traps and write the footer on the normal completion path.
  # _sa_run_exit_handler handles the footer when the process exits abnormally.
  trap - EXIT INT TERM
  _SA_RUN_LOG_FILE=""
  printf '[%s] shell-agent: run ended (exit: %s)\n' "$(sa_timestamp)" "$exit_code" >> "$log_file"

  # Release the flock by closing the file descriptor.
  if [[ -n "$lock_fd" ]]; then
    exec {lock_fd}>&-
  fi

  if [[ "$exit_code" -ne 0 ]]; then
    if [[ "$exit_code" -eq 124 && -n "$timeout_secs" ]]; then
      sa_die "command timed out after ${timeout_secs}s (exit 124)"
      return 124
    fi
    sa_die "command exited with status $exit_code"
    return "$exit_code"
  fi

  sa_info "command completed successfully"
}

# ---------------------------------------------------------------------------
# Log resolution helpers
# ---------------------------------------------------------------------------

sa_latest_log() {
  local logs_dir
  logs_dir="$(sa_logs_dir)"
  [[ -d "$logs_dir" ]] || return 1

  local latest
  latest="$(find "$logs_dir" -type f -name '*.log' -print 2>/dev/null | sort | tail -n 1)"
  [[ -n "$latest" ]] || return 1
  printf '%s\n' "$latest"
}

sa_resolve_log_arg() {
  local requested="${1:-latest}"

  if [[ "$requested" == "latest" ]]; then
    sa_latest_log || {
      sa_die "no logs found"
      return 1
    }
    return 0
  fi

  if [[ -f "$requested" ]]; then
    printf '%s\n' "$requested"
    return 0
  fi

  local in_logs
  in_logs="$(sa_logs_dir)/$requested"
  if [[ -f "$in_logs" ]]; then
    printf '%s\n' "$in_logs"
    return 0
  fi

  sa_die "log not found: $requested"
  return 1
}

# ---------------------------------------------------------------------------
# logs stats
# ---------------------------------------------------------------------------

sa_logs_stats() {
  local log_file
  log_file="$(sa_resolve_log_arg "${1:-latest}")" || return 1

  # Pass the default keyword list as a space-separated string so awk can
  # split it into a positional array and preserve output order.
  local keywords_list
  keywords_list="$(sa_default_keywords | tr '\n' ' ')"

  printf '%-14s %s\n' 'keyword' 'count'
  printf '%-14s %s\n' '-------' '-----'

  # awk associative array counts per-keyword occurrences across the log.
  # split() turns the space-separated list into a numeric-indexed array so
  # the END block can print results in the same order every time.
  awk -v keywords="$keywords_list" '
  BEGIN {
    n = split(keywords, kw, " ")
    for (i = 1; i <= n; i++) {
      counts[kw[i]] = 0
    }
  }
  {
    line = tolower($0)
    for (i = 1; i <= n; i++) {
      if (index(line, kw[i]) > 0) {
        counts[kw[i]]++
      }
    }
  }
  END {
    for (i = 1; i <= n; i++) {
      printf "%-14s %d\n", kw[i] ":", counts[kw[i]]
    }
  }
  ' "$log_file"
}

# ---------------------------------------------------------------------------
# logs clean
# ---------------------------------------------------------------------------

sa_logs_clean() {
  local older_than=30
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --older-than)
        if [[ $# -lt 2 ]]; then
          sa_die "--older-than requires a number of days"
          return 1
        fi
        older_than="$2"
        shift 2
        ;;
      --dry-run)
        dry_run=true
        shift
        ;;
      --help|-h)
        sa_usage
        return 0
        ;;
      *)
        sa_die "unknown logs clean option: $1"
        return 1
        ;;
    esac
  done

  local logs_dir
  logs_dir="$(sa_logs_dir)"

  if [[ ! -d "$logs_dir" ]]; then
    sa_info "no logs directory found; nothing to clean"
    return 0
  fi

  if [[ "$dry_run" == "true" ]]; then
    sa_info "dry run: logs older than ${older_than} day(s) that would be deleted:"
    find "$logs_dir" -type f -name '*.log' -mtime +"$older_than" -print
    return 0
  fi

  # Count matching files before deletion so the summary is accurate.
  local count
  count="$(find "$logs_dir" -type f -name '*.log' -mtime +"$older_than" -print | wc -l | tr -d '[:space:]')"

  # Use -print0 / xargs -0 so log file names containing spaces are safe.
  # GNU xargs -r skips invocation entirely when stdin is empty.
  find "$logs_dir" -type f -name '*.log' -mtime +"$older_than" -print0 \
    | xargs -0 -r rm -f

  sa_info "deleted $count log(s) older than ${older_than} day(s)"
}

# ---------------------------------------------------------------------------
# logs dispatcher
# ---------------------------------------------------------------------------

sa_logs() {
  local subcommand="${1:-list}"
  shift || true

  case "$subcommand" in
    list)
      sa_ensure_logs_dir || return 1
      find "$(sa_logs_dir)" -type f -name '*.log' -print 2>/dev/null | sort
      ;;
    show)
      local log_file
      log_file="$(sa_resolve_log_arg "${1:-latest}")" || return 1
      sed -n '1,240p' "$log_file"
      ;;
    extract)
      local log_file
      log_file="$(sa_resolve_log_arg "${1:-latest}")" || return 1
      shift || true
      sa_scan_log "$log_file" "$@"
      ;;
    stats)
      sa_logs_stats "$@"
      ;;
    clean)
      sa_logs_clean "$@"
      ;;
    --help|-h|help)
      sa_usage
      ;;
    *)
      sa_die "unknown logs command: $subcommand"
      return 1
      ;;
  esac
}

# ---------------------------------------------------------------------------
# template new
# ---------------------------------------------------------------------------

sa_template_new() {
  local name="${1:-}"
  local target="${2:-}"
  local root template template_name

  [[ -n "$name" ]] || {
    sa_die "template new requires a name"
    return 1
  }

  root="$(sa_project_root)"
  template="$root/templates/automation-wrapper.sh"
  template_name="$(sa_slug "$name")"
  [[ -f "$template" ]] || {
    sa_die "template file missing: $template"
    return 1
  }

  if [[ -z "$target" ]]; then
    target="./${name}.sh"
  fi

  if [[ -e "$target" ]]; then
    sa_die "target already exists: $target"
    return 1
  fi

  mkdir -p "$(dirname "$target")" || return 1
  sed "s/{{AUTOMATION_NAME}}/$template_name/g" "$template" > "$target" || return 1
  chmod +x "$target" || return 1
  sa_info "created automation template at $target"
}

# ---------------------------------------------------------------------------
# sysinfo
# ---------------------------------------------------------------------------

sa_sysinfo() {
  local kernel hostname_val uptime_val load_avg disk_info mem_info

  kernel="$(uname -srm)"
  hostname_val="$(hostname 2>/dev/null || uname -n)"

  # uptime -p (pretty format) is Linux-specific; fall back to parsing the
  # raw uptime output on systems that do not support the flag.
  if uptime -p >/dev/null 2>&1; then
    uptime_val="$(uptime -p)"
  else
    uptime_val="$(uptime | sed 's/.*up /up /' | sed 's/,[^,]*user.*//'  | sed 's/^[[:space:]]*//')"
  fi

  # /proc/loadavg provides 1-, 5-, and 15-minute load averages directly.
  # Fall back to parsing uptime output on systems without /proc.
  if [[ -r /proc/loadavg ]]; then
    load_avg="$(awk '{print $1, $2, $3}' /proc/loadavg)"
  else
    load_avg="$(uptime | awk -F'load average[s]*: ' '{print $2}')"
  fi

  # Root filesystem disk usage (used / total).
  disk_info="$(df -h / | awk 'NR==2 {printf "%s used / %s total", $3, $2}')"

  # Memory: prefer free(1) for brevity; fall back to computing from
  # /proc/meminfo with awk on systems where free is not installed.
  if command -v free >/dev/null 2>&1; then
    mem_info="$(free -h | awk '/^Mem:/ {printf "%s used / %s total", $3, $2}')"
  elif [[ -r /proc/meminfo ]]; then
    mem_info="$(awk '
      /MemTotal:/     { total = $2 }
      /MemAvailable:/ { avail = $2 }
      END {
        used = total - avail
        printf "%.1fG used / %.1fG total", used/1024/1024, total/1024/1024
      }
    ' /proc/meminfo)"
  else
    mem_info="unavailable"
  fi

  printf '%-10s %s\n' 'kernel:'   "$kernel"
  printf '%-10s %s\n' 'hostname:' "$hostname_val"
  printf '%-10s %s\n' 'uptime:'   "$uptime_val"
  printf '%-10s %s\n' 'load:'     "$load_avg"
  printf '%-10s %s\n' 'disk (/):' "$disk_info"
  printf '%-10s %s\n' 'memory:'   "$mem_info"
}
