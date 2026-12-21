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
# An addition can be partly unstaged before the first commit.
../lines "$file" unstage 'A ' 2 2
index_is $'one\nthree'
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

file=shift
printf 'A\nB\nC\nD\nE\n' > shift
git add shift
git -c user.name=test -c user.email=test@example.com commit -qm shift -- shift
sed -i '2s/$/-staged/' shift
git add shift
sed -i '1i X
3,4s/$/-edited/' shift
cp shift ../original
other=$(git ls-files -s -- insert)
../lines shift stage MM 4 4
index_is $'A\nB-staged\nC-edited\nD\nE\n'
cmp shift ../original
[[ $(git ls-files -s -- insert) == "$other" ]]
git diff --cached -- shift | grep -q '^+C-edited'
git diff -- shift | grep -q '^+D-edited'

reject() {
  local expected=$1 before
  shift
  before=$(git ls-files -s)
  if ../lines "$@" 2> ../error; then exit 1; fi
  grep -q "$expected" ../error
  [[ $(git ls-files -s) == "$before" ]]
}
reject 'Working file changed' shift stage MM 1 1 disk
reject 'Git index changed' shift stage MM 1 1 mode
reject 'HEAD changed' shift unstage MM 2 2 head
reject 'HEAD changed' shift unstage 'A ' 1 1
reject 'No changed lines' shift stage MM 2 2
for attr in filter=custom working-tree-encoding=UTF-8 ident; do
  printf 'shift %s\n' "$attr" > .gitattributes
  reject 'Unsupported Git attribute' shift stage MM 1 1
done
rm .gitattributes
touch .git/index.lock
reject 'index.lock' shift stage MM 1 1
rm .git/index.lock
../lines shift stage MM 4 4 buffer $'A\nB-staged\nC-edited\nunsaved\nE\n'
index_is $'A\nB-staged\nC-edited\nunsaved\nE\n'
cmp shift ../original

file=bom
printf '\xef\xbb\xbfold\nnext\n' > bom
git add bom
printf '\xef\xbb\xbfnew\r\nnext\r\n' > bom
../lines bom stage AM 1 1
index_is $'\xef\xbb\xbfnew\nnext\n'
../lines bom stage AM 1 1 buffer $'unsaved\nnext\n'
index_is $'\xef\xbb\xbfunsaved\nnext\n'
printf 'first\r\nsecond\n' > bom
reject 'Mixed or unsupported' bom stage AM 1 1

# Compare the first staged line of an empty tracked file with Git's clean conversion.
file=conversion
check_conversion() {
  git config core.autocrlf "$1"
  printf 'conversion %s\n' "$2" > .gitattributes
  : > conversion
  git add conversion
  printf 'first\r\nsecond\r\n' > conversion
  ../lines conversion stage AM 1 1
  [[ $(git rev-parse :conversion) == "$(printf 'first\r\n' | git hash-object --stdin --path=conversion)" ]]
}
for setting in off no 0 true input; do
  check_conversion "$setting" ''
done
check_conversion false 'text -crlf'
check_conversion false 'text=auto -crlf'
check_conversion true '-text crlf'
check_conversion false 'crlf=input'

file=normalized
printf 'normalized text eol=crlf\n' > .gitattributes
touch normalized
git add normalized
printf 'first\r\nsecond\r\n' > normalized
../lines normalized stage AM 1 1
index_is $'first\n'

# Simulate invalid attribute records and a failed post-write read.
export REAL_GIT=$(command -v git)
cat > ../git <<'EOF'
#!/bin/sh
if [ "$1" = check-attr ] && [ -n "${BAD_ATTR:-}" ]; then
  "$REAL_GIT" "$@" | sed "s/$BAD_ATTR/incorrect/"
  exit $?
fi
if [ "$1" = cat-file ] && [ "$2" = blob ]; then exit 1; fi
exec "$REAL_GIT" "$@"
EOF
chmod +x ../git
for field in normalized filter; do
  PATH="$tmp:$PATH" BAD_ATTR="$field" reject 'Invalid Git attribute record' normalized stage AM 2 2
done
# A failed post-write read must not report that the write failed.
if PATH="$tmp:$PATH" ../lines normalized stage AM 2 2 2> ../error; then exit 1; fi
grep -q 'Git index updated, but verification failed' ../error
index_is $'first\nsecond\n'

# Validate the original HEAD path and update only the renamed index path.
file=$'new\tname'
git mv shifted "$file"
../lines "$file" unstage 'R ' 19 19 rename shifted
git show ":$file" | cmp - <(seq 30 | sed '27d')
[[ -z $(git ls-files -- shifted) ]]

id=$(git rev-parse :shift)
printf '100644 %s 2\tconflict\n100644 %s 3\tconflict\n' "$id" "$id" | git update-index --index-info
reject 'Unresolved conflict' conflict stage ' U' 1 1
