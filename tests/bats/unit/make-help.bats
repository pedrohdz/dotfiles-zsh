#!/usr/bin/env bats
#
# scripts/make-help.sh: the table `make help` prints from the `## name:
# description` lines of a Makefile.  Real awk, small files under
# $BATS_TEST_TMPDIR.  A terminal for the color test comes from Python's pty.

load ../test_helper

setup() {
  HELP="$REPO_DIR/scripts/make-help.sh"
  MK="$BATS_TEST_TMPDIR/Makefile"
  unset NO_COLOR
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# write_mk <line>...: $MK with one line per argument.
write_mk() {
  printf '%s\n' "$@" > "$MK"
}


#------------------------------------------------------------------------------
# Tests
#------------------------------------------------------------------------------
@test 'names and descriptions are printed in two columns, sorted by name' {
  write_mk \
    '## zeta: Last one' \
    '## alpha: First one' \
    '## mid-name: In between'
  run "$HELP" "$MK"
  assert_success
  assert_output - <<'OUT'
alpha     First one
mid-name  In between
zeta      Last one
OUT
}

@test 'the name column is as wide as the longest name' {
  write_mk '## a: Short' '## a-much-longer-name: Long'
  run "$HELP" "$MK"
  assert_line --index 0 'a                   Short'
  assert_line --index 1 'a-much-longer-name  Long'
}

@test 'a description may contain colons' {
  write_mk '## run: Run it: now, or later: never'
  run "$HELP" "$MK"
  assert_output 'run  Run it: now, or later: never'
}

@test 'a description continues on lines that start with ## and two spaces' {
  write_mk \
    '## first: Starts here' \
    '##   and goes on' \
    '##   and on' \
    '## second: Single line'
  run "$HELP" "$MK"
  assert_output - <<'OUT'
first   Starts here
        and goes on
        and on
second  Single line
OUT
}

@test 'a ## line that is not name: description is an ordinary comment' {
  write_mk \
    '## A heading, not a target' \
    '## two words: not a name' \
    '## ok: Documented' \
    '#  not a doc line either' \
    'target: prerequisite'
  run "$HELP" "$MK"
  assert_output 'ok  Documented'
}

@test 'a ##  continuation with no description above it is ignored' {
  write_mk '##  stray' '## ok: Documented'
  run "$HELP" "$MK"
  assert_output 'ok  Documented'
}

@test 'several Makefiles are read, and sorted together' {
  write_mk '## b: From the first'
  printf '%s\n' '## a: From the second' > "$BATS_TEST_TMPDIR/more.mk"
  run "$HELP" "$MK" "$BATS_TEST_TMPDIR/more.mk"
  assert_output - <<'OUT'
a  From the second
b  From the first
OUT
}

@test 'a pipe gets no color' {
  write_mk '## ok: Documented'
  run "$HELP" "$MK"
  refute_output --partial $'\033'
}

@test 'a terminal gets colored names' {
  write_mk '## ok: Documented'
  run python3 -c 'import pty, sys; pty.spawn(sys.argv[1:])' "$HELP" "$MK"
  assert_success
  assert_output --partial $'\033[36mok\033[0m  Documented'
}

@test 'NO_COLOR turns the color off on a terminal' {
  write_mk '## ok: Documented'
  NO_COLOR=1 run python3 -c 'import pty, sys; pty.spawn(sys.argv[1:])' \
    "$HELP" "$MK"
  assert_success
  refute_output --partial $'\033'
  assert_output --partial 'ok  Documented'
}

@test 'an empty NO_COLOR does not turn the color off' {
  write_mk '## ok: Documented'
  NO_COLOR='' run python3 -c 'import pty, sys; pty.spawn(sys.argv[1:])' \
    "$HELP" "$MK"
  assert_output --partial $'\033[36m'
}

@test 'no Makefile argument is a usage error' {
  run "$HELP"
  assert_failure 2
  assert_output --partial 'Usage: make-help.sh MAKEFILE...'
}

@test 'a Makefile that cannot be read is an error' {
  run "$HELP" "$BATS_TEST_TMPDIR/missing.mk"
  assert_failure
}
