import importlib.util
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch


script = Path(__file__).resolve().parents[1] / 'workspace-mirror/scripts/windows.py'
spec = importlib.util.spec_from_file_location('window_mirror', script)
mirror = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mirror)


class WindowMirrorTest(unittest.TestCase):
    @patch('subprocess.check_output')
    def test_only_selected_toplevels_on_source_workspace(self, run):
        run.side_effect = [json.dumps([
            {'id': 'private', 'workspace': 'source'},
            {'id': 'two', 'workspace': 'source'},
            {'id': 'moved', 'workspace': 'other'},
            {'id': 'one', 'workspace': 'source'},
        ]), b'first', b'second']
        frames = mirror.capture('source', ['one', 'closed', 'moved', 'two'])
        self.assertEqual(frames, [b'first', None, None, b'second'])
        commands = [call.args[0][:3] for call in run.call_args_list]
        self.assertEqual(commands, [['umbriel', 'windows', '--json'],
                                    ['grim', '-T', 'one'], ['grim', '-T', 'two']])

    @patch('subprocess.check_output')
    def test_capture_failure_never_falls_back_to_output(self, run):
        run.side_effect = [json.dumps([{'id': 'one', 'workspace': 'source'}]),
                           subprocess.CalledProcessError(1, 'grim')]
        with self.assertRaises(RuntimeError):
            mirror.capture('source', ['one'])
        self.assertEqual(run.call_count, 2)

    @patch('subprocess.check_output', return_value='[]')
    def test_no_remaining_windows(self, run):
        with self.assertRaises(RuntimeError):
            mirror.capture('source', ['closed'])
        run.assert_called_once()
