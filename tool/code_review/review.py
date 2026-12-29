"""Collect review history, validate review summaries, and retire superseded ones."""
import argparse
import hashlib
import io
import json
import os
import re
import subprocess
from pathlib import Path
from zipfile import BadZipFile, ZipFile

BOT = "claude[bot]"
MARKER = re.compile(r"^<!-- arrmate-code-review:([0-9a-f]{40}) -->$", re.M)
PERSONAL = re.compile(r"^<!-- personal-pr-review:([0-9a-f]{40}) -->$", re.M)
VERDICT = re.compile(r"^## Veredict \[([0-9a-f]{40})\]$", re.M)
LEGACY = re.compile(r"^#{2,3} (?:Code review|Previous Suggestions Status|Veredict\b|New Findings)", re.I | re.M)
SCOPE = re.compile(r"^<!-- review-scope: ([0-9a-f]{40}) -->$", re.M)
COVERAGE = re.compile(r"^<!-- review-files: (\[.*\]) -->$", re.M)
STATUS = re.compile(r"^## Previous Suggestions Status$", re.M)
NEW = re.compile(r"^## New Findings$", re.M)


def run(*args):
    return subprocess.check_output(args, text=True, encoding="utf-8", errors="replace")


def api(path):
    return json.loads(run("gh", "api", path))


def pages(path):
    return [item for page in json.loads(run("gh", "api", "--paginate", "--slurp", path)) for item in page]


def author(comment):
    return (comment.get("user") or {}).get("login")


def own_review(comment):
    body = comment.get("body") or ""
    return author(comment) == BOT and not re.search(r"^#{1,3} QA\b", body, re.M) and bool(MARKER.search(body) or LEGACY.search(body))


def is_review(comment):
    body = comment.get("body") or ""
    # QA reports can have a verdict too; only recognise explicit review markers
    # or legacy bot review headings, not QA, CI statuses, or ordinary discussion.
    return own_review(comment) or bool(PERSONAL.search(body) or re.search(r"^#{1,3} (?:Code Review(?: — .*|:.*)?|Previous Suggestions Status)$", body, re.I | re.M))


def valid_summary(body, head, files, previous, start):
    marker, verdict, coverage = MARKER.findall(body), VERDICT.findall(body), COVERAGE.findall(body)
    if marker != [head] or verdict != [head] or len(coverage) != 1 or SCOPE.findall(body) != [start]:
        return False
    if not body.startswith(f"<!-- arrmate-code-review:{head} -->\n"):
        return False
    expected_headings = (["## Previous Suggestions Status", "## New Findings"] if previous else []) + [f"## Veredict [{head}]"]
    if re.findall(r"^#{1,6} +[^\n]+$", body, re.M) != expected_headings:
        return False
    if previous and not (STATUS.search(body).start() < NEW.search(body).start() < VERDICT.search(body).start()):
        return False
    if previous and not body[STATUS.search(body).end():NEW.search(body).start()].strip():
        return False
    if previous and not body[NEW.search(body).end():VERDICT.search(body).start()].strip():
        return False
    # The exact reviewed-file list is a declaration, not proof of model reasoning.
    # A partial or unavailable review cannot produce a green check.
    try:
        reviewed = json.loads(coverage[0])
        if not isinstance(reviewed, list) or any(not isinstance(f, str) for f in reviewed):
            return False
        if sorted(reviewed) != sorted(files):
            return False
    except (ValueError, TypeError):
        return False
    tail = body[VERDICT.search(body).end():].strip()
    if not re.match(r"\*\*(?:APROVADO|NÃO APROVADO|APROVADO COM RESSALVAS)\*\*(?:[.\s]|$)", tail):
        return False
    rationale = [line for line in tail.splitlines()[1:] if line.strip() and not line.startswith("Coverage:")]
    if not rationale:
        return False
    return len(re.findall(r"^Coverage: COMPLETE$", body, re.M)) == 1 and not re.search(r"^Coverage: INCOMPLETE$", body, re.M)


def names_between(start, end):
    return sorted(set(run("git", "diff", "--name-only", "-z", start, end).rstrip("\0").split("\0")) - {""})


def ancestor(start, end):
    return subprocess.run(["git", "merge-base", "--is-ancestor", start, end], check=False).returncode == 0


def body_digest(body):
    return hashlib.sha256(body.encode("utf-8")).hexdigest()


def receipt_name(pr, head):
    return f"review-receipt-pr{pr}-{head}"


