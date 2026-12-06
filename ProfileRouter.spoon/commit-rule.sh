#!/bin/sh
# Commit and push one route file after ProfileRouter adds a learned rule.
# Usage: commit-rule.sh <route file> <commit message>
# Exit: 0 pushed, 3 not in a git repository (nothing to do),
#       4 committed but not pushed, 1 could not commit, 2 bad file.
# Only this file is committed; other changes in the repository are left alone.
file=$1
message=$2
[ -f "$file" ] || exit 2
cd -P "$(dirname "$file")" || exit 2
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 3
name=$(basename "$file")

# Catch up first, so the commit lands on top of the remote and the push is a
# fast-forward. Best effort: if this fails, the push below reports it.
if git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
    git fetch -q 2>/dev/null && git merge -q --ff-only '@{u}' >/dev/null 2>&1
fi

git add -- "$name" || exit 1
git commit -q -m "$message" -- "$name" >/dev/null || exit 1
git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1 || exit 4
git push -q 2>&1 || exit 4
exit 0
