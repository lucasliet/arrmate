#!/usr/bin/env python3
"""Trusted helpers for acceptance QA planning, execution and report validation."""
from __future__ import annotations

import argparse
import json
import re
import subprocess
from pathlib import Path

MAX_TESTS = 12
MAX_SCENARIO_LENGTH = 240
MAX_SOURCE_BYTES = 30000
KINDS = ('acceptance', 'regression')
NAME = re.compile(r'[A-Za-z0-9_]+_test\.dart\Z')
PNG = re.compile(r'[A-Za-z0-9_-]+\.png\Z')
# Some providers do not enforce length constraints and support only minItems
# 0/1. Describe these limits here and enforce them in the local validator.
SCHEMA = {
    'type': 'object', 'additionalProperties': False,
    'properties': {
        'tests': {'type': 'array', 'minItems': 1, 'maxItems': MAX_TESTS,
                  'description': '2–12 unique files, including both acceptance and regression.', 'items': {
            'type': 'object', 'additionalProperties': False,
            'properties': {
                'name': {'type': 'string', 'description': 'Unique flat *_test.dart file name; letters, digits and underscores only before _test.dart.'},
                'source': {'type': 'string', 'description': f'Complete nonempty Dart test source, at most {MAX_SOURCE_BYTES} UTF-8 bytes.'},
                'scenario': {'type': 'string', 'description': f'Short single scenario label (1–{MAX_SCENARIO_LENGTH} characters), not a description of the full test.'},
                'kind': {'type': 'string', 'enum': list(KINDS)},
                'screenshots': {'type': 'array', 'description': 'Unique flat screenshot names across the plan; letters, digits, underscores and hyphens before .png.',
                                'items': {'type': 'string'}}},
            'required': ['name', 'source', 'scenario', 'kind', 'screenshots']}},
        'unverified': {'type': 'array', 'items': {'type': 'string'}}},
    'required': ['tests', 'unverified']}


def validate_plan(plan):
    if not isinstance(plan, dict) or set(plan) != {'tests', 'unverified'}:
        raise ValueError('Invalid plan')
    tests, gaps = plan['tests'], plan['unverified']
    if not isinstance(gaps, list) or any(not isinstance(x, str) for x in gaps):
        raise ValueError('Invalid unverified criteria')
    if not isinstance(tests, list) or not 2 <= len(tests) <= MAX_TESTS:
        raise ValueError(f'Expected 2–{MAX_TESTS} generated test files')
    names, images, kinds = set(), set(), set()
    for index, t in enumerate(tests):
        label = f'tests[{index}]'
        if not isinstance(t, dict) or set(t) != {'name', 'source', 'scenario', 'kind', 'screenshots'}:
            raise ValueError(f'{label}: invalid test descriptor')
        name, source, scenario, kind, screenshots = (t[k] for k in ('name', 'source', 'scenario', 'kind', 'screenshots'))
        if not isinstance(name, str) or not NAME.fullmatch(name) or name in names:
            raise ValueError(f'{label}.name: unsafe or duplicate test file name')
        if not isinstance(source, str):
            raise ValueError(f'{label}.source: expected string')
        try:
            source_size = len(source.encode('utf-8'))
        except UnicodeError:
            raise ValueError(f'{label}.source: invalid UTF-8') from None
        if not 1 <= source_size <= MAX_SOURCE_BYTES:
            raise ValueError(f'{label}.source: expected 1–{MAX_SOURCE_BYTES} UTF-8 bytes')
        if not isinstance(scenario, str):
            raise ValueError(f'{label}.scenario: expected string')
        if not 1 <= len(scenario) <= MAX_SCENARIO_LENGTH:
            raise ValueError(f'{label}.scenario: expected 1–{MAX_SCENARIO_LENGTH} characters')
        if not isinstance(kind, str) or kind not in KINDS:
            raise ValueError(f'{label}.kind: expected acceptance or regression')
        if not isinstance(screenshots, list) or any(not isinstance(s, str) or not PNG.fullmatch(s) or s in images for s in screenshots) or len(set(screenshots)) != len(screenshots):
            raise ValueError(f'{label}.screenshots: unsafe or duplicate screenshot name')
        names.add(name)
        images.update(screenshots)
        kinds.add(kind)
    if kinds != set(KINDS):
        raise ValueError('Both acceptance and regression tests required')
    return tests


