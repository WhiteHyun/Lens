#!/usr/bin/env python3
"""Checks Lens/Localizable.xcstrings against the strings the code uses.

The app and every module share one string catalog (docs/localization.md).
Xcode only keeps a catalog in step with its own target, so this script does
it for the modules too. It reads the `.stringsdata` files the compiler writes
during a build (SWIFT_EMIT_LOC_STRINGS) and fails when:

  * a translated part of the code uses a key the catalog doesn't have,
  * a translated part of the code has a key without Korean text,
  * the catalog has Korean text for a key the code no longer uses,
  * a Korean text takes different format arguments than its key, or
  * the catalog overrides the English text (the key is the English text),
  * a key with a default value in code lacks that value as its English text, or
  * code that agents read (MCP tool results) uses a catalog key at all.

Build first, then run:

    scripts/check-localization.py            # check
    scripts/check-localization.py --write    # add new keys, drop unused ones
    scripts/check-localization.py --unextracted Lens/Views/ Modules/Features/RulesFeature/

`--unextracted` lists string literals under the given paths that read like UI
text but that the compiler did not take as catalog keys: text built as a
`String`, or a literal that went to an API's `String` form. It is a guess to
read through, not a check.

`--intermediates` names the build's `Intermediates.noindex/Lens.build` folder;
without it the script asks xcodebuild where the Lens scheme builds.
"""

from __future__ import annotations

import argparse
import ctypes
import functools
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Lens" / "Localizable.xcstrings"
LANGUAGE = "ko"

TRANSLATED = ["Lens/", "Modules/"]

AGENT_FACING = [
    "Lens/App/MCPRuleControl",
    "Modules/Core/LensCoreKit/",
]
AGENT_FACING_EXCEPT = [
    "Modules/Core/LensCoreKit/Sources/MCPNetworkApproval.swift",
]

DEVELOPER_ONLY = [
    "Lens/Views/Debug/",
    "Lens/Views/DesignSystemStorybook/",
    "Lens/Views/Onboarding/Steps/ThemeDebugPaletteView.swift",
    "Lens/Views/TrafficList/TrafficListPerfSpikeView.swift",
]

FORMAT_ARGUMENT = re.compile(r"%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?[@dDiuUxXoOfFeEgGcCsSaAp]")


def is_localized_source(path: Path) -> bool:
    try:
        parts = path.relative_to(ROOT).parts
    except ValueError:
        return False
    if parts[0] == "Lens":
        return True
    return parts[0] == "Modules" and len(parts) > 3 and parts[3] == "Sources"


def app_sources() -> list[Path]:
    return sorted(ROOT.glob("Lens/**/*.swift"))


def module_sources() -> list[Path]:
    return sorted(ROOT.glob("Modules/*/*/Sources/**/*.swift"))


