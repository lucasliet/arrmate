#!/usr/bin/env python3
"""Validate evidence as data, construct a PR report without executing artifacts."""
import argparse
import json
import re
from pathlib import Path
from html import escape

SAFE = re.compile(r'[A-Za-z0-9_.-]+\Z')
SUFFIXES = {'.png', '.log', '.json', '.jsonl', '.txt'}
MAX_BYTES = 20 * 1024 * 1024


def validate(path, allow_missing_summary=False):
    if not path.is_dir() or path.is_symlink():
        raise ValueError('Missing evidence directory')
    total = 0
    for f in path.iterdir():
        if f.is_symlink() or not f.is_file() or not SAFE.fullmatch(f.name) or f.suffix not in SUFFIXES or f.name.startswith('.') or f.stat().st_size > MAX_BYTES:
            raise ValueError('Unsafe evidence file')
        total += f.stat().st_size
    if total > 80 * 1024 * 1024:
        raise ValueError('Evidence exceeds size limit')
    if not allow_missing_summary and not (path / 'summary.json').is_file():
        raise ValueError('Missing summary')


def text(value):
    # Escape user/model strings; no mentions, HTML, links or table injection.
    return escape(str(value)[:240]).replace('@', '&#64;').replace('|', '&#124;').replace('\n', ' ').replace('\r', ' ').replace('[', '&#91;').replace(']', '&#93;').replace('`', '&#96;')


def report(path, sha, link, execute_ok):
    validate(path)
    data = json.loads((path / 'summary.json').read_text())
    status = data.get('status', 'BLOCKED')
    if status not in {'PASS', 'FAIL', 'BLOCKED'} or (status == 'PASS' and not execute_ok): status = 'BLOCKED'
    lines = [f'<!-- arrmate-qa:{sha} -->', f'## QA: {status}', '', f'Commit: `{sha}`', '', 'Ambiente: Linux headless e testes Flutter com mocks locais, sem serviços reais. Não valida Android/iOS/macOS físicos.', '', '| Cenário | Tipo | Resultado |', '|---|---|---|']
    for case in data.get('cases', [])[:12]:
        lines.append(f"| {text(case.get('scenario'))} | {text(case.get('kind'))} | {text(case.get('status'))} |")
    counts = data.get('counts', {})
    lines += ['', f"Testes gerados: {text(counts.get('passed', 0))} aprovados, {text(counts.get('failed', 0))} falharam, {text(counts.get('skipped', 0))} pulados.", '']
    for name, label in [('analyze', 'Analyzer'), ('generated', 'Aceitação/regressão'), ('linux_smoke', 'Linux Agent API smoke'), ('media_lab', 'Media Lab HTTP')]:
        code = data.get('checks', {}).get(name, 125)
        lines.append(f'- {label}: {"PASS" if code == 0 else "BLOCKED" if code == 125 else "FAIL"}')
    lines += ['', f'[Logs e evidências]({link})']
    for image in sorted(path.glob('*.png')):
        if image.read_bytes().startswith(b'\x89PNG\r\n\x1a\n'):
            lines += ['', f'![{image.stem}]({link.replace("/tree/", "/blob/")}/{image.name}?raw=true)']
    return '\n'.join(lines) + '\n', status


if __name__ == '__main__':
    p = argparse.ArgumentParser(); sub = p.add_subparsers(dest='mode', required=True)
    v = sub.add_parser('validate'); v.add_argument('path', type=Path); v.add_argument('--allow-missing-summary', action='store_true')
    v = sub.add_parser('report'); v.add_argument('path', type=Path); v.add_argument('sha'); v.add_argument('link'); v.add_argument('execute_ok', choices=['success', 'failure', 'skipped', 'cancelled']); v.add_argument('output', type=Path)
    a = p.parse_args()
    if a.mode == 'validate': validate(a.path, a.allow_missing_summary)
    else:
        message, status = report(a.path, a.sha, a.link, a.execute_ok == 'success')
        a.output.write_text(message)
        print(status)
