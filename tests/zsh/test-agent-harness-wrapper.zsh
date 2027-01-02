#! /usr/bin/env zsh

_SCRIPT_DIR=$(cd "$(dirname "${(%):-%x}")" && pwd)
source "$_SCRIPT_DIR/ztester.zsh"


#------------------------------------------------------------------------------
# Setup/teardown fixtures
#------------------------------------------------------------------------------
# Every test gets a fresh config directory ($_C) and state root, with the
# drounin claude account already created ($_S). Skill and agent sources are
# written under $_SH (shared) and $_AC (drounin only). The defaults file is
# an empty object, so the settings merge never has anything to change.
_REPO_HOME="$(cd "$_SCRIPT_DIR/../../home" && pwd)"
_WRAPPER="$_REPO_HOME/.local/bin/agent-harness-wrapper"

() {
  local _test_script_name
  _test_script_name=$(basename "${(%):-%x}")
  _T="$(mktemp --directory -t $_test_script_name.XXXXXX)" \
    || exit 1

  printf "\nTest working directory: %s\n" "$_T"
}

_C="$_T/config"
_SH="$_C/defaults/claude"
_AC="$_C/accounts/drounin/claude"
_S="$_T/state/accounts/drounin/claude"

teardown() {
  if [[ -n "$_T" ]] && [[ -d "$_T" ]]; then
    rm -Rf "$_T"
  fi
}
trap teardown EXIT

setup_each() {
  rm -Rf "$_T/config" "$_T/state" "$_T/elsewhere"
  mkdir -p "$_C/envs" "$_SH" "$_S"
  print '{}' > "$_SH/settings.json"
}

# src_dir shared|acct|other: a source's harness directory, in REPLY.
src_dir() {
  case "$1" in
    shared) REPLY="$_SH" ;;
    acct)   REPLY="$_AC" ;;
    other)  REPLY="$_C/accounts/other/claude" ;;
  esac
}

# mk_skill <source> <name>: a skill folder with a SKILL.md.
mk_skill() {
  src_dir "$1"
  mkdir -p "$REPLY/skills/$2"
  printf -- '---\nname: %s\n---\n' "$2" > "$REPLY/skills/$2/SKILL.md"
}

# mk_agent <source> <path under agents/>: an agent file.
mk_agent() {
  src_dir "$1"
  local _file="$REPLY/agents/$2"
  mkdir -p "${_file:h}"
  printf -- '---\nname: %s\n---\n' "${${_file:t}%.md}" > "$_file"
}

# ahw [ARGS...]: run the wrapper against the test config and state.
# AHW_DIR overrides the config directory as given to the wrapper.
ahw() {
  run_capture env \
    AGENT_HARNESS_WRAPPER_DIR="${AHW_DIR:-$_C}" \
    AGENT_HARNESS_WRAPPER_STATE_DIR="$_T/state" \
    AGENT_HARNESS_WRAPPER_LIB="$_REPO_HOME/.local/lib/agent-harness-wrapper" \
    AGENT_VAULT_WRAPPER_LIB="$_REPO_HOME/.local/lib/agent-vault-wrapper" \
    "$_WRAPPER" "$@"
}

apply() {
  ahw --apply-defaults "$@" claude drounin
}

# lines [LINE...]: the lines joined with a trailing newline, in REPLY.
lines() {
  REPLY="$(printf '%s\n' "$@")"$'\n'
}

assert_exit() {
  if [[ $run_return_code -eq $1 ]]; then
    pass 'Exit code %d.' "$1"
  else
    fail 'Expected exit code %d, got %d.\nSTDERR:\n%s' \
      "$1" "$run_return_code" "$run_stderr_blob"
  fi
}

# assert_link <path> <expected link text>
assert_link() {
  local _text
  if [[ -L "$1" ]] && _text="$(readlink -- "$1")" && [[ "$_text" == "$2" ]]; then
    pass 'Link %s → %s' "${1#$_T/}" "${2#$_T/}"
  else
    fail 'Expected %s to link to %s, found:\n%s' \
      "$1" "$2" "$(ls -ld -- "$1" 2>&1)"
  fi
}

assert_absent() {
  if [[ ! -e "$1" && ! -L "$1" ]]; then
    pass 'Absent: %s' "${1#$_T/}"
  else
    fail 'Expected %s to be absent, found:\n%s' "$1" "$(ls -ld -- "$1" 2>&1)"
  fi
}

