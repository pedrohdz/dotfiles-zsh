#!/usr/bin/env bats
#
# home/.local/bin/tmux-url-picker.  --extract is plain text in, text out.  The
# picking and copying run against a fake tmux that logs its calls and a fake
# fzf, so nothing here starts a tmux server (integration-tmux/ does).

load ../test_helper

setup() {
  unset TMUX_URL_LINES
  make_stubs
  stub_tmux
  stub_fzf
  PICKER="$BIN_DIR/tmux-url-picker"
  set_pane_text ''
}


#------------------------------------------------------------------------------
# Helper functions
#------------------------------------------------------------------------------
# extract <text>: runs `tmux-url-picker --extract` with <text> on stdin.
extract() {
  run "$PICKER" --extract <<< "$1"
}


#------------------------------------------------------------------------------
# --extract
#------------------------------------------------------------------------------
@test 'extract: a plain URL is printed as it is' {
  extract 'see https://example.com/a/b?c=d#e for more'
  assert_success
  assert_output 'https://example.com/a/b?c=d#e'
}

@test 'extract: both http and https, other schemes ignored' {
  extract 'http://a.example/1 https://b.example/2 ftp://c.example/3'
  assert_success
  assert_output $'https://b.example/2\nhttp://a.example/1'
}

@test 'extract: newest first, duplicates removed' {
  extract $'https://a.example\nhttps://b.example\nhttps://a.example\nhttps://c.example'
  assert_success
  assert_output $'https://c.example\nhttps://a.example\nhttps://b.example'
}

@test 'extract: several URLs on one line' {
  extract 'https://a.example https://b.example'
  assert_success
  assert_output $'https://b.example\nhttps://a.example'
}

@test 'extract: trailing sentence punctuation is dropped' {
  extract $'https://a.example/x.\nhttps://b.example/y,\nhttps://c.example/z;'
  assert_success
  assert_output $'https://c.example/z\nhttps://b.example/y\nhttps://a.example/x'
}

@test 'extract: a trailing ? ! or : is dropped' {
  extract $'https://a.example/x?\nhttps://b.example/y!\nhttps://c.example/z:'
  assert_success
  assert_output $'https://c.example/z\nhttps://b.example/y\nhttps://a.example/x'
}

@test 'extract: a closing parenthesis with no opener is dropped' {
  extract '(see https://example.com).'
  assert_success
  assert_output 'https://example.com'
}

@test 'extract: balanced parentheses in the URL are kept' {
  extract 'https://en.wikipedia.org/wiki/Foo_(bar).'
  assert_success
  assert_output 'https://en.wikipedia.org/wiki/Foo_(bar)'
}

@test 'extract: a URL in square brackets stops before the ]' {
  extract '[https://example.com/a]'
  assert_success
  assert_output 'https://example.com/a'
}

@test 'extract: an IPv6 host is kept whole' {
  extract 'listening on http://[::1]:8080/x'
  assert_success
  assert_output 'http://[::1]:8080/x'
}

@test 'extract: an ids[]=1 query string is kept whole' {
  extract 'https://example.com/?ids[]=1&ids[]=2'
  assert_success
  assert_output 'https://example.com/?ids[]=1&ids[]=2'
}

@test 'extract: quotes and angle brackets end the URL' {
  extract $'"https://a.example/x" \'https://b.example/y\' <https://c.example/z>'
  assert_success
  assert_output $'https://c.example/z\nhttps://b.example/y\nhttps://a.example/x'
}

@test 'extract: text with no URL prints nothing and succeeds' {
  extract 'nothing to see here'
  assert_success
  assert_output ''
}


#------------------------------------------------------------------------------
# Usage
#------------------------------------------------------------------------------
@test 'no argument: usage on stderr, exit 1' {
  run --separate-stderr "$PICKER"
  assert_failure 1
  assert_output ''
  [[ $stderr == *'usage: tmux-url-picker'* ]]
}

@test 'an unknown option is a usage error' {
  run --separate-stderr "$PICKER" --bogus
  assert_failure 1
  [[ $stderr == *'usage: tmux-url-picker'* ]]
}

@test 'a non-numeric TMUX_URL_LINES is refused' {
  TMUX_URL_LINES=lots run --separate-stderr "$PICKER" %1
  assert_failure 1
  [[ $stderr == *'TMUX_URL_LINES must be a number'* ]]
}


#------------------------------------------------------------------------------
# Reading the pane
#------------------------------------------------------------------------------
@test 'the pane is read joined, with 3000 lines of scrollback by default' {
  set_pane_text 'https://example.com'
  run "$PICKER" %7
  assert_success
  assert_tmux_called 'capture-pane -J -p -S -3000 -t %7'
}

@test 'TMUX_URL_LINES sets the scrollback' {
  set_pane_text 'https://example.com'
  TMUX_URL_LINES=50 run "$PICKER" %1
  assert_success
  assert_tmux_called 'capture-pane -J -p -S -50 -t %1'
}

