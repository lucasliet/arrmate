"""Make synthetic QA artifacts safe to publish. Never log matched values."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import re
import struct
import subprocess
import zlib
from pathlib import Path

PNG_MAGIC = b'\x89PNG\r\n\x1a\n'
# Defense in depth only: no real secrets should enter the test environment.
TOKEN_PATTERNS = (
    re.compile(r'\b(?:gh[pousr]_[A-Za-z0-9]{12,}|github_pat_[A-Za-z0-9_]{12,}|sk-(?:ant-)?[A-Za-z0-9_-]{12,}|AKIA[A-Z0-9]{16})\b'),
    re.compile(r'\beyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\b'),
    re.compile(r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----'),
    re.compile(r'(?i)(\b(?:bearer|basic(?!\s+information\b))\s+)(?!\[REDACTED\])([A-Za-z0-9_+/=.\-]{8,})'),
    re.compile(r'(?i)(\b(?:[A-Za-z0-9_.-]*?(?:api[ _-]?key|access[_-]?key|authorization|token|password|passwd|secret|cookie|session[_-]?id)[A-Za-z0-9_.-]*)(?:\\?["\'])?\s*[:=]\s*(?:\\?["\'])?)(?!\[REDACTED\])((?:[^\s"\',;<>}\\\]]|\\(?!["\'])){4,})'),
    re.compile(r'(?i)(https?://)([^\s/@:]+:[^\s/@]+)@'),
)
ANSI = re.compile(r'\x1b\[[0-?]*[ -/]*[@-~]')


def redact(value: str) -> str:
    value = ANSI.sub('', value)
    for pattern in TOKEN_PATTERNS:
        if pattern.groups == 0:
            value = pattern.sub('[REDACTED]', value)
        else:
            value = pattern.sub(lambda m: m.group(1) + '[REDACTED]' + ('@' if m.group(0).endswith('@') else ''), value)
    return value


def clean_png_chunks(data: bytes) -> bool:
    """Check canonical PNG structure without decoding pixels in the write job."""
    if not data.startswith(PNG_MAGIC):
        return False
    pos, seen_header, seen_data = len(PNG_MAGIC), False, False
    while pos + 12 <= len(data):
        size = int.from_bytes(data[pos:pos+4], 'big')
        kind = data[pos+4:pos+8]
        end = pos + 12 + size
        if end > len(data) or kind not in (b'IHDR', b'IDAT', b'IEND'):
            return False
        payload = data[pos+8:pos+8+size]
        if zlib.crc32(kind + payload) != int.from_bytes(data[end-4:end], 'big'):
            return False
        if kind == b'IHDR':
            if seen_header or pos != 8 or size != 13:
                return False
            width, height = struct.unpack('>II', payload[:8])
            if not 0 < width * height <= 16_000_000 or payload[8:10] != b'\x08\x06':
                return False
            seen_header = True
        elif kind == b'IDAT':
            if not seen_header:
                return False
            seen_data = True
        elif kind == b'IEND':
            return seen_header and seen_data and size == 0 and end == len(data)
        pos = end
    return False


def canonical_image(path: Path) -> bytes:
    # Decode/reencode only in the secret-free evidence job. Discard metadata,
    # animation and trailing data, preserving the actual rendered RGBA pixels.
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = 16_000_000
    with Image.open(path, formats=['PNG']) as image:
        if image.width * image.height > Image.MAX_IMAGE_PIXELS or getattr(image, 'n_frames', 1) != 1:
            raise ValueError('Unexpected image dimensions or animation')
        image.load()
        pixels = image.convert('RGBA')
        clean = Image.frombytes('RGBA', pixels.size, pixels.tobytes())
        output = io.BytesIO()
        clean.save(output, format='PNG', optimize=False)
        data = output.getvalue()
    if not clean_png_chunks(data):
        raise ValueError('Unexpected PNG encoding')
    # OCR catches readable credential-like strings. It is not a proof that
    # arbitrary secrets are absent; all screenshots must use synthetic data.
    ocr = subprocess.run(['tesseract', 'stdin', 'stdout', '--psm', '11'], input=data,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=30)
    visible = ocr.stdout.decode('utf-8', 'replace')
    if redact(visible) != visible:
        raise ValueError('Potential secret visible in screenshot')
    return data


def sanitize(source: Path, target: Path):
    from publish import validate
    validate(source, allow_missing_summary=True)
    target.mkdir(parents=True, exist_ok=False)
    summary_path = source / 'summary.json'
    data = json.loads(summary_path.read_text()) if summary_path.is_file() else {'status':'BLOCKED', 'counts':{}, 'cases':[], 'checks':{}}
    seen, aliases, withheld = {}, {}, []
    for path in sorted(source.iterdir()):
        if path.name == 'summary.json':
            continue
        if path.suffix == '.png':
            try:
                png = canonical_image(path)
                digest = hashlib.sha256(png).hexdigest()
                if digest in seen:
                    aliases[path.name] = seen[digest]
                else:
                    seen[digest] = path.name
                    aliases[path.name] = path.name
                    (target / path.name).write_bytes(png)
            except (OSError, ValueError, subprocess.SubprocessError):
                withheld.append(path.name)
        else:
            content = path.read_text(encoding='utf-8', errors='replace')
            (target / path.name).write_text(redact(content), encoding='utf-8')
    for case in data.get('cases', []):
        names = case.get('screenshots', [])
        case['screenshots'] = list(dict.fromkeys(aliases[s] for s in names if s in aliases))
        if any(s not in aliases for s in names) and case.get('status') == 'PASS':
            case['status'] = 'BLOCKED'
    data['withheld_screenshots'] = len(withheld)
    data['unique_screenshots'] = len(seen)
    if withheld and data.get('status') == 'PASS':
        data['status'] = 'BLOCKED'
        data['reason'] = 'Screenshot safety validation incomplete'
    # Recursively sanitize string values, preserving JSON structure.
    def scrub(value):
        if isinstance(value, str): return redact(value)
        if isinstance(value, list): return [scrub(v) for v in value]
        if isinstance(value, dict): return {k: scrub(v) for k, v in value.items()}
        return value
    (target / 'summary.json').write_text(json.dumps(scrub(data), indent=2) + '\n')
    validate(target)


if __name__ == '__main__':
    p = argparse.ArgumentParser(); p.add_argument('source', type=Path); p.add_argument('target', type=Path)
    args = p.parse_args(); sanitize(args.source, args.target)