def prepare(plan_path, work):
    plan = json.loads(plan_path.read_text())
    tests = validate_plan(plan)
    target = work / 'test' / 'qa_generated'
    if target.parent.is_symlink() or target.exists() or target.is_symlink():
        raise ValueError('Unsafe generated-test destination')
    target.mkdir()
    (target / 'qa_fonts.dart').write_bytes(Path(__file__).with_name('qa_fonts.dart').read_bytes())
    for t in tests:
        (target / t['name']).write_text(t['source'])


def machine_results(path):
    """Read test-machine JSONL and ignore Flutter's separate daemon events."""
    events = []
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        event = json.loads(line)
        # flutter test --machine also emits daemon notifications as JSON arrays.
        # They are not test-runner events and must not affect the verdict.
        if isinstance(event, dict):
            events.append(event)
    tests = {e['test']['id']: e['test'] for e in events if e.get('type') == 'testStart'}
    suites = {e['suite']['id']: e['suite']['path'] for e in events if e.get('type') == 'suite'}
    totals = {'passed': 0, 'failed': 0, 'skipped': 0}
    files = {}
    for e in events:
        if e.get('type') != 'testDone' or e.get('hidden'):
            continue
        t = tests[e['testID']]
        path = Path(suites[t['suiteID']]).name
        key = 'skipped' if e.get('skipped') else 'passed' if e.get('result') == 'success' else 'failed'
        totals[key] += 1
        files.setdefault(path, {'passed': 0, 'failed': 0, 'skipped': 0})[key] += 1
    completed = [e['success'] for e in events if e.get('type') == 'done']
    if any(type(success) is not bool for success in completed):
        raise ValueError('Invalid test-machine completion event')
    return totals, files, all(completed) if completed else None


def summarize(plan_path, evidence, analyze, test, smoke, api, build=0):
    verdict = 'BLOCKED'
    cases, counts = [], {'passed': 0, 'failed': 0, 'skipped': 0}
    reason = 'Missing or incomplete generated tests'
    gaps = []
    executed_failure = any(c not in (0, 125) for c in (build, analyze, test, smoke, api))
    try:
        plan = json.loads(plan_path.read_text())
        if isinstance(plan, dict) and isinstance(plan.get('unverified'), list) and all(isinstance(gap, str) for gap in plan['unverified']):
            gaps = plan['unverified']
        generated = validate_plan(plan)
    except (OSError, ValueError, KeyError, TypeError):
        generated = []
    if generated and test != 125:
        try:
            counts, files, complete = machine_results(evidence / 'tests.jsonl')
        except (OSError, ValueError, KeyError, TypeError):
            # The generated command ran, so malformed/missing machine output
            # is an executed failure, not a missing or skipped QA plan.
            verdict, reason = 'FAIL', 'Invalid or missing test-machine output'
        else:
            for t in generated:
                result = files.get(t['name'], {})
                screenshots = [s for s in t['screenshots'] if valid_png(evidence / s)]
                status = ('FAIL' if result.get('failed') else 'PASS' if result.get('passed') and not result.get('skipped') and len(screenshots) == len(t['screenshots']) else 'BLOCKED')
                cases.append({'scenario': t['scenario'], 'kind': t['kind'], 'status': status, 'screenshots': screenshots})
            if executed_failure or counts['failed'] or complete is False or any(c['status'] == 'FAIL' for c in cases):
                verdict, reason = 'FAIL', 'One or more executed checks failed'
            elif test == smoke == api == analyze == build == 0 and complete is True and not gaps and all(c['status'] == 'PASS' for c in cases):
                verdict, reason = 'PASS', 'Acceptance and regression checks passed using mocks'
            else:
                reason = 'Incomplete run, skipped checks, missing evidence or unverified acceptance criteria'
    elif executed_failure:
        verdict, reason = 'FAIL', 'An executed check failed'
    result = {'status': verdict, 'reason': reason, 'counts': counts, 'cases': cases,
              'unverified': gaps, 'checks': {'build_runner': build, 'analyze': analyze, 'generated': test, 'linux_smoke': smoke, 'media_lab': api}}
    (evidence / 'summary.json').write_text(json.dumps(result, indent=2) + '\n')
    return verdict


def valid_png(path):
    return path.is_file() and not path.is_symlink() and path.stat().st_size <= 10 * 1024 * 1024 and path.read_bytes().startswith(b'\x89PNG\r\n\x1a\n')


