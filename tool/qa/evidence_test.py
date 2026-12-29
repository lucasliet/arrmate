"""Regression checks for evidence publication and repository restrictions."""
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from PIL import Image, ImageDraw, ImageFont, PngImagePlugin
import yaml
import evidence
import publish
import qa


class EvidenceSafetyTests(unittest.TestCase):
    def test_secret_patterns_are_redacted_idempotently(self):
        fixture = 'ghp_' + 'A' * 25
        raw = f'api_key={fixture}\nAuthorization: Bearer abcdefghijk\npassword=mock-secret-123\nhttps://name:pass@example.com\nAWS_SECRET_ACCESS_KEY=synthetic-value-xyz\n'
        clean = evidence.redact(raw)
        for value in (fixture, 'abcdefghijk', 'mock-secret-123', 'name:pass', 'synthetic-value-xyz'):
            self.assertNotIn(value, clean)
        self.assertEqual(clean, evidence.redact(clean))

    def test_escaped_json_and_ocr_style_key_labels(self):
        payload = json.dumps({'message': json.dumps({'apiKey': 'fixture-only-value'})})
        redacted = evidence.redact(payload)
        self.assertNotIn('fixture-only-value', redacted)
        self.assertEqual(json.loads(json.loads(redacted)['message'])['apiKey'], '[REDACTED]')
        self.assertEqual(evidence.redact('API Key: fixture-only-value'), 'API Key: [REDACTED]')
        self.assertEqual(evidence.redact('Basic information'), 'Basic information')
        self.assertEqual(evidence.redact(redacted), redacted)

    @unittest.skipUnless(shutil.which('tesseract'), 'Tesseract unavailable')
    def test_real_ocr_accepts_safe_image_and_withholds_key_label(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            font = ImageFont.load_default(size=48)
            for name, label in [('safe', 'Basic information'),
                                ('unsafe', 'API Key: fixture-secret-12345')]:
                image = Image.new('RGB', (1000, 200), 'white')
                ImageDraw.Draw(image).text((30, 60), label, font=font, fill='black')
                image.save(d/f'{name}.png')
            self.assertTrue(evidence.clean_png_chunks(evidence.canonical_image(d/'safe.png')))
            with self.assertRaises(ValueError):
                evidence.canonical_image(d/'unsafe.png')

    def test_metadata_removed_pixels_preserved_and_duplicate_eliminated(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); raw = root / 'raw'; raw.mkdir()
            image = Image.new('RGBA', (64, 64), (5, 9, 20, 255))
            for name, marker in [('one.png', 'private note'), ('two.png', 'other note')]:
                meta = PngImagePlugin.PngInfo(); meta.add_text('note', marker)
                image.save(raw / name, pnginfo=meta)
            (raw / 'summary.json').write_text(json.dumps({'status':'PASS','cases':[{'scenario':'demo','screenshots':['one.png','two.png'],'status':'PASS'}]}))
            (raw / 'app.log').write_text('password=mock-secret-123')
            output = root / 'clean'
            with patch('evidence.subprocess.run', return_value=subprocess.CompletedProcess([],0,b'',b'')):
                evidence.sanitize(raw, output)
            self.assertEqual([p.name for p in output.glob('*.png')], ['one.png'])
            png = (output / 'one.png').read_bytes()
            self.assertTrue(evidence.clean_png_chunks(png)); self.assertNotIn(b'private note', png)
            with Image.open(output / 'one.png') as actual: self.assertEqual(actual.tobytes(), image.tobytes())
            result = json.loads((output/'summary.json').read_text())
            self.assertEqual(result['cases'][0]['screenshots'], ['one.png'])
            self.assertEqual(result['unique_screenshots'], 1)
            self.assertNotIn('mock-secret-123', (output/'app.log').read_text())
            publish.validate(output)

    def test_ocr_secret_or_invalid_png_withheld(self):
        with tempfile.TemporaryDirectory() as tmp:
            raw = Path(tmp) / 'raw'; raw.mkdir()
            Image.new('RGBA', (64,64)).save(raw / 'screen.png')
            (raw / 'invalid.png').write_bytes(b'not a PNG')
            (raw / 'summary.json').write_text(json.dumps({'status':'PASS','cases':[{'scenario':'demo','screenshots':['screen.png'],'status':'PASS'}]}))
            output = Path(tmp) / 'safe'
            with patch('evidence.subprocess.run', return_value=subprocess.CompletedProcess([],0,b'password=example-secret',b'')):
                evidence.sanitize(raw, output)
            result = json.loads((output/'summary.json').read_text())
            self.assertEqual(result['status'], 'BLOCKED'); self.assertEqual(result['withheld_screenshots'], 2)
            self.assertEqual(list(output.glob('*.png')), [])
            self.assertEqual(result['cases'][0]['status'], 'BLOCKED')

    def test_publisher_rejects_raw_metadata_and_secret_text(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); (root/'summary.json').write_text('{}')
            meta=PngImagePlugin.PngInfo(); meta.add_text('note','secret metadata')
            Image.new('RGBA',(8,8)).save(root/'raw.png',pnginfo=meta)
            with self.assertRaises(ValueError): publish.validate(root)
            (root/'raw.png').unlink(); (root/'raw.log').write_text('password=mock-secret-123')
            with self.assertRaises(ValueError): publish.validate(root)

    def test_publisher_never_equates_mock_pass_with_approval(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); (d/'summary.json').write_text(json.dumps({'status':'PASS','cases':[], 'checks':{}}))
            report, result = publish.report(d,'a'*40,'https://github.com/example/project/tree/abc',True)
            self.assertEqual(result,'PASS'); self.assertIn('## QA: bloquear', report)
            self.assertIn('Android: BLOCKED', report); self.assertIn('macOS: BLOCKED', report)
            self.assertIn('Validação visual: BLOCKED', report)
            self.assertIn('<details><summary>Evidências (0 prints)</summary>', report)

    def test_build_runner_failure_is_fail_not_blocked(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); p=d/'plan.json'; p.write_text('{"tests":[],"unverified":["missing"]}')
            self.assertEqual(qa.summarize(p,d,125,125,125,125,2),'FAIL')
            self.assertEqual(json.loads((d/'summary.json').read_text())['checks']['build_runner'],2)


class WorkflowGateTests(unittest.TestCase):
    def test_every_privileged_job_checks_same_repo(self):
        workflow = Path(__file__).resolve().parents[2] / '.github/workflows/qa.yml'
        definition = yaml.load(workflow.read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(set(definition['on']), {'pull_request'})
        self.assertEqual(definition['on']['pull_request']['branches'], ['main'])
        self.assertEqual(set(definition['on']['pull_request']['types']),
                         {'opened', 'synchronize', 'reopened', 'ready_for_review'})
        self.assertEqual(definition['permissions'], {})
        jobs = definition['jobs']
        condition='github.event.pull_request.head.repo.full_name == github.repository'
        self.assertEqual(set(jobs), {'plan','execute','publish'})
        for name in jobs:
            self.assertIn(condition, jobs[name]['if'])
            checkout = jobs[name]['steps'][0]
            self.assertTrue(checkout['uses'].startswith('actions/checkout@'))
            self.assertEqual(checkout['with']['ref'], '${{ env.BASE_SHA }}')
            self.assertEqual(checkout['with']['persist-credentials'], 'false')
        self.assertEqual(jobs['publish']['timeout-minutes'],'10')

    def test_context_truncation_is_explicit(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); metadata=root/'metadata.json'; metadata.write_text('x'*16000)
            out=root/'prompt.txt'
            def git(args):
                if 'diff' in args and '--name-only' in args: return b'lib/example.dart\n'
                if 'diff' in args: return b'x'*81000
                return b'a'*19000
            with patch('qa.subprocess.check_output', side_effect=git):
                qa.context(root,'base','head',metadata,out)
            gaps=json.loads(out.with_suffix('.gaps.json').read_text())
            self.assertIn('PR diff truncated',gaps); self.assertIn('PR/linked issue context truncated',gaps)
            self.assertIn('Changed file context truncated: lib/example.dart',gaps)


if __name__ == '__main__': unittest.main()