def find_intermediates() -> Path:
    output = subprocess.run(
        ["xcodebuild", "-workspace", "Lens.xcworkspace", "-scheme", "Lens", "-showBuildSettings", "-json"],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    for entry in json.loads(output):
        if entry.get("target") == "Lens":
            return Path(entry["buildSettings"]["PROJECT_TEMP_DIR"])
    sys.exit("error: xcodebuild reported no build settings for the Lens target")


def read_strings_data(intermediates: Path) -> dict[Path, tuple[Path, list[dict]]]:
    newest: dict[Path, Path] = {}
    for data in intermediates.glob("*/*.build/Objects-normal/*/*.stringsdata"):
        if data.parent.parent.parent.name.endswith("Tests.build"):
            continue
        try:
            source = Path(json.loads(data.read_text())["source"]).resolve()
        except (KeyError, ValueError):
            continue
        if not is_localized_source(source) or not source.exists():
            continue
        if source not in newest or data.stat().st_mtime > newest[source].stat().st_mtime:
            newest[source] = data
    return {
        source: (data, json.loads(data.read_text()).get("tables", {}).get("Localizable", []))
        for source, data in newest.items()
    }


def must_be_translated(source: str) -> bool:
    return source.startswith(tuple(TRANSLATED)) and not source.startswith(tuple(DEVELOPER_ONLY))


NOT_TEXT = re.compile(
    r"^\s*(//|\*)|print\(|[Ll]ogger|os_log|\blog\.|accessibilityIdentifier|systemImage:|systemName:|forKey|UserDefaults"
    r"|fatalError|assert|precondition|reportIssue|environment\[|Notification\.Name|Color\(\"|Image\(\"|NSImage\("
    r"|identifier:|#Preview|case .* = \"|rawValue: \"|named: \"|ProcessInfo|URL\(string|String\(localized:|privacy: \.public"
)
LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
INTERPOLATION = re.compile(r"\\\((?:[^()]|\([^()]*\))*\)")


def print_unextracted(strings_data: dict, prefixes: list[str]) -> None:

    def shape(text: str) -> str:
        return FORMAT_ARGUMENT.sub("%@", text).replace("%%", "%")

    for source in sorted(app_sources() + module_sources()):
        relative = source.relative_to(ROOT).as_posix()
        if not relative.startswith(tuple(prefixes)):
            continue
        extracted: dict[int, set[str]] = {}
        for entry in strings_data.get(source, (None, []))[1]:
            extracted.setdefault(entry["location"]["startingLine"], set()).add(shape(entry["key"]))
        for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
            if NOT_TEXT.search(line):
                continue
            for match in LITERAL.finditer(line):
                text = match.group(1)
                plain = INTERPOLATION.sub("", text)
                is_sentence = " " in plain.strip() and re.search(r"[A-Za-z]{3}", plain)
                if not (is_sentence or re.match(r"[A-Z][a-z]{2,}", plain)):
                    continue
                key = shape(INTERPOLATION.sub("%@", text)).replace("\\n", "\n").replace('\\"', '"')
                if key not in extracted.get(number, set()):
                    print(f"{relative}:{number}: {text}")


def has_translation(entry: dict) -> bool:
    if entry.get("shouldTranslate") is False:
        return True
    units = string_units(entry.get("localizations", {}).get(LANGUAGE, {}))
    return bool(units) and all(unit.get("state") == "translated" and unit.get("value") for unit in units)


def string_units(localization: dict) -> list[dict]:
    units = []
    for name, value in localization.items():
        if name == "stringUnit":
            units.append(value)
        elif isinstance(value, dict):
            units += string_units(value)
    return units


def format_arguments(text: str) -> list[str]:
    return sorted(re.sub(r"\d+\$", "", match) for match in FORMAT_ARGUMENT.findall(text.replace("%%", "")))


def serialize(value: object, depth: int = 0) -> str:
    pad = "  " * depth
    if isinstance(value, dict):
        if not value:
            return "{\n\n" + pad + "}"
        items = [
            f'{pad}  {json.dumps(key, ensure_ascii=False)} : {serialize(item, depth + 1)}'
            for key, item in sorted(value.items(), key=lambda pair: catalog_order(pair[0]))
        ]
        return "{\n" + ",\n".join(items) + "\n" + pad + "}"
    if isinstance(value, list):
        if not value:
            return "[\n\n" + pad + "]"
        items = [f"{pad}  {serialize(item, depth + 1)}" for item in value]
        return "[\n" + ",\n".join(items) + "\n" + pad + "]"
    return json.dumps(value, ensure_ascii=False)


@functools.cache
def _finder_order():
    core = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")

    class Range(ctypes.Structure):
        _fields_ = [("location", ctypes.c_long), ("length", ctypes.c_long)]

    core.CFStringCreateWithBytes.restype = ctypes.c_void_p
    core.CFStringCreateWithBytes.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_long, ctypes.c_uint32, ctypes.c_bool]
    core.CFLocaleCreate.restype = ctypes.c_void_p
    core.CFLocaleCreate.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    core.CFStringGetLength.restype = ctypes.c_long
    core.CFStringGetLength.argtypes = [ctypes.c_void_p]
    core.CFStringCompareWithOptionsAndLocale.restype = ctypes.c_long
    core.CFStringCompareWithOptionsAndLocale.argtypes = [
        ctypes.c_void_p, ctypes.c_void_p, Range, ctypes.c_ulong, ctypes.c_void_p,
    ]
    utf8 = 0x08000100

    @functools.cache
    def string(text: str) -> int:
        data = text.encode("utf-8")
        return core.CFStringCreateWithBytes(None, data, len(data), utf8, False)

    locale = core.CFLocaleCreate(None, string("en"))
    options = 1 | 64 | 256 | 512

    def compare(left: str, right: str) -> int:
        first = string(left)
        return core.CFStringCompareWithOptionsAndLocale(
            first, string(right), Range(0, core.CFStringGetLength(first)), options, locale
        )

    return functools.cmp_to_key(compare)


def catalog_order(key: str):
    return _finder_order()(key)


# Xcode: the order its catalog editor writes.
XCODE_ORDER_SAMPLE = [
    "", "---", "—", "./load_helper.sh", "· %lld requests", "‹", "›", "//", "%@", "%@  →  %@", "%@ · %@", "%@ (%@)",
    "%@ collection", "%@ Settings", "%@ ws messages", "%@, %@", "%@:%@/cert", "%lld", "%lld %@", "%lld bytes", "%lld.",
    "%lld%%", "•", "+ Add filter", "+%lld more", "<Unable to decode body>", "└", "✓", "📶 🔋", "0 ms", "1 request",
    "6-digit code", "9:41", "200", "123456", "All", "All Sessions", "All switched off.", "All Traffic", "All types",
]


def order_problems(keys: list[str]) -> list[str]:
    if sorted(XCODE_ORDER_SAMPLE, key=catalog_order) != XCODE_ORDER_SAMPLE:
        return ["the script no longer sorts keys as Xcode does (XCODE_ORDER_SAMPLE); fix catalog_order"]
    ordered = sorted(keys, key=catalog_order)
    for found, expected in zip(keys, ordered):
        if found != expected:
            return [f"keys are not in Xcode's order: {found!r} is where {expected!r} belongs"]
    return []


