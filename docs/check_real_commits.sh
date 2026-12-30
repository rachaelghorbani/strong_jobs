#!/bin/sh
# Runs strong_jobs on every commit in real_commits.txt, and prints the ones it flags.
# Commits it couldn't check are reported separately, on stderr.
set -e
[ -n "$1" ] || { echo "Usage: sh docs/check_real_commits.sh FOLDER"; exit 2; }
project=$(cd "$(dirname "$0")/.." && pwd)
list=${2:-$project/docs/real_commits.txt}
mkdir -p "$1"
cd "$1"

for repo in $(cut -d' ' -f1 "$list" | sort -u); do
  folder=$(echo "$repo" | tr / _)
  commits=$(grep "^$repo " "$list" | cut -d' ' -f2)
  git init -q "$folder"
  # Each commit and the one before it is enough.
  git -C "$folder" fetch -q --no-tags --depth 2 "https://github.com/$repo.git" $commits
  for commit in $commits; do
    result=0
    (cd "$folder" && ruby -I"$project/lib" "$project/exe/strong_jobs" check --base "$commit^" --head "$commit" >/dev/null) || result=$?
    case $result in
      0) ;;
      1) echo "$repo $commit" ;;
      *) echo "Couldn't check $repo $commit" >&2 ;;
    esac
  done
done
