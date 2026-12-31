"""Opt in one PR head to squash merging. Only run from the trusted base workflow."""

import json
import os
import subprocess
import time
from pathlib import Path

LABEL = "auto-merge"
CI = ".github/workflows/ci.yml"


def api(path, *, method="GET", data=None, pages=False):
    command = ["gh", "api", "repos/" + os.environ["GITHUB_REPOSITORY"] + "/" + path, "-X", method]
    if pages:
        command.extend(["--paginate", "--slurp"])
    if data is not None:
        command.extend(["--input", "-"])
    result = subprocess.run(
        command, input=json.dumps(data) if data is not None else None,
        check=True, text=True, stdout=subprocess.PIPE,
    )
    response = json.loads(result.stdout)
    return [item for page in response for item in page] if pages else response


def matches(pr, repo, sha):
    return (
        pr["state"] == "open" and not pr["draft"] and pr["base"]["ref"] == "main"
        and (pr["head"]["repo"] or {}).get("full_name") == repo
        and pr["head"]["sha"] == sha and any(label["name"] == LABEL for label in pr["labels"])
    )


def last_label(number):
    events = api(f"issues/{number}/events?per_page=100", pages=True)
    for event in reversed(events):
        if event["event"] in ("labeled", "unlabeled") and event["label"]["name"] == LABEL:
            return event if event["event"] == "labeled" else None
    return None


def latest_ci(number, sha, repo):
    runs = api(f"actions/workflows/ci.yml/runs?event=pull_request&head_sha={sha}&per_page=100")
    candidates = (
        run for run in runs["workflow_runs"]
        if run["path"] == CI and run["event"] == "pull_request" and run["head_sha"] == sha
        and run["head_repository"]["full_name"] == repo
        and any(pr["number"] == number and pr["base"]["ref"] == "main" for pr in run["pull_requests"])
    )
    return max(candidates, key=lambda run: run["run_number"], default=None)


def changes_requested(number):
    decisions = {}
    for review in api(f"pulls/{number}/reviews?per_page=100", pages=True):
        if review["state"] in ("APPROVED", "CHANGES_REQUESTED", "DISMISSED"):
            decisions[review["user"]["id"]] = review["state"]
    return "CHANGES_REQUESTED" in decisions.values()


def handle(event, repo):
    run = event.get("workflow_run")
    if run:
        if (run["path"] != CI or run["event"] != "pull_request" or run["conclusion"] != "success"
                or run["head_repository"]["full_name"] != repo or len(run["pull_requests"]) != 1):
            return "Not a successful CI run for a single local PR"
        number, sha = run["pull_requests"][0]["number"], run["head_sha"]
    else:
        number, sha = event["number"], event["pull_request"]["head"]["sha"]

    path = f"pulls/{number}"
    pr = api(path)
    if not matches(pr, repo, sha):
        return "Not an opted-in, ready local PR at this commit"
    if not run and event["action"] == "synchronize":
        api(f"issues/{number}/labels/{LABEL}", method="DELETE")
        return "New commit. Apply the label again to approve it."

    label = last_label(number)
    if not label or not label["actor"]:
        return "No active label event"
    actor = label["actor"]["login"]
    if api(f"collaborators/{actor}/permission")["permission"] != "admin":
        return "The person who added the label is not a repository admin"

    context = f"auto-merge/approval-{number}"
    description = f"Approved by {actor} (label event {label['id']})"
    if not run:
        if (event["action"] != "labeled" or event["label"]["name"] != LABEL
                or event["sender"]["id"] != label["actor"]["id"]):
            return "Label event superseded"
        api(f"statuses/{sha}", method="POST", data={
            "context": context, "state": "success", "description": description,
        })
    else:
        statuses = api(f"commits/{sha}/statuses?per_page=100", pages=True)
        approval = next((status for status in statuses if status["context"] == context), None)
        if not (approval and approval["state"] == "success" and approval["description"] == description
                and approval["creator"]["login"] == "github-actions[bot]"):
            return "No matching approval for this commit"

    ci = latest_ci(number, sha, repo)
    if not ci or ci["status"] != "completed" or ci["conclusion"] != "success":
        return "CI has not passed for this commit"
    if run and ci["id"] != run["id"]:
        return "Superseded CI run"
    if changes_requested(number):
        return "A reviewer requested changes"

    # GitHub: answers unknown for a moment while it recalculates mergeability.
    for delay in (0, 2, 5):
        if delay:
            time.sleep(delay)
        pr = api(path)
        if pr["mergeable"] is not None and pr["mergeable_state"] != "unknown":
            break
    if not matches(pr, repo, sha) or not pr["mergeable"] or pr["mergeable_state"] != "clean":
        return "PR changed or GitHub does not report a clean merge"
    if (last_label(number) or {}).get("id") != label["id"]:
        return "Label changed during validation"

    # GitHub: rejects the merge if a push came after the last read.
    result = api(path + "/merge", method="PUT", data={"merge_method": "squash", "sha": sha})
    if not result["merged"]:
        raise RuntimeError(result["message"])
    return f"Squash merged #{number} at {result['sha']}"


if __name__ == "__main__":
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    print(handle(payload, os.environ["GITHUB_REPOSITORY"]))
