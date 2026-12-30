# Convention: Makefiles

How Makefiles are written in these repos.  Where a Makefile and this file
disagree, fix the Makefile.  The shell rules in
[convention-shell-style.md](convention-shell-style.md) apply to recipes and to
the scripts they call.

Nothing enforces this file yet.  A planned `lint-makefile` check will cover the
target-name and `.PHONY` rules; the rest is left to review.  This repo has no
`Makefile` yet.  The Validate section (rule 4) and `lint-makefile` land in
later commits on the `makefile` branch.

## Rules

1. Use GNU Make 4.4 or newer, supplied by the repo's nix-shell.  One flat
   `Makefile` per repo.
2. Open with a Preamble section that sets `SHELL := bash`,
   `.SHELLFLAGS := -o errexit -o nounset -o pipefail -c`,
   `.DELETE_ON_ERROR:`, `.SUFFIXES:`, `.DEFAULT_GOAL := help` and
   `MAKEFLAGS += --no-builtin-rules --warn-undefined-variables
   --output-sync=target`.  Never set `-j` or `-k` in the file.
3. Divide the file into full-width banner sections (`#---...---` to column
   79): Preamble, Validate, Variables, Targets grouped by verb, Help.
4. Refuse to run outside the repo's nix-shell.  `shell.nix` exports a
   variable holding the shell's id and writes the same id to `.nix-shell-id`.
   The Validate section compares them and stops with `$(error ...)`, naming
   the command that fixes it, when the variable is missing, the file is
   missing or the two differ.  Only `help` skips the check.
5. Keep recipes to one-line commands.  Anything with a conditional, a loop or
   more than about three lines goes to a script under `scripts/`, which gets
   its configuration from environment variables.
6. Relax strictness inside the recipe (`set +o nounset`), not by overriding
   `.SHELLFLAGS`.  A per-target `.SHELLFLAGS` is allowed only on a target
   with no prerequisites, with a comment saying why, because prerequisites
   inherit it.
7. Use `?=` for settings a user may override, `:=` for derived values and `=`
   only for values that must be lazy.  Variable names are `UPPER_SNAKE`.
8. Store every discovered list of paths normalized: no leading `./`, no
   trailing `/`, sorted.  Paths that get a target contain no whitespace.
9. Name targets in lowercase, dash-delimited and verb-first: `lint-yamllint`.
   These first tokens are reserved and mean only this: `lint` (read-only
   check), `fix` (writes changes that resolve what `lint` reports), `test`,
   `build`, `clean`, `docs`, `setup` and `pre-commit`.  Other first tokens
   name a domain or tool and are free.  The tests target is `test`, not
   `check`.
10. Name a leaf target after its tool (`lint-markdownlint`) and an umbrella
    after its subject (`lint-markdown`).  No abbreviations.  `lint` runs every
    `lint-*` leaf and `fix` every `fix-*` leaf.
11. A target containing `/` is either `PATH`, a real file or directory, or
    `PATH@TASK`, the task `TASK` applied to the existing path `PATH`.  `TASK`
    is always the name of a global target, so `lint-shellcheck` runs all
    paths and `scripts/x.sh@lint-shellcheck` runs one.
12. Generate `PATH@TASK` targets with a static pattern rule, never a plain
    pattern rule, so `.PHONY` applies and completion sees them.
13. Declare `.PHONY` on the line directly above each rule, below its `##`
    block.  Do not declare a target that produces a file.
14. Document every public target with `## NAME: description`, split on the
    first `: `, directly above its rule.  Continue a description on following
    lines that start with `##` and two spaces.  A `PATH@TASK` family has one
    line, `## <path>@task: ...`.  Private targets start with `_` and have no
    `##` line.
15. `help` reads those lines and prints them with the name column as wide as
    the longest name.  Names are colored when stdout is a terminal and
    `NO_COLOR` is unset or empty; a non-empty `NO_COLOR` or a pipe turns the
    color off.
16. Start each public recipe with `$(info $(SECTION))`.
17. Support `-j` for `lint` and `test` leaves.  Hooks and CI pass it.  Give
    ordering as prerequisites or `.WAIT`, share no mutable state between
    targets, and never run an interactive target under `-j`.
18. Compose gates from leaves: `pre-commit-fast` (lint), `pre-commit-slow`
    (the rest) and `pre-commit-all` (fast, `.WAIT`, slow).  Run the secrets
    check first.
19. Use `include` for a file the Makefile needs and `-include` only for an
    optional one.
20. Renaming a target means `grep` for the old name and updating every caller
    (hooks, CI, docs, other Makefiles) in the same change.  Keep an alias
    only when an outside system refers to the old name, with a comment
    giving the reason.


