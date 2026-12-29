"""Run the real planner wrapper with a synthetic Claude CLI and no network."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from qa_test import plan
import qa

ROOT = Path(__file__).resolve().parents[2]


class ProviderSelectionTests(unittest.TestCase):
    def invoke(self, *, oauth="fake-oauth", zai="fake-zai", primary="valid", fallback="valid",
               primary_model="configured-primary", fallback_model="configured-fallback", gaps=()):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script = root / "claude"
            script.write_text("""#!/usr/bin/env python3
import json, os, sys
model = sys.argv[sys.argv.index('--model') + 1]
provider = 'fallback' if os.getenv('ANTHROPIC_API_KEY') else 'primary'
assert '--tools' in sys.argv and sys.argv[sys.argv.index('--tools') + 1] == ''
assert '--strict-mcp-config' in sys.argv
assert '--no-session-persistence' in sys.argv
schema = json.loads(sys.argv[sys.argv.index('--json-schema') + 1])
assert '1–240 characters' in schema['properties']['tests']['items']['properties']['scenario']['description']
with open(os.environ['CALLS'], 'a') as out:
    print(json.dumps([provider, model, os.getenv('CLAUDE_CODE_OAUTH_TOKEN'),
                      os.getenv('ANTHROPIC_API_KEY'), os.getenv('ANTHROPIC_BASE_URL'),
                      os.getenv('ZAI_API_KEY')]), file=out)
mode = os.environ[provider.upper() + '_RESULT']
if mode == 'fail':
    print('private-provider-value', file=sys.stderr)
    sys.exit(1)
if mode == 'malformed':
    print('private-provider-value')
elif mode == 'missing_unverified':
    value = json.loads(os.environ['VALID_PLAN'])
    del value['unverified']
    print(json.dumps({'structured_output': value}))
else:
    value = json.loads(os.environ['VALID_PLAN'])
    if mode == 'invalid':
        value['tests'] = []
    elif mode == 'long_scenario':
        value['tests'][1]['scenario'] = 'private-provider-value' * 20
    elif mode == 'wrong_kind':
        value['tests'][1]['kind'] = 'private-provider-value'
    print(json.dumps({'structured_output': value,
                      'modelUsage': {f"actual-{provider}-model": {}}}))
""")
            script.chmod(0o700)
            (root / "prompt.txt").write_text("Fictional PR context")
            (root / "schema.json").write_text(json.dumps(qa.SCHEMA))
            (root / "prompt.gaps.json").write_text(json.dumps(list(gaps)))
            (root / "qa-output").mkdir()
            calls = root / "calls.jsonl"
            env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", GITHUB_WORKSPACE=str(ROOT),
                       RUNNER_TEMP=str(root), CLAUDE_MODEL=primary_model, ZAI_MODEL=fallback_model,
                       ZAI_BASE_URL="https://example.invalid/anthropic",
                       CLAUDE_CODE_OAUTH_TOKEN=oauth, ZAI_API_KEY=zai,
                       ANTHROPIC_API_KEY="stale-key", ANTHROPIC_BASE_URL="https://stale.invalid",
                       CALLS=str(calls), PRIMARY_RESULT=primary, FALLBACK_RESULT=fallback,
                       VALID_PLAN=json.dumps(plan()))
            result = subprocess.run(["bash", str(ROOT / "tool/qa/plan.sh")], cwd=root, env=env,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=True)
            requests = [json.loads(line) for line in calls.read_text().splitlines()] if calls.exists() else []
            return requests, json.loads((root / "qa-output/plan.json").read_text()), result.stdout

    def test_primary_model_is_configurable_and_credentials_isolated(self):
        requests, value, logs = self.invoke(gaps=["missing excerpt"])
        self.assertEqual(requests, [["primary", "configured-primary", "fake-oauth", None, None, None]])
        self.assertEqual(value["unverified"], ["missing excerpt"])
        self.assertIn("Anthropic / configured-primary", logs)
        self.assertIn("QA planner effective model(s): actual-primary-model", logs)

    def test_fallback_after_error_or_invalid_plan(self):
        for mode, diagnostic in (
            ("fail", "provider CLI returned an error"),
            ("invalid", "Expected 2–12 generated test files"),
            ("long_scenario", "tests[1].scenario: expected 1–240 characters"),
            ("wrong_kind", "tests[1].kind: expected acceptance or regression"),
            ("malformed", "missing or malformed structured output"),
            ("missing_unverified", "missing or malformed structured output"),
        ):
            with self.subTest(mode=mode):
                requests, value, logs = self.invoke(primary=mode)
                self.assertEqual(requests, [
                    ["primary", "configured-primary", "fake-oauth", None, None, None],
                    ["fallback", "configured-fallback", None, "fake-zai", "https://example.invalid/anthropic", None]
                ])
                self.assertEqual(value, plan())
                self.assertIn("z.ai / configured-fallback", logs)
                self.assertIn("QA planner effective model(s): actual-fallback-model", logs)
                self.assertIn(diagnostic, logs)
                self.assertLess(logs.index(diagnostic), logs.index("z.ai / configured-fallback"))
                self.assertNotIn("private-provider-value", logs)
                self.assertNotIn("Traceback", logs)

    def test_both_invalid_providers_leave_blocked_plan_and_safe_diagnostics(self):
        requests, value, logs = self.invoke(primary="long_scenario", fallback="wrong_kind")
        self.assertEqual(len(requests), 2)
        self.assertEqual(value, {"tests": [], "unverified": ["QA planner unavailable"]})
        self.assertIn("tests[1].scenario: expected 1–240 characters", logs)
        self.assertIn("tests[1].kind: expected acceptance or regression", logs)
        self.assertNotIn("private-provider-value", logs)

    def test_only_fallback_credentials_and_unavailable_providers(self):
        requests, value, _ = self.invoke(oauth="")
        self.assertEqual(len(requests), 1)
        self.assertEqual(requests[0][0], "fallback")
        self.assertEqual(value, plan())
        for config in ({"oauth": "", "zai": ""}, {"primary": "fail", "fallback": "fail"}):
            with self.subTest(config=config):
                _, value, _ = self.invoke(**config)
                self.assertEqual(value, {"tests": [], "unverified": ["QA planner unavailable"]})
