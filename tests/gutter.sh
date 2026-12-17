#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -Fusource_editor -FU"$tmp" -FE"$tmp" tests/gutter.pas
cd "$tmp"
export TMPDIR="$tmp"
mkdir sub
file="$tmp/sub/test [1].pas"
printf 'one\r\ntwo\r\nthree\r\nfour\r\nfive\r\n' > "$file"

check() {
  local actual
  actual=$(./gutter "$file")
  if [[ "$actual" != "$1" ]]; then
    printf 'Expected <%s>, got <%s>\n' "$1" "$actual" >&2
    exit 1
  fi
}

check '' < "$file"
git init -q
check U1U2U3U4U5 < "$file"
git --literal-pathspecs add -- "$file"
check A1A2A3A4A5 < "$file"
git -c user.name=Test -c user.email=test@example.org commit -qm baseline
check '' <<< $'one\ntwo\nthree\nfour\nfive'
check M2A4 <<< $'one\nTWO\nthree\nadded\nfour\nfive'
check M2A3A4 <<< $'one\nTWO\nadded\nanother\nthree\nfour\nfive'
check A1A7 <<< $'start\none\ntwo\nthree\nfour\nfive\nend'
check D0D1D2 <<< $'two\nfour'
check D1 <<< $'one\nfour\nfive'
check M2D2 <<< $'one\nreplacement\nfour\nfive'
check D0 < /dev/null
printf 'one\nstaged\nthree\nfour\nfive\n' > "$file"
git --literal-pathspecs add -- "$file"
check M2M5 <<< $'one\nstaged\nthree\nfour\nunsaved'
check '' <<< $'one\ntwo\nthree\nfour\nfive'
test -z "$(find . -name 'lazgit-*' -print -quit)"