assert_real_dir() {
  if [[ -d "$1" && ! -L "$1" ]]; then
    pass 'Real directory: %s' "${1#$_T/}"
  else
    fail 'Expected a real directory at %s, found:\n%s' "$1" "$(ls -ld -- "$1" 2>&1)"
  fi
}

assert_stderr_has() {
  if [[ "$run_stderr_blob" == *"$1"* ]]; then
    pass 'STDERR has: %s' "${1//$_T\//}"
  else
    fail 'STDERR lacks: %s\nSTDERR:\n%s' "$1" "$run_stderr_blob"
  fi
}

assert_stderr_lacks() {
  if [[ "$run_stderr_blob" != *"$1"* ]]; then
    pass 'STDERR lacks: %s' "${1//$_T\//}"
  else
    fail 'STDERR unexpectedly has: %s\nSTDERR:\n%s' "$1" "$run_stderr_blob"
  fi
}

assert_mode() {
  local _mode
  _mode="$(stat -c %a -- "$1")"
  if [[ "$_mode" == "$2" ]]; then
    pass 'Mode %s: %s' "$2" "${1#$_T/}"
  else
    fail 'Expected mode %s on %s, got %s' "$2" "$1" "$_mode"
  fi
}


#------------------------------------------------------------------------------
# Linking
#------------------------------------------------------------------------------
() {
  test_description "Fresh links from shared and account sources, then no changes"
  setup_each
  mk_skill shared review
  mk_skill acct deploy
  mk_agent shared ops/deploy.md
  mk_agent acct review/security.md

  apply

  assert_exit 0
  lines \
    "No changes: $_S/settings.json" \
    "Changes to $_S/skills:" \
    "  linked   deploy → $_AC/skills/deploy" \
    "  linked   review → $_SH/skills/review" \
    "Updated: $_S/skills" \
    "Changes to $_S/agents:" \
    "  linked   ops → $_SH/agents/ops" \
    "  linked   review → $_AC/agents/review" \
    "Updated: $_S/agents"
  assert_run_stderr_equals "$REPLY"
  assert_link "$_S/skills/review" "$_SH/skills/review"
  assert_link "$_S/skills/deploy" "$_AC/skills/deploy"
  assert_link "$_S/agents/ops" "$_SH/agents/ops"
  assert_link "$_S/agents/review" "$_AC/agents/review"

  apply

  assert_exit 0
  lines \
    "No changes: $_S/settings.json" \
    "No changes: $_S/skills" \
    "No changes: $_S/agents"
  assert_run_stderr_equals "$REPLY"
}

() {
  test_description "Config dir spelled with a trailing slash or relative: same link text"
  setup_each
  mk_skill shared review

  AHW_DIR="$_C/" apply

  assert_exit 0
  assert_link "$_S/skills/review" "$_SH/skills/review"

  pushd -q "$_T"
  AHW_DIR=config apply
  popd -q

  assert_exit 0
  assert_stderr_has "No changes: $_S/skills"
}

() {
  test_description "Dry run prints the changes and writes nothing"
  setup_each
  mk_skill shared review
  mk_agent shared ops/deploy.md

  apply --dry-run

  assert_exit 0
  assert_stderr_has "  linked   review → $_SH/skills/review"
  assert_stderr_has "Dry run: nothing written."
  assert_absent "$_S/skills"
  assert_absent "$_S/agents"
}

() {
  test_description "Skill and agent folders with the same name do not interfere"
  setup_each
  mk_skill shared review
  mk_agent shared review/security.md

  apply

  assert_exit 0
  assert_link "$_S/skills/review" "$_SH/skills/review"
  assert_link "$_S/agents/review" "$_SH/agents/review"
}

() {
  test_description "Another account's sources are not linked"
  setup_each
  mk_skill other theirs
  mk_agent other theirs/a.md

  apply

  assert_exit 0
  assert_absent "$_S/skills/theirs"
  assert_absent "$_S/agents/theirs"
}

() {
  test_description "Missing target dirs are created with mode 700; existing ones keep theirs"
  setup_each
  mk_skill shared review
  mk_agent shared ops/deploy.md
  mkdir -m 755 "$_S/skills"

  apply

  assert_exit 0
  assert_mode "$_S/skills" 755
  assert_mode "$_S/agents" 700
}

() {
  test_description "No sources at all: no changes, no warnings, exit 0"
  setup_each

  apply

  assert_exit 0
  assert_stderr_lacks "WARN"
  assert_absent "$_S/skills"
  assert_absent "$_S/agents"
}


