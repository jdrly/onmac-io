#!/usr/bin/env python3
import fnmatch
import json
import os
import re
import subprocess
import sys

GAMES = {
    'q1': {
        'dir': 'games/quake',
        'workflow': 'q1-metal.yml',
        'groups': ('linux', 'mac-ezquake', 'mac-ironwail', 'mac-launcher', 'mac-release'),
        'rules': [
            ('LICENSING.md', 'full'),
            ('games/quake/release/*', 'release'),
            ('games/quake/scripts/release/*', 'release'),
            ('games/quake/scripts/test-q1-metal-bundle.zsh', 'release'),
            ('games/quake/iwmtl/*', 'ironwail'),
            ('games/quake/patches/ironwail/*', 'ironwail'),
            ('games/quake/scripts/iw-metal.zsh', 'ironwail'),
            ('games/quake/q1mtl/*', 'ezquake'),
            ('games/quake/patches/ezquake/*', 'ezquake'),
            ('games/quake/patches/ezquake-metal/*', 'ezquake'),
            ('games/quake/scripts/q1-metal-ab.zsh', 'ezquake'),
            ('games/quake/scripts/test-q1-metal-source.zsh', 'ezquake'),
            ('games/quake/scripts/test-q1-metal-shaders.zsh', 'ezquake'),
            ('games/quake/scripts/test-q1-metal-ab.zsh', 'ezquake'),
        ],
    },
    'q2': {
        'dir': 'games/quake2',
        'workflow': 'q2-metal.yml',
        'groups': ('linux', 'mac-engine', 'mac-launcher'),
        'rules': [
            ('games/quake2/q2mtl/*', 'engine'),
            ('games/quake2/patches/*', 'engine'),
            ('games/quake2/scripts/test-q2-metal-source.zsh', 'linux'),
        ],
    },
    'q3': {
        'dir': 'games/quake3',
        'workflow': 'q3-native.yml',
        'groups': ('linux', 'linux-arm64', 'mac-engine', 'mac-launcher'),
        'rules': [
            ('games/quake3/q3mtl/*', 'engine'),
            ('games/quake3/patches/*', 'engine'),
            ('games/quake-live/renderermtl/*', 'drift'),
            ('games/quake3/scripts/test-q3-native-source.zsh', 'linux'),
        ],
    },
    'q4': {
        'dir': 'games/quake4',
        'workflow': 'q4-metal.yml',
        'groups': ('linux', 'launcher-bundle', 'mac-engine', 'mac-launcher'),
        'rules': [
            ('games/quake4/q4mtl/*', 'engine'),
            ('games/quake4/patches/*', 'engine'),
            ('games/quake4/docs/design-assets/q4-background.jpg', 'bundle'),
            ('games/quake4/docs/design-assets/q4-logo.png', 'bundle'),
        ],
    },
    'ql': {
        'dir': 'games/quake-live',
        'workflow': 'ql-native.yml',
        'groups': ('linux', 'mac-engine', 'mac-launcher'),
        'rules': [
            ('games/quake-live/renderermtl/*', 'engine'),
            ('games/quake-live/patches/*', 'engine'),
            ('games/quake-live/scripts/test-ql-native-source.zsh', 'linux'),
        ],
    },
    'kit': {
        'dir': 'games/shared/kit',
        'workflow': 'launcher-kit.yml',
        'groups': ('macos',),
        'rules': [
            ('games/shared/kit/*', 'full'),
            ('games/shared/scripts/*', None),
            ('.github/workflows/kit-release.yml', 'full'),
        ],
    },
}
FOREIGN = (
    'games/*', 'sites/*', 'packages/*', 'social/*', 'media/*',
    '.github/workflows/*', '.github/ISSUE_TEMPLATE/*', '.github/PULL_REQUEST_TEMPLATE.md', '.github/actionlint.yaml',
    'package.json', 'pnpm-lock.yaml', 'pnpm-workspace.yaml',
)
ENGINES = {'full', 'release', 'engine', 'ironwail', 'ezquake', 'linux'}
WHOLE = ('full', 'release')
FORCE = 'ci:full'

