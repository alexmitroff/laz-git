#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -FU"$tmp" -FE"$tmp" tests/worker.pas
cd "$tmp"

# One extra byte on stderr must stop the command before it finishes.
cat > git <<'EOF'
#!/bin/sh
case "$2" in
  streams)
    head -c 131072 /dev/zero >&2
    cat
    exit 0 ;;
  add)
    if [ "$4" = writing ]; then
      touch writing
      sleep 0.3
      touch written
    fi
    exit 0 ;;
  reset) echo 'reset failed' >&2; touch failed; exit 1 ;;
  status)
    if [ -f written ]; then
      # Let the fake Git parent reap its helper when the whole group is stopped.
      trap 'wait; exit 0' TERM
      sleep 10 &
      echo "$!" > helper
      echo "$$" > refreshing
      wait
      exit 0
    fi
    if [ -f failed ]; then exit 1; fi
    # A valid first record must not be published after an exception.
    printf ' M unit.pas\000'
    exec head -c "$(cat limit)" /dev/zero ;;
esac
echo "$1" > limit
head -c "$1" /dev/zero
if [ "$2" = overflow ]; then
  echo "$$" > pid
  printf x >&2
  exec sleep 60
fi
EOF
chmod +x git
PATH="$tmp:$PATH" timeout 35 ./worker
test -s pid
if kill -0 "$(cat pid)" 2>/dev/null; then
  echo 'Oversized Git command still running' >&2
  exit 1
fi
if kill -0 "$(cat refreshing)" 2>/dev/null; then
  echo 'Status process still running after shutdown' >&2
  exit 1
fi
test -s helper
if kill -0 "$(cat helper)" 2>/dev/null; then
  echo 'Git helper still running after shutdown' >&2
  exit 1
fi
