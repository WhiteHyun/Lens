#!/usr/bin/env bash
set -euo pipefail

base=${1:-}
head=${2:-HEAD}

all() {
  for name in backend lint proxy_engine lens_mcp app; do echo "$name=true"; done
  exit 0
}

if [[ -z $base || $base =~ ^0+$ ]] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
  all
fi
base=$(git merge-base "$base" "$head") || all

files=$(git diff --name-only "$base" "$head") || all

version_only() {
  local changed
  changed=$(git diff -U0 "$base" "$head" -- Project.swift | grep -vE '^(diff |index |--- |\+\+\+ |@@)') || true
  ! grep -qvE '^[-+] *"(MARKETING_VERSION|CURRENT_PROJECT_VERSION)": "[^"]*",$' <<<"$changed"
}
if grep -qFx 'Project.swift' <<<"$files" && version_only; then
  files=$(grep -vFx 'Project.swift' <<<"$files" || true)
fi

grep -qFx '.github/workflows/ci.yml' <<<"$files" && all
grep -qFx 'scripts/ci-changes.sh' <<<"$files" && all

matches() { [[ -n $files ]] && grep -qE "$1" <<<"$files" && echo true || echo false; }

not_build='^(docs/|backend/|branding/|skills/|\.claude/|\.githooks/|[^/]+\.md$|\.github/)'

echo "backend=$(matches '^backend/')"
echo "lint=$(matches '(\.swift$|^\.swiftformat$|^\.swiftlint\.yml$|^\.mise\.toml$)')"
echo "proxy_engine=$(matches '^ProxyEngine/')"
echo "lens_mcp=$(matches '^(LensMCP|ProxyEngine)/')"
if [[ -n $files ]] && grep -vqE "$not_build" <<<"$files"; then echo app=true; else echo app=false; fi