## Details

### Preamble

```make
SHELL            := bash
.SHELLFLAGS      := -o errexit -o nounset -o pipefail -c
.DEFAULT_GOAL    := help
.DELETE_ON_ERROR:
.SUFFIXES:
MAKEFLAGS        += --no-builtin-rules --warn-undefined-variables
MAKEFLAGS        += --output-sync=target
```

Recipes then run in bash with the same options as the scripts, so a failing
pipeline stops the recipe.  `.DELETE_ON_ERROR` removes a half-written target
file.  `.SUFFIXES` and `--no-builtin-rules` stop a stray `test.c` or `lint.sh`
from becoming a rule.  `--warn-undefined-variables` turns a typo such as
`$(BUILD_DRI)` into a warning.  `-j` and `-k` are choices for whoever runs
make, so the file leaves them alone.

`.ONESHELL` is not in the preamble.  It changes how every recipe runs (one
shell for all lines, `@` and `-` only on the first), so a Makefile that wants
it opts in on its own.

To relax a check for one recipe, do it where it applies:

```make
lint-example:
	set +o nounset; some-tool "$$MAYBE_UNSET"
```

A target-specific `.SHELLFLAGS` also applies to every prerequisite of that
target, so it is safe only on a target that has none.

### Validate

```make
NO_SHELL_GOALS := help
ifneq ($(filter-out $(NO_SHELL_GOALS),$(or $(MAKECMDGOALS),help)),)
  EXPECTED_SHELL := $(shell cat .nix-shell-id 2>/dev/null)
  ifndef REPO_SHELL
    $(error Not in the nix-shell for this repo.  Run: nix-shell)
  endif
  ifneq ($(REPO_SHELL),$(EXPECTED_SHELL))
    $(error Wrong nix-shell: in '$(REPO_SHELL)', want '$(EXPECTED_SHELL)')
  endif
endif
```

`REPO_SHELL` is whatever variable `shell.nix` exports; name it after the repo.
A bare `make` runs `help`, so it passes without the shell.

### Naming

Targets read verb first so that `make lint-<TAB>` lists every linter.  The
dash separates a prefix from a name; it does not nest.  `pre-commit-fast` and
`gpg-forward-start` each begin with a prefix that happens to contain a dash,
and nothing parses them.

| First token  | Meaning                                              |
|--------------|------------------------------------------------------|
| `lint`       | Read-only check.  Never writes.                      |
| `fix`        | Writes changes that resolve what `lint` reports.     |
| `test`       | Runs tests.                                          |
| `build`      | Produces artifacts into `BUILD_DIR`.                 |
| `clean`      | Removes what `build` produced.                       |
| `docs`       | Generates documentation.                             |
| `setup`      | Installs or bootstraps tools and dependencies.       |
| `pre-commit` | A gate that composes other targets.                  |

Domain verbs such as `deploy` or `snapshot` are free.  A leaf is named after
its tool and an umbrella after its subject: `lint-yamllint` is a leaf and
`lint-yaml` calls it.  `lint-X` and `fix-X` share `X` when they pair.

GNU's standard test target is `check`.  These repos use `test`, which is what
`cargo`, `npm` and `go` use, and leave `check` undefined so there is one name.

Everything that is not a file is `.PHONY`.  That matters for `docs` and
`tests`, which are also directory names: without it `make docs` reports "up to
date".

### Paths and `PATH@TASK`

A `/` in a target name means a path.  `PATH` alone is a real file or
directory.  `PATH@TASK` is an action on a path that exists; the part before
`@` is checked against what is on disk.  The task after `@` is always a global
target, so each task has an aggregate (`test-bats`) and a per-path form
(`tests/bats/unit@test-bats`).

Make already strips a leading `./` from targets, so `./a@test` and `a@test`
are one target.  It does not do that to list operations or to the shell loops
in a recipe, so every discovered list is normalized once:

```make
norm = $(sort $(patsubst %/,%,$(patsubst ./%,%,$(1))))

BATS_DIRS    := $(call norm,$(wildcard tests/bats/*/))
BATS_TARGETS := $(addsuffix @test-bats,$(BATS_DIRS))

## test-bats: Run all the BATS tests
.PHONY: test-bats
test-bats: $(BATS_TARGETS)

## <path>@test-bats: Run the BATS tests under one directory
.PHONY: $(BATS_TARGETS)
$(BATS_TARGETS): %@test-bats:
	$(info $(SECTION))
	bats --recursive $*
```

