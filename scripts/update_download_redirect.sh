#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: update_download_redirect.sh <updates-dir> <version>" >&2
  exit 64
fi

updates_dir="$1"
version="$2"

if [[ ! "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Version must use X.Y.Z format: ${version}" >&2
  exit 1
fi

if [[ ! -d "${updates_dir}" ]]; then
  echo "Updates directory does not exist: ${updates_dir}" >&2
  exit 1
fi

updates_dir="$(cd "${updates_dir}" && pwd)"
redirect_path="${updates_dir}/download/index.html"
artifact_name="Lens-${version}.dmg"

if [[ ! -f "${updates_dir}/${artifact_name}" ]]; then
  echo "Release DMG does not exist: ${updates_dir}/${artifact_name}" >&2
  exit 1
fi

if [[ ! -f "${redirect_path}" ]]; then
  echo "Download redirect does not exist: ${redirect_path}" >&2
  exit 1
fi

if ! grep -Eq 'Lens-[0-9]+\.[0-9]+\.[0-9]+\.dmg' "${redirect_path}"; then
  echo "Download redirect does not contain a versioned Lens DMG URL." >&2
  exit 1
fi

ARTIFACT_NAME="${artifact_name}" perl -0pi -e \
  's/Lens-[0-9]+\.[0-9]+\.[0-9]+\.dmg/$ENV{ARTIFACT_NAME}/g' \
  "${redirect_path}"

if ! grep -q "${artifact_name}" "${redirect_path}"; then
  echo "Failed to update download redirect to ${artifact_name}." >&2
  exit 1
fi

echo "Updated ${redirect_path} to ${artifact_name}"
