#!/usr/bin/env bash
#
# Copies the files a deploy ships into a staging directory, which the deploy
# workflows then upload with lftp.
#
# It selects files with the same rules git-ftp used, so an existing
# .git-ftp-include or .git-ftp-ignore keeps working unchanged:
#
#   1. Every file tracked by git.
#   2. Plus every file under each path listed in .git-ftp-include, such as the
#      gitignored build/ and vendor/ produced during the deploy. Both the
#      "!path" and "target:source" line forms add their path.
#   3. Minus every file matching a glob in .git-ftp-ignore. As in git-ftp, a
#      pattern is matched against the whole relative path, "*" also matches
#      "/", and lines starting with "#" are comments.
#
# Usage: stage-plugin.sh <staging-dir>
# Run it from the repository root, after the build steps.

set -euo pipefail

if [ $# -ne 1 ] || [ -z "$1" ]; then
	echo "Usage: $0 <staging-dir>" >&2
	exit 1
fi

stage_dir="$1"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

files="$work_dir/files"
patterns="$work_dir/patterns"

# Read a git-ftp config file, dropping comment lines, blank lines and CRs.
read_config() {
	if [ -f "$1" ]; then
		{ grep -v '^#.*$\|^\s*$' "$1" || true; } | tr -d '\r'
	fi
}

git ls-files -z > "$files"

read_config .git-ftp-include | while IFS= read -r line; do
	case "$line" in
		'!'*) target="${line#!}" ;;
		*:*) target="${line%%:*}" ;;
		*) continue ;;
	esac
	if [ -d "$target" ]; then
		find "$target" -type f -print0
	elif [ -f "$target" ]; then
		printf '%s\0' "$target"
	fi
done >> "$files"

read_config .git-ftp-ignore > "$patterns"

rm -rf "$stage_dir"
mkdir -p "$stage_dir"

count=0
while IFS= read -r -d '' file; do
	while IFS= read -r pattern; do
		# shellcheck disable=SC2254 # The pattern is a glob on purpose.
		case "$file" in ($pattern) continue 2 ;; esac
	done < "$patterns"
	# Skips submodules and anything else git lists that is not a regular file.
	[ -f "$file" ] || continue
	mkdir -p "$stage_dir/$(dirname "$file")"
	cp -p "$file" "$stage_dir/$file"
	count=$((count + 1))
done < <(sort -z -u "$files")

if [ "$count" -eq 0 ]; then
	echo "No files to deploy. Check .git-ftp-include and .git-ftp-ignore." >&2
	exit 1
fi

echo "Staged $count files in $stage_dir."
