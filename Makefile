# dotfiles-zsh: lint and test entry point.
#
# One place for local use, the git pre-commit hook and CI.  One-line commands
# live here; anything that branches lives in scripts/.  Run `make help` for
# the targets.  Rules: docs/convention-makefile.md.

#------------------------------------------------------------------------------
# Preamble
#------------------------------------------------------------------------------
SHELL            := bash
.SHELLFLAGS      := -o errexit -o nounset -o pipefail -c
.DEFAULT_GOAL    := help
.DELETE_ON_ERROR:
.SUFFIXES:
MAKEFLAGS        += --no-builtin-rules --warn-undefined-variables
MAKEFLAGS        += --output-sync=target


#------------------------------------------------------------------------------
# Validate
#------------------------------------------------------------------------------
# Everything except `help` must run inside this repo's nix-shell.
NO_SHELL_GOALS := help
ifneq ($(filter-out $(NO_SHELL_GOALS),$(or $(MAKECMDGOALS),help)),)
  EXPECTED_SHELL := $(shell cat .nix-shell-id 2>/dev/null)
  ifndef DOTFILES_ZSH_SHELL
    $(error Not in the nix-shell for this repo.  Run: nix-shell)
  endif
  ifneq ($(DOTFILES_ZSH_SHELL),$(EXPECTED_SHELL))
    $(error Wrong nix-shell: in '$(DOTFILES_ZSH_SHELL)', want '$(EXPECTED_SHELL)'.  Run nix-shell from this repo)
  endif
endif


#------------------------------------------------------------------------------
# Variables
#------------------------------------------------------------------------------
# Costly to regenerate: tool caches.  See clean-cache.
CACHE_DIR ?= .cache

# The commit range the history scan covers; empty means all of it.  CI sets
# it on a pull request (for example origin/main..HEAD).  Exported, so the
# recipe reads it from the environment and needs no quoting.
export GITLEAKS_LOG_OPTS ?=
GITLEAKS_CMD := gitleaks --no-banner --verbose git

# Python writes its bytecode here instead of next to the sources.
export PYTHONPYCACHEPREFIX := $(CACHE_DIR)/pycache

# norm LIST: LIST without a leading ./ or trailing /, sorted.
norm = $(sort $(patsubst %/,%,$(patsubst ./%,%,$(1))))

