#!/usr/bin/env python3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECK = Path(__file__).with_name('ci-guardrails-check.py').resolve()


class Guardrails(unittest.TestCase):
    def test_workflow_policy(self):
        with tempfile.TemporaryDirectory() as root:
            directory = Path(root, '.github/workflows')
            directory.mkdir(parents=True)
            workflow = directory / 'probe.yaml'
            for trigger, runner, condition, error in (
                ('[pull_request, push]', 'ubuntu-latest', '', ''),
                ('workflow_dispatch', 'nomac', '', ''),
                ('workflow_call', 'nomac', "if: github.event_name == 'workflow_dispatch'", ''),
                ('pull_request', 'nomac', "if: github.event_name == 'workflow_dispatch' || true", 'automatic'),
                ('push', '[self-hosted, depot-macos-27]', '', 'automatic'),
                ('workflow_call', '${{ matrix.os }}', '', 'automatic'),
                ('push', 'ubuntu-latest', 'steps: [{uses: actions/checkout@v4}]', 'unpinned'),
                ('push', 'ubuntu-latest', '', 'timeout'),
            ):
                with self.subTest(trigger=trigger, runner=runner, error=error):
                    timeout = '' if error == 'timeout' else 'timeout-minutes: 10'
                    workflow.write_text(f'on: {trigger}\njobs:\n  probe:\n    runs-on: {runner}\n'
                                        f'    {timeout}\n    {condition}\n')
                    result = subprocess.run([sys.executable, CHECK], cwd=root, text=True, capture_output=True)
                    self.assertEqual(result.returncode, int(bool(error)), result.stderr or result.stdout)
                    if error:
                        self.assertIn(f'{error}: probe.yaml/probe:', result.stdout)


if __name__ == '__main__':
    unittest.main()
