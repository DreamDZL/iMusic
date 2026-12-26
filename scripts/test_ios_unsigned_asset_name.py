"""Check unsigned IPA packaging and asset naming through publication."""
import os
import struct
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

import yaml


class UnsignedAssetNameTests(unittest.TestCase):
    def test_esign_compatible_local_headers(self):
        workflow = Path(__file__).resolve().parents[1] / '.github/workflows/ios-release.yml'
        steps = yaml.safe_load(workflow.read_text(encoding='utf-8'))['jobs']['build']['steps']
        package = next(s for s in steps if s['name'] == 'Package unsigned IPA')
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / 'build/Build/Products/Release-iphoneos/iMusic.app'
            app.mkdir(parents=True)
            (app / 'iMusic').write_bytes(b'executable')
            (app / 'iMusic').chmod(0o755)
            subprocess.run(['bash', '-eo', 'pipefail', '-c', package['run']], cwd=tmp,
                           env={**os.environ, 'RELEASE_VERSION': '1.2'}, check=True)
            ipa = Path(tmp) / 'dist/imusic_ios_1.2.ipa'
            with ipa.open('rb') as raw, zipfile.ZipFile(raw) as archive:
                entry = archive.getinfo('Payload/iMusic.app/iMusic')
                self.assertTrue((entry.external_attr >> 16) & 0o111)
                self.assertFalse(entry.flag_bits & 0x08)
                raw.seek(entry.header_offset + 14)
                self.assertEqual(struct.unpack('<III', raw.read(12)),
                                 (entry.CRC, entry.compress_size, entry.file_size))

    def test_all_asset_steps_use_the_resolved_version(self):
        root = Path(__file__).resolve().parents[1]
        path = root / '.github/workflows/ios-release.yml'
        text = path.read_text(encoding='utf-8')
        steps = {s['name']: s for s in yaml.safe_load(text)['jobs']['build']['steps']}
        for name in ('Package unsigned IPA', 'Inspect IPA contents'):
            self.assertIn('imusic_ios_${RELEASE_VERSION}.ipa', steps[name]['run'])
            self.assertEqual(steps[name]['env']['RELEASE_VERSION'], '${{ steps.version.outputs.marketing_version }}')
        self.assertTrue(steps['Upload IPA']['with']['path'].endswith('imusic_ios_${{ steps.version.outputs.marketing_version }}.ipa'))
        self.assertEqual(steps['Attach IPA to GitHub release']['with']['files'], steps['Upload IPA']['with']['path'])
        self.assertNotIn('iMusic-unsigned.ipa', text)
        self.assertIn('python3 ../../../scripts/verify_ios_ipa.py', steps['Inspect IPA contents']['run'])
        self.assertIn('--expected-version "$RELEASE_VERSION"', steps['Inspect IPA contents']['run'])
        self.assertIn('--expected-bundle-id com.jiajia2222.imusic.ios', steps['Inspect IPA contents']['run'])
        config = (root / 'platforms/ios/ios/Config/Shared.xcconfig').read_text(encoding='utf-8')
        self.assertRegex(config, r'(?m)^MARKETING_VERSION = [0-9]+(?:\.[0-9]+){1,2}$')


if __name__ == '__main__':
    unittest.main()
