#!/bin/sh
# Runs strong_jobs on every commit in real_commits.txt, and prints the ones it flags.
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
    (cd "$folder" && ruby -I"$project/lib" "$project/exe/strong_jobs" check --base "$commit^" --head "$commit" >/dev/null) ||
      echo "$repo $commit"
  done
done
