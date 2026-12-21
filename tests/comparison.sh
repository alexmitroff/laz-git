#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -Fusource_editor -FU"$tmp" -FE"$tmp" tests/comparison.pas
cd "$tmp"
export TMPDIR="$tmp"
git init -q
file='sub/π [1].pas'
mkdir sub
printf 'one\ntwo\nthree\nfour\n' > "$file"
git add "$file"
git -c user.name=test -c user.email=test@example.org commit -qm base
printf 'zero\none\nTWO\nthree\n' > "$file"
git add "$file"
printf 'zero\r\none\r\nlocal\r\nthree\r\n' > "$file"

check() {
  local expected=$1 actual
  shift
  actual=$(./comparison "$@")
  if [[ $actual != "$expected" ]]; then
    printf 'Expected:\n%s\nGot:\n%s\n' "$expected" "$actual" >&2
    exit 1
  fi
}

check $'*|1:zero\n=1:one|2:one\n*2:two|3:TWO\n=3:three|4:three\n*4:four|' staged "$file" MM
check $'=1:zero|1:zero\n=2:one|2:one\n*3:TWO|3:local\n=4:three|4:three' changed "$file" MM
check $'*1:zero|1:unsaved\n*2:one|\n*3:TWO|\n*4:three|' changed "$file" MM '' unsaved
check $'*1:zero|\n*2:one|\n*3:TWO|\n*4:three|' changed "$file" MM '' ''
git restore --staged --worktree -- "$file"
git mv "$file" renamed
check $'=1:one|1:one\n=2:two|2:two\n=3:three|3:three\n=4:four|4:four' staged renamed 'R ' "$file"
rm renamed
check $'*1:one|\n*2:two|\n*3:three|\n*4:four|' changed renamed RD "$file"
printf 'new\n' > new
check '*|1:new' changed new ' ?'
git add new
check '*|1:new' staged new 'A '
printf 'x\0y' > binary
if ./comparison changed binary ' ?' 2>error; then exit 1; fi
grep -q 'Binary file' error
printf 'first\rsecond\r' > bare
check $'*|1:first\n*|2:second' changed bare ' ?'

# CRLF counts as one break. The last unterminated line still fits.
awk 'BEGIN { for (i=1; i<50000; i++) printf "a\r\n"; printf "last" }' > boundary
./comparison changed boundary ' ?' > rows
grep -Fxq '*|50000:last' rows
printf '\r\n' >> boundary
if ./comparison changed boundary ' ?' > /dev/null 2>error; then exit 1; fi
grep -q 'Too many lines' error
check '*|1:unsaved' changed boundary ' ?' '' unsaved

printf 'a1 + b2\n=\n\tπ := 1;\n=\nxéy\n=\nx😀y\n=\nab\ncd\n' > spans
git add spans
printf 'a3 + b4\n=\n\tπ := 123;\n=\nxèy\n=\nxy\n=\na\nbcd!\n' > spans
./comparison changed spans ' M' >/dev/null
LC_ALL=C ./comparison changed spans ' M' >/dev/null