#------------------------------------------------------------------------------
# What counts as a folder
#------------------------------------------------------------------------------
() {
  test_description "Husks (dangling SKILL.md, empty folder) are not linked; old links pruned"
  setup_each
  mk_skill shared keep
  mkdir -p "$_SH/skills/dangling" "$_SH/skills/empty"
  ln -s "$_T/elsewhere/gone.md" "$_SH/skills/dangling/SKILL.md"
  mkdir -p "$_S/skills"
  ln -s "$_SH/skills/dangling" "$_S/skills/dangling"
  ln -s "$_SH/skills/empty" "$_S/skills/empty"

  apply

  assert_exit 0
  assert_stderr_has "  removed  dangling"
  assert_stderr_has "  removed  empty"
  assert_absent "$_S/skills/dangling"
  assert_absent "$_S/skills/empty"
  assert_link "$_S/skills/keep" "$_SH/skills/keep"
}

() {
  test_description "Agents: .md only in a subfolder counts; only a dangling .md does not"
  setup_each
  mk_agent shared deep/sub/dir/a.md
  mkdir -p "$_SH/agents/husk" "$_S/agents"
  ln -s "$_T/elsewhere/gone.md" "$_SH/agents/husk/a.md"
  ln -s "$_SH/agents/husk" "$_S/agents/husk"

  apply

  assert_exit 0
  assert_link "$_S/agents/deep" "$_SH/agents/deep"
  assert_absent "$_S/agents/husk"
}

() {
  test_description "Agents: a loose top-level .md warns, is not linked, exit 2"
  setup_each
  mk_agent shared loose.md
  mk_agent shared ops/deploy.md

  apply

  assert_exit 2
  assert_stderr_has "WARN - agent file outside a folder, not linked: $_SH/agents/loose.md"
  assert_absent "$_S/agents/loose.md"
  assert_link "$_S/agents/ops" "$_SH/agents/ops"
}

() {
  test_description "Skills: a loose top-level file is ignored silently"
  setup_each
  mk_skill shared review
  print x > "$_SH/skills/README.md"

  apply

  assert_exit 0
  assert_absent "$_S/skills/README.md"
}


#------------------------------------------------------------------------------
# Conflicts
#------------------------------------------------------------------------------
() {
  test_description "Same name in both sources: warn, touch neither, link the rest, exit 2"
  setup_each
  mk_skill shared review
  mk_skill acct review
  mk_skill shared other
  mkdir -p "$_S/skills"
  ln -s "$_SH/skills/review" "$_S/skills/review"

  apply

  assert_exit 2
  assert_stderr_has "WARN - skill conflict: review is in both $_SH/skills and $_AC/skills (neither linked)"
  assert_link "$_S/skills/review" "$_SH/skills/review"
  assert_link "$_S/skills/other" "$_SH/skills/other"
  if [[ "${run_stderr_lines[-1]}" == "1 warning(s); see WARN lines above" ]]; then
    pass 'Summary line is last.'
  else
    fail 'Expected the summary line last, got: %s' "${run_stderr_lines[-1]}"
  fi

  apply --dry-run

  assert_exit 2
}

() {
  test_description "Real dir and foreign symlink: warned, left intact; synced/ untouched"
  setup_each
  mk_skill shared conversation-mode
  mk_skill shared foreign
  mkdir -p "$_S/skills/conversation-mode" "$_S/skills/synced/x" "$_T/elsewhere/foreign"
  print local > "$_S/skills/conversation-mode/SKILL.md"
  ln -s "$_T/elsewhere/foreign" "$_S/skills/foreign"

  apply

  assert_exit 2
  assert_stderr_has "WARN - skill conflict: conversation-mode is a real file or directory (left untouched)"
  assert_stderr_has "WARN - skill conflict: foreign → $_T/elsewhere/foreign (not linked from this config directory; remove it to relink)"
  assert_real_dir "$_S/skills/conversation-mode"
  assert_link "$_S/skills/foreign" "$_T/elsewhere/foreign"
  assert_real_dir "$_S/skills/synced/x"
  assert_stderr_has "2 warning(s); see WARN lines above"
}

() {
  test_description "Link from a moved config dir: warned with its text, untouched"
  setup_each
  mk_skill shared review
  mkdir -p "$_S/skills"
  ln -s "/old/home/.config/agent-harness-wrapper/defaults/claude/skills/review" \
    "$_S/skills/review"

  apply

  assert_exit 2
  assert_stderr_has "review → /old/home/.config/agent-harness-wrapper/defaults/claude/skills/review (not linked from this config directory; remove it to relink)"
  assert_link "$_S/skills/review" "/old/home/.config/agent-harness-wrapper/defaults/claude/skills/review"
}

