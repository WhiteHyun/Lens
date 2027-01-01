"""Checks a pull request's title and description, given as PR_TITLE and PR_BODY."""

import os
import re
import sys

TYPES = ("build", "chore", "ci", "docs", "feat", "fix", "perf", "refactor", "revert", "style", "test")
SECTIONS = ("Why", "What changed", "Testing", "AI use")
TITLE = re.compile(rf"(?:{'|'.join(TYPES)})(?:\([a-z0-9][a-z0-9-]*\))?!?: \S.*")
OTHER_SCRIPTS = re.compile(
    "[\u0400-\u052f\u0590-\u06ff\u0900-\u0e7f\u1100-\u11ff\u3040-\u30ff\u3130-\u318f\u3400-\u9fff\uac00-\ud7a3]"
)
FENCE = re.compile(r"^(`{3,}|~{3,})[^\n]*\n[\s\S]*?^\1[ \t]*$", re.MULTILINE)
SPAN = re.compile(r"(?<!`)(`+)(?!`)[^\n]*?(?<!`)\1(?!`)")
COMMENT = re.compile(r"<!--[\s\S]*?-->")
HEADING = re.compile(r"^##[ \t]+(.+?)[ \t]*$", re.MULTILINE)


def without_code(text):
    return SPAN.sub("code", FENCE.sub("code", text))


def sections(text):
    parts = HEADING.split(text)
    return {name.casefold(): content.strip() for name, content in zip(parts[1::2], parts[2::2])}


def problems(title, body):
    if not TITLE.fullmatch(title):
        yield f"Title: write it as `type(scope): summary`, where type is one of {', '.join(TYPES)}."
    text = COMMENT.sub("", without_code(body.replace("\r\n", "\n")))
    if OTHER_SCRIPTS.search(without_code(title)) or OTHER_SCRIPTS.search(text):
        yield "Language: write the title and description in English. Put quoted text from the app in `backticks`."
    written = sections(text)
    for name in SECTIONS:
        if not written.get(name.casefold()):
            yield f"Description: fill in the `## {name}` section."


def main():
    found = list(problems(os.environ["PR_TITLE"], os.environ.get("PR_BODY", "")))
    for message in found:
        print(f"::error::{message}")
    if found:
        print("Edit the pull request's title or description and this check runs again.")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
