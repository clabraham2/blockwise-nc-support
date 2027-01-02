#!/bin/sh
# Checks one commit message, read from stdin, against Conventional Commits 1.0.0:
# https://www.conventionalcommits.org/en/v1.0.0/
# Exits 1 and says what is wrong when the message does not conform.
# The commit-msg hook and the GitHub workflow both call this script.

# The spec requires feat and fix and allows any other type. These are the ones
# it names, and revert. A type that is not listed is rejected, to catch typos.
types='build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test'

message=$(cat)
header=$(printf '%s\n' "$message" | sed -n 1p)
second=$(printf '%s\n' "$message" | sed -n 2p)
status=0

# The spec is not case-sensitive, except for BREAKING CHANGE.
if ! printf '%s\n' "$header" |
  grep -Eiq "^($types)(\([^()[:space:]][^()]*\))?!?: [^[:space:]]"; then
  status=1
  cat <<EOF
The first line is not a Conventional Commits header.
  got:      $header
  expected: type: description, type(scope): description, or either with ! before the colon
  types:    $(printf '%s' "$types" | sed 's/|/, /g')
  example:  fix: keep the attachment point of a setup without fixture bodies
EOF
fi

if [ -n "$second" ]; then
  status=1
  cat <<EOF
The body must begin one blank line after the description.
  line 2:   $second
EOF
fi

# A breaking-change footer that is not written exactly so is missed by tools.
breaking=$(printf '%s\n' "$message" | sed 1d |
  grep -Ei '^breaking[ -]change(:| #)' |
  grep -Ev '^BREAKING[ -]CHANGE(: | #)[^[:space:]]')
if [ -n "$breaking" ]; then
  status=1
  cat <<EOF
A breaking-change footer must be "BREAKING CHANGE: description", in upper case.
  got:      $breaking
EOF
fi

exit $status