@test 'a pane that cannot be read is an error' {
  FAKE_CAPTURE_FAILS=1 run --separate-stderr "$PICKER" %1
  assert_failure 1
  [[ $stderr == *'Unable to read pane %1'* ]]
  assert_tmux_called 'display-message -l tmux-url-picker: Unable to read pane'
}

@test 'a pane with no URLs says so and copies nothing' {
  set_pane_text 'nothing here'
  run "$PICKER" %1
  assert_success
  assert_tmux_called 'display-message -l No URLs found in this pane'
  assert_file_not_exists "$STATE/buffer"
}


#------------------------------------------------------------------------------
# Choosing and copying
#------------------------------------------------------------------------------
@test 'a single URL is copied without asking' {
  set_pane_text 'open https://example.com/only please'
  run "$PICKER" %1
  assert_success
  assert_file_not_exists "$STATE/fzf.in"
  assert_equal "$(cat "$STATE/buffer")" 'https://example.com/only'
  assert_tmux_called 'display-message -l Copied: https://example.com/only'
}

@test 'the copy has no trailing newline' {
  local _url='https://example.com/only'
  set_pane_text "$_url"
  run "$PICKER" %1
  assert_success
  assert_equal "$(wc -c < "$STATE/buffer")" "${#_url}"
}

@test 'several URLs go to fzf, newest first' {
  set_pane_text $'https://a.example/1\nhttps://b.example/2'
  run "$PICKER" %1
  assert_success
  assert_equal "$(cat "$STATE/fzf.in")" $'https://b.example/2\nhttps://a.example/1'
}

@test 'the URL chosen in fzf is the one copied' {
  set_pane_text $'https://a.example/1\nhttps://b.example/2'
  FAKE_FZF_PICK=2 run "$PICKER" %1
  assert_success
  assert_equal "$(cat "$STATE/buffer")" 'https://a.example/1'
  assert_tmux_called 'display-message -l Copied: https://a.example/1'
}

@test 'Esc in fzf (130) copies nothing and is not an error' {
  set_pane_text $'https://a.example/1\nhttps://b.example/2'
  FAKE_FZF_STATUS=130 run "$PICKER" %1
  assert_success
  assert_file_not_exists "$STATE/buffer"
  refute_tmux_called 'Copied'
}

@test 'no match in fzf (1) copies nothing and is not an error' {
  set_pane_text $'https://a.example/1\nhttps://b.example/2'
  FAKE_FZF_STATUS=1 run "$PICKER" %1
  assert_success
  assert_file_not_exists "$STATE/buffer"
}

@test 'an fzf failure is an error' {
  set_pane_text $'https://a.example/1\nhttps://b.example/2'
  FAKE_FZF_STATUS=2 run --separate-stderr "$PICKER" %1
  assert_failure 1
  [[ $stderr == *'Unable to choose a URL (exit 2)'* ]]
  assert_file_not_exists "$STATE/buffer"
}

@test 'several URLs and no fzf is an error that says so' {
  set_pane_text $'https://a.example/1\nhttps://b.example/2'
  PATH="$(path_without_fzf)" run --separate-stderr "$PICKER" %1
  assert_failure 1
  [[ $stderr == *'fzf not found'* ]]
  assert_file_not_exists "$STATE/buffer"
}

@test 'a single URL needs no fzf at all' {
  set_pane_text 'https://example.com/only'
  PATH="$(path_without_fzf)" run "$PICKER" %1
  assert_success
  assert_equal "$(cat "$STATE/buffer")" 'https://example.com/only'
}


#------------------------------------------------------------------------------
# Messages
#------------------------------------------------------------------------------
@test 'a URL is loaded with load-buffer -w, so it reaches the outer clipboard' {
  set_pane_text 'https://example.com/only'
  run "$PICKER" %1
  assert_success
  assert_tmux_called 'load-buffer -w -'
}

@test 'messages use display-message -l: a #(command) in a URL is never run' {
  set_pane_text 'https://example.com/#(touch${IFS}pwned)'
  run "$PICKER" %1
  assert_success
  assert_tmux_called 'display-message -l Copied: https://example.com/#(touch${IFS}pwned)'
  # Every display-message call carries -l, and there is at least one.
  run grep -E '^display-message ' "$STATE/tmux.log"
  assert_success
  refute_line --regexp '^display-message ([^-]|-[^l])'
}

@test 'the message shows at most the first 100 characters of the URL' {
  local _url
  _url="https://example.com/$(printf 'a%.0s' {1..200})"
  set_pane_text "$_url"
  run "$PICKER" %1
  assert_success
  assert_equal "$(cat "$STATE/buffer")" "$_url"
  assert_tmux_called "display-message -l Copied: ${_url:0:100}"
  refute_tmux_called "${_url:0:101}"
}
