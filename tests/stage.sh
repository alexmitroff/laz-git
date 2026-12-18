#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -FU"$tmp" -FE"$tmp" tests/stage.pas
mkdir "$tmp/repo"
cd "$tmp/repo"
git init -q
file='-π [1].pas'
echo original > "$file"
echo unrelated > '-π 1.pas'
../stage stage "$file"
[[ $(git -c core.quotePath=false ls-files) == "$file" ]]
echo changed >> "$file"
../stage unstage "$file"
[[ -z $(git ls-files) ]]
[[ $(tail -n 1 -- "$file") == changed ]]

git add .
git -c user.name=test -c user.email=test@example.com commit -qm initial
echo partial >> "$file"
../stage stage "$file"
echo latest >> "$file"
../stage stage "$file"
git diff --quiet
../stage unstage "$file"
git diff --cached --quiet
[[ $(tail -n 1 -- "$file") == latest ]]

git mv -- '-π 1.pas' renamed
echo unrelated > untouched
../stage stage "$file" untouched
../stage unstage renamed "$file"
[[ $(git diff --cached --name-only) == untouched ]]
../stage unstage untouched
git diff --cached --quiet
[[ -f renamed ]]
../stage stage '-π 1.pas'
[[ $(git -c core.quotePath=false diff --cached --name-status) == $'D\t-π 1.pas' ]]
