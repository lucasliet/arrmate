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

    def test_schema_and_validator_agree_on_scenario_and_kind(self):
        schema = qa.SCHEMA['properties']['tests']['items']['properties']
        self.assertEqual(schema['scenario']['type'], 'string')
        self.assertIn(f'1–{qa.MAX_SCENARIO_LENGTH} characters', schema['scenario']['description'])
        self.assertEqual(schema['kind'], {'type': 'string', 'enum': ['acceptance', 'regression']})
        p = plan()
        for label in ('A', 'é' * qa.MAX_SCENARIO_LENGTH):
            p['tests'][0]['scenario'] = label
            self.assertEqual(qa.validate_plan(p), p['tests'])
        for value, field, message in [
            ('', 'scenario', 'expected 1–240 characters'),
            ('x' * 241, 'scenario', 'expected 1–240 characters'),
            (42, 'scenario', 'expected string'),
            ('Acceptance', 'kind', 'expected acceptance or regression'),
            (['regression'], 'kind', 'expected acceptance or regression'),
            ('é' * 15001, 'source', 'expected 1–30000 UTF-8 bytes'),
            ('\ud800', 'source', 'invalid UTF-8'),
        ]:
            with self.subTest(field=field, message=message):
                p = plan()
                p['tests'][1][field] = value
                with self.assertRaises(ValueError) as error:
                    qa.validate_plan(p)
                self.assertEqual(str(error.exception), f'tests[1].{field}: {message}')

    def test_validator_cli_never_echoes_rejected_content(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'plan.json'
            for bad_json, expected in [
                ('{"secret-marker": ', 'unreadable or invalid JSON'),
                (json.dumps({'tests': [], 'unverified': [], 'secret-marker': 'value'}), 'Invalid plan'),
            ]:
                with self.subTest(expected=expected):
                    path.write_text(bad_json)
                    result = subprocess.run(['python3', str(Path(qa.__file__)), 'validate', str(path)],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stdout, '')
                    self.assertEqual(result.stderr, f'QA plan rejected: {expected}\n')
                    self.assertNotIn('secret-marker', result.stderr)

    def test_requires_two_distinct_kinds_not_merely_two_files(self):
        p = plan()
        p['tests'] = p['tests'][:1]
        with self.assertRaisesRegex(ValueError, 'Expected 2–12 generated test files'):
            qa.validate_plan(p)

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
            self.assertEqual(sorted(x.name for x in (root/'test/qa_generated').iterdir()), ['baseline_test.dart','feature_test.dart','qa_fonts.dart'])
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


    def test_flutter_daemon_array_events_do_not_break_results(self):
        mixed = [[{'event': 'test.startedProcess', 'params': {'testID': 'mock'}}],
                 *events(), [{'event': 'test.finishedProcess'}]]
        self.assertEqual(self.evaluate(results=mixed), 'PASS')
        self.assertEqual(self.evaluate(results=[mixed[0], *events(failure=True)], rc=(0, 1, 0, 0)), 'FAIL')

    def test_nonzero_test_exit_or_failed_done_never_passes(self):
        self.assertEqual(self.evaluate(results=events(), rc=(0, 1, 0, 0)), 'FAIL')
        self.assertEqual(self.evaluate(results=events()[:-1]+[{'type':'done','success':False}]), 'FAIL')

    def test_invalid_machine_stream_is_an_executed_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            p = d / 'plan.json'
            p.write_text(json.dumps(plan()))
            for contents in ('not JSON', '{"type":"testDone","testID":123}', '{"type":"done","success":"yes"}'):
                with self.subTest(contents=contents):
                    (d / 'tests.jsonl').write_text(contents)
                    self.assertEqual(qa.summarize(p, d, 0, 1, 0, 0), 'FAIL')
                    result = json.loads((d/'summary.json').read_text())
                    self.assertEqual(result['reason'], 'Invalid or missing test-machine output')
            (d/'tests.jsonl').unlink()
            self.assertEqual(qa.summarize(p, d, 0, 0, 0, 0), 'FAIL')
            self.assertEqual(qa.summarize(p, d, 0, 125, 0, 0), 'BLOCKED')


class LinkedIssueTests(unittest.TestCase):
    def test_gh_rest_shape_and_cross_repo_filter(self):
        metadata = {'closingIssuesReferences': [
            {'number': 2, 'repository': {'name': 'arrmate', 'owner': {'login': 'lucasliet'}}},
            {'number': 3, 'repository': {'nameWithOwner': 'LucasLiet/ArrMate'}},
            {'number': 4, 'repository': {'name': 'arrmate', 'owner': {'login': 'other'}}},
            {'number': 5, 'repository': {'name': 'another', 'owner': {'login': 'lucasliet'}}},
            {'number': 2, 'repository': {'name': 'arrmate', 'owner': {'login': 'lucasliet'}}},
            {'number': '7; echo', 'repository': {'nameWithOwner': 'lucasliet/arrmate'}},
            {'number': 0, 'repository': {'nameWithOwner': 'lucasliet/arrmate'}},
            {'number': 6, 'repository': {}},
        ]}
        self.assertEqual(list(qa.linked_issue_numbers(metadata, 'lucasliet/arrmate')), [2, 3])
        self.assertEqual(list(qa.linked_issue_numbers({}, 'lucasliet/arrmate')), [])
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'metadata.json'
            path.write_text(json.dumps(metadata))
            result = subprocess.run(['python3', str(Path(qa.__file__)), 'linked-issues', str(path), 'lucasliet/arrmate'],
                                    text=True, capture_output=True, check=True)
            self.assertEqual(result.stdout.splitlines(), ['2', '3'])


class EvidenceTests(unittest.TestCase):
    def test_rejects_symlinks_and_executable_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); (d/'summary.json').write_text('{}'); (d/'evil.log').symlink_to('/etc/passwd')
            with self.assertRaises(ValueError): publish.validate(d)
            (d/'evil.log').unlink(); (d/'evil.sh').write_text('echo hi')
            with self.assertRaises(ValueError): publish.validate(d)

    def test_report_does_not_trust_pass_on_failed_job(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); (d/'summary.json').write_text(json.dumps({'status':'PASS','cases':[{'scenario':'@all | <script> https://example.invalid/unsafe','kind':'acceptance','status':'PASS'}]}))
            report,status=publish.report(d,'a'*40,'https://github.com/example/project/tree/abc',False)
            self.assertEqual(status,'BLOCKED'); self.assertNotIn('@all',report); self.assertNotIn('<script>',report)
            self.assertNotIn('https://example.invalid/unsafe', report)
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
            for mode, rc in [('error', 1), ('malformed', 1), ('stale', 1)]:
                with self.subTest(mode=mode):
                    env = {**os.environ, 'PATH': str(d) + ':' + os.environ['PATH'],
                           'QA_MOCK': mode, 'PR_NUMBER': '84', 'HEAD_SHA': 'new',
                           'GITHUB_REPOSITORY': 'example/project', 'EXECUTE_RESULT': 'success'}
                    result = subprocess.run(['bash', str(script), str(evidence)], env=env,
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, rc, result.stderr)
                    self.assertEqual('PR no longer current' in result.stdout, mode == 'stale')


if __name__ == '__main__': unittest.main()
