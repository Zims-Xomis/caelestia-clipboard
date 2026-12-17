"""Exercise the installer in an isolated config directory."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class InstallerTests(unittest.TestCase):
    def test_install_and_upgrade_preserve_settings(self):
        repo = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            fake_bin = root / 'bin'
            fake_bin.mkdir()
            for name in ('qs', 'hyprctl', 'cliphist', 'wl-copy', 'wtype', 'flock'):
                cmd = fake_bin / name
                cmd.write_text('#!/bin/sh\nexit 0\n')
                cmd.chmod(0o700)
            config = root / 'config'
            env = dict(os.environ, XDG_CONFIG_HOME=str(config),
                       PATH=str(fake_bin)+os.pathsep+os.environ['PATH'])
            dest = config / 'quickshell' / 'clipboard'
            for _ in range(2):
                result = subprocess.run(['sh', str(repo/'install.sh')], env=env,
                                        capture_output=True, text=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)
                for name in ('shell.qml','clipboard_helper.py','launch.sh','ClipboardUtils.js','ClipboardScrollBar.qml'):
                    self.assertEqual((dest/name).read_bytes(), (repo/name).read_bytes())
                if (dest/'settings.json').read_text() == (repo/'settings.example.json').read_text():
                    (dest/'settings.json').write_text('{"language":"en"}\n')
            self.assertEqual((dest/'settings.json').read_text(), '{"language":"en"}\n')
            backups = list(dest.parent.glob('clipboard.backup.*'))
            self.assertEqual(len(backups), 1)
            self.assertEqual((backups[0]/'settings.json').read_text(), '{"language":"en"}\n')


if __name__ == '__main__':
    unittest.main()
