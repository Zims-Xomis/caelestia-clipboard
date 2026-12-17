"""Backend regression tests; no Wayland session or clipboard required."""
import base64
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

from PIL import Image

import clipboard_helper as helper


class BackendTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        state = patch.object(helper, 'STATE', self.root / 'state')
        state.start()
        self.addCleanup(state.stop)

    def test_history_parsing(self):
        with patch.object(helper, 'run', return_value=b'12\tHello\n13\t[[ binary data 192x120 png ]]\ninvalid\tignored\n'):
            rows = helper.history()
        self.assertEqual([r['uid'] for r in rows], ['12', '13'])
        self.assertFalse(rows[0]['image'])
        self.assertEqual(rows[1]['mime'], 'png')

    def test_expanded_preview_preserves_pin_identity(self):
        short = 'a' * 100 + '…'
        long = 'a' * 100 + ' additional text'
        with contextlib.closing(helper.db()) as conn:
            conn.execute('INSERT INTO pins VALUES (?,?,?,?,?,?)',
                         ('p-test','1',short,'',long.encode(),1))
            conn.commit()
        regular = [helper.row('1',short), helper.row('2',short), helper.row('3','short')]
        expanded = [helper.row('1',long), helper.row('2',long), helper.row('3','unrelated')]
        with patch.object(helper, 'history', side_effect=[regular,expanded]):
            entries = helper.list_entries()
        self.assertEqual([r['uid'] for r in entries], ['p-test','2','3'])
        self.assertEqual(entries[0]['preview'], short)
        self.assertEqual(entries[0]['displayPreview'], long)
        self.assertEqual(entries[1]['preview'], short)
        self.assertEqual(entries[1]['displayPreview'], long)
        self.assertEqual(entries[2]['displayPreview'], 'short')

    def test_long_preview_fallback_and_limit(self):
        row = helper.row('2','short…')
        with patch.object(helper, 'history', side_effect=[[row],subprocess.CalledProcessError(1,'cliphist')]):
            self.assertEqual(helper.list_entries()[0]['displayPreview'], 'short…')
        self.assertEqual(helper.text_display_preview(b'one\n  two'), 'one two')
        value = helper.text_display_preview(b'a'*10000)
        self.assertEqual(len(value), helper.DISPLAY_PREVIEW_CHARS+1)
        self.assertTrue(value.endswith('…'))

    def test_short_history_needs_only_one_list(self):
        rows = [helper.row('1','hello'), helper.row('2','[[ binary data 192x120 png ]]')]
        with patch.object(helper, 'history', return_value=rows) as history:
            self.assertEqual(helper.list_entries(), rows)
        history.assert_called_once()

    def test_single_word_search_skips_complete_preview(self):
        rows = [helper.row(str(i), 'ordinary short text') for i in range(750)]
        with patch.object(helper, 'raw') as raw:
            result = helper.search_matches('absent', rows, time.monotonic()+2)
        raw.assert_not_called()
        self.assertEqual(result, {'ids': [], 'complete': True})

    def test_phrase_search_still_checks_original_whitespace(self):
        rows = [helper.row('1', 'hello world')]
        with patch.object(helper, 'raw', return_value=b'hello  world') as raw:
            result = helper.search_matches('hello  world', rows, time.monotonic()+2)
        raw.assert_called_once()
        self.assertEqual(result, {'ids': ['1'], 'complete': True})

    def test_full_search_and_image_skip(self):
        rows = [helper.row('1', 'short…'), helper.row('2', 'other…'),
                helper.row('3', '[[ binary data 192x120 png ]]')]
        with patch.object(helper, 'raw', side_effect=[b'long text HIDDEN', b'not here']) as read:
            result = helper.search_matches('hidden', rows, time.monotonic()+2)
        self.assertEqual(result, {'ids': ['1'], 'complete': True})
        self.assertEqual(read.call_count, 2)

    def test_search_partial_and_preview_match(self):
        rows = [helper.row('1', 'needle'), helper.row('2', 'short…')]
        with patch.object(helper, 'MAX_SEARCH_BYTES', 4), patch.object(helper, 'raw', return_value=b'12345'):
            result = helper.search_matches('needle', rows, time.monotonic()+2)
        self.assertEqual(result, {'ids': ['1'], 'complete': False})

    def test_search_deadline(self):
        result = helper.search_matches('x', [helper.row('1', 'other…')], time.monotonic()-1)
        self.assertEqual(result, {'ids': [], 'complete': False})

    def test_search_stdin(self):
        with patch('sys.stdin', io.StringIO(json.dumps('hello')+'\n')), patch.object(helper, 'list_entries', return_value=[helper.row('1','hello')]), contextlib.redirect_stdout(io.StringIO()) as out:
            helper.main(['search'])
        self.assertEqual(json.loads(out.getvalue()), {'ids': ['1'], 'complete': True})

    def test_pin_survives_wipe_and_unpin_restores_payload(self):
        entry = helper.row('42', 'preview')
        payload = b'full text payload'
        with patch.object(helper, 'history', return_value=[entry]), patch.object(helper, 'raw', return_value=payload):
            helper.main(['pin','42'])
            with self.assertRaises(ValueError):
                helper.main(['pin','42'])
        with contextlib.closing(helper.db()) as conn:
            uid, = conn.execute('SELECT uid FROM pins').fetchone()
        self.assertEqual(helper.raw(uid), payload)
        with patch.object(helper, 'run', return_value=b'') as run:
            helper.main(['wipe'])
            run.assert_any_call(['cliphist','wipe'])
        with contextlib.closing(helper.db()) as conn:
            self.assertEqual(conn.execute('SELECT source_uid FROM pins').fetchone(), (None,))
        with patch.object(helper, 'run', return_value=b'') as run:
            helper.main(['unpin',uid])
            run.assert_called_once_with(['cliphist','store'], payload)
        with contextlib.closing(helper.db()) as conn:
            self.assertEqual(conn.execute('SELECT COUNT(*) FROM pins').fetchone(), (0,))

    def test_bounded_decoder_and_timeout(self):
        command = self.root / 'cliphist'
        command.write_text('#!/usr/bin/env python3\nimport sys, time\nif sys.argv[-1] == "1":\n    sys.stdout.buffer.write(b"x"*100000)\nelse:\n    time.sleep(10)\n')
        command.chmod(0o700)
        with patch.dict(os.environ, {'PATH': str(self.root)+os.pathsep+os.environ['PATH']}):
            self.assertEqual(helper.raw('1', 16), b'x'*17)
            started = time.monotonic()
            with self.assertRaises(subprocess.TimeoutExpired):
                helper.raw('2', 16, timeout=0.15)
            self.assertLess(time.monotonic()-started, 2)

    def test_preview_scales_and_preserves_alpha(self):
        image = Image.new('RGBA', (400, 300), (12, 34, 56, 128))
        buf = io.BytesIO()
        image.save(buf, format='PNG')
        with patch.object(helper, 'raw', return_value=buf.getvalue()), patch.object(helper.os, 'nice'), contextlib.redirect_stdout(io.StringIO()) as out:
            helper.resized_preview('1', helper.PREVIEW_SIZES['thumb'])
        with Image.open(io.BytesIO(base64.b64decode(out.getvalue()))) as preview:
            self.assertEqual(preview.mode, 'RGBA')
            self.assertEqual(preview.size, (160, 120))
            self.assertEqual(preview.getpixel((0, 0))[3], 128)

    def test_oversized_preview_is_skipped(self):
        with patch.object(helper, 'MAX_PREVIEW', 4), patch.object(helper, 'raw', return_value=b'12345'), patch.object(helper.os, 'nice'), contextlib.redirect_stdout(io.StringIO()) as out:
            helper.resized_preview('1', helper.PREVIEW_SIZES['thumb'])
        self.assertEqual(out.getvalue(), '')

    def test_copy_preserves_image_mime(self):
        with patch.object(helper, 'raw', return_value=b'png bytes'), patch.object(helper.sp, 'run') as run:
            helper.main(['copy','1','png'])
        self.assertEqual(run.call_args.args[0], ['wl-copy','--type','image/png'])
        self.assertEqual(run.call_args.kwargs['input'], b'png bytes')

    def test_paste_aborts_when_focus_changed(self):
        with patch.object(helper.time, 'sleep'), patch.object(helper, 'active', return_value={'address':'0x2'}), patch.object(helper.sp, 'run') as run:
            helper.main(['paste','0x1','kitty'])
        run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