SITES = ('hub', 'quake', 'quake1', 'quake2', 'quake3', 'quake4', 'quakelive', 'swtor', 'gw2')
TAGS = ('quake1', 'quake2', 'quake3', 'quake4', 'quakelive')
SITE_REPOS = {'jdrly/ql-on-mac': 'quakelive', 'jdrly/swtor-on-mac': 'swtor', 'jdrly/gw2-on-mac': 'gw2'}


def matches(path, patterns):
    return any(fnmatch.fnmatchcase(path, pattern) for pattern in patterns)


def area(game, path):
    config = GAMES[game]
    own = config['dir'] + '/'
    local = path.startswith((own, 'games/shared/'))
    if local and path.endswith('.md') and not path.startswith(own + 'release/'):
        return 'docs'
    for pattern, name in config['rules']:
        if fnmatch.fnmatchcase(path, pattern):
            return name
    if path == f".github/workflows/{config['workflow']}":
        return 'full'
    if path == '.github/scripts/test_ci_scope.py':
        return 'docs'
    if not local and (matches(path, FOREIGN) or re.fullmatch(r'[^/]+\.md', path)):
        return None
    if path.startswith(own + 'app/'):
        return 'launcher'
    if path.startswith('games/shared/kit/'):
        return 'kit'
    return 'full'


def classify(game, files, main=False):
    areas = {area(game, path) for path in files} if files else {'full'}
    if files is None:
        areas.add('kit')
    areas.discard(None)
    engines = areas & ENGINES
    if engines == {'ironwail', 'ezquake'}:
        engine = 'engines'
    else:
        engine = next(iter(engines)) if len(engines) == 1 else 'full' if engines else ''
    if main and engine:
        engine = 'full'
    whole = engine in WHOLE
    launcher = whole or bool(areas & {'launcher', 'kit', 'bundle'})
    handover = whole or launcher and (main or bool(areas & {'launcher', 'bundle'}))
    kit = game == 'q1' and 'kit' in areas
    bundle = game == 'q4' and 'bundle' in areas and engine != 'full'
    native = engine not in ('', 'linux')
    checks = areas & {'docs', 'drift'}
    parts = [engine] if engine else []
    if launcher and not whole:
        parts.append('launcher' if handover else 'renders')
    parts = parts or sorted(checks) or ['none']
    jobs = {
        'linux': bool(engine),
        'linux-arm64': native,
        'launcher-bundle': bundle,
        'mac-engine': native,
        'mac-ezquake': whole or engine in ('engines', 'ezquake'),
        'mac-ironwail': whole or engine in ('engines', 'ironwail'),
        'mac-launcher': launcher,
        'mac-release': whole,
        'macos': native or launcher,
    }
    return {
        'scope': '-'.join(parts + ['kit'] * kit + ['bundle'] * bundle),
        'docs': bool(checks) and engine in ('', 'release', 'ironwail', 'ezquake'),
        'handover': handover,
        'kit': kit,
        'ezquake': jobs['mac-ezquake'],
        **{group: jobs[group] for group in GAMES[game]['groups']},
    }


def select_sites(event_name, event, files):
    if event_name == 'workflow_dispatch':
        site = event['inputs']['site']
        return list(SITES) if site == 'all' else [s for s in SITES if s == site]
    if event_name in ('release', 'repository_dispatch'):
        if event_name == 'release':
            release = event['release']
            tag = '' if release['draft'] or release['prerelease'] else release['tag_name']
            game = None
        else:
            payload = event.get('client_payload') or {}
            tag = payload.get('tag') or ''
            game = SITE_REPOS.get(payload.get('repo'))
        game = next((name for name in TAGS if tag.startswith(name + '-v')), game)
        if game in TAGS:
            return [game, 'quake', 'hub']
        return [game, 'hub'] if game else []
    shared = ['packages/*', 'package.json', 'pnpm-lock.yaml', 'pnpm-workspace.yaml']
    if event_name == 'pull_request':
        shared += ['.github/workflows/deploy.yml', '.github/scripts/ci-scope.py']
    if files is None or any(matches(path, shared) for path in files):
        return list(SITES)
    return [site for site in SITES if any(path.startswith(f'sites/{site}/') for path in files)]


def git(*args):
    return subprocess.check_output(('git', *args), text=True)


def api(path):
    return json.loads(subprocess.check_output(('gh', 'api', path), text=True, timeout=60))


