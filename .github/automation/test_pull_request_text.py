import unittest
from pathlib import Path

from pull_request_text import SECTIONS, problems

TITLE = "fix(proxy): keep the upstream certificate check on reused connections"
BODY = "\n\n".join(f"## {name}\n\nSomething." for name in SECTIONS)


class PullRequestTextTests(unittest.TestCase):
    def assertProblems(self, title, body, *starts):
        found = list(problems(title, body))
        self.assertEqual([message.split(":")[0] for message in found], list(starts), found)

    def test_accepts_a_complete_description(self):
        self.assertProblems(TITLE, BODY)
        self.assertProblems("feat!: drop the old rule format", BODY.replace("\n", "\r\n"))

    def test_refuses_other_titles(self):
        for title in ("Fix the proxy", "fix:no space", "Fix(proxy): capital type", "oops(proxy): unknown type", "fix: "):
            with self.subTest(title):
                self.assertProblems(title, BODY, "Title")

    def test_refuses_other_languages(self):
        self.assertProblems("fix(proxy): 연결 고치기", BODY, "Language")
        for text in ("연결을 고칩니다.", "修复连接", "接続を直す", "Исправить"):
            with self.subTest(text):
                self.assertProblems(TITLE, BODY + text, "Language")

    def test_allows_quoted_text_symbols_and_accents(self):
        self.assertProblems("fix(ui): translate `복사`", BODY)
        self.assertProblems(TITLE, BODY + " `복사` is now ``붙여넣기`` → ✅ café 3 µs")
        self.assertProblems(TITLE, BODY + "\n\n```swift\nText(\"복사\")\n```\n")

    def test_quoting_does_not_hide_the_text_between(self):
        self.assertProblems(TITLE, BODY + " `a` 연결 `b`", "Language")

    def test_refuses_missing_or_empty_sections(self):
        self.assertProblems(TITLE, "", *["Description"] * len(SECTIONS))
        self.assertProblems(TITLE, BODY.replace("## Testing\n\nSomething.", "## Testing\n"), "Description")

    def test_refuses_the_untouched_template(self):
        template = Path(__file__).parent.parent / "pull_request_template.md"
        self.assertProblems(TITLE, template.read_text(), *["Description"] * len(SECTIONS))


if __name__ == "__main__":
    unittest.main()
