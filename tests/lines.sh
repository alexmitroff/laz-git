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
if ../lines new stage ' ?' 2 2 2> ../error; then exit 1; fi
grep -q 'untracked file' ../error
[[ -z $(git ls-files new) ]]
git add new
../lines new unstage 'A ' 1 1
[[ $(git show :new) == $'second\nthird' ]]
[[ $(git ls-files --stage new) == 100755* ]]
../lines new unstage AM 1 2
[[ -z $(git ls-files new) ]]
[[ $(wc -l < new) == 3 ]]

printf 'intent\nsecond\n' > intent
git add -N intent
for status in ' A' ' M'; do
  if ../lines intent stage "$status" 1 1 2> ../error; then exit 1; fi
  grep -q 'intent-to-add file' ../error
  [[ $(git status --porcelain=v1 -- intent) == ' A intent' ]]
done

touch empty
git add empty
printf 'first\nsecond\n' > empty
../lines empty stage AM 1 1
[[ $(git show :empty) == first ]]

git --literal-pathspecs reset -q -- "$file"
rm -- "$file"
../lines "$file" stage ' D' 2 2
index_is $'one\nthree'
../lines "$file" stage MD 1 2
[[ -z $(git --literal-pathspecs ls-files -- "$file") ]]
../lines "$file" unstage 'D ' 1 2
index_is $'one\ntwo\n'
[[ ! -e $file ]]

# Prior additions shift display rows, not the patch's index coordinates.
file=shifted
seq 30 > "$file"
git add "$file"
git -c user.name=test -c user.email=test@example.com commit -qm shifted -- "$file"
sed -i '2i extra' "$file"
sed -i '16s/.*/changed/;20s/.*/also changed/;28d' "$file"
../lines "$file" stage ' M' 16 20
git show ":$file" | cmp - <(seq 30 | sed '15s/.*/changed/;19s/.*/also changed/')
../lines "$file" unstage MM 15 15
git show ":$file" | cmp - <(seq 30 | sed '19s/.*/also changed/')
../lines "$file" stage MM 28 28
git show ":$file" | cmp - <(seq 30 | sed '19s/.*/also changed/;27d')

# Inserting into the middle of an addition must use the real index neighbors.
file=insert
printf 'a\r\nb\r\nc\r\n' > "$file"
git add "$file"
printf 'a\nb\none\ntwo\nthree\nc\n' > "$file"
../lines "$file" stage ' M' 4 4
index_is $'a\r\nb\r\ntwo\r\nc\r\n'

# Selecting just the appended line must terminate the previous line.
file=append
printf 'first' > "$file"
git add "$file"
printf 'first\nsecond' > "$file"
../lines "$file" stage ' M' 2 2
index_is $'first\nsecond'
