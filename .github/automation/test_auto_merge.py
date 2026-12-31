"""Policy tests use no network and no GitHub credentials."""

import copy
import unittest
from unittest.mock import patch

import auto_merge as policy

REPO = "example/Lens"
SHA = "1" * 40
ADMIN = {"login": "maintainer", "id": 42}
PR = {
    "state": "open", "draft": False, "base": {"ref": "main"}, "labels": [{"name": "auto-merge"}],
    "head": {"sha": SHA, "repo": {"full_name": REPO}}, "mergeable": True, "mergeable_state": "clean",
}
LABEL = {"event": "labeled", "id": 100, "actor": ADMIN, "label": {"name": "auto-merge"}}
CI = {
    "id": 201, "run_number": 1, "event": "pull_request", "status": "completed",
    "path": ".github/workflows/ci.yml", "conclusion": "success", "head_sha": SHA,
    "head_repository": {"full_name": REPO}, "pull_requests": [{"number": 7, "base": {"ref": "main"}}],
}


class AutoMergeTests(unittest.TestCase):
    def setUp(self):
        self.pr = copy.deepcopy(PR)
        self.permission = "admin"
        self.events = [LABEL]
        self.runs = [CI]
        self.reviews = []
        self.statuses = []
        self.merges = []
        self.on_final_read = None
        self.mock = patch.object(policy, "api", side_effect=self.api)
        self.mock.start()
        self.addCleanup(self.mock.stop)

    def api(self, path, *, method="GET", data=None, pages=False):
        if method == "PUT":
            self.assertEqual(path, "pulls/7/merge")
            self.merges.append(data)
            return {"merged": True, "sha": "2" * 40}
        if method == "POST":
            self.assertEqual(path, "statuses/" + SHA)
            self.statuses.insert(0, {**data, "creator": {"login": "github-actions[bot]"}})
            return {}
        if method == "DELETE":
            self.assertEqual(path, "issues/7/labels/auto-merge")
            self.pr["labels"] = []
            return []
        if path == "pulls/7":
            return self.pr
        if path == "collaborators/maintainer/permission":
            return {"permission": self.permission}
        if path == f"actions/workflows/ci.yml/runs?event=pull_request&head_sha={SHA}&per_page=100":
            return {"workflow_runs": self.runs}
        self.assertTrue(pages)
        if path.startswith("issues/7/events?"):
            return self.events
        if path.startswith(f"commits/{SHA}/statuses?"):
            return self.statuses
        if path.startswith("pulls/7/reviews?"):
            if self.on_final_read:
                self.on_final_read()
            return self.reviews
        self.fail(f"Unexpected request {method} {path}")

    def label(self, **changes):
        event = {"number": 7, "action": "labeled", "label": LABEL["label"], "sender": ADMIN, "pull_request": PR}
        return policy.handle({**event, **changes}, REPO)

    def complete(self, **changes):
        return policy.handle({"workflow_run": {**CI, **changes}}, REPO)

    def approve_pending(self):
        self.runs = [{**CI, "status": "in_progress", "conclusion": None}]
        self.label()
        self.assertFalse(self.merges)
        self.runs = [CI]

    def test_approval_after_ci(self):
        self.label()
        self.assertEqual(self.merges, [{"merge_method": "squash", "sha": SHA}])

    def test_ci_after_approval(self):
        self.approve_pending()
        self.complete()
        self.assertEqual(self.merges, [{"merge_method": "squash", "sha": SHA}])

    def test_non_admin_or_mismatched_sender_cannot_authorize(self):
        self.label(sender={"id": 17})
        self.permission = "write"
        self.label()
        self.assertFalse(self.statuses)
        self.assertFalse(self.merges)

    def test_permission_revoked_before_ci_finishes(self):
        self.approve_pending()
        self.permission = "write"
        self.complete()
        self.assertFalse(self.merges)

    def test_removed_or_reapplied_label_needs_fresh_approval(self):
        self.approve_pending()
        self.events.append({**LABEL, "id": 101, "event": "unlabeled"})
        self.complete()
        self.events.append({**LABEL, "id": 102})
        self.complete()
        self.assertFalse(self.merges)

    def test_untrusted_or_missing_status(self):
        self.complete()
        self.approve_pending()
        self.statuses[0]["creator"]["login"] = "other"
        self.complete()
        self.assertFalse(self.merges)

    def test_push_removes_label_and_old_completion_cannot_merge(self):
        self.approve_pending()
        self.label(action="synchronize")
        self.assertEqual(self.pr["labels"], [])
        self.pr["head"]["sha"] = "3" * 40
        self.pr["labels"] = PR["labels"]
        self.complete()
        self.assertFalse(self.merges)

    def test_old_success_does_not_override_new_failure_or_pending_run(self):
        for result in ("failure", "cancelled", None):
            self.runs = [CI, {**CI, "id": 202, "run_number": 2, "conclusion": result}]
            self.label()
            self.complete()
        self.assertFalse(self.merges)

    def test_wrong_pr_or_workflow_cannot_authorize(self):
        for changes in ({"pull_requests": [{"number": 8}]}, {"path": "other.yml"}, {"event": "push"}):
            self.runs = [{**CI, **changes}]
            self.label()
        self.runs = [CI]
        self.complete(path="other.yml")
        self.complete(head_repository={"full_name": "other/Lens"})
        self.complete(pull_requests=[])
        self.complete(id=202)
        self.assertFalse(self.merges)

    def test_ineligible_pr_and_changed_head(self):
        for changes in (
            {"state": "closed"}, {"draft": True}, {"base": {"ref": "other"}}, {"labels": []},
            {"head": {"sha": SHA, "repo": {"full_name": "fork/Lens"}}},
            {"mergeable": False}, {"mergeable_state": "blocked"},
        ):
            self.pr = {**PR, **changes}
            self.label()
        self.pr = copy.deepcopy(PR)
        self.on_final_read = lambda: self.pr["head"].update(sha="4" * 40)
        self.label()
        self.assertFalse(self.merges)

    def test_label_removed_or_replaced_during_validation(self):
        self.on_final_read = lambda: self.events.append({**LABEL, "id": 300})
        self.label()
        self.assertFalse(self.merges)

    def test_temporary_unknown_mergeability(self):
        self.pr.update(mergeable=None, mergeable_state="unknown")
        with patch.object(policy.time, "sleep", side_effect=lambda _: self.pr.update(PR)):
            self.label()
        self.assertEqual(len(self.merges), 1)

    def test_ci_for_a_different_base_is_not_enough(self):
        self.runs = [{**CI, "pull_requests": [{"number": 7, "base": {"ref": "other"}}]}]
        self.label()
        self.assertFalse(self.merges)

    def test_review_decisions(self):
        self.reviews = [{"user": ADMIN, "state": "CHANGES_REQUESTED"}, {"user": ADMIN, "state": "COMMENTED"}]
        self.label()
        self.assertFalse(self.merges)
        self.reviews.append({"user": ADMIN, "state": "APPROVED"})
        self.label()
        self.assertEqual(len(self.merges), 1)
