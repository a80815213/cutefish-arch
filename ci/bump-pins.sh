#!/usr/bin/env bash
# Checks each upstream Cutefish repo for new commits and updates the
# PKGBUILD source pin. Only changes files when a new commit is found.
set -Eeuo pipefail

CHANGED=0

# Parse a PKGBUILD's source=() to find the git+ URL and current pin.
# Returns: "url|pin" on stdout, or empty if no git source found.
parse_git_source() {
  local pkgfile="$1"
  # Extract the git+https://...#commit=SHA line from source=()
  local line
  line=$(grep -o 'git+https://[^"]*#commit=[a-f0-9]*' "$pkgfile" 2>/dev/null || true)
  if [ -z "$line" ]; then
    # Also try without quotes
    line=$(grep -o "git+https://[^ ]*#commit=[a-f0-9]*" "$pkgfile" 2>/dev/null || true)
  fi
  if [ -z "$line" ]; then
    return 0
  fi
  local url="${line%%#*}"
  local pin="${line##*#commit=}"
  echo "${url}|${pin}"
}

# Get latest commit SHA from a GitHub repo
latest_sha() {
  local url="$1"
  # Extract owner/repo from URL
  local repo_path
  repo_path=$(echo "$url" | sed 's|git+https://github.com/||; s|\.git$||')
  curl -s "https://api.github.com/repos/${repo_path}/commits/main" 2>/dev/null \
    | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('sha',''))" 2>/dev/null || true
}

# Process all PKGBUILDs
for pkgfile in packaging/*/PKGBUILD; do
  [ -f "$pkgfile" ] || continue

  parsed=$(parse_git_source "$pkgfile")
  [ -z "$parsed" ] && continue

  url="${parsed%%|*}"
  pin="${parsed##*|}"

  [ -z "$url" ] || [ -z "$pin" ] && continue

  echo "Checking $pkgfile: $url @ ${pin:0:8}"

  latest=$(latest_sha "$url")
  if [ -z "$latest" ]; then
    echo "  Could not fetch latest SHA, skipping"
    continue
  fi

  if [ "$latest" != "$pin" ]; then
    echo "  New commit: ${latest:0:8} (was ${pin:0:8})"
    # Update the pin in the PKGBUILD
    sed -i "s|#commit=${pin}|#commit=${latest}|g" "$pkgfile"
    CHANGED=1
  else
    echo "  Up to date"
  fi
done

# Output result for GitHub Actions
echo "changed=${CHANGED}" >> "$GITHUB_OUTPUT"
echo "Done. Changed: $CHANGED"
