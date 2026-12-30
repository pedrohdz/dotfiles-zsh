# Convention: shell style

How shell scripts are written in this repo.  Where a script and this file
disagree, fix the script.

Nothing enforces this file yet.  `shellcheck` catches quoting and correctness
problems but not banners, `_` locals or brace placement, so those are left to
review.

## Rules

1. Target **bash**, not POSIX sh.  Shebang: `#! /usr/bin/env bash` (with the
   space after `#!`).
2. Start every executable script with these three lines, long form, each on its
   own line, followed by one or two blank lines: `set -o errexit`,
   `set -o pipefail`, `set -o nounset`.  Not `set -euo pipefail`.
3. Indent with **2 spaces**, never tabs.  Keep lines under 80 columns.  Break
   long commands with ` \`, one option per line.
4. Divide the file into sections with full-width banner comments (`#---...---`
   to column 79) titled `Helper functions`, `Functions`, `Main` and so on.
   Put the top-level code under `Main`, at the bottom.
5. Prefix function locals with `_` and declare them with `local`.  Name
   globals, config and environment variables in `UPPER_SNAKE`, with defaults
   from the environment: `VAR=${VAR:-default}`.
6. Use `[[ ... ]]` for tests, `$(...)` for command substitution, and quote
   every expansion.  Build argument lists with arrays: `"${ARR[@]}"`.
7. Send errors to stderr (`>&2`) with a level prefix (`ERROR - ...`,
   `FATAL - ...`), then `exit 1`.  Use a `fatal()` helper when the script has
   functions.
8. Parse options with GNU `getopt` (short and long) in a `while true; case`
   loop, with a `usage()` (a heredoc for anything non-trivial).  Use
   `case "${1:-help}"` for subcommand CLIs.
9. Print the resolved configuration as an aligned `NAME = 'value'` block before
   doing real work, in scripts that take configuration.
10. Name functions in `snake_case` and define them as `name() {`, with the
    brace on the same line.


## Details

### Shebang and sourced files

Files that are only sourced (for example `config.d/*.sh`) have no shebang and
no strict mode.  They start with `# shellcheck shell=bash`, end with
`# vim: filetype=bash`, guard on interactivity
(`if [[ ! (-o interactive || $- == *i*) ]]; then return 0; fi`), use
`return 1` for errors, and `unset` their temporaries (`unset _editor`).

Toggle `set -o xtrace` locally around noisy steps; don't set it globally.
Don't set `IFS`, `errtrace` or `shopt` globally.

### Header comments

No header block by default: shebang, strict mode, then code.  Write a short one
only when the script needs real explanation (usage, environment variables,
why it exists).  Credit a borrowed idea with `# Thank you: <url>`.

### Structure

- Order: variables and config, then functions, then `Main`.
- Separate sections with two blank lines.
- Bigger scripts use a `main()` called as the last line (`main "$@"`).
- Banner:

```bash
#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
```

- Resolve the project root relative to the script.  Source shared helpers the
  same way:

```bash
ROOT_DIR=$(
  builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &> /dev/null \
    && pwd
)
```

### Naming

- Functions: `snake_case` verbs (`ensure_gpg_agent_running`, `is_running`).
  Interactive shell functions may use hyphens.
- Locals: `_`-prefixed (`local _pid`).  Declare and assign on separate lines
  (shellcheck SC2155): `local _version`, then `_version=$(...)`.  Related
  locals may share one statement: `local _name _short_name`.
- Globals: `UPPER_SNAKE` with environment overrides:
  `BUILD_DIR=${BUILD_DIR:-'build'}`.  Script-internal state may get a `_`
  prefix (`_FORMAT`, `_ARGS=()`).  Short scripts may use lower-case top-level
  variables.
- No `readonly`.  `declare` only as `declare -a` for arrays.

### Formatting

- Continuation lines of a pipeline or long command get +2.  A `\`-continued
  command whose arguments are followed by a pipe or redirection gets +4:

```bash
  /usr/bin/curl \
      --fail --silent "${_auth_header[@]}" \
      'https://api.github.com/...' \
    | /usr/bin/sed -e 's/^v//'
```

- `|`, `&&` and `||` go at the **start** of a continuation line:
  `[[ $# -lt 1 ]] \` then `  && usage`.
- `[[ ]]` for tests, `(( ))` for arithmetic.  Literal strings in single quotes.
  `$var` and `${var}` are both fine.
- `case` labels are indented 2 under `case`, bodies 4, and `;;` sits on its own
  line at body indent.  One-liners such as `-h|--help) usage; exit 0 ;;` are
  fine in compact tables.
- `then` and `do` go on the same line: `if ...; then`, `while true; do`.
- Multi-line arrays get one element per line:

```bash
SSH_BASE_COMMAND=(
  ssh
  -F "$SSH_CONFIG_PATH"
  -o 'ControlMaster=no'
)
```

### Errors and logging

- Prefixes: `ERROR - `, `FATAL - `, `WARN - `, `DEBUG - `.  Progress and
  status log messages start with `:: `, never `+`, so they cannot be mistaken
  for `bash -x` trace output (`+`, and `++` one level down in `$(...)` or a
  subshell) or for the output of the commands the script runs.  The marker is
  for log messages.  Leave it off output that has another job: data a caller
  reads, usage and help text, prompts, the `[OK]` status form below, and
  output that has to match a tool's format.
- Helper:

```bash
fatal() {
  echo "FATAL - $*" >&2
  exit 1
}
```

- Exit codes: `exit 1` for errors, `exit 2` for usage errors in subcommand
  CLIs, `return 1` in sourced code.
- Mark tolerated failures explicitly: `... || true`.
- Cleanup: `mktemp -d` plus `trap ... EXIT`.  Locking uses `flock` on fd 9.
- Status output: `printf 'Start (...) '`, then `printf '[OK]\n'` or
  `printf '[FAILED]\n'`.

### Command line

- GNU `getopt` with long options and `eval set --`; check for GNU getopt first
  (`getopt --test` exits 4):

```bash
_opts=$(getopt -o hf:o: --long help,format:,output: -n "${0##*/}" -- "$@")
eval set -- "$_opts"
while true; do
  case "$1" in
    -f|--format) _FORMAT="$2"; shift 2 ;;
    --) shift; break ;;
  esac
done
```

- Subcommands: `case "${1:-help}" in`, with a final
  `help|*) echo "usage: ..." >&2; exit 2 ;;`.
- `usage()` prints `Usage: ${0##*/} ...` from a `cat <<EOF` heredoc with
  `Options:` and `Environment:` sections.  A simple script may use a one-line
  `echo "Usage: $0 {a|b|c}"; exit 1`.

### Dependencies

Check with `command -v tool > /dev/null 2>&1 || fatal "..."`, not `which`.
Use absolute paths for system tools where robustness matters
(`/usr/bin/curl`).

### Habits worth keeping

- Validate required variables with a helper:
  `assert_set "AWS_REGION" "$AWS_REGION"`.
- Scripts meant to be sourced refuse to run:

```bash
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  echo "ERROR - $0: must be sourced, not executed" >&2
  exit 1
fi
```

- Use `exec` for the final command in a wrapper.
- Color only when supported: `[[ -t 2 ]]` and `[[ $(tput colors) -ge 16 ]]`.
- XDG paths with fallbacks: `"${XDG_STATE_HOME:-$HOME/.local/state}/$_NAME"`.

### Linting

Run `shellcheck` over every script.  Disable a check inline, with a reason:
`# shellcheck disable=SC1091  # File needs to be generated by venv.`
