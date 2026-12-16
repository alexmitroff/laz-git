#!/usr/bin/env bash

cd "$(dirname "$0")/.."

tmp=$(mktemp -d)

trap 'rm -rf "$tmp"' EXIT

fpc -Cr -Co -Ci -vwnh -Sew -Fu. -FU"$tmp" -FE"$tmp" tests/blame.pas

cd "$tmp"

file="$tmp/sub dir/unit [1].pas"
mkdir 'sub dir'
printf 'first\nsecond\n' > "$file"

check() {
  local actual
  actual=$(./blame "$file" "$1")
  if [[ "$actual" != "$2" ]]; then
    printf 'Expected <%s>, got <%s>\n' "$2" "$actual" >&2
    exit 1
  fi
}

PATH=/nonexistent check 1 '// git is not installed' < "$file"
check 1 '// this file is not tracked' < "$file"

git init -q
check 1 '// this file is not tracked' < "$file"

git add -- "$file"
check 1 '// You. Right now' < "$file"

GIT_AUTHOR_DATE='2026-01-01T00:30:00+0200' git -c user.name=Alex \
  -c user.email=alex@example.org commit -qm 'First commit'
hash=$(git rev-parse HEAD)
expected="// Alex · 2026-01-01 · ${hash:0:7} · First commit"
check 1 "$expected" < "$file"

check 2 "$expected" <<< $'inserted\nfirst\nsecond'

check 1 '// You. Right now' <<< $'edited\nsecond'

check 3 '// You. Right now' < "$file"

printf 'edited\nsecond\n' > "$file"
check 1 '// You. Right now' < "$file"
