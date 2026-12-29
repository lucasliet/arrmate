import io
import json
import os
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
from zipfile import ZipFile

import review

HEAD = "a" * 40
BASE = "b" * 40
OLD = "c" * 40
FILES = ["lib/movie.dart", "test/movie_test.dart"]


def summary(head=HEAD, start=BASE, files=FILES, previous=True, coverage="COMPLETE"):
    history = "## Previous Suggestions Status\n- ✅ Corrigido.\n\n## New Findings\nNenhum.\n\n" if previous else ""
    return (f"<!-- arrmate-code-review:{head} -->\n"
            f"<!-- review-scope: {start} -->\n"
            f"<!-- review-files: {json.dumps(files)} -->\n"
            f"{history}## Veredict [{head}]\n**APROVADO**\nRevisão estática.\nCoverage: {coverage}\n")


def comment(body, ident=10, user=review.BOT):
    return {"id": ident, "node_id": f"node{ident}", "user": {"login": user},
            "body": body, "html_url": f"https://github.com/example/project/pull/1#issuecomment-{ident}"}


class ReviewContractTest(unittest.TestCase):
    def validate(self, body, previous=True):
        return review.valid_summary(body, HEAD, FILES, previous, BASE)

    def test_followup_and_initial_templates(self):
        self.assertTrue(self.validate(summary()))
        self.assertTrue(self.validate(summary(previous=False), False))

    def test_original_wrong_template_is_rejected(self):
        self.assertFalse(self.validate("## Code review\nPrimeira revisão.\n**Veredict aaaaa**: aprovado"))

    def test_partial_coverage_never_green(self):
        self.assertFalse(self.validate(summary(files=FILES[:1])))
        self.assertFalse(self.validate(summary(coverage="INCOMPLETE")))
        self.assertFalse(self.validate(summary(files=FILES + FILES[:1])))

    def test_exact_head_scope_and_previous_sections_required(self):
        self.assertFalse(self.validate(summary(head=OLD)))
        self.assertFalse(self.validate(summary(start=OLD)))
        self.assertFalse(self.validate(summary(previous=False)))
        self.assertFalse(self.validate(summary(), False))
        self.assertFalse(self.validate(summary().replace("- ✅ Corrigido.", "")))
        self.assertFalse(self.validate(summary().replace("## New Findings", "## Code review")))
        self.assertFalse(self.validate(summary().replace("Revisão estática.", "")))

    def test_considers_minimized_history_not_ordinary_comments(self):
        previous = comment("## Veredict [deadbee]\nReview anterior")
        previous["isMinimized"] = True
        self.assertTrue(review.is_review(previous))
        self.assertTrue(review.is_review(comment(f"<!-- personal-pr-review:{OLD} -->", user="maintainer")))
        self.assertTrue(review.is_review(comment("# Code Review — Example", user="reviewer")))
        self.assertFalse(review.is_review(comment("## QA · abc\n## Veredict [abc]", user="maintainer")))
        self.assertFalse(review.own_review(comment("## QA\n## Veredict [abc]")))
        self.assertFalse(review.own_review(comment("Working on it")))

    @patch("review.ancestor", return_value=True)
    @patch("review.names_between", return_value=FILES)
    def test_legacy_partial_and_force_pushed_review_not_baseline(self, names, ancestry):
        legacy = comment("## Veredict [aaaaaaa]\nNão revisei o restante.")
        complete = comment(summary(head=OLD))
        self.assertEqual(review.select_baseline([legacy], HEAD, BASE, lambda _: set()), BASE)
        self.assertEqual(review.select_baseline([complete, legacy], HEAD, BASE, lambda _: {(complete["id"], review.body_digest(complete["body"]))}), OLD)
        self.assertEqual(review.select_baseline([complete], HEAD, BASE, lambda _: set()), BASE)
        ancestry.return_value = False
        self.assertEqual(review.select_baseline([complete], HEAD, BASE, lambda _: {(complete["id"], review.body_digest(complete["body"]))}), BASE)

    def test_only_new_correct_bot_comment_counts(self):
        baseline = {"head": HEAD, "start": BASE, "files": FILES,
                    "previous": True, "before_ids": [10]}
        old, unrelated, wrong, good = (comment(summary()), comment(summary(), 11, "human"),
                                       comment(summary(coverage="INCOMPLETE"), 12), comment(summary(), 13))
        self.assertIsNone(review.matching_summary([old, unrelated, wrong], baseline))
        self.assertEqual(review.matching_summary([old, unrelated, wrong, good], baseline), good)

    @patch("review.ancestor", return_value=True)
    @patch("review.names_between", return_value=FILES)
    def test_same_head_rerun_reuses_existing_complete_review(self, names, ancestry):
        existing = comment(summary(), 10)
        baseline = {"head": HEAD, "start": BASE, "files": FILES, "previous": True,
                    "before_ids": [10], "existing_summary_id": 10, "existing_summary_digest": review.body_digest(existing["body"])}
        self.assertEqual(review.matching_summary([existing], baseline), existing)

    def test_prepare_includes_minimized_reviews_issues_and_inline_history(self):
        with tempfile.TemporaryDirectory() as folder:
            metadata = {"head": {"sha": HEAD}, "state": "open", "title": "PR", "body": "Fix"}
            old = comment("## Veredict [ccccccc]\nPrevious bug", 1)
            human = comment(f"<!-- personal-pr-review:{OLD} -->\n- Another bug", 2, "maintainer")
            inline = dict(comment("Inline evidence", 3), path=FILES[0], line=12)
            issue = {"number": 15, "title": "Issue", "body": "Acceptance requirement", "html_url": "https://github.com/example/project/issues/15"}
            args = SimpleNamespace(repo="example/project", pr=1, head=HEAD, base=BASE, folder=folder)
            def run(*cmd):
                if cmd[0] == "gh":
                    return json.dumps({"closingIssuesReferences": [{"number": 15, "url": issue["html_url"]}]})
                if "merge-base" in cmd:
                    return BASE + "\n"
                if "--name-only" in cmd:
                    return "\0".join(FILES) + "\0"
                return "diff --git a/file b/file"
            with patch("review.pages", side_effect=[[old, human], [], [inline]]), patch("review.api", side_effect=[metadata, issue]), patch("review.run", side_effect=run), patch.dict(os.environ, {"GITHUB_OUTPUT": str(Path(folder, "output"))}):
                review.prepare(args)
            context = json.loads(Path(folder, "context.json").read_text())
            self.assertTrue(context["has_previous_reviews"])
            self.assertFalse(context["incremental"])
            self.assertEqual(context["required_files"], FILES)
            self.assertIn("Previous bug", Path(folder, "previous_review_comments.md").read_text())
            self.assertIn("Another bug", Path(folder, "previous_review_comments.md").read_text())
            self.assertIn("Inline evidence", Path(folder, "inline_review_comments.md").read_text())
            self.assertIn("Acceptance requirement", Path(folder, "linked_issues.md").read_text())
            self.assertIn("model=sonnet", Path(folder, "output").read_text())

    def test_failed_primary_passes_attempt_context_to_fallback(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "baseline.json").write_text(json.dumps({
                "head": HEAD, "start": BASE, "files": FILES, "previous": True,
                "before_ids": [1], "before_inline": [2]
            }))
            args = SimpleNamespace(folder=folder, repo="example/project", pr=1, phase="check")
            old = comment("## Veredict [ccccccc]", 1)
            invalid = comment("## Code review\nPartial coverage.", 3)
            inline = dict(comment("Confirmed bug", 4), path=FILES[0], line=11)
            with patch("review.pages", side_effect=[[old, invalid], [inline]]), patch.dict(os.environ, {"GITHUB_OUTPUT": str(Path(folder, "output"))}):
                review.check(args)
            self.assertIn("published=false", Path(folder, "output").read_text())
            feed = Path(folder, "attempt_feedback.md").read_text()
            self.assertIn("Partial coverage.", feed)
            self.assertIn("Confirmed bug", feed)
            self.assertNotIn("Veredict [ccccccc]", feed)
            with patch("review.pages", return_value=[old, invalid, comment(summary(), 5)]), patch.dict(os.environ, {"GITHUB_OUTPUT": str(Path(folder, "output"))}):
                review.check(args)
            self.assertTrue(Path(folder, "output").read_text().endswith("published=true\n"))

    def test_receipt_created_only_for_valid_current_summary(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "baseline.json").write_text(json.dumps({
                "head": HEAD, "start": BASE, "files": FILES, "previous": True, "before_ids": [1]
            }))
            args = SimpleNamespace(folder=folder, repo="example/project", pr=1, phase="receipt")
            invalid = comment(summary(previous=False), 2)
            good = comment(summary(), 3)
            with patch("review.pages", return_value=[invalid]), patch("review.run") as run:
                with self.assertRaises(RuntimeError):
                    review.check(args)
                self.assertFalse(Path(folder, "receipt.json").exists())
                run.assert_not_called()
            with patch("review.pages", return_value=[invalid, good]), patch("review.api", return_value={"state": "open", "head": {"sha": HEAD}}), patch("review.run") as run:
                review.check(args)
                run.assert_not_called()
            record = json.loads(Path(folder, "receipt.json").read_text())
            self.assertEqual(record["comment_id"], 3)
            receipts = lambda _: {(3, record["body_sha256"])}
            self.assertTrue(review.complete_anchor(good, HEAD, receipts))
            self.assertFalse(review.complete_anchor(invalid, HEAD, receipts))
            good["body"] += "Edited"
            self.assertFalse(review.complete_anchor(good, HEAD, receipts))

    def test_receipt_lookup_checks_workflow_and_body_digest(self):
        name = review.receipt_name(1, HEAD)
        result = io.BytesIO()
        with ZipFile(result, "w") as archive:
            archive.writestr("receipt.json", json.dumps({
                "head": HEAD, "pr": 1, "repo": "example/project", "comment_id": 9,
                "body_sha256": "digest",
            }))
        artifact = {"id": 4, "name": name, "expired": False, "size_in_bytes": 400, "workflow_run": {"id": 5}}
        listing = {"artifacts": [artifact]}
        workflow = {"path": ".github/workflows/claude-code-review.yml", "event": "pull_request", "head_sha": HEAD}
        with patch("review.api", side_effect=[listing, workflow]), patch("review.subprocess.check_output", return_value=result.getvalue()):
            self.assertEqual(review.verified_receipts("example/project", 1, HEAD), {(9, "digest")})
        with patch("review.api", side_effect=[listing, {**workflow, "path": ".github/workflows/other.yml"}]), patch("review.subprocess.check_output") as run:
            self.assertEqual(review.verified_receipts("example/project", 1, HEAD), set())
            run.assert_not_called()

    def test_outdated_only_after_valid_replacement_for_current_head(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "baseline.json").write_text(json.dumps({
                "head": HEAD, "start": BASE, "files": FILES, "previous": True, "before_ids": [1, 2, 3]
            }))
            args = SimpleNamespace(folder=folder, repo="example/project", pr=1, phase="finalize")
            previous = comment("## Veredict [ccccccc]", 1)
            qa = comment("## QA · ccccccc\n## Veredict [abc]", 2)
            human = comment(f"<!-- personal-pr-review:{OLD} -->", 3, "maintainer")
            invalid = comment("## Code review\nReviewed only one file.", 4)
            current = comment(summary(), 5)
            Path(folder, "receipt.json").write_text(json.dumps({
                "head": HEAD, "comment_id": 5, "body_sha256": review.body_digest(current["body"])
            }))
            with patch("review.pages", return_value=[previous, qa, human, invalid]), patch("review.run") as run:
                with self.assertRaises(RuntimeError):
                    review.check(args)
                run.assert_not_called()
            with patch("review.pages", return_value=[previous, qa, human, invalid, current]), patch("review.api", return_value={"state": "open", "head": {"sha": OLD}}), patch("review.run") as run:
                with self.assertRaises(RuntimeError):
                    review.check(args)
                run.assert_not_called()
            result = json.dumps({"data": {"minimizeComment": {"minimizedComment": {"isMinimized": True, "minimizedReason": "outdated"}}}})
            with patch("review.pages", return_value=[previous, qa, human, invalid, current]), patch("review.api", return_value={"state": "open", "head": {"sha": HEAD}}), patch("review.run", return_value=result) as run:
                review.check(args)
                self.assertEqual([c.args[-1] for c in run.call_args_list], ["id=node1", "id=node4"])


if __name__ == "__main__":
    unittest.main()