def changed(event_name, event):
    if event_name == 'pull_request':
        pull = event['pull_request']
        span = f"{pull['base']['sha']}...{pull['head']['sha']}"
    elif event_name == 'push' and not event.get('forced') and event['before'].strip('0'):
        span = f"{event['before']}..{event['after']}"
    else:
        return None
    try:
        return git('diff', '--name-only', '--no-renames', '-z', span).split('\0')[:-1]
    except subprocess.CalledProcessError:
        if event_name == 'pull_request':
            raise
        return None


def forced(event, repo, fetch=api):
    try:
        labels = fetch(f"repos/{repo}/issues/{event['pull_request']['number']}/labels?per_page=100")
        return any(label['name'] == FORCE for label in labels)
    except (subprocess.SubprocessError, ValueError, KeyError, TypeError) as error:
        print(f'::warning::could not read the labels, running everything: {error}')
        return True


def trusted(event, repo):
    return ((event['pull_request']['head'] or {}).get('repo') or {}).get('full_name') == repo


def proven(repo, workflow, name, fetch=api):
    try:
        for artifact in fetch(f'repos/{repo}/actions/artifacts?name={name}&per_page=100')['artifacts']:
            if artifact['name'] != name or artifact['expired']:
                continue
            run = fetch(f"repos/{repo}/actions/runs/{artifact['workflow_run']['id']}")
            if (
                run['event'] == 'pull_request'
                and run['status'] == 'completed'
                and run['conclusion'] == 'success'
                and run['path'].split('@')[0] == f'.github/workflows/{workflow}'
                and (run['head_repository'] or {}).get('full_name') == repo
            ):
                return run['html_url']
    except (subprocess.SubprocessError, ValueError, KeyError, TypeError) as error:
        print(f'::warning::could not look up {name}, running it: {error}')
    return None


def reuse(game, out, repo, tree, fetch=api):
    found = []
    for group in GAMES[game]['groups']:
        for scope in dict.fromkeys((out['scope'], 'full-kit' if game == 'q1' else 'full')):
            name = f'ci-proof-{game}-{scope}-{tree}-{group}'
            url = out[group] and group not in found and proven(repo, GAMES[game]['workflow'], name, fetch)
            if url:
                print(f'::notice::{group} already passed on this tree: {url}')
                found.append(group)
    if out.get('mac-release') and 'mac-release' not in found:
        found = [group for group in found if group == 'linux']
    out.update(dict.fromkeys(found, False), reused=' '.join(found))


def plan(game, event_name, event, repo, ref, fetch=api):
    main = event_name == 'push' and ref == 'refs/heads/main'
    files = changed(event_name, event)
    if event_name == 'pull_request' and forced(event, repo, fetch):
        files = None
    out = classify(game, files, main)
    tree = git('rev-parse', 'HEAD^{tree}').strip()
    out['proof'] = out['reused'] = ''
    if event_name == 'pull_request' and trusted(event, repo):
        out['proof'] = f"ci-proof-{game}-{out['scope']}-{tree}"
    manual_only = []
    if event_name != 'workflow_dispatch':
        manual_only = [group for group in GAMES[game]['groups'] if group.startswith('mac') and out[group]]
        out.update(dict.fromkeys(manual_only, False))
    if main:
        reuse(game, out, repo, tree, fetch)
    if game == 'q1':
        out['excluded'] = ' '.join([*manual_only, *out['reused'].split()])
    return out


def main():
    target = sys.argv[1] if len(sys.argv) == 2 else ''
    if target != 'sites' and target not in GAMES:
        sys.exit(f"usage: ci-scope.py sites|{'|'.join(GAMES)}")
    event_name = os.environ['GITHUB_EVENT_NAME']
    with open(os.environ['GITHUB_EVENT_PATH'], encoding='utf-8') as file:
        event = json.load(file)
    if target == 'sites':
        sites = select_sites(event_name, event, changed(event_name, event))
        out = {'sites': sites, 'has_sites': bool(sites)}
    else:
        out = plan(target, event_name, event, os.environ['GITHUB_REPOSITORY'], os.environ['GITHUB_REF'])
    lines = ''.join(f'{key}={value if isinstance(value, str) else json.dumps(value)}\n' for key, value in out.items())
    print(lines, end='')
    with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as file:
        file.write(lines)


if __name__ == '__main__':
    main()