def verified_receipts(repo, pr, head):
    """Read small validation receipts, not model assertions, from prior runs."""
    endpoint = f"repos/{repo}/actions"
    name = receipt_name(pr, head)
    response = api(f"{endpoint}/artifacts?name={name}&per_page=100")
    receipts = set()
    for artifact in response["artifacts"]:
        if artifact["expired"] or artifact["name"] != name or artifact["size_in_bytes"] > 16_384:
            continue
        workflow = api(f"{endpoint}/runs/{artifact['workflow_run']['id']}")
        if workflow["path"].split("@")[0] != ".github/workflows/claude-code-review.yml" or workflow["event"] != "pull_request" or workflow["head_sha"] != head:
            continue
        try:
            data = subprocess.check_output(["gh", "api", f"{endpoint}/artifacts/{artifact['id']}/zip"])
            with ZipFile(io.BytesIO(data)) as archive:
                if archive.namelist() != ["receipt.json"] or archive.getinfo("receipt.json").file_size > 4096:
                    continue
                record = json.loads(archive.read("receipt.json"))
            if record["head"] == head and record["pr"] == pr and record["repo"] == repo:
                receipts.add((record["comment_id"], record["body_sha256"]))
        except (ValueError, KeyError, TypeError, OSError, BadZipFile, subprocess.CalledProcessError):
            continue
    return receipts


def complete_anchor(comment, head, receipts):
    """A model-authored marker alone cannot establish a validated baseline."""
    body = comment.get("body") or ""
    return (own_review(comment) and MARKER.findall(body) == [head]
            and (comment["id"], body_digest(body)) in receipts(head))


def select_baseline(comments, head, base, receipts):
    # Legacy or partial reviews remain context but cannot establish coverage.
    for comment in reversed(comments):
        match = MARKER.search(comment.get("body") or "")
        if match and match[1] != head and ancestor(match[1], head):
            if complete_anchor(comment, match[1], receipts):
                return match[1]
    return base


def prepare(args):
    repo, pr, head, base = args.repo, args.pr, args.head, args.base
    endpoint = f"repos/{repo}"
    comments = pages(f"{endpoint}/issues/{pr}/comments?per_page=100")
    reviews = pages(f"{endpoint}/pulls/{pr}/reviews?per_page=100")
    inline = pages(f"{endpoint}/pulls/{pr}/comments?per_page=100")
    metadata = api(f"{endpoint}/pulls/{pr}")
    links = json.loads(run("gh", "pr", "view", str(pr), "--repo", repo,
                           "--json", "closingIssuesReferences"))["closingIssuesReferences"]
    issues = []
    for link in links:
        if link.get("url", "").startswith(f"https://github.com/{repo}/issues/") or link.get("repository", {}).get("nameWithOwner") == repo:
            issue = api(f"{endpoint}/issues/{link['number']}")
            issues.append({key: issue.get(key) for key in ("number", "title", "body", "html_url")})
    if metadata["head"]["sha"] != head or metadata["state"] != "open":
        raise RuntimeError("PR changed before review")
    merge_base = run("git", "merge-base", base, head).strip()
    cache = {}
    def receipts(sha):
        if sha not in cache:
            cache[sha] = verified_receipts(repo, pr, sha)
        return cache[sha]
    start = select_baseline(comments, head, merge_base, receipts)
    previous = any(is_review(c) for c in comments) or bool(reviews or inline)
    files = names_between(start, head)
    context = {
        "head": head, "base": base, "scope_start": start,
        "incremental": start != merge_base,
        "has_previous_reviews": previous,
        "required_files": files,
        "pr": {"title": metadata["title"], "body": metadata.get("body")},
        "linked_issues": issues,
        "previous_review_comments": [c for c in comments if is_review(c)],
        "other_discussion_and_qa": [c for c in comments if not is_review(c)],
        "formal_reviews": reviews, "inline_review_comments": inline,
    }
    # A separate file with the complete delta prevents API patch truncation.
    folder = Path(args.folder)
    folder.mkdir(parents=True, exist_ok=True)
    # Keep metadata needed for prior review and avoid irrelevant API fields.
    for key in ("previous_review_comments", "other_discussion_and_qa", "formal_reviews", "inline_review_comments"):
        context[key] = [{k: c.get(k) for k in ("id", "node_id", "user", "body", "created_at", "updated_at", "submitted_at", "state", "commit_id", "original_commit_id", "path", "line", "original_line", "in_reply_to_id", "html_url") if k in c} for c in context[key]]
    # Markdown keeps long bodies readable rather than placing all their text
    # on a single JSON line. All historical text is untrusted source material.
    for key in ("previous_review_comments", "other_discussion_and_qa", "formal_reviews", "inline_review_comments", "linked_issues"):
        entries = context.pop(key)
        with (folder / f"{key}.md").open("w") as output:
            for entry in entries:
                body = entry.pop("body", "") or ""
                print(f"\n---\n{json.dumps(entry, ensure_ascii=False)}\n\n{body}\n", file=output)
    (folder / "context.json").write_text(json.dumps(context, ensure_ascii=False, indent=2))
    (folder / "scope.diff").write_text(run("git", "diff", "--no-ext-diff", "--no-textconv", "--no-color", start, head))
    same_head = next((c for c in reversed(comments) if complete_anchor(c, head, receipts)), None)
    baseline = {"existing_summary_id": same_head["id"] if same_head else None, "existing_summary_digest": body_digest(same_head["body"]) if same_head else None, "head": head, "start": start, "files": files, "previous": previous, "before_ids": [c["id"] for c in comments], "before_inline": [c["id"] for c in inline]}
    (folder / "attempt_feedback.md").write_text("No earlier provider attempt.\n")
    (folder / "baseline.json").write_text(json.dumps(baseline))
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print(f"model={'sonnet' if previous else 'opus'}", file=output)
        print(f"already_reviewed={'true' if same_head else 'false'}", file=output)
    print(f"Review context: {len(comments)} discussion comments, {len(reviews)} formal reviews, {len(inline)} inline comments; {len(files)} files; incremental={context['incremental']}")


