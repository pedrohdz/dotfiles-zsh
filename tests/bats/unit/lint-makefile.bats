#!/usr/bin/env bats
#
# scripts/lint-makefile.sh: the Makefile conventions it checks, one rule per
# test, against small Makefiles written under $BATS_TEST_TMPDIR.  make is the
# real one; nothing is faked.  Each Makefile starts from a clean one, which
# the test then breaks.  That the repo's own Makefile passes is checked
# first.

load ../test_helper

setup() {
  LINT="$REPO_DIR/scripts/lint-makefile.sh"
  cd "$BATS_TEST_TMPDIR"
  # What the script reads from the environment, and what make leaves behind.
  unset MAKE MAKEFILE MAKEFLAGS MFLAGS GNUMAKEFLAGS MAKELEVEL
  write_clean_makefile
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# write_clean_makefile: ./Makefile with the preamble and a help target, and
# nothing the script objects to.
write_clean_makefile() {
  {
    printf '%s\n' \
      'SHELL            := bash' \
      '.SHELLFLAGS      := -o errexit -o nounset -o pipefail -c' \
      '.DEFAULT_GOAL    := help' \
      '.DELETE_ON_ERROR:' \
      '.SUFFIXES:' \
      'MAKEFLAGS        += --no-builtin-rules --warn-undefined-variables' \
      'MAKEFLAGS        += --output-sync=target' \
      '' \
      '## help: Show help' \
      '.PHONY: help' \
      'help:'
  } > Makefile
}

# add_lines <line>...: append the lines to ./Makefile.  A \t in a line is a
# tab, which a recipe needs.
add_lines() {
  local _line

  for _line in "$@"; do
    printf '%b\n' "$_line"
  done >> Makefile
}

# drop_line <regex>: delete the matching lines from ./Makefile.
drop_line() {
  sed -i "/$1/d" Makefile
}

# lint_fails <text>: the script fails and reports <text>.
lint_fails() {
  run "$LINT"
  assert_failure 1
  assert_output --partial "$1"
}


#------------------------------------------------------------------------------
# What passes
#------------------------------------------------------------------------------
@test 'the Makefile of this repo passes' {
  cd "$REPO_DIR"
  run "$LINT"
  assert_success
  assert_output --partial 'no problems found'
}

@test 'a Makefile with the preamble and a help target passes' {
  run "$LINT"
  assert_success
  assert_output --partial 'Makefile: checked 1 target(s), no problems found'
}

@test 'documented phony targets, a PATH@TASK family and a file target pass' {
  mkdir -p sub
  add_lines \
    '' \
    '## lint: Check things' \
    '.PHONY: lint' \
    'lint:' \
    '' \
    '## <path>@lint-sub: Check one directory' \
    '.PHONY: sub@lint-sub' \
    'sub@lint-sub: %@lint-sub:' \
    '' \
    '.PHONY: lint-sub' \
    '## lint-sub: Check every directory' \
    'lint-sub: sub@lint-sub' \
    '' \
    '.PHONY: _helper' \
    '_helper:' \
    '' \
    'out/report.txt:'
  run "$LINT"
  assert_success
}

@test 'a parent make setting such as -k does not change what is checked' {
  # run_make clears these; without that, -k would reach the Makefile.
  MAKEFLAGS=-k run "$LINT"
  assert_success
}

@test 'make runs in the C locale whatever the caller's locale' {
  # The database markers are translated under other locales.  This make
  # refuses to run unless run_make set LC_ALL=C.
  printf '%s\n' '#! /usr/bin/env bash' \
    '[[ ${LC_ALL-} == C ]] || { echo "LC_ALL=${LC_ALL-}" >&2; exit 3; }' \
    "exec $(command -v make) \"\$@\"" > fake-make
  chmod +x fake-make
  LC_ALL=de_DE.UTF-8 MAKE=./fake-make run "$LINT"
  assert_success
}

@test 'MAKEFILE and MAKE choose what is checked and how' {
  mv Makefile other.mk
  MAKEFILE=other.mk MAKE="$(command -v make)" run "$LINT"
  assert_success
  assert_output --partial 'other.mk: '
}


#------------------------------------------------------------------------------
# A Makefile that cannot be checked
#------------------------------------------------------------------------------
@test 'a missing Makefile is fatal' {
  rm Makefile
  lint_fails 'Makefile: not found'
}

@test 'a Makefile that make cannot parse is fatal' {
  add_lines 'this is not a rule'
  lint_fails 'make could not read it'
}


#------------------------------------------------------------------------------
# Preamble (rule 2)
#------------------------------------------------------------------------------
@test 'preamble: SHELL must be bash' {
  sed -i 's/^SHELL .*/SHELL := sh/' Makefile
  lint_fails "SHELL is 'sh', want 'bash'"
}

@test 'preamble: a missing .SHELLFLAGS is reported' {
  drop_line '^\.SHELLFLAGS'
  lint_fails '.SHELLFLAGS is'
}

@test 'preamble: .SHELLFLAGS without pipefail is reported' {
  sed -i 's/ -o pipefail//' Makefile
  lint_fails '.SHELLFLAGS is'
}

@test 'preamble: the default goal must be help' {
  sed -i 's/^\.DEFAULT_GOAL .*/.DEFAULT_GOAL := lint/' Makefile
  add_lines '## lint: Check' '.PHONY: lint' 'lint:'
  lint_fails '.DEFAULT_GOAL is'
}

@test 'preamble: .DELETE_ON_ERROR is required' {
  drop_line '^\.DELETE_ON_ERROR'
  lint_fails '.DELETE_ON_ERROR is not set'
}

