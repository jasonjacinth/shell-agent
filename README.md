# shell-agent

`shell-agent` is a small Bash-only CLI for everyday automation. It focuses on practical helpers: guided Git commits, monitored command runs with timeout and retry, log inspection, keyword extraction, log rotation, system information, and starter templates for repeatable scripts.

The project is intentionally simple so it can be read, modified, and trusted without a framework.

## Features

- Guided `project-commit` flow for `git add`, `git commit`, and optional `git push`.
- `run` wrapper that captures command output to `tmp/logs/`, highlights suspicious keywords, supports per-name `flock` mutual exclusion, optional `timeout(1)` wrapping, automatic retry with configurable delay, and writes a log footer via `trap` even on SIGINT/SIGTERM.
- `logs` helpers to list, show, extract keyword matches, compute per-keyword statistics with `awk`, and rotate old logs with `find -mtime` and `xargs -0`.
- `sysinfo` command that prints kernel, hostname, uptime, load average, disk usage, and memory by reading `uname`, `df`, `free`, and `/proc`.
- `template new` generator for creating future Bash automations with logging and exit-code handling.
- Bash-only implementation with no package manager or runtime dependencies beyond common shell tools.

## Requirements

- Bash 4.1 or newer.
- Git for `project-commit`.
- Standard Unix tools: `grep`, `sed`, `awk`, `find`, `sort`, `tail`, `tee`, `timeout`, `xargs`, and `flock` (Linux, util-linux).

On Windows, run it from Git Bash, WSL, or another environment that provides Bash and Unix tools.

## Installation

Clone the repository and add `bin/` to your `PATH`:

```bash
git clone https://github.com/jasonjacinth/shell-agent.git
cd shell-agent
chmod +x bin/shell-agent tests/run-tests.sh templates/automation-wrapper.sh
export PATH="$PWD/bin:$PATH"
```

You can also run it directly:

```bash
./bin/shell-agent help
```

## Configuration

No configuration is required for normal local usage. If you install `shell-agent` globally and want logs to stay in a specific checkout, copy `.env.example` for reference and export the project root in your shell:

```bash
cp .env.example .env
export SHELL_AGENT_PROJECT_ROOT="$PWD"
```

## Usage

Start with help:

```bash
shell-agent help
```

Create a guided Git commit:

```bash
shell-agent project-commit
```

Create a commit with a known message and ask before pushing:

```bash
shell-agent project-commit --message "Add log monitor"
```

Create and push after confirmation:

```bash
shell-agent project-commit --message "Update docs" --push
```

Preview the Git commands without running them:

```bash
shell-agent project-commit --message "Try flow" --dry-run --yes --no-push
```

Run any command with monitoring:

```bash
shell-agent run --name tests --keyword failed -- bash tests/run-tests.sh
```

Run with a hard timeout (exits with code 124 on timeout):

```bash
shell-agent run --name slow-job --timeout 30 -- ./slow-script.sh
```

Run with automatic retry on failure:

```bash
shell-agent run --name flaky --retry 3 --retry-delay 5 -- curl https://api.example.com/health
```

List and inspect logs:

```bash
shell-agent logs list
shell-agent logs show latest
shell-agent logs extract latest error failed timeout
```

Print per-keyword occurrence counts for a log:

```bash
shell-agent logs stats latest
```

Delete logs older than 7 days (preview first with --dry-run):

```bash
shell-agent logs clean --older-than 7 --dry-run
shell-agent logs clean --older-than 7
```

Print system information:

```bash
shell-agent sysinfo
```

Create a new automation script from the wrapper template:

```bash
shell-agent template new backup-db scripts/backup-db.sh
```

## Command Reference

### `project-commit`

Guides a normal project commit flow. If no files are staged, it can stage all changes with `git add -A`. It then asks for a commit message when one is not provided and asks whether to push unless `--push` or `--no-push` is supplied.

Options:

- `--message TEXT`, `-m TEXT`: Commit message.
- `--push`: Push after the commit.
- `--no-push`: Skip pushing.
- `--yes`, `-y`: Accept safe prompts such as staging all files.
- `--dry-run`: Print the Git commands that would run.

### `run`

Runs a command, mirrors output to the terminal, writes the same output to `tmp/logs/`, and prints a keyword summary. A `trap` on `EXIT`, `INT`, and `TERM` ensures the log always receives a completion footer. A `flock` lock file under `tmp/lock/` prevents two invocations with the same `--name` from running simultaneously. Default keywords are `error`, `warn`, `failed`, `failure`, `exception`, `traceback`, `denied`, and `timeout`.

Options:

- `--name NAME`: Prefix the log file name and scope the flock lock.
- `--keyword WORD`, `-k WORD`: Add a keyword to scan for. Can be repeated.
- `--timeout SECS`, `-t SECS`: Kill the command after SECS seconds. Exit code 124 indicates a timeout.
- `--retry N`, `-r N`: Re-run the command up to N additional times on failure.
- `--retry-delay SECS`: Sleep SECS seconds between retry attempts.
- `--`: Separates shell-agent options from the command to run.

### `logs`

Works with files created by `shell-agent run`.

Subcommands:

- `logs list`: Print saved log paths, sorted by name.
- `logs show [latest|LOG_FILE]`: Print the first 240 lines of a log.
- `logs extract [latest|LOG_FILE] [KEYWORD...]`: Print matching log lines using `grep -Ein`.
- `logs stats [latest|LOG_FILE]`: Use `awk` to count per-keyword occurrences and print a frequency table.
- `logs clean [--older-than DAYS] [--dry-run]`: Remove logs older than DAYS days (default 30) using `find -mtime` and `xargs -0`. Pass `--dry-run` to preview without deleting.

### `sysinfo`

Prints a summary of the local system:

- Kernel name and architecture from `uname -srm`.
- Hostname from `hostname`.
- Uptime from `uptime -p` (or parsed raw uptime on older systems).
- 1-, 5-, and 15-minute load averages from `/proc/loadavg` (or `uptime`).
- Root filesystem disk usage from `df -h`.
- Memory usage from `free -h` (or computed from `/proc/meminfo` with `awk`).

### `template new`

Creates an executable Bash automation script from `templates/automation-wrapper.sh`.

```bash
shell-agent template new cleanup scripts/cleanup.sh
```

## Testing

Run the Bash test suite:

```bash
bash tests/run-tests.sh
```

The tests cover help/version output, monitored runs, keyword extraction, log header/footer, timeout, retry, flock mutual exclusion, log stats, log rotation, sysinfo, template generation, and a dry-run commit flow.

## Project Structure

```text
bin/shell-agent                  CLI entrypoint
lib/shell_agent.sh               Shared Bash functions
templates/automation-wrapper.sh  Starter script for new automations
tests/run-tests.sh               Bash test suite
tmp/                             Local runtime logs and lock files, ignored by Git
```

## License

This project is licensed under the [MIT License](LICENSE).
