#!/usr/bin/env python3
"""Validate evidence as data, construct a PR report without executing artifacts."""
import argparse
import json
import hashlib
import re
from pathlib import Path
from html import escape
from evidence import clean_png_chunks, redact

SAFE = re.compile(r'[A-Za-z0-9_.-]+\Z')
SUFFIXES = {'.png', '.log', '.json', '.jsonl', '.txt'}
MAX_BYTES = 20 * 1024 * 1024


def validate(path, allow_missing_summary=False):
    if not path.is_dir() or path.is_symlink():
        raise ValueError('Missing evidence directory')
    total = 0
    images = set()
    for f in path.iterdir():
        if f.is_symlink() or not f.is_file() or not SAFE.fullmatch(f.name) or f.suffix not in SUFFIXES or f.name.startswith('.') or redact(f.name) != f.name or f.stat().st_size > MAX_BYTES:
            raise ValueError('Unsafe evidence file')
        total += f.stat().st_size
        if not allow_missing_summary:
            if f.suffix == '.png':
                png = f.read_bytes()
                digest = hashlib.sha256(png).hexdigest()
                if not clean_png_chunks(png) or digest in images:
                    raise ValueError('Noncanonical or duplicate screenshot')
                images.add(digest)
            else:
                value = f.read_text(encoding='utf-8', errors='strict')
                if redact(value) != value:
                    raise ValueError('Unsanitized evidence text')
    if total > 80 * 1024 * 1024:
        raise ValueError('Evidence exceeds size limit')
    if not allow_missing_summary and not (path / 'summary.json').is_file():
        raise ValueError('Missing summary')


def text(value):
    # Escape user/model strings; no mentions, HTML, links or table injection.
    safe = re.sub(r'(?i)\b(https?|ftp)://', r'\1[:]//', str(value)[:240])
    return escape(safe).replace('@', '&#64;').replace('|', '&#124;').replace('\n', ' ').replace('\r', ' ').replace('[', '&#91;').replace(']', '&#93;').replace('`', '&#96;')


def report(path, sha, link, execute_ok, prefix=""):
    validate(path)
    data = json.loads((path / 'summary.json').read_text())
    status = data.get('status', 'BLOCKED')
    if status not in {'PASS', 'FAIL', 'BLOCKED'} or (status == 'PASS' and not execute_ok): status = 'BLOCKED'
    # A green mocked check is not approval of the full product or a security gate.
    verdict = 'pedir mudança' if status == 'FAIL' else 'bloquear'
    lines = [f'<!-- arrmate-qa:{sha} -->', f'## QA: {verdict}', '', f'Commit: `{sha}`', '',
             f'**Check automatizado (mocks): {status}.** QA parcial; não equivale a aprovação integral.',
             'Android: BLOCKED (sem dispositivo). macOS: BLOCKED (sem host). iOS/Windows: não executados.',
             '', '| Cenário | Tipo | Resultado |', '|---|---|---|']
    for case in data.get('cases', [])[:12]:
        lines.append(f"| {text(case.get('scenario'))} | {text(case.get('kind'))} | {text(case.get('status'))} |")
    counts = data.get('counts', {})
    lines += ['', f"Testes gerados: {text(counts.get('passed', 0))} aprovados, {text(counts.get('failed', 0))} falharam, {text(counts.get('skipped', 0))} pulados.", '']
    for name, label in [('build_runner', 'Geração de código'), ('analyze', 'Analyzer'), ('generated', 'Aceitação/regressão'), ('linux_smoke', 'Linux Agent API smoke'), ('media_lab', 'Media Lab HTTP')]:
        code = data.get('checks', {}).get(name, 125)
        lines.append(f'- {label}: {"PASS" if code == 0 else "BLOCKED" if code == 125 else "FAIL"}')
    gaps = data.get('unverified', [])
    if gaps:
        lines += ['', 'Critérios não verificados:'] + [f'- {text(gap)}' for gap in gaps[:30]]
    lines += ['', f'[Logs e evidências]({link})', f'Motivo: {text(data.get("reason", ""))}' if data.get('reason') else '']
    images = sorted(path.glob('*.png'))
    if not images:
        lines += ['', 'Validação visual: BLOCKED (nenhum print válido).']
    if data.get('withheld_screenshots'):
        lines += ['', f'Prints retidos pela validação de segurança: {text(data["withheld_screenshots"])}.']
    lines += ['', f'<details><summary>Evidências ({len(images)} prints)</summary>', '']
    for image in images:
        lines += ['', f'![{image.stem}]({link.replace("/tree/", "/blob/")}/{prefix}{image.name}?raw=true)']
    lines += ['', '</details>']
    return '\n'.join(lines) + '\n', status


if __name__ == '__main__':
    p = argparse.ArgumentParser(); sub = p.add_subparsers(dest='mode', required=True)
    v = sub.add_parser('validate'); v.add_argument('path', type=Path); v.add_argument('--allow-missing-summary', action='store_true')
    v = sub.add_parser('report'); v.add_argument('path', type=Path); v.add_argument('sha'); v.add_argument('link'); v.add_argument('execute_ok', choices=['success', 'failure', 'skipped', 'cancelled']); v.add_argument('output', type=Path); v.add_argument('--prefix', default='')
    a = p.parse_args()
    if a.mode == 'validate': validate(a.path, a.allow_missing_summary)
    else:
        message, status = report(a.path, a.sha, a.link, a.execute_ok == 'success', a.prefix)
        a.output.write_text(message)
        print(status)
