#!/usr/bin/env python3
"""Decide whether an iPhone test run died only because GitHub had no Mac for it.

GitHub drops a job that no Mac picked up within about 15 minutes, and nothing
starts it again. The workflow calls this afterwards. It says "requeue" only when
GitHub itself wrote that no runner was acquired. A failed test, a person's
cancel and a cancel by a newer push all stay as they are.
"""

import json
import os
import subprocess
import sys

NOT_ACQUIRED = "was not acquired by Runner"


def decide(jobs, annotations, attempt, limit, run_sha, branch_sha):
    """("requeue" | "stop", reason). `annotations` maps job id to messages."""
    lost = [
        job for job in jobs
        if job["conclusion"] == "cancelled"
        and not job.get("runner_name")
        and any(NOT_ACQUIRED in text for text in annotations.get(job["id"], []))
    ]
    if not lost:
        return "stop", "no job was dropped for want of a Mac"
    if branch_sha != run_sha:
        return "stop", "the branch has moved on, so its own run covers it"
    if attempt >= limit:
        return "stop", f"GitHub had no Mac {attempt} times in a row"
    return "requeue", f"no Mac picked up {lost[0]['name']!r}"


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", path], text=True))


def main():
    repo, run = os.environ["REPO"], os.environ["RUN_ID"]
    run_attempt = os.environ.get("RUN_ATTEMPT", "1")
    jobs = api(f"repos/{repo}/actions/runs/{run}/attempts/{run_attempt}/jobs?per_page=100")["jobs"]
    annotations = {
        job["id"]: [a["message"] for a in api(f"repos/{repo}/check-runs/{job['id']}/annotations")]
        for job in jobs if job["conclusion"] == "cancelled"
    }
    branch_sha = api(f"repos/{repo}/commits/{os.environ['BRANCH']}")["sha"]
    action, reason = decide(
        jobs, annotations, int(os.environ.get("TRY", "1")), int(os.environ.get("LIMIT", "6")),
        os.environ["SHA"], branch_sha,
    )
    print(f"{action}: {reason}")
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a") as handle:
            handle.write(f"action={action}\n")


if __name__ == "__main__":
    sys.exit(main())
