#!/usr/bin/env python3
"""Checks the comment and document rules in CLAUDE.md outside Swift, where SwiftLint does it.

    scripts/check-rules.py             # every tracked file
    scripts/check-rules.py FILE...     # only these

Exits 1 when a comment doesn't name an outside cause, or a document isn't on the list.
"""

import io
import re
import subprocess
import sys
import tokenize
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

DOCUMENTS = {
    ".github/pull_request_template.md",
    "AGENTS.md",
    "CLAUDE.md",
    "CONTRIBUTING.md",
    "DESIGN.md",
    "README.md",
    "SECURITY.md",
    "LensMCP/Sources/LensMCPServer/Resources/SKILL.md",
    "backend/README.md",
    "backend/docs/deployment.md",
    "docs/localization.md",
    "docs/releasing.md",
    "skills/lens/SKILL.md",
}

CAUSES = (
    "CSS",
    "CloudKit",
    "Cloudflare",
    "Deno",
    "Discord",
    "Firefox",
    "GitHub",
    "GitHub Pages",
    "Google Fonts",
    "Instrument Serif",
    "SQLiteData",
    "Sentry",
    "Supabase",
    "Xcode",
    "Xcode Cloud",
    "codesign",
    "launchd",
    "macOS",
    "mise",
)

ALLOWED = re.compile(rf"(?:(?:{'|'.join(map(re.escape, CAUSES))}|RFC \d+[\d. ]*): |shellcheck |deno-lint-ignore )")
HANGUL = re.compile(r"[가-힣]")
HASH = {".sh", ".yml", ".yaml", ".toml"}
SLASH = {".js", ".mjs", ".ts", ".metal", ".xcconfig", ".jsonc", ".html"}
BLOCK = {".js", ".mjs", ".ts", ".metal", ".css", ".html"}
MARKUP = {".html", ".plist"}


def comments(path, text):
    suffix = path.suffix
    if suffix == ".py":
        for token in tokenize.generate_tokens(io.StringIO(text).readline):
            if token.type == tokenize.COMMENT and not token.string.startswith("#!"):
                yield token.start[0], token.string.lstrip("# ")
        return
    patterns = []
    if suffix in HASH or path.parent.name == ".githooks":
        patterns.append(r"^[ \t]*#(?!!)[ \t]*(.*)$")
    if suffix in SLASH:
        patterns.append(r"^[ \t]*//+[ \t]*(.*)$")
    if suffix in BLOCK:
        patterns.append(r"^[ \t]*/\*+\s*((?:(?!\*/)[\s\S])*)\*/")
    if suffix in MARKUP:
        patterns.append(r"^[ \t]*<!--\s*((?:(?!-->)[\s\S])*)-->")
    for pattern in patterns:
        for match in re.finditer(pattern, text, re.MULTILINE):
            yield text.count("\n", 0, match.start()) + 1, match[1].strip()


def problems(name):
    path = ROOT / name
    if path.suffix == ".md":
        if name not in DOCUMENTS:
            yield 1, "a new document: give the reason in the pull request, or enforce the rule with a tool"
        return
    if not path.is_file():
        return
    try:
        text = path.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        return
    for line, comment in comments(path, text):
        if not ALLOWED.match(comment) or HANGUL.search(comment) or "\n" in comment:
            yield line, "a comment only names an outside cause, in one English line: `GitHub: …`, `RFC 6749 6: …`"


def tracked():
    listed = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, text=True, check=True)
    return [name for name in listed.stdout.split("\0") if name]


def main(arguments):
    names = [str(Path(name).resolve().relative_to(ROOT)) for name in arguments] or tracked()
    found = [(name, line, message) for name in names for line, message in problems(name)]
    for name, line, message in found:
        print(f"{name}:{line}: error: {message}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
