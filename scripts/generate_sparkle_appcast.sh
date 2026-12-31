#!/usr/bin/env bash
set -euo pipefail

updates_dir="${1:-../lens-updates}"
download_url_prefix="${DOWNLOAD_URL_PREFIX:-https://whitehyun.github.io/lens-updates/}"
download_url_prefix="${download_url_prefix%/}/"
sparkle_bin_dir="${SPARKLE_BIN_DIR:-}"
account="${SPARKLE_ACCOUNT:-com.whitehyun.Lens}"
private_key_file="${SPARKLE_PRIVATE_KEY_FILE:-}"
maximum_deltas="${SPARKLE_MAXIMUM_DELTAS:-}"

if [[ -z "${sparkle_bin_dir}" ]]; then
  shopt -s nullglob
  candidates=(
    "${HOME}/Library/Developer/Xcode/DerivedData"/Lens-*/SourcePackages/artifacts/sparkle/Sparkle/bin
    "${HOME}/Library/Developer/Xcode/DerivedData"/*/SourcePackages/artifacts/sparkle/Sparkle/bin
  )
  shopt -u nullglob

  for candidate in "${candidates[@]}"; do
    if [[ -x "${candidate}/generate_appcast" ]]; then
      sparkle_bin_dir="${candidate}"
      break
    fi
  done
fi

if [[ ! -x "${sparkle_bin_dir}/generate_appcast" ]]; then
  echo "Sparkle generate_appcast was not found." >&2
  echo "Build or resolve the Lens Xcode project first, or set SPARKLE_BIN_DIR." >&2
  exit 1
fi

if [[ ! -d "${updates_dir}" ]]; then
  echo "Updates directory does not exist: ${updates_dir}" >&2
  exit 1
fi

updates_dir="$(cd "${updates_dir}" && pwd)"

signing_arguments=(--account "${account}")
if [[ -n "${private_key_file}" ]]; then
  if [[ ! -f "${private_key_file}" ]]; then
    echo "Sparkle private key file does not exist: ${private_key_file}" >&2
    exit 1
  fi
  signing_arguments=(--ed-key-file "${private_key_file}")
fi

appcast_arguments=(
  "${signing_arguments[@]}"
  --download-url-prefix "${download_url_prefix}"
)
if [[ -n "${maximum_deltas}" ]]; then
  appcast_arguments+=(--maximum-deltas "${maximum_deltas}")
fi

"${sparkle_bin_dir}/generate_appcast" "${appcast_arguments[@]}" "${updates_dir}"

# GitHub Pages: limits a site to 1 GB, and nothing links to these.
rm -rf "${updates_dir}/old_updates"
