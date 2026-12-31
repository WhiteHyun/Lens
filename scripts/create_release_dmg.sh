#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd "${script_dir}/.." && pwd)"
background_path="${script_dir}/assets/dmg-background.png"
settings_path="${script_dir}/dmg-settings.py"
compatibility_bin_dir="${script_dir}/release-tools"
release_tools_dir="${RELEASE_TOOLS_DIR:-${project_dir}/.build/release-tools}"
dmgbuild_version="1.6.7"

usage() {
  cat <<'EOF'
Usage: create_release_dmg.sh <Lens.app> [output.dmg]

Optional environment variables:
  DMGBUILD_BIN               Path to an existing dmgbuild executable
  PYTHON_BIN                 Python 3.10+ used to install dmgbuild
  RELEASE_TOOLS_DIR          Directory for the managed dmgbuild environment
  CODESIGN_IDENTITY          Developer ID Application identity used to sign the DMG
  CODESIGN_KEYCHAIN_PATH     Optional keychain containing the signing identity
  NOTARY_KEYCHAIN_PROFILE    notarytool Keychain profile used to notarize and staple the DMG
  NOTARY_KEYCHAIN_PATH       Optional keychain containing the notarytool profile
EOF
}

if [[ $# -lt 1 || $# -gt 2 ]]; then
  usage >&2
  exit 64
fi

app_path="$1"
if [[ ! -d "${app_path}" ]]; then
  echo "App bundle does not exist: ${app_path}" >&2
  exit 1
fi

if [[ ! -f "${background_path}" ]]; then
  echo "DMG background does not exist: ${background_path}" >&2
  exit 1
fi

if [[ ! -f "${settings_path}" ]]; then
  echo "DMG settings do not exist: ${settings_path}" >&2
  exit 1
fi

if [[ ! -x "${compatibility_bin_dir}/sync" ]]; then
  echo "macOS sync compatibility wrapper is missing: ${compatibility_bin_dir}/sync" >&2
  exit 1
fi

dmgbuild_bin="${DMGBUILD_BIN:-}"
if [[ -z "${dmgbuild_bin}" ]] && command -v dmgbuild >/dev/null 2>&1; then
  dmgbuild_bin="$(command -v dmgbuild)"
fi

if [[ -z "${dmgbuild_bin}" ]]; then
  dmgbuild_bin="${release_tools_dir}/bin/dmgbuild"

  if [[ ! -x "${dmgbuild_bin}" ]]; then
    python_bin="${PYTHON_BIN:-python3}"
    if ! command -v "${python_bin}" >/dev/null 2>&1; then
      echo "Python 3.10 or newer is required to install dmgbuild." >&2
      echo "Install a compatible Python or set PYTHON_BIN." >&2
      exit 1
    fi

    python_version="$("${python_bin}" -c 'import platform; print(platform.python_version())')"
    if ! "${python_bin}" -c 'import sys; raise SystemExit(sys.version_info < (3, 10))'; then
      echo "dmgbuild ${dmgbuild_version} requires Python 3.10 or newer; found ${python_version}." >&2
      echo "Install a compatible Python or set PYTHON_BIN." >&2
      exit 1
    fi

    echo "Installing dmgbuild ${dmgbuild_version} into ${release_tools_dir}..."
    "${python_bin}" -m venv "${release_tools_dir}"
    "${release_tools_dir}/bin/python" -m pip install --disable-pip-version-check \
      "dmgbuild==${dmgbuild_version}"
  fi
fi

if [[ ! -x "${dmgbuild_bin}" ]]; then
  echo "dmgbuild is not executable: ${dmgbuild_bin}" >&2
  exit 1
fi

app_path="$(cd "$(dirname "${app_path}")" && pwd)/$(basename "${app_path}")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${app_path}/Contents/Info.plist")"
output_path="${2:-$(dirname "${app_path}")/Lens-${version}.dmg}"
output_dir="$(cd "$(dirname "${output_path}")" && pwd)"
output_path="${output_dir}/$(basename "${output_path}")"

rm -f "${output_path}"

PATH="${compatibility_bin_dir}:${PATH}" "${dmgbuild_bin}" \
  -s "${settings_path}" \
  -D "app=${app_path}" \
  -D "background=${background_path}" \
  "Lens" \
  "${output_path}"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  codesign_arguments=(
    --force
    --timestamp
    --sign "${CODESIGN_IDENTITY}"
  )
  if [[ -n "${CODESIGN_KEYCHAIN_PATH:-}" ]]; then
    codesign_arguments+=(--keychain "${CODESIGN_KEYCHAIN_PATH}")
  fi
  codesign "${codesign_arguments[@]}" "${output_path}"
fi

if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  notary_arguments=(
    --keychain-profile "${NOTARY_KEYCHAIN_PROFILE}"
  )
  if [[ -n "${NOTARY_KEYCHAIN_PATH:-}" ]]; then
    notary_arguments+=(--keychain "${NOTARY_KEYCHAIN_PATH}")
  fi
  xcrun notarytool submit "${output_path}" "${notary_arguments[@]}" --wait
  xcrun stapler staple "${output_path}"
  xcrun stapler validate "${output_path}"
fi

hdiutil verify "${output_path}"
echo "Created ${output_path}"