def write_catalog(catalog: dict) -> None:
    CATALOG.write_text(serialize(catalog), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--intermediates", type=Path, help="the build's Intermediates.noindex/Lens.build folder")
    parser.add_argument("--write", action="store_true", help="add new keys to the catalog and drop unused ones")
    parser.add_argument("--unextracted", nargs="+", metavar="PATH", help="list UI-looking literals that are not keys")
    arguments = parser.parse_args()

    intermediates = arguments.intermediates or find_intermediates()
    strings_data = read_strings_data(intermediates)

    unbuilt = [source for source in app_sources() + module_sources() if source not in strings_data]
    if unbuilt:
        print(f"error: {len(unbuilt)} source files have no .stringsdata in {intermediates}; build Lens first", file=sys.stderr)
        for source in unbuilt[:10]:
            print(f"  {source.relative_to(ROOT)}", file=sys.stderr)
        return 1

    used: dict[str, list[str]] = {}
    defaults: dict[str, str] = {}
    for source, (_, entries) in strings_data.items():
        relative = source.relative_to(ROOT).as_posix()
        for entry in entries:
            used.setdefault(entry["key"], []).append(relative)
            if "value" in entry:
                defaults[entry["key"]] = entry["value"]
    if arguments.unextracted:
        print_unextracted(strings_data, arguments.unextracted)
        return 0

    if arguments.write:
        update_catalog(strings_data, used, defaults)

    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    strings: dict[str, dict] = catalog["strings"]
    problems: list[str] = []
    drift: list[str] = []

    for key, sources in sorted(used.items()):
        entry = strings.get(key)
        translated = [source for source in sources if must_be_translated(source)]
        if entry is None:
            (problems if translated else drift).append(f"not in the catalog: {key!r} ({(translated or sources)[0]})")
        elif translated and not has_translation(entry):
            problems.append(f"no Korean text: {key!r} ({translated[0]})")
        for source in sources:
            if source.startswith(tuple(AGENT_FACING)) and source not in AGENT_FACING_EXCEPT:
                problems.append(f"localized text in code agents read: {key!r} ({source})")

    for key, entry in sorted(strings.items()):
        localizations = entry.get("localizations", {})
        if key not in used or entry.get("extractionState") == "stale":
            (problems if LANGUAGE in localizations else drift).append(f"no longer used: {key!r}")
        english = localizations.get("en", {}).get("stringUnit", {}).get("value")
        if key in defaults:
            # Xcode: builds a key without an English text as the key itself.
            if english != defaults[key]:
                problems.append(f"English text is {english!r}, the code's default is {defaults[key]!r}: {key!r}")
        elif english is not None and re.sub(r"%\d+\$", "%", english) != key:
            # Xcode: writes an English text only to number a key's arguments.
            problems.append(f"overrides the English text: {key!r}")
        text = localizations.get(LANGUAGE, {}).get("stringUnit", {}).get("value")
        if text and format_arguments(text) != format_arguments(defaults.get(key, key)):
            problems.append(f"format arguments differ: {key!r} -> {text!r}")

    # Xcode: rewrites a catalog that is in another order.
    problems += order_problems(list(strings))
    automatic = [key for key, entry in strings.items() if entry.get("extractionState") != "manual"]
    if automatic:
        problems.append(f"{len(automatic)} keys are not marked manual, the first is {automatic[0]!r}")

    translated_count = sum(1 for key in used if key in strings and has_translation(strings[key]))
    print(f"{LANGUAGE}: {translated_count} of {len(used)} keys translated")
    for line in drift:
        print(f"warning: {line}", file=sys.stderr)
    for line in problems:
        print(f"error: {line}", file=sys.stderr)
    if drift or problems:
        print("Run scripts/check-localization.py --write, then translate the new keys.", file=sys.stderr)
    return 1 if problems else 0


def update_catalog(
    strings_data: dict, used: dict[str, list[str]], defaults: dict[str, str]
) -> None:
    app_data = [str(data) for source, (data, _) in strings_data.items() if source.relative_to(ROOT).parts[0] == "Lens"]
    command = ["xcrun", "xcstringstool", "sync", str(CATALOG)]
    for data in app_data:
        command += ["--stringsdata", data]
    subprocess.run(command, check=True)

    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    strings: dict[str, dict] = catalog["strings"]
    for key in list(strings):
        if key not in used:
            del strings[key]
    for key in used:
        entry = strings.setdefault(key, {})
        entry["extractionState"] = "manual"
        if key in defaults:
            english = {"stringUnit": {"state": "translated", "value": defaults[key]}}
            entry.setdefault("localizations", {})["en"] = english
    write_catalog(catalog)


if __name__ == "__main__":
    sys.exit(main())
