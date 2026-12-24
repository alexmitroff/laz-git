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

mkdir sub
printf 'binary\0file' > sub/data
git add sub/data
rm sub/data
echo staged > "$file"
git add -- "$file"
echo local >> "$file"
tree=$(git write-tree)
if ../stage stale "$file" sub/data 2>../error; then exit 1; fi
grep -q 'Files changed' ../error
[[ $(tail -n 1 -- "$file") == 'new edit' && ! -e sub/data ]]
if ../stage discard "$file" untouched 2>../error; then exit 1; fi
[[ $(cat untouched) == unrelated && $(tail -n 1 -- "$file") == 'new edit' ]]
rmdir sub
echo obstruction > sub
if ../stage discard sub/data 2>../error; then exit 1; fi
[[ $(cat sub) == obstruction ]]
rm sub
../stage discard "$file" sub/data
[[ $(cat -- "$file") == staged && $(git write-tree) == "$tree" ]]
cmp sub/data <(printf 'binary\0file')
