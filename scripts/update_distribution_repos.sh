#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 5 ]]; then
  echo "Usage: update_distribution_repos.sh <homebrew-lens-dir> <lens-plugins-dir> <version> <dmg> <skill.md>" >&2
  exit 64
fi

tap_dir="$1"
plugins_dir="$2"
version="$3"
dmg_path="$4"
skill_path="$5"

if [[ ! "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Version must use X.Y.Z format: ${version}" >&2
  exit 1
fi

cask="${tap_dir}/Casks/lens-proxy.rb"
for path in "${cask}" "${dmg_path}" "${skill_path}" "${plugins_dir}/plugins/lens"; do
  if [[ ! -e "${path}" ]]; then
    echo "Missing: ${path}" >&2
    exit 1
  fi
done

sha256="$(shasum -a 256 "${dmg_path}" | awk '{ print $1 }')"
sed -i '' -E \
  -e "s/^  version \"[^\"]+\"/  version \"${version}\"/" \
  -e "s/^  sha256 \"[0-9a-f]+\"/  sha256 \"${sha256}\"/" \
  "${cask}"
grep -q "version \"${version}\"" "${cask}" || { echo "Cask version was not updated." >&2; exit 1; }
grep -q "sha256 \"${sha256}\"" "${cask}" || { echo "Cask checksum was not updated." >&2; exit 1; }

cp "${skill_path}" "${plugins_dir}/plugins/lens/skills/lens/SKILL.md"
for manifest in "${plugins_dir}/plugins/lens/.claude-plugin/plugin.json" "${plugins_dir}/plugins/lens/plugin.json"; do
  sed -i '' -E "s/\"version\": \"[^\"]+\"/\"version\": \"${version}\"/" "${manifest}"
  grep -q "\"version\": \"${version}\"" "${manifest}" || { echo "Version not updated in ${manifest}." >&2; exit 1; }
done
