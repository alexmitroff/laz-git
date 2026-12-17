#!/usr/bin/env bash
set -eu

cd "$(dirname "$0")/.."

tmp=$(mktemp -d)

trap 'rm -rf "$tmp"' EXIT

fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -Fusource_editor -FU"$tmp" -FE"$tmp" tests/blame.pas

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

PATH=/nonexistent check 1 '// Git is not installed' < "$file"
check 1 '// The author is unknown' < "$file"

git init -q
check 1 '// The author is unknown' < "$file"

git add -- "$file"
check 1 '// You. Right now' < "$file"

GIT_AUTHOR_DATE='2026-01-01T00:30:00+0200' git -c user.name=Alex \
  -c user.email=alex@example.org commit -qm 'First commit'
hash=$(git rev-parse HEAD)
expected="// Alex · 2026-01-01 · ${hash:0:7} · First commit"
check 1 "$expected" < "$file"

check 2 "$expected" <<< $'inserted\nfirst\nsecond'
page=$(./blame "$file" 2 4 <<< $'inserted\nfirst\nedited\nsecond')
test "$page" = "$expected
// You. Right now
$expected"

check 1 '// You. Right now' <<< $'edited\nsecond'

check 3 '// You. Right now' < "$file"

printf 'edited\nsecond\n' > "$file"
check 1 '// You. Right now' < "$file"

# Lazarus on Linux can supply LF text for a file committed with CRLF.
file="$tmp/windows.pas"
printf 'first\r\nsecond\r\nthird\r\n' > "$file"
git -c core.autocrlf=false add -- "$file"
GIT_AUTHOR_DATE='2026-01-02T10:00:00Z' git -c user.name=Alex \
  -c user.email=alex@example.org commit -qm 'CRLF file'
hash=$(git rev-parse HEAD)
expected="// Alex · 2026-01-02 · ${hash:0:7} · CRLF file"
page=$(./blame "$file" 1 3 <<< $'first\n  second\nthird')
test "$page" = "$expected
// You. Right now
$expected"
check 1 "$expected" < "$file"

# Simulate Git hanging before reading a buffer larger than the pipe.
mkdir bin
cat > bin/git <<'EOF'
#!/bin/sh
if [ "$1" = blame ]; then
  echo "$$" > "$marker"
  exec sleep 20
fi
exit 0
EOF
chmod +x bin/git
printf '%0200000d\n' 0 > large
marker="$tmp/started" PATH="$tmp/bin:$PATH" timeout 3 ./blame "$file" 1 --cancel < large > result
test -s started
test -z "$(cat result)"
if kill -0 "$(cat started)" 2>/dev/null; then
  echo 'Cancelled Git process still running' >&2
  exit 1
fi
