#! /usr/bin/env bash
set -o errexit
set -o pipefail
set -o nounset


# Prints the `## name: description` lines of the given Makefiles as a table,
# sorted by name, with the name column as wide as the longest name.  A line
# that starts with `##` and two spaces continues the description above it.
# Names are colored when stdout is a terminal and NO_COLOR is unset or empty.
# `make help` runs this; see docs/convention-makefile.md, Help.
#
# Usage: make-help.sh MAKEFILE...

AWK_PROGRAM=$(
  cat << 'AWK'
/^##  / && ok {
  sub(/^##  +/, "")
  cont[n] = cont[n] "\n" $0
  next
}
/^## / && match($0, /^## [^ :]+: /) {
  n++
  ok = 1
  names[n] = substr($0, 4, RLENGTH - 5)
  descs[n] = substr($0, RLENGTH + 1)
  if (length(names[n]) > width) width = length(names[n])
  next
}
{ ok = 0 }
END {
  # A plain insertion sort: asort is a GNU awk extension.
  for (i = 2; i <= n; i++)
    for (j = i; j > 1 && names[j - 1] > names[j]; j--) {
      t = names[j]; names[j] = names[j - 1]; names[j - 1] = t
      t = descs[j]; descs[j] = descs[j - 1]; descs[j - 1] = t
      t = cont[j];  cont[j]  = cont[j - 1];  cont[j - 1]  = t
    }
  pad = sprintf("%" width "s", "")
  for (i = 1; i <= n; i++) {
    on = color ? "\033[36m" : ""
    off = color ? "\033[0m" : ""
    printf "%s%-" width "s%s  %s\n", on, names[i], off, descs[i]
    m = split(cont[i], c, "\n")
    for (k = 2; k <= m; k++) printf "%s  %s\n", pad, c[k]
  }
}
AWK
)


#------------------------------------------------------------------------------
# Main
#------------------------------------------------------------------------------
if [[ $# -lt 1 ]]; then
  echo "Usage: ${0##*/} MAKEFILE..." >&2
  exit 2
fi

_color=0
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  _color=1
fi

exec awk -v color="$_color" "$AWK_PROGRAM" "$@"
