#!/usr/bin/env python3
"""Writes THIRD_PARTY_NOTICES.txt from the licenses of the packages the app ships and the code inside them.

    scripts/third-party-notices.py --checkouts <SourcePackages>/checkouts  # write the file
    scripts/third-party-notices.py --check                                # compare names only

--check exits 1 when a package of Package.resolved is missing from the file.
"""

import argparse
import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOLVED = ROOT / "Lens.xcworkspace/xcshareddata/swiftpm/Package.resolved"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.txt"
RULE = "=" * 80

NOT_SHIPPED = {"swift-snapshot-testing", "swift-syntax"}

EMBEDDED = {
    "brotli (in SwiftBrotli)": "SwiftBrotli/Sources/CBrotli/LICENSE",
    "llhttp (in swift-nio)": "swift-nio/Sources/CNIOLLHTTP/LICENSE",
    "KSCrash, fishhook and others (in sentry-cocoa)": "sentry-cocoa/THIRD_PARTY_NOTICES.md",
}

SOURCE_HEADERS = {
    "Inflections (in GRDB.swift)": "GRDB.swift/GRDB/Utils/Inflections+English.swift",
    "WebKit (in sentry-cocoa)": "sentry-cocoa/Sources/Sentry/include/SentryCPU.h",
    "musl (in swift-certificates)": "swift-certificates/Sources/X509/X509BaseTypes/TimeCalculations.swift",
    "SHA-1 of the WIDE Project (in swift-nio)": "swift-nio/Sources/CNIOSHA1/c_nio_sha1.c",
    "libdivsufsort-lite (in zstd)": "zstd/lib/dictBuilder/divsufsort.c",
}

BORINGSSL = {
    "BoringSSL (in swift-nio-ssl)": "swift-nio-ssl/Sources/CNIOBoringSSL/hash.txt",
    "BoringSSL (in swift-crypto)": "swift-crypto/Sources/CCryptoBoringSSL/hash.txt",
}


def shipped():
    names = [re.sub(r"\.git$", "", pin["location"].rstrip("/").split("/")[-1]) for pin in pins()]
    return sorted((name for name in names if name.lower() not in NOT_SHIPPED), key=str.lower)


def pins():
    return json.loads(RESOLVED.read_text(encoding="utf-8"))["pins"]


def text(path):
    return path.read_text(encoding="utf-8").strip("\n")


def source_header(path):
    lines = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip() and not re.match(r"\s*(//|/?\*)", line) and not lines_open(lines):
            break
        lines.append(line)
    stripped = [re.sub(r"^\s*(?://+|/\*+-?|\*+/|\*)? ?|\s*\*/\s*$", "", line).rstrip() for line in lines]
    first = next(index for index, line in enumerate(stripped) if "Copyright" in line)
    return "\n".join(stripped[first:]).strip("\n")


def lines_open(lines):
    joined = "\n".join(lines)
    return joined.count("/*") > joined.count("*/")


def boringssl_license(revision):
    url = f"https://raw.githubusercontent.com/google/boringssl/{revision}/LICENSE"
    with urllib.request.urlopen(url, timeout=30) as response:
        return response.read().decode("utf-8").strip("\n")


def write(checkouts):
    folders = {folder.name.lower(): folder for folder in checkouts.iterdir() if folder.is_dir()}
    licenses = {}
    notices = {}
    for name in shipped():
        folder = folders[name.lower()]
        license_file = next(folder / n for n in ("LICENSE", "LICENSE.txt", "LICENSE.md") if (folder / n).is_file())
        licenses.setdefault(text(license_file), []).append(name)
        if (folder / "NOTICE.txt").is_file():
            notices[name] = text(folder / "NOTICE.txt")
    for name, path in EMBEDDED.items():
        licenses.setdefault(text(checkouts / path), []).append(name)
    for name, path in SOURCE_HEADERS.items():
        licenses.setdefault(source_header(checkouts / path), []).append(name)
    for name, path in BORINGSSL.items():
        revision = re.search(r"\b[0-9a-f]{40}\b", text(checkouts / path))[0]
        licenses.setdefault(boringssl_license(revision), []).append(name)

    parts = ["Lens includes the software below. Each part is under the license that follows its names."]
    for license_text, names in sorted(licenses.items(), key=lambda item: item[1][0].lower()):
        parts.append(f"{RULE}\n{chr(10).join(names)}\n{RULE}\n\n{license_text}")
    for name, notice in notices.items():
        parts.append(f"{RULE}\nNOTICE of {name}\n{RULE}\n\n{notice}")
    NOTICES.write_text("\n\n".join(parts) + "\n", encoding="utf-8")


def check():
    lines = set(NOTICES.read_text(encoding="utf-8").splitlines())
    missing = [name for name in [*shipped(), *EMBEDDED, *SOURCE_HEADERS, *BORINGSSL] if name not in lines]
    for name in missing:
        print(f"{NOTICES.name}: error: {name} is missing; run scripts/third-party-notices.py --checkouts …")
    return 1 if missing else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--checkouts", type=Path)
    mode.add_argument("--check", action="store_true")
    arguments = parser.parse_args()
    if arguments.check:
        return check()
    write(arguments.checkouts)
    return 0


if __name__ == "__main__":
    sys.exit(main())