def matching_summary(comments, baseline):
    for c in reversed(comments):
        if c["id"] == baseline.get("existing_summary_id") and own_review(c) and body_digest(c["body"]) == baseline["existing_summary_digest"]:
            return c
        if author(c) == BOT and c["id"] not in baseline["before_ids"] and valid_summary(
            c.get("body") or "", baseline["head"], baseline["files"], baseline["previous"], baseline["start"]
        ):
            return c
    return None


def check(args):
    baseline = json.loads((Path(args.folder) / "baseline.json").read_text())
    comments = pages(f"repos/{args.repo}/issues/{args.pr}/comments?per_page=100")
    match = matching_summary(comments, baseline)
    if args.phase == "check":
        if not match:
            inline = pages(f"repos/{args.repo}/pulls/{args.pr}/comments?per_page=100")
            with (Path(args.folder) / "attempt_feedback.md").open("w") as output:
                for c in comments + inline:
                    before = baseline["before_inline"] if "path" in c else baseline["before_ids"]
                    if c["id"] not in before:
                        print(json.dumps({k: c.get(k) for k in ("html_url", "path", "line", "user")}, ensure_ascii=False), file=output)
                        print(c.get("body") or "", file=output)
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"published={'true' if match else 'false'}", file=output)
        return
    if not match:
        raise RuntimeError("No provider published a complete review matching the template and HEAD")
    pr = api(f"repos/{args.repo}/pulls/{args.pr}")
    if pr["state"] != "open" or pr["head"]["sha"] != baseline["head"]:
        raise RuntimeError("PR changed; refusing to retire previous reviews")
    if args.phase == "receipt":
        folder = Path(args.folder)
        (folder / "receipt.json").write_text(json.dumps({
            "head": baseline["head"], "pr": args.pr, "repo": args.repo,
            "comment_id": match["id"], "body_sha256": body_digest(match["body"]),
        }))
        return
    receipt = json.loads((Path(args.folder) / "receipt.json").read_text())
    if (receipt["head"], receipt["comment_id"], receipt["body_sha256"]) != (
        baseline["head"], match["id"], body_digest(match["body"])
    ):
        raise RuntimeError("Review changed after receipt validation")
    # Only retire our bot's prior review summaries, and only after validating
    # the replacement. Do not touch QA, manual comments, or inline threads.
    for c in comments:
        if c["id"] == match["id"] or not own_review(c):
            continue
        if c["id"] > match["id"]:
            continue
        result = json.loads(run("gh", "api", "graphql", "-f",
            "query=mutation($id:ID!){minimizeComment(input:{subjectId:$id,classifier:OUTDATED}){minimizedComment{isMinimized minimizedReason}}}",
            "-f", f"id={c['node_id']}"))
        minimized = result["data"]["minimizeComment"]["minimizedComment"]
        if not minimized["isMinimized"] or minimized["minimizedReason"].lower() != "outdated":
            raise RuntimeError("Previous review was not marked Outdated")
    print(f"Verified review for {baseline['head']}: {match['html_url']}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("phase", choices=["prepare", "check", "receipt", "finalize"])
    parser.add_argument("--repo", required=True)
    parser.add_argument("--pr", required=True, type=int)
    parser.add_argument("--head")
    parser.add_argument("--base")
    parser.add_argument("--folder", required=True)
    args = parser.parse_args()
    if args.phase == "prepare":
        prepare(args)
    else:
        check(args)


if __name__ == "__main__":
    main()
