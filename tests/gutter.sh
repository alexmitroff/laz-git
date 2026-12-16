#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Fu. -FU"$tmp" -FE"$tmp" tests/gutter.pas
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
check B1B2B3B4B5 < "$file"
git --literal-pathspecs add -- "$file"
check B1B2B3B4B5 < "$file"
git -c user.name=Test -c user.email=test@example.org commit -qm baseline
check '' <<< $'one\ntwo\nthree\nfour\nfive'
check B2B4 <<< $'one\nTWO\nthree\nadded\nfour\nfive'
check D0D1D2 <<< $'two\nfour'
check D1 <<< $'one\nfour\nfive'
check B2D2 <<< $'one\nreplacement\nfour\nfive'
check D0 < /dev/null
printf 'one\nstaged\nthree\nfour\nfive\n' > "$file"
git --literal-pathspecs add -- "$file"
check B2B5 <<< $'one\nstaged\nthree\nfour\nunsaved'
check '' <<< $'one\ntwo\nthree\nfour\nfive'
test -z "$(find . -name 'lazgit-*' -print -quit)"
