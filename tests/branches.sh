#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -FU"$tmp" -FE"$tmp" tests/branches.pas
fpc -Cr -Co -Ci -vwnh -Sew -Sa -Fucore -Fuintegration -FU"$tmp" -FE"$tmp" tests/branchcheck.pas
mkdir "$tmp/repo"
cd "$tmp/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
check() {
  local current=$1 default=$2
  shift 2
  "$tmp/branches" > "$tmp/actual"
  printf '%s\n' "current=$current" "default=$default" "$@" | diff -u - "$tmp/actual"
}

git init -q -b work
check '' ''
git -c user.name=test -c user.email=test@example.com commit -qm base --allow-empty
git branch alpha
git branch feature/π
check work alpha alpha feature/π work
git branch master
check work master alpha feature/π master work
git branch main
git tag main
check work main alpha feature/π main master work

# Only prefer origin/HEAD when its target also exists locally.
git update-ref refs/remotes/origin/remote-only HEAD
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/remote-only
check work main alpha feature/π main master work
git update-ref refs/remotes/origin/feature/π HEAD
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/feature/π
check work feature/π alpha feature/π main master work
git switch -q --detach
check '' feature/π alpha feature/π main master work

# Git accepts previous-checkout shorthand, but a new branch needs a literal name.
[[ $(git check-ref-format --branch '@{-1}') == work ]]
[[ $("$tmp/branches" 'feature/ν&2') == valid ]]
for name in '@{-1}' HEAD '-option' 'two words' 'x..y' 'foo.lock' 'x/'; do
  [[ $("$tmp/branches" "$name") == invalid ]]
done

# Branch checks must see fresh staged and unstaged changes without counting ?? files.
git config user.name test
git config user.email test@example.com
printf 'base\n' > tracked
touch removed
git add tracked removed
git commit -qm files
[[ $("$tmp/branchcheck") == 'tracked: 0' ]]
touch untracked
[[ $("$tmp/branchcheck") == 'tracked: 0' ]]
printf 'ours\n' > tracked
[[ $("$tmp/branchcheck") == 'tracked: 1' ]]
git add tracked
[[ $("$tmp/branchcheck") == 'tracked: 1' ]]
printf 'more\n' >> tracked
[[ $("$tmp/branchcheck") == 'tracked: 1' ]]
rm removed
[[ $("$tmp/branchcheck") == 'tracked: 2' ]]
git restore --worktree tracked removed
git switch -qc ours
git commit -qm ours
git switch -qc theirs HEAD^
printf 'theirs\n' > tracked
git commit -qam theirs
if git merge -q ours > /dev/null; then exit 1; fi
[[ $("$tmp/branchcheck") == 'conflict: tracked' ]]

# A failed Git command must not look like an empty repository.
cd "$tmp"
[[ $(./branchcheck) == failed ]]
if ./branches > actual 2> error; then exit 1; fi
grep -q 'Cannot list local branches' error