() {
  test_description "Target dir is a symlink: warned, nothing linked through it"
  setup_each
  mk_skill shared review
  mkdir -p "$_T/elsewhere/skills"
  ln -s "$_T/elsewhere/skills" "$_S/skills"

  apply

  assert_exit 2
  assert_stderr_has "WARN - skill conflict: $_S/skills is not a real directory (no skills linked)"
  assert_absent "$_T/elsewhere/skills/review"
}


#------------------------------------------------------------------------------
# Moves and pruning
#------------------------------------------------------------------------------
() {
  test_description "Moved from shared to account: relinked"
  setup_each
  mk_skill acct review
  mkdir -p "$_S/skills"
  ln -s "$_SH/skills/review" "$_S/skills/review"

  apply

  assert_exit 0
  assert_stderr_has "  relinked review → $_AC/skills/review"
  assert_link "$_S/skills/review" "$_AC/skills/review"
}

() {
  test_description "Moved from shared to account, husk left behind: relinked, exit 0"
  setup_each
  mk_skill acct review
  mkdir -p "$_SH/skills/review" "$_S/skills"
  ln -s "$_T/elsewhere/gone.md" "$_SH/skills/review/SKILL.md"
  ln -s "$_SH/skills/review" "$_S/skills/review"

  apply

  assert_exit 0
  assert_stderr_lacks "WARN"
  assert_link "$_S/skills/review" "$_AC/skills/review"
}

() {
  test_description "Stale link into a source is pruned; stale link elsewhere is not"
  setup_each
  mkdir -p "$_S/skills"
  ln -s "$_SH/skills/gone" "$_S/skills/gone"
  ln -s "$_AC/skills/gone2" "$_S/skills/gone2"
  ln -s "$_T/elsewhere/gone" "$_S/skills/theirs"
  ln -s "$_SH/skills/other-name" "$_S/skills/renamed"

  apply

  assert_exit 0
  assert_absent "$_S/skills/gone"
  assert_absent "$_S/skills/gone2"
  assert_link "$_S/skills/theirs" "$_T/elsewhere/gone"
  assert_link "$_S/skills/renamed" "$_SH/skills/other-name"
}

() {
  test_description "Dry run does not prune"
  setup_each
  mkdir -p "$_S/skills"
  ln -s "$_SH/skills/gone" "$_S/skills/gone"

  apply --dry-run

  assert_exit 0
  assert_stderr_has "  removed  gone"
  assert_link "$_S/skills/gone" "$_SH/skills/gone"
}


#------------------------------------------------------------------------------
# --init
#------------------------------------------------------------------------------
() {
  test_description "--init links skills and agents into the new account"
  setup_each
  rm -Rf "$_T/state"
  mk_skill shared review
  mk_agent acct ops/deploy.md

  ahw --init claude drounin

  assert_exit 0
  assert_link "$_S/skills/review" "$_SH/skills/review"
  assert_link "$_S/agents/ops" "$_AC/agents/ops"
  assert_stderr_has "Next: run claude-drounin"
}

() {
  test_description "--init with a conflict still prints its Next: lines, then exits 2"
  setup_each
  rm -Rf "$_T/state"
  mk_skill shared review
  mk_skill acct review

  ahw --init claude drounin

  assert_exit 2
  assert_stderr_has "Next: run claude-drounin"
  if [[ "${run_stderr_lines[-1]}" == "1 warning(s); see WARN lines above" ]]; then
    pass 'Summary line is last.'
  else
    fail 'Expected the summary line last, got: %s' "${run_stderr_lines[-1]}"
  fi
}


#------------------------------------------------------------------------------
# Running the harness (cmd_run)
#------------------------------------------------------------------------------
# A stub stands in for agent-vault-wrapper. It prints the LC_ALL it was started
# with, then its arguments one per line. The harness binary is /bin/true: it is
# only checked for, never run.
_STUB="$_T/bin/agent-vault-wrapper-stub"

() {
  mkdir -p "$_T/bin"
  printf '#!/bin/sh\nprintf "LC_ALL=[%%s]\\n" "${LC_ALL-unset}"\n' > "$_STUB"
  printf 'printf "%%s\\n" "$@"\n' >> "$_STUB"
  chmod +x "$_STUB"
  ln -s "$_WRAPPER" "$_T/bin/claude-drounin"
}

