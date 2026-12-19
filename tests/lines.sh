#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -Fusource_editor -FU"$tmp" -FE"$tmp" tests/lines.pas
mkdir "$tmp/repo"
cd "$tmp/repo"
git init -q
git config core.autocrlf false
file='-π [1] "test".pas'
index_is() {
  git show ":$file" > ../actual
  printf '%s' "$1" | cmp - ../actual
}
printf 'one\ntwo\nthree' > "$file"
git --literal-pathspecs add -- "$file"
git -c user.name=test -c user.email=test@example.com commit -qm base
printf 'ONE\r\nTWO\r\nTHREE' > "$file"
cp -- "$file" ../original
../lines "$file" stage ' M' 2 2
index_is $'one\nTWO\nthree'
if ../lines "$file" stage MM 1 1 stale 2> ../error; then exit 1; fi
grep -q 'Git index changed' ../error
index_is $'one\nTWO\nthree'
../lines "$file" stage MM 1 3
index_is $'ONE\nTWO\nTHREE'
../lines "$file" unstage MM 1 2
index_is $'one\ntwo\nTHREE'
cmp -- "$file" ../original

printf 'first\nsecond\nthird\n' > new
chmod +x new
../lines new stage ' ?' 2 2
[[ $(git show :new) == second ]]
[[ $(git ls-files --stage new) == 100755* ]]
../lines new unstage AM 1 1
[[ -z $(git ls-files new) ]]
[[ $(wc -l < new) == 3 ]]

printf 'intent\nsecond\n' > intent
git add -N intent
../lines intent stage ' A' 1 1
[[ $(git show :intent) == intent ]]

git --literal-pathspecs reset -q -- "$file"
rm -- "$file"
../lines "$file" stage ' D' 2 2
index_is $'one\nthree'
../lines "$file" stage MD 1 2
[[ -z $(git --literal-pathspecs ls-files -- "$file") ]]
../lines "$file" unstage 'D ' 1 2
index_is $'one\ntwo\n'
[[ ! -e $file ]]
