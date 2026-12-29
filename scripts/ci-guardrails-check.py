#!/usr/bin/env python3
import re
import sys
from pathlib import Path

import yaml

FREE = ('ubuntu-latest', 'ubuntu-24.04-arm', 'ubuntu-24.04', 'ubuntu-22.04')
MANUAL = re.compile(r"github\.event_name == 'workflow_dispatch'(?: && needs\.scope\.outputs\.[\w-]+ == 'true')?")


def check(path):
    workflow = yaml.load(path.read_text(), Loader=yaml.BaseLoader)
    on = workflow['on']
    events = {on} if isinstance(on, str) else set(on)
    seen_steps = set()
    for name, job in workflow['jobs'].items():
        label = f'{path.name}/{name}'
        for step in [job, *job.get('steps', [])]:
            if id(step) in seen_steps:
                continue
            seen_steps.add(id(step))
            action = step.get('uses', '')
            if action and not action.startswith('./') and not re.fullmatch(r'[^@]+@[0-9a-fA-F]{40}', action):
                yield 'unpinned', f'{label}: {action}'
        if 'uses' in job:
            if not job['uses'].startswith('./.github/workflows/'):
                yield 'unknown', f'{label}: cannot verify remote workflow runners'
            continue
        runner = job['runs-on']
        paid = runner not in FREE
        if paid and events != {'workflow_dispatch'} and not MANUAL.fullmatch(job.get('if', '')):
            yield 'automatic', f'{label}: {runner} on {", ".join(sorted(events - {"workflow_dispatch"}))}'
        timeout = job.get('timeout-minutes', '')
        if not timeout.isdecimal() or not 1 <= int(timeout) <= (40 if paid else 360):
            yield 'timeout', f'{label}: missing or invalid timeout-minutes'


def main():
    files = sorted(path for root in ('.github', '.depot') for path in Path(root, 'workflows').glob('*')
                   if path.suffix in ('.yml', '.yaml'))
    if not files:
        sys.exit('No workflows found')
    errors = []
    for path in files:
        for kind, message in check(path):
            errors.append(kind)
            print(f'{kind}: {message}')
    print(f"{len(files)} workflows: {errors.count('automatic')} automatic paid jobs, "
          f"{errors.count('unpinned')} unpinned actions, {errors.count('timeout')} timeout violations")
    sys.exit(bool(errors))


if __name__ == '__main__':
    main()