# run_harness [ENV_ARG...]: start the harness through the wrapper, in symlink
# mode, with the stub as agent-vault-wrapper. ENV_ARGs are env(1) arguments
# (-u LC_ALL, or VAR=value) that set up what the caller's shell has.
run_harness() {
  run_capture env "$@" \
    AGENT_HARNESS_WRAPPER_DIR="$_C" \
    AGENT_HARNESS_WRAPPER_STATE_DIR="$_T/state" \
    AGENT_HARNESS_WRAPPER_LIB="$_REPO_HOME/.local/lib/agent-harness-wrapper" \
    AGENT_VAULT_WRAPPER_LIB="$_REPO_HOME/.local/lib/agent-vault-wrapper" \
    AGENT_VAULT_WRAPPER_BIN="$_STUB" \
    AGENT_HARNESS_BIN=/bin/true \
    "$_T/bin/claude-drounin"
}

# assert_first_stdout_line <text>
assert_first_stdout_line() {
  if [[ "${run_stdout_lines[1]}" == "$1" ]]; then
    pass 'First line of STDOUT: %s' "$1"
  else
    fail 'Expected first STDOUT line %s, got %s.' "$1" "${run_stdout_lines[1]}"
  fi
}

() {
  test_description "The harness starts with the caller's LC_ALL, not C"
  setup_each

  run_harness LC_ALL=en_US.UTF-8

  assert_exit 0
  assert_first_stdout_line "LC_ALL=[en_US.UTF-8]"
}

() {
  test_description "An LC_ALL the caller did not set stays unset"
  setup_each

  run_harness -u LC_ALL

  assert_exit 0
  assert_first_stdout_line "LC_ALL=[unset]"
}

() {
  test_description "The arguments to agent-vault-wrapper: vault, env files, account, command"
  setup_each
  : > "$_C/envs/one.env"

  run_harness -u LC_ALL

  assert_exit 0
  lines "LC_ALL=[unset]" --vault drounin-agent-read-only --env-all \
    --env-file "$_C/envs/one.env" \
    --env AGENT_HARNESS_ACCOUNT=drounin --env CLAUDE_CONFIG_DIR="$_S" \
    -- /bin/true
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "Env files are passed in C order, whatever the caller's locale"
  setup_each
  local _name
  for _name in b.env B.env a.env _z.env 1.env; do
    : > "$_C/envs/$_name"
  done

  # In C: digits, upper case, "_", then lower case. Locales such as
  # en_US.UTF-8 interleave upper and lower case instead.
  run_harness LC_ALL=en_US.UTF-8

  assert_exit 0
  lines "LC_ALL=[en_US.UTF-8]" --vault drounin-agent-read-only --env-all \
    --env-file "$_C/envs/1.env" --env-file "$_C/envs/B.env" \
    --env-file "$_C/envs/_z.env" --env-file "$_C/envs/a.env" \
    --env-file "$_C/envs/b.env" \
    --env AGENT_HARNESS_ACCOUNT=drounin --env CLAUDE_CONFIG_DIR="$_S" \
    -- /bin/true
  assert_run_stdout_equals "$REPLY"
}

() {
  test_description "An empty envs/ directory: no --env-file arguments"
  setup_each

  run_harness LC_ALL=en_US.UTF-8

  assert_exit 0
  if [[ "$run_stdout_blob" != *--env-file* ]]; then
    pass 'No --env-file argument.'
  else
    fail 'Expected no --env-file argument, got:\n%s' "$run_stdout_blob"
  fi
}

() {
  test_description "Only *.env files count"
  setup_each
  : > "$_C/envs/keep.env"
  : > "$_C/envs/skip.txt"
  : > "$_C/envs/.hidden.env"
  mkdir "$_C/envs/dir.env.d"

  run_harness LC_ALL=en_US.UTF-8

  assert_exit 0
  lines "LC_ALL=[en_US.UTF-8]" --vault drounin-agent-read-only --env-all \
    --env-file "$_C/envs/keep.env" \
    --env AGENT_HARNESS_ACCOUNT=drounin --env CLAUDE_CONFIG_DIR="$_S" \
    -- /bin/true
  assert_run_stdout_equals "$REPLY"
}


#------------------------------------------------------------------------------
# Finalize
#------------------------------------------------------------------------------
finalize_tests