def linked_issue_numbers(metadata, repository):
    """Return only explicitly linked issues in the authorized repository."""
    seen = set()
    for issue in metadata.get('closingIssuesReferences') or []:
        repo = issue.get('repository') or {}
        # gh returns repository.owner.login and repository.name, not
        # necessarily the GraphQL repository.nameWithOwner field.
        owner = (repo.get('owner') or {}).get('login')
        name = repo.get('name')
        full_name = f'{owner}/{name}' if owner and name else repo.get('nameWithOwner')
        number = issue.get('number')
        if isinstance(full_name, str) and full_name.lower() == repository.lower() and type(number) is int and number > 0 and number not in seen:
            seen.add(number)
            yield number


def context(repo, base, head, metadata, out):
    def git(*args):
        return subprocess.check_output(['git', '-C', str(repo), *args]).decode('utf-8', errors='replace')
    diff = git('diff', '--no-ext-diff', f'{base}...{head}', '--')
    paths = git('diff', '--name-only', f'{base}...{head}').splitlines()
    candidates = ['AGENTS.md', 'pubspec.yaml', 'test/helpers/localized_app.dart', 'test/helpers/semantics_node_finder.dart']
    for name in paths:
        if name.startswith(('lib/', 'test/')) and name.endswith('.dart'):
            candidates.append(name)
            if name.startswith('lib/'):
                candidates.append('test/' + name[4:-5] + '_test.dart')
    metadata_text = metadata.read_text()
    gaps = []
    if len(metadata_text) > 15000: gaps.append('PR/linked issue context truncated')
    if len(diff) > 80000: gaps.append('PR diff truncated')
    sections = [Path(__file__).with_name('prompt.md').read_text(), 'PR AND ISSUES (data):\n' + metadata_text[:15000], 'DIFF (data):\n' + diff[:80000]]
    budget = 100000
    for name in dict.fromkeys(candidates):
        if not re.fullmatch(r'[A-Za-z0-9_./-]+', name) or '..' in name.split('/'):
            continue
        try:
            content = git('show', f'{head}:{name}')
        except subprocess.CalledProcessError:
            continue
        limit = min(18000, max(0, budget))
        if name in paths and len(content) > limit:
            gaps.append(f'Changed file context truncated: {name}')
        if limit:
            excerpt = content[:limit]
            sections.append(f'FILE {name} (data):\n' + excerpt)
            budget -= len(excerpt)
    if gaps: sections.append('CONTEXT GAPS (must remain unverified):\n' + '\n'.join(gaps))
    out.write_text('\n\n'.join(sections))
    out.with_suffix('.gaps.json').write_text(json.dumps(gaps))


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest='mode', required=True)
    sub.add_parser('schema')
    i = sub.add_parser('linked-issues'); i.add_argument('metadata', type=Path); i.add_argument('repository')
    v = sub.add_parser('validate'); v.add_argument('plan', type=Path)
    v = sub.add_parser('prepare'); v.add_argument('plan', type=Path); v.add_argument('work', type=Path)
    v = sub.add_parser('context'); v.add_argument('repo', type=Path); v.add_argument('base'); v.add_argument('head'); v.add_argument('metadata', type=Path); v.add_argument('out', type=Path)
    v = sub.add_parser('summarize'); v.add_argument('plan', type=Path); v.add_argument('evidence', type=Path)
    for name in ('analyze', 'test', 'smoke', 'api'):
        v.add_argument(name, type=int)
    v.add_argument('--build', type=int, default=0)
    a = p.parse_args()
    if a.mode == 'schema': print(json.dumps(SCHEMA))
    elif a.mode == 'linked-issues':
        for number in linked_issue_numbers(json.loads(a.metadata.read_text()), a.repository): print(number)
    elif a.mode == 'validate':
        # Diagnostics must never print provider output, invalid values, or file contents.
        try:
            plan = json.loads(a.plan.read_text())
        except (OSError, UnicodeError, ValueError):
            p.exit(1, 'QA plan rejected: unreadable or invalid JSON\n')
        try:
            validate_plan(plan)
        except ValueError as error:
            p.exit(1, f'QA plan rejected: {error}\n')
    elif a.mode == 'prepare': prepare(a.plan, a.work)
    elif a.mode == 'context': context(a.repo, a.base, a.head, a.metadata, a.out)
    elif a.mode == 'summarize': raise SystemExit(0 if summarize(a.plan, a.evidence, a.analyze, a.test, a.smoke, a.api, a.build) == 'PASS' else 1)


if __name__ == '__main__':
    main()