@test 'preamble: .SUFFIXES must be set and empty' {
  drop_line '^\.SUFFIXES'
  lint_fails '.SUFFIXES is not set'
}

@test 'preamble: .SUFFIXES with entries is reported' {
  sed -i 's/^\.SUFFIXES:.*/.SUFFIXES: .c .o/' Makefile
  lint_fails '.SUFFIXES is not empty'
}

@test 'preamble: --no-builtin-rules is required' {
  sed -i 's/--no-builtin-rules //' Makefile
  lint_fails 'MAKEFLAGS lacks --no-builtin-rules'
}

@test 'preamble: --warn-undefined-variables is required' {
  sed -i 's/ --warn-undefined-variables//' Makefile
  lint_fails 'MAKEFLAGS lacks --warn-undefined-variables'
}

@test 'preamble: --output-sync=target is required' {
  drop_line 'output-sync'
  lint_fails 'MAKEFLAGS lacks --output-sync=target'
}

@test 'preamble: the file must not set -k' {
  add_lines 'MAKEFLAGS += -k'
  lint_fails 'MAKEFLAGS sets -k'
}

@test 'preamble: the file must not set -j' {
  add_lines 'MAKEFLAGS += -j4'
  lint_fails 'MAKEFLAGS sets -j'
}


#------------------------------------------------------------------------------
# Targets and ## lines (rules 9, 11, 12, 13, 14)
#------------------------------------------------------------------------------
@test 'a public phony target needs a ## line' {
  add_lines '.PHONY: lint' 'lint:'
  lint_fails "public target 'lint' has no '## lint: ...' line"
}

@test 'a private target must not have a ## line' {
  add_lines '## _helper: Not public' '.PHONY: _helper' '_helper:'
  lint_fails "private target '_helper' has a ## line"
}

@test 'a ## line for a target that does not exist is reported' {
  add_lines '## ghost: Nothing makes this'
  lint_fails "'## ghost: ...' documents a target that does not exist"
}

@test 'a target documented twice is reported' {
  add_lines '## help: Again'
  lint_fails "'## help: ...' appears more than once"
}

@test 'a target that is not .PHONY is reported' {
  add_lines '## lint: Check things' 'lint:'
  lint_fails "target 'lint' is not .PHONY"
}

@test 'a file target with an extension needs no .PHONY' {
  add_lines 'report.txt:'
  run "$LINT"
  assert_success
}

@test 'a target name must be lowercase and dash-delimited' {
  add_lines '## Lint_All: x' '.PHONY: Lint_All' 'Lint_All:'
  lint_fails "target 'Lint_All' is not lowercase and dash-delimited"
}

@test 'targets these repos leave undefined are reported' {
  local _name
  for _name in all check distclean; do
    write_clean_makefile
    add_lines "## $_name: x" ".PHONY: $_name" "$_name:"
    lint_fails "target '$_name' is not defined in these repos"
  done
}

@test 'a plain pattern rule is reported' {
  add_lines '%@thing:' '\ttrue'
  lint_fails "pattern rule '%@thing': use a static pattern rule"
}

@test 'PATH@TASK: the path must exist' {
  add_lines \
    '## <path>@lint: Check one' \
    '.PHONY: lint missing@lint' \
    '## lint: Check all' \
    'lint:' \
    'missing@lint: %@lint:'
  lint_fails "target 'missing@lint': 'missing' does not exist"
}

@test 'PATH@TASK: the task must be a global target' {
  mkdir sub
  add_lines \
    '## <path>@nowhere: Check one' \
    '.PHONY: sub@nowhere' \
    'sub@nowhere: %@nowhere:'
  lint_fails "target 'sub@nowhere': 'nowhere' is not a global target"
}

@test 'PATH@TASK: the family needs one ## <path>@task line' {
  mkdir sub
  add_lines \
    '## lint: Check all' \
    '.PHONY: lint sub@lint' \
    'lint:' \
    'sub@lint: %@lint:'
  lint_fails "public target 'sub@lint' has no '## <path>@lint: ...' line"
}

@test 'PATH@TASK: the task of a ## <path>@task line must exist' {
  add_lines '## <path>@nowhere: Check one'
  lint_fails "'nowhere' is not a global target"
}

@test 'a target with a / and no @ is a file, so it must not be .PHONY' {
  add_lines '.PHONY: out/dir' 'out/dir:'
  lint_fails "target 'out/dir' has a / so it is a file"
}


#------------------------------------------------------------------------------
# help (rule 15)
#------------------------------------------------------------------------------
@test 'a Makefile without a help target is reported' {
  drop_line '^help:'
  drop_line '^## help'
  drop_line '^\.PHONY: help'
  sed -i 's/^\.DEFAULT_GOAL .*/.DEFAULT_GOAL := lint/' Makefile
  add_lines '## lint: Check' '.PHONY: lint' 'lint:'
  lint_fails "no 'help' target"
}

@test 'a help target that fails is reported' {
  drop_line '^help:'
  add_lines 'help:' '\tfalse'
  lint_fails "'make help' failed"
}


#------------------------------------------------------------------------------
# Output
#------------------------------------------------------------------------------
@test 'every problem is reported in one run, in a fixed order' {
  add_lines \
    '.PHONY: zeta alpha' \
    'zeta:' \
    'alpha:'
  run "$LINT"
  assert_failure 1
  assert_line --index 0 --partial "public target 'alpha' has no"
  assert_line --index 1 --partial "public target 'zeta' has no"
  assert_line --index 2 --partial '2 problem(s) found'
}