The static pattern rule (`targets: %@task:`) is an explicit rule, so `.PHONY`
applies to it.  A plain `%@task:` rule is not phony and does not appear in
`make -p` or in completion.  Adding a directory adds a target with no edit.

### Help

```make
## help: Show this help
.PHONY: help
help:
	@color=0; \
	if [ -t 1 ] && [ -z "$${NO_COLOR:-}" ]; then color=1; fi; \
	awk -v color="$$color" ' \
	  /^##  / && ok { \
	    sub(/^##  +/, ""); cont[n] = cont[n] "\n" $$0; next \
	  } \
	  /^## / && match($$0, /^## [^ :]+: /) { \
	    n++; ok = 1; \
	    names[n] = substr($$0, 4, RLENGTH - 5); \
	    descs[n] = substr($$0, RLENGTH + 1); \
	    if (length(names[n]) > width) width = length(names[n]); \
	    next \
	  } \
	  { ok = 0 } \
	  END { \
	    for (i = 2; i <= n; i++) \
	      for (j = i; j > 1 && names[j - 1] > names[j]; j--) { \
	        t = names[j]; names[j] = names[j - 1]; names[j - 1] = t; \
	        t = descs[j]; descs[j] = descs[j - 1]; descs[j - 1] = t; \
	        t = cont[j];  cont[j]  = cont[j - 1];  cont[j - 1]  = t; \
	      } \
	    pad = sprintf("%" width "s", ""); \
	    for (i = 1; i <= n; i++) { \
	      on = color ? "\033[36m" : ""; off = color ? "\033[0m" : ""; \
	      printf "%s%-" width "s%s  %s\n", on, names[i], off, descs[i]; \
	      m = split(cont[i], c, "\n"); \
	      for (k = 2; k <= m; k++) printf "%s  %s\n", pad, c[k]; \
	    } \
	  }' $(MAKEFILE_LIST)
```

A `##` line counts as documentation only when it starts with a name made of
non-space, non-colon characters, then `: `.  Any other `## text` is an
ordinary comment.  The name is split off at the first `: `, so a description
may contain more colons.  The sort is a plain insertion sort because `asort`
is a GNU awk extension.

In a terminal `-t 1` is true even with `--output-sync` set, because serial
runs are not captured.  Under `-j` or in a pipe it is false, so color turns
itself off.

### Scripts and recipes

A recipe is a command.  When it needs an `if`, a loop or error handling, it is
a script: `scripts/` is linted with shellcheck, can have BATS tests (see
[convention-bats.md](convention-bats.md)), and sets its own `errexit`,
`pipefail` and `nounset` under the shell-style rules.  The Makefile hands
configuration to it through the environment:

```make
vm-start:
	LIMA_INSTANCE='$(LIMA_INSTANCE)' ./scripts/vm.sh start
```

### Parallel make

`make -j` works for `lint` and `test` leaves.  With `--output-sync=target`
each target's output, including its `SECTION` banner, comes out as one block
when the target finishes, in finish order.  Stdout and stderr keep their
order inside the block.  The costs are that nothing shows until a target
completes, and that a prompt appears late or blind, which is why interactive
targets never run under `-j`.

`-j` is opt-in.  Hooks and CI pass it, and CI running in parallel is what
finds a missing prerequisite.  The Makefile never sets it: a bare `-j` has no
limit, a fixed number ignores the machine, and a default hides serial-only
targets (`setup`, anything that prompts or changes shared state).  Declare
ordering with prerequisites, or with `.WAIT` between groups:

```make
pre-commit-all: pre-commit-fast .WAIT pre-commit-slow
```

Do not use `.NOTPARALLEL`; it turns parallelism off for the whole file.

### Gates

`pre-commit-fast` is the cheap set, safe to run from a git hook: the secrets
check first, then the other `lint-*` leaves.  `pre-commit-slow` is the rest.
`pre-commit-all` runs both, fast first.  There is no `all` target; a bare
`make` prints help.

### Includes

`include` stops with an error when the file is missing.  `-include` ignores
it, so a missing required file fails later with "No rule to make target", away
from the cause.  Use `-include` only for an optional file such as an untracked
`local.mk`.


## Migration

Bring a Makefile into line when it is touched; do not rewrite them all at
once.  A touched Makefile that fails under the strict preamble gets fixed in
the same change.  A rename updates every caller in that change (rule 20):

```sh
git grep -n -e 'old-name'
```

Check the git hooks, the CI workflows, the docs and any other Makefile that
runs `$(MAKE) old-name`.  Keep an alias only when something outside the repo
refers to the name, and put the reason in a comment next to it.
