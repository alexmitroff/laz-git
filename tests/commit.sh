#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -FU"$tmp" -FE"$tmp" tests/commit.pas
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q -b work "$tmp/repo"
cd "$tmp/repo"
git config user.name Test
git config user.email test@example.com
echo staged > file
git add file
echo unstaged > file
echo other > untracked
tree=$(git write-tree)
if ../commit work $' \n\t' 2>../error; then exit 1; fi
grep -q 'Enter a commit message' ../error
if ../commit stale message 2>../error; then exit 1; fi
grep -q 'branch changed' ../error
message=$'-initial π\n\nBody with "quotes" and $variables'
../commit work "$message"
[[ $(git log -1 --format=%B) == "$message" ]]
[[ $(git rev-parse HEAD^{tree}) == "$tree" && $(cat file) == unstaged ]]
[[ $(cat untracked) == other ]]
if ../commit work empty 2>../error; then exit 1; fi
grep -q 'No staged changes' ../error

git add file
echo latest > file
tree=$(git write-tree)
printf '#!/bin/sh\necho "hook rejected" >&2\nexit 1\n' > .git/hooks/commit-msg
chmod +x .git/hooks/commit-msg
if ../commit work rejected 2>../error; then exit 1; fi
grep -q 'hook rejected' ../error
[[ $(git write-tree) == "$tree" && $(git rev-list --count HEAD) == 1 ]]
rm .git/hooks/commit-msg
../commit work retry
[[ $(git rev-parse HEAD^{tree}) == "$tree" && $(cat file) == latest ]]
[[ $(git rev-list --count HEAD) == 2 ]]
