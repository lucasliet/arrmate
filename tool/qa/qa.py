#!/usr/bin/env python3
"""Trusted helpers for acceptance QA planning, execution and report validation."""
from __future__ import annotations

import argparse
import json
import re
import subprocess
from pathlib import Path

NAME = re.compile(r'[A-Za-z0-9_]+_test\.dart\Z')
PNG = re.compile(r'[A-Za-z0-9_-]+\.png\Z')
SCHEMA = {
    'type': 'object', 'additionalProperties': False,
    'properties': {
        'tests': {'type': 'array', 'minItems': 1, 'maxItems': 12, 'items': {
            'type': 'object', 'additionalProperties': False,
            'properties': {'name': {'type': 'string'}, 'source': {'type': 'string'},
                           'scenario': {'type': 'string'},
                           'kind': {'enum': ['acceptance', 'regression']},
                           'screenshots': {'type': 'array', 'items': {'type': 'string'}}},
            'required': ['name', 'source', 'scenario', 'kind', 'screenshots']}},
        'unverified': {'type': 'array', 'items': {'type': 'string'}}},
    'required': ['tests', 'unverified']}


def validate_plan(plan):
    if not isinstance(plan, dict) or set(plan) != {'tests', 'unverified'}:
        raise ValueError('Invalid plan')
    tests, gaps = plan['tests'], plan['unverified']
    if not isinstance(gaps, list) or any(not isinstance(x, str) for x in gaps):
        raise ValueError('Invalid unverified criteria')
    if not isinstance(tests, list) or not 1 <= len(tests) <= 12:
        raise ValueError('Expected 1–12 generated test files')
    names, images, kinds = set(), set(), set()
    for t in tests:
        if not isinstance(t, dict) or set(t) != {'name', 'source', 'scenario', 'kind', 'screenshots'}:
            raise ValueError('Invalid test descriptor')
        name, source, scenario, kind, screenshots = (t[k] for k in ('name', 'source', 'scenario', 'kind', 'screenshots'))
        if not isinstance(name, str) or not NAME.fullmatch(name) or name in names:
            raise ValueError('Unsafe or duplicate test file name')
        if not isinstance(source, str) or not 1 <= len(source.encode()) <= 30000:
            raise ValueError('Invalid source size')
        if not isinstance(scenario, str) or not 1 <= len(scenario) <= 240 or not isinstance(kind, str) or kind not in {'acceptance', 'regression'}:
            raise ValueError('Invalid scenario')
        if not isinstance(screenshots, list) or any(not isinstance(s, str) or not PNG.fullmatch(s) or s in images for s in screenshots) or len(set(screenshots)) != len(screenshots):
            raise ValueError('Unsafe or duplicate screenshot name')
        names.add(name)
        images.update(screenshots)
        kinds.add(kind)
    if kinds != {'acceptance', 'regression'}:
        raise ValueError('Both acceptance and regression tests required')
    return tests


def prepare(plan_path, work):
    plan = json.loads(plan_path.read_text())
    tests = validate_plan(plan)
    target = work / 'test' / 'qa_generated'
    if target.parent.is_symlink() or target.exists() or target.is_symlink():
        raise ValueError('Unsafe generated-test destination')
    target.mkdir()
    for t in tests:
        (target / t['name']).write_text(t['source'])


def machine_results(path):
    events = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    tests = {e['test']['id']: e['test'] for e in events if e.get('type') == 'testStart'}
    suites = {e['suite']['id']: e['suite']['path'] for e in events if e.get('type') == 'suite'}
    totals = {'passed': 0, 'failed': 0, 'skipped': 0}
    files = {}
    for e in events:
        if e.get('type') != 'testDone' or e.get('hidden'):
            continue
        t = tests.get(e['testID'], {})
        path = Path(suites.get(t.get('suiteID'), 'unknown')).name
        key = 'skipped' if e.get('skipped') else 'passed' if e.get('result') == 'success' else 'failed'
        totals[key] += 1
        files.setdefault(path, {'passed': 0, 'failed': 0, 'skipped': 0})[key] += 1
    return totals, files, any(e.get('type') == 'done' and e.get('success') is True for e in events)


def summarize(plan_path, evidence, analyze, test, smoke, api, build=0):
    verdict = 'BLOCKED'
    cases, counts = [], {'passed': 0, 'failed': 0, 'skipped': 0}
    reason = 'Missing or incomplete generated tests'
    gaps = []
    try:
        plan = json.loads(plan_path.read_text())
        gaps = plan.get('unverified', [])
        generated = validate_plan(plan)
        counts, files, complete = machine_results(evidence / 'tests.jsonl')
        for t in generated:
            result = files.get(t['name'], {})
            screenshots = [s for s in t['screenshots'] if valid_png(evidence / s)]
            status = ('FAIL' if result.get('failed') else 'PASS' if result.get('passed') and not result.get('skipped') and len(screenshots) == len(t['screenshots']) else 'BLOCKED')
            cases.append({'scenario': t['scenario'], 'kind': t['kind'], 'status': status, 'screenshots': screenshots})
        if counts['failed'] or any(c not in (0, 125) for c in (build, analyze, smoke, api)) or any(c['status'] == 'FAIL' for c in cases):
            verdict, reason = 'FAIL', 'One or more executed checks failed'
        elif test == smoke == api == analyze == build == 0 and complete and not plan['unverified'] and all(c['status'] == 'PASS' for c in cases):
            verdict, reason = 'PASS', 'Acceptance and regression checks passed using mocks'
        else:
            reason = 'Incomplete run, skipped checks, missing evidence or unverified acceptance criteria'
    except (OSError, ValueError, KeyError, TypeError):
        if any(c not in (0, 125) for c in (build, analyze, smoke, api)):
            verdict, reason = 'FAIL', 'An executed baseline check failed'
    result = {'status': verdict, 'reason': reason, 'counts': counts, 'cases': cases,
              'unverified': gaps, 'checks': {'build_runner': build, 'analyze': analyze, 'generated': test, 'linux_smoke': smoke, 'media_lab': api}}
    (evidence / 'summary.json').write_text(json.dumps(result, indent=2) + '\n')
    return verdict


def valid_png(path):
    return path.is_file() and not path.is_symlink() and path.stat().st_size <= 10 * 1024 * 1024 and path.read_bytes().startswith(b'\x89PNG\r\n\x1a\n')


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
    v = sub.add_parser('validate'); v.add_argument('plan', type=Path)
    v = sub.add_parser('prepare'); v.add_argument('plan', type=Path); v.add_argument('work', type=Path)
    v = sub.add_parser('context'); v.add_argument('repo', type=Path); v.add_argument('base'); v.add_argument('head'); v.add_argument('metadata', type=Path); v.add_argument('out', type=Path)
    v = sub.add_parser('summarize'); v.add_argument('plan', type=Path); v.add_argument('evidence', type=Path)
    for name in ('analyze', 'test', 'smoke', 'api'):
        v.add_argument(name, type=int)
    v.add_argument('--build', type=int, default=0)
    a = p.parse_args()
    if a.mode == 'schema': print(json.dumps(SCHEMA))
    elif a.mode == 'validate': validate_plan(json.loads(a.plan.read_text()))
    elif a.mode == 'prepare': prepare(a.plan, a.work)
    elif a.mode == 'context': context(a.repo, a.base, a.head, a.metadata, a.out)
    elif a.mode == 'summarize': raise SystemExit(0 if summarize(a.plan, a.evidence, a.analyze, a.test, a.smoke, a.api, a.build) == 'PASS' else 1)


if __name__ == '__main__':
    main()
