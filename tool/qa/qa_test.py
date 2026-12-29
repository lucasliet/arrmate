"""Unit tests for the QA trust boundary and truthful verdicts."""
import json
import os
import shutil
import subprocess
from pathlib import Path
import tempfile
import unittest

import qa
import publish


def plan():
    return {'tests': [
        {'name': 'feature_test.dart', 'source': 'void main() {}', 'scenario': 'Acceptance', 'kind': 'acceptance', 'screenshots': []},
        {'name': 'baseline_test.dart', 'source': 'void main() {}', 'scenario': 'Regression', 'kind': 'regression', 'screenshots': []},
    ], 'unverified': []}


def events(skipped=False, failure=False):
    result = []
    for i, name in enumerate(['feature_test.dart', 'baseline_test.dart']):
        result += [{'type':'suite','suite':{'id':i,'path':f'test/qa_generated/{name}'}},
                   {'type':'testStart','test':{'id':i,'suiteID':i}},
                   {'type':'testDone','testID':i,'result':'failure' if failure else 'success','hidden':False,'skipped':skipped}]
    return result + [{'type':'done','success':not failure}]


class PlanTests(unittest.TestCase):
    def test_requires_acceptance_and_regression(self):
        p=plan(); p['tests'][1]['kind']='acceptance'
        with self.assertRaises(ValueError): qa.validate_plan(p)

    def test_rejects_unsafe_duplicate_paths(self):
        for name in ['../escape_test.dart','/tmp/escape_test.dart','baseline_test.dart','foo.sh']:
            p=plan(); p['tests'][0]['name']=name
            with self.subTest(name=name), self.assertRaises(ValueError): qa.validate_plan(p)

    def test_rejects_duplicate_or_traversal_screenshots(self):
        for images in [['../image.png'],['x.png','x.png']]:
            p=plan(); p['tests'][0]['screenshots']=images
            with self.assertRaises(ValueError): qa.validate_plan(p)

    def test_prepare_writes_only_safe_tests(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); (root/'test').mkdir(); p=root/'plan.json'; p.write_text(json.dumps(plan()))
            qa.prepare(p,root)
            self.assertEqual(sorted(x.name for x in (root/'test/qa_generated').iterdir()), ['baseline_test.dart','feature_test.dart'])
            with self.assertRaises(ValueError): qa.prepare(p,root)


class VerdictTests(unittest.TestCase):
    def evaluate(self, *, p=None, results=None, rc=(0,0,0,0)):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); path=d/'plan.json'; path.write_text(json.dumps(plan() if p is None else p))
            (d/'tests.jsonl').write_text('\n'.join(json.dumps(e) for e in (events() if results is None else results)))
            return qa.summarize(path,d,*rc)

    def test_pass_requires_all_executed_cases(self): self.assertEqual(self.evaluate(),'PASS')
    def test_failed_rule_blocks(self): self.assertEqual(self.evaluate(results=events(failure=True),rc=(0,1,0,0)),'FAIL')
    def test_missing_or_skipped_tests_block(self):
        self.assertEqual(self.evaluate(results=[]),'BLOCKED'); self.assertEqual(self.evaluate(results=events(skipped=True)),'BLOCKED')
    def test_missing_png_blocks(self):
        p=plan(); p['tests'][0]['screenshots']=['render.png']; self.assertEqual(self.evaluate(p=p),'BLOCKED')
    def test_unverified_criteria_block(self):
        p=plan(); p['unverified']=['not supported']; self.assertEqual(self.evaluate(p=p),'BLOCKED')
    def test_runtime_failure_or_missing_baseline_never_passes(self):
        self.assertEqual(self.evaluate(rc=(0,0,1,0)),'FAIL'); self.assertEqual(self.evaluate(rc=(0,0,125,0)),'BLOCKED')
    def test_provider_failure_never_passes(self):
        self.assertEqual(self.evaluate(p={'tests':[],'unverified':['no provider']}),'BLOCKED')


class EvidenceTests(unittest.TestCase):
    def test_rejects_symlinks_and_executable_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); (d/'summary.json').write_text('{}'); (d/'evil.log').symlink_to('/etc/passwd')
            with self.assertRaises(ValueError): publish.validate(d)
            (d/'evil.log').unlink(); (d/'evil.sh').write_text('echo hi')
            with self.assertRaises(ValueError): publish.validate(d)

    def test_report_does_not_trust_pass_on_failed_job(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); (d/'summary.json').write_text(json.dumps({'status':'PASS','cases':[{'scenario':'@all | <script>','kind':'acceptance','status':'PASS'}]}))
            report,status=publish.report(d,'a'*40,'https://github.com/example/project/tree/abc',False)
            self.assertEqual(status,'BLOCKED'); self.assertNotIn('@all',report); self.assertNotIn('<script>',report)
            self.assertIn('<!-- arrmate-qa:',report)

class PublisherGateTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('jq'), 'jq unavailable')
    def test_stale_is_noop_but_api_error_is_not(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            evidence = d / 'evidence'; evidence.mkdir()
            (evidence / 'summary.json').write_text('{}')
            gh = d / 'gh'
            gh.write_text('#!/bin/sh\ncase "$QA_MOCK" in\n  error) exit 42 ;;\n  malformed) echo \'{}\' ;;\n  stale) echo \'{"state":"CLOSED","headRefOid":"old","baseRefName":"main"}\' ;;\n  *) exit 99 ;;\nesac\n')
            gh.chmod(0o755)
            script = Path(__file__).with_name('publish.sh')
            for mode, rc in [('error', 1), ('malformed', 1), ('stale', 0)]:
                with self.subTest(mode=mode):
                    env = {**os.environ, 'PATH': str(d) + ':' + os.environ['PATH'],
                           'QA_MOCK': mode, 'PR_NUMBER': '84', 'HEAD_SHA': 'new',
                           'GITHUB_REPOSITORY': 'example/project', 'EXECUTE_RESULT': 'success'}
                    result = subprocess.run(['bash', str(script), str(evidence)], env=env,
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, rc, result.stderr)
                    self.assertEqual('PR no longer current' in result.stdout, mode == 'stale')


if __name__ == '__main__': unittest.main()
