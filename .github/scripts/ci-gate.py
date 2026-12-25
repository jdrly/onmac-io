#!/usr/bin/env python3
import json
import os
import sys

EXPECTED = {'true': 'success', 'false': 'skipped'}


def problems(needs):
    scope = needs['scope']
    if scope['result'] != 'success':
        return [f"scope: {scope['result']}"]
    found = []
    for job, need in needs.items():
        expected = EXPECTED.get(scope['outputs'].get(job))
        if job != 'scope' and need['result'] != expected:
            found.append(f"{job}: {need['result']}, expected {expected or 'a scope output for this job'}")
    return found


def main():
    needs = json.loads(os.environ['NEEDS'])
    for job, need in needs.items():
        print(f"{job}: {need['result']}")
    found = problems(needs)
    for problem in found:
        print(f'::error::{problem}')
    sys.exit(bool(found))


if __name__ == '__main__':
    main()