# The BATS suites: one directory each under tests/bats.  integration-tmux
# starts a private tmux server, which agent sessions must not do: they run
# tests/bats/unit@test-bats.
BATS_DIRS    := $(call norm,$(wildcard tests/bats/*/))
BATS_TARGETS := $(addsuffix @test-bats,$(BATS_DIRS))

# Each zsh test is a stand-alone script.
ZSH_TESTS   := $(call norm,$(wildcard tests/zsh/test-*.zsh))
ZSH_TARGETS := $(addsuffix @test-zsh,$(ZSH_TESTS))

# Shell files shellcheck reads: an sh or bash shebang, or a `# shellcheck
# shell=` directive (sourced files have no shebang).  Not Markdown (code
# samples) and not .bats (shellcheck cannot parse them).  Lazy, so `help`
# does not run git.
SHELL_SCRIPTS = $(call norm,$(filter-out $(SHELLCHECK_SKIP),$(shell git grep \
                  --untracked --files-with-matches -E \
                  '^([#]! ?/(usr/bin/env |bin/)(ba)?sh|[#] shellcheck shell=(ba)?sh)' \
                  -- ':!*.md' ':!*.bats')))

# Older scripts that do not pass shellcheck yet.  Fix one, then remove it
# from this list.
SHELLCHECK_SKIP := \
	home/.local/bin/activate-node.sh \
	home/.local/bin/claude-status \
	home/.local/bin/kubectl-clean \
	home/.local/bin/mtu-check-macos.sh \
	update.sh

define SECTION

:: ============================================================================
:: Processing: $@
:: ============================================================================
endef


#------------------------------------------------------------------------------
# Gates
#------------------------------------------------------------------------------
## pre-commit-fast: The cheap gate: every lint (the git pre-commit hook runs it)
.PHONY: pre-commit-fast
pre-commit-fast: lint

## pre-commit-slow: The rest: every test
.PHONY: pre-commit-slow
pre-commit-slow: test

## pre-commit-all: Everything CI runs: fast, then slow
.PHONY: pre-commit-all
pre-commit-all: \
    pre-commit-fast \
    .WAIT \
    pre-commit-slow

## pre-commit: The short name for pre-commit-all
.PHONY: pre-commit
pre-commit: pre-commit-all


#------------------------------------------------------------------------------
# Lint
#------------------------------------------------------------------------------
# lint-gitleaks goes first, and .WAIT keeps the rest back under -j.
## lint: Run every lint-* check
.PHONY: lint
lint: \
    lint-gitleaks \
    .WAIT \
    lint-actionlint \
    lint-makefile \
    lint-nix \
    lint-shellcheck \
    lint-zizmor

## lint-gitleaks: Scan the staged changes, then the history, for secrets
##  Listed first in lint: a leaked secret matters more than a style problem.
.PHONY: lint-gitleaks
lint-gitleaks:
	$(info $(SECTION))
	@echo ':: Scanning the staged changes for secrets'
	$(GITLEAKS_CMD) --staged --redact .
	@echo ':: Scanning the history for secrets'
	$(GITLEAKS_CMD) --redact $${GITLEAKS_LOG_OPTS:+--log-opts="$$GITLEAKS_LOG_OPTS"} .

# Not a lint-* leaf, on purpose: `lint` runs every one of those, and CI logs
# must never show a secret.
## gitleaks-unredacted: Same scans as lint-gitleaks, findings not redacted
.PHONY: gitleaks-unredacted
gitleaks-unredacted:
	$(info $(SECTION))
	$(GITLEAKS_CMD) --staged .
	$(GITLEAKS_CMD) $${GITLEAKS_LOG_OPTS:+--log-opts="$$GITLEAKS_LOG_OPTS"} .

## lint-actionlint: Lint the GitHub Actions workflows
.PHONY: lint-actionlint
lint-actionlint:
	$(info $(SECTION))
	actionlint

## lint-makefile: Check the Makefile against docs/convention-makefile.md
.PHONY: lint-makefile
lint-makefile:
	$(info $(SECTION))
	MAKE='$(MAKE)' ./scripts/lint-makefile.sh

## lint-nix: Check that shell.nix parses
.PHONY: lint-nix
lint-nix:
	$(info $(SECTION))
	nix-instantiate --parse shell.nix > /dev/null

## lint-shellcheck: Lint the shell scripts
.PHONY: lint-shellcheck
lint-shellcheck:
	$(info $(SECTION))
	shellcheck --external-sources $(SHELL_SCRIPTS)

## lint-zizmor: Audit the GitHub Actions workflows for security problems
##  Offline: the online audits need a GitHub token.
.PHONY: lint-zizmor
lint-zizmor:
	$(info $(SECTION))
	zizmor --offline .github


#------------------------------------------------------------------------------
# Test
#------------------------------------------------------------------------------
## test: Run every test suite
.PHONY: test
test: \
    test-bats \
    test-python \
    test-zsh

## test-bats: Run all the BATS suites (integration-tmux starts a tmux server)
.PHONY: test-bats
test-bats: $(BATS_TARGETS)

## <path>@test-bats: Run one BATS suite, such as tests/bats/unit@test-bats
.PHONY: $(BATS_TARGETS)
$(BATS_TARGETS): %@test-bats:
	$(info $(SECTION))
	bats --recursive '$*'

## test-zsh: Run all the zsh tests
.PHONY: test-zsh
test-zsh: $(ZSH_TARGETS)

## <path>@test-zsh: Run one zsh test, such as tests/zsh/test-dirring.zsh@test-zsh
.PHONY: $(ZSH_TARGETS)
$(ZSH_TARGETS): %@test-zsh:
	$(info $(SECTION))
	zsh '$*'

## test-python: Run the Python unit tests
.PHONY: test-python
test-python:
	$(info $(SECTION))
	python3 -m unittest discover --start-directory tests/python --verbose


#------------------------------------------------------------------------------
# Clean
#------------------------------------------------------------------------------
## clean-cache: Remove $(CACHE_DIR)/ (tool caches)
.PHONY: clean-cache
clean-cache: export SAFE_RM_DIR := $(CACHE_DIR)
clean-cache:
	$(info $(SECTION))
	./scripts/safe-rm.sh


#------------------------------------------------------------------------------
# Help
#------------------------------------------------------------------------------
## help: Show this help
.PHONY: help
help:
	@./scripts/make-help.sh $(MAKEFILE_LIST)
