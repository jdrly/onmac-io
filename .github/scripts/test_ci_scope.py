#!/usr/bin/env python3
import importlib.util
import os
import pathlib
import re
import subprocess
import tempfile
import unittest

here = pathlib.Path(__file__).resolve().parent


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace('-', '_'), here / f'{name}.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ci = load('ci-scope')
gate = load('ci-gate')

REPO = 'jdrly/onmac-io'
TREE = 'a' * 40
KIT = 'games/shared/kit/Sources/Window.swift'
GAMES = ('q1', 'q2', 'q3', 'q4', 'ql')
DIRS = {game: ci.GAMES[game]['dir'] for game in GAMES}

PR_178 = [
    'games/quake/app/Q1NativeMain.swift',
    'games/quake/app/Q1NativeOnboardingViews.swift',
    'games/shared/kit/Sources/LauncherSettings.swift',
    'games/shared/kit/Sources/LauncherShell.swift',
    'games/shared/kit/Sources/LauncherStage.swift',
]
PR_179 = [
    'games/quake-live/app/build.zsh',
    'games/quake/app/build.zsh',
    'games/quake2/app/build.zsh',
    'games/quake2/scripts/test-q2-metal-source.zsh',
    'games/quake3/app/build.zsh',
    'games/quake4/app/Q4NativeOnboardingViews.swift',
    'games/quake4/app/build.zsh',
    'games/shared/kit/README.md',
    'games/shared/kit/Sources/AppPlace.swift',
    'games/shared/kit/Sources/QuakeProfiles.swift',
    'games/shared/kit/render.zsh',
    'games/shared/kit/test-releases.zsh',
    'games/shared/kit/tools/LauncherFixtures.swift',
]
PR_180 = [
    '.github/workflows/kit-release.yml',
    '.github/workflows/launcher-kit.yml',
    'games/shared/kit/README.md',
    'games/shared/kit/Sources/Backend.swift',
    'games/shared/kit/Sources/LauncherStage.swift',
    'games/shared/kit/render.zsh',
    'games/shared/kit/scripts/pack-kit.zsh',
    'games/shared/kit/standalone-base-sources.list',
    'games/shared/kit/test-backend-runner.zsh',
    'games/shared/kit/tools/StandaloneConsumer.swift',
]


def scope(game, *files, main=False):
    return ci.classify(game, list(files), main)['scope']


def everything(game):
    return set(ci.GAMES[game]['groups']) - {'launcher-bundle'}


def jobs(game, *files, main=False):
    out = ci.classify(game, list(files), main)
    return {name for name in ('docs', *ci.GAMES[game]['groups']) if out[name]}


class Classify(unittest.TestCase):
    def test_launcher_prs_never_build_an_engine(self):
        for files in (PR_178, PR_179, PR_180):
            for game in GAMES:
                with self.subTest(game=game, first=files[0]):
                    out = ci.classify(game, files)
                    linux = {'linux'} if game == 'q2' and files is PR_179 else set()
                    self.assertEqual(jobs(game, *files) - {'docs'}, {'mac-launcher'} | linux)
                    self.assertEqual(out['handover'], files is PR_179 or files is PR_178 and game == 'q1')
            self.assertEqual(ci.classify('q1', files)['kit'], True)
            self.assertEqual(jobs('kit', *files), {'macos'})
        self.assertEqual(scope('q2', *PR_179), 'linux-launcher')
        self.assertEqual(scope('q2', *PR_179, main=True), 'full')

    def test_docs_use_no_mac(self):
        for game in GAMES:
            for path in (f'{DIRS[game]}/README.md', f'{DIRS[game]}/docs/notes.md', 'games/shared/README.md',
                         'games/shared/kit/README.md', 'games/shared/applauncher/LIFECYCLE.md',
                         '.github/scripts/test_ci_scope.py'):
                for main in (False, True):
                    with self.subTest(game=game, path=path, main=main):
                        self.assertEqual(scope(game, path, main=main), 'docs')
                        self.assertEqual(jobs(game, path, main=main), {'docs'})
        self.assertEqual(jobs('kit', 'games/shared/kit/README.md'), {'docs'})
        self.assertEqual(scope('q1', 'games/quake/iwmtl/README.md', 'games/quake/q1mtl/README.md'), 'docs')
        self.assertEqual(scope('q3', 'games/quake3/q3mtl/DELTA.md'), 'docs')

    def test_docs_ride_along(self):
        self.assertEqual(jobs('q2', 'games/quake2/README.md', 'games/quake2/app/A.swift'), {'docs', 'mac-launcher'})
        self.assertEqual(jobs('q2', 'games/quake2/README.md', 'games/quake2/q2mtl/a.m'), {'linux', 'mac-engine'})
        self.assertEqual(jobs('q1', 'games/quake/README.md', 'games/quake/iwmtl/a.c'),
                         {'docs', 'linux', 'mac-ironwail'})

    def test_shared_paths(self):
        for game in GAMES:
            kit = '-kit' if game == 'q1' else ''
            self.assertEqual(scope(game, KIT), f'renders{kit}')
            self.assertFalse(ci.classify(game, [KIT])['handover'])
            self.assertEqual(scope(game, KIT, main=True), f'launcher{kit}')
            self.assertTrue(ci.classify(game, [KIT], True)['handover'])
            self.assertEqual(jobs(game, KIT, main=True), {'mac-launcher'})
            self.assertEqual(scope(game, f'{DIRS[game]}/app/Main.swift'), 'launcher')
            for path in ('games/shared/applauncher/applauncher.c', 'games/shared/scripts/common.zsh',
                         'games/shared/scripts/ci-jobs.sh', 'games/shared/LICENSE', '.github/scripts/ci-scope.py',
                         f".github/workflows/{ci.GAMES[game]['workflow']}"):
                with self.subTest(game=game, path=path):
                    self.assertEqual(scope(game, path), 'full')
                    self.assertEqual(scope(game, path, KIT), 'full-kit' if game == 'q1' else 'full')
        self.assertEqual(scope('kit', 'games/shared/applauncher/applauncher.c'), 'full')

    def test_other_games_are_ignored(self):
        for game in GAMES:
            for other in set(GAMES) - {game}:
                noise = [f'{DIRS[other]}/app/Main.swift', f'{DIRS[other]}/scripts/a.zsh',
                         f".github/workflows/{ci.GAMES[other]['workflow']}", 'sites/hub/a.ts', 'README.md']
                with self.subTest(game=game, other=other):
                    self.assertEqual(jobs(game, *noise), set())
                    self.assertEqual(scope(game, *noise, f'{DIRS[game]}/app/Main.swift'), 'launcher')
                    self.assertEqual(scope(game, *noise, KIT).split('-')[0], 'renders')

    def test_unknown_paths_run_everything(self):
        for game in GAMES:
            for path in ('new-file', 'tools/x.py', '.github/scripts/x.py', 'games/shared/new/x',
                         f'{DIRS[game]}/new', f'{DIRS[game]}/new.md/x', f'{DIRS[game]}/release/notes.txt'):
                if game == 'q1' and '/release/' in path:
                    continue
                with self.subTest(game=game, path=path):
                    self.assertEqual(scope(game, path), 'full')
                    self.assertEqual(jobs(game, path, 'games/shared/README.md'), everything(game))
            self.assertEqual(scope(game), 'full')
            out = ci.classify(game, None)
            self.assertEqual(out['scope'], 'full-kit' if game == 'q1' else 'full')
            self.assertTrue(out['handover'])

    def test_q1_engines(self):
        ironwail = ('games/quake/iwmtl/a.c', 'games/quake/patches/ironwail/1.patch', 'games/quake/scripts/iw-metal.zsh')
        ezquake = ('games/quake/q1mtl/a.m', 'games/quake/patches/ezquake/1.patch',
                   'games/quake/patches/ezquake-metal/1.patch', 'games/quake/scripts/test-q1-metal-ab.zsh')
        release = ('games/quake/release/release-notes/1.1.0.md', 'games/quake/scripts/release/quake-native.zsh')
        for name, files, lanes in (('ironwail', ironwail, {'mac-ironwail'}),
                                   ('ezquake', ezquake, {'mac-ezquake'}),
                                   ('release', release, everything('q1') - {'linux'})):
            for path in files:
                with self.subTest(path=path):
                    self.assertEqual(scope('q1', path), name)
                    self.assertEqual(jobs('q1', path), {'linux'} | lanes)
                    self.assertEqual(scope('q1', path, main=True), 'full')
            self.assertEqual(scope('q1', *files), name)
            whole = name == 'release'
            self.assertEqual(scope('q1', *files, 'games/quake/app/A.swift'), name if whole else f'{name}-launcher')
            self.assertEqual(scope('q1', *files, KIT), 'release-kit' if whole else f'{name}-renders-kit')
        self.assertEqual(scope('q1', ironwail[0], ezquake[0]), 'engines')
        self.assertEqual(jobs('q1', ironwail[0], ezquake[0]), {'linux', 'mac-ironwail', 'mac-ezquake'})
        for mixed in ((ironwail[0], release[0]), (ezquake[0], 'LICENSING.md')):
            self.assertEqual(scope('q1', *mixed), 'full')
        for path in ('games/quake/scripts/q1-metal.zsh', 'games/quake/scripts/q1-ci.sh', 'LICENSING.md',
                     'games/shared/applauncher/applauncher.c'):
            self.assertEqual(scope('q1', path), 'full')
            self.assertEqual(jobs('q1', path), everything('q1'))

    def test_other_engines(self):
        for game, renderer in (('q2', 'q2mtl'), ('q3', 'q3mtl'), ('q4', 'q4mtl'), ('ql', 'renderermtl')):
            native = {'linux', 'mac-engine'} | ({'linux-arm64'} if game == 'q3' else set())
            for path in (f'{DIRS[game]}/{renderer}/a.m', f'{DIRS[game]}/patches/a.patch'):
                with self.subTest(path=path):
                    self.assertEqual((scope(game, path), jobs(game, path)), ('engine', native))
                    self.assertEqual(jobs(game, path, main=True), everything(game))
                    self.assertEqual(jobs(game, path, KIT), native | {'mac-launcher'})
        source = 'games/quake3/scripts/test-q3-native-source.zsh'
        self.assertEqual(jobs('q3', source), {'linux'})
        self.assertEqual(jobs('q3', source, main=True), everything('q3'))

    def test_quake_live_renderer_only_checks_drift_in_q3(self):
        path = 'games/quake-live/renderermtl/mtl_draw.m'
        for main in (False, True):
            self.assertEqual(scope('q3', path, main=main), 'drift')
            self.assertEqual(jobs('q3', path, main=main), {'docs'})
        self.assertEqual(jobs('q3', path, KIT), {'docs', 'mac-launcher'})
        self.assertEqual(scope('q3', path, 'games/quake3/q3mtl/a.m'), 'engine')
        self.assertEqual(scope('ql', path), 'engine')

    def test_q4_artwork(self):
        art = 'games/quake4/docs/design-assets/q4-logo.png'
        self.assertEqual(scope('q4', art), 'launcher-bundle')
        self.assertEqual(jobs('q4', art), {'launcher-bundle', 'mac-launcher'})
        self.assertEqual(jobs('q4', art, 'games/quake4/scripts/q4-metal.zsh'), everything('q4'))


class Events(unittest.TestCase):
    def setUp(self):
        box = tempfile.TemporaryDirectory()
        self.addCleanup(box.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(box.name)
        subprocess.check_call(('git', 'init', '-q', '-b', 'main'))
        self.base = self.commit('games/quake/q1mtl/a.m')

    def commit(self, *paths, move=None):
        for path in paths:
            pathlib.Path(path).parent.mkdir(parents=True, exist_ok=True)
            pathlib.Path(path).write_text(f'{path}\n' * 9)
        if move:
            pathlib.Path(move[1]).parent.mkdir(parents=True, exist_ok=True)
            subprocess.check_call(('git', 'mv', *move))
        subprocess.check_call(('git', 'add', '.'))
        subprocess.check_call(('git', '-c', 'user.name=t', '-c', 'user.email=t@example.org', '-c', 'commit.gpgsign=false',
                               'commit', '-qm', 'x'))
        return ci.git('rev-parse', 'HEAD').strip()

    def pull(self, tip, base=None, repo=REPO):
        return {'pull_request': {'number': 7, 'base': {'sha': base or self.base},
                                 'head': {'sha': tip, 'repo': {'full_name': repo}}}}

    def plan(self, name, event, labels=(), ref='refs/heads/main', game='q1'):
        def fetch(path):
            if '/labels' in path:
                return [{'name': label} for label in labels]
            return {'artifacts': []}
        return ci.plan(game, name, event, REPO, ref, fetch)

    def test_pull_request(self):
        tip = self.commit('games/quake/app/A.swift')
        out = self.plan('pull_request', self.pull(tip), ref='refs/pull/7/merge')
        tree = ci.git('rev-parse', 'HEAD^{tree}').strip()
        self.assertEqual((out['scope'], out['proof']), ('launcher', f'ci-proof-q1-launcher-{tree}'))
        fork = self.plan('pull_request', self.pull(tip, repo='someone/onmac-io'), ref='refs/pull/7/merge')
        self.assertEqual(fork['proof'], '')

    def test_label_forces_free_checks(self):
        event = self.pull(self.commit('games/quake/README.md'))
        self.assertEqual(self.plan('pull_request', event, ('area:games',))['scope'], 'docs')
        out = self.plan('pull_request', event, ('area:games', 'ci:full'))
        self.assertEqual(out['scope'], 'full-kit')
        self.assertTrue(out['linux'])
        self.assertFalse(any(out[job] for job in ci.GAMES['q1']['groups'] if job.startswith('mac')))

        def broken(path):
            raise subprocess.CalledProcessError(1, path)
        self.assertEqual(ci.plan('q1', 'pull_request', event, REPO, 'refs/pull/7/merge', broken)['scope'], 'full-kit')

    def test_a_move_counts_as_a_deletion(self):
        tip = self.commit(move=('games/quake/q1mtl/a.m', 'games/quake/app/a.m'))
        self.assertEqual(self.plan('pull_request', self.pull(tip))['scope'], 'ezquake-launcher')

    def test_a_bad_pull_request_base_fails(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.plan('pull_request', self.pull(self.base, base='b' * 40))

    def test_push_covers_every_commit(self):
        self.commit('games/quake2/q2mtl/a.m')
        tip = self.commit('games/quake2/app/A.swift')
        push = {'before': self.base, 'after': tip, 'forced': False}
        self.assertEqual(self.plan('push', push, game='q2')['scope'], 'full')
        self.assertEqual(self.plan('push', push, game='q2')['proof'], '')
        self.assertEqual(self.plan('push', {**push, 'before': f'{tip}~1'}, game='q2')['scope'], 'launcher')
        for unclear in ({'before': '0' * 40}, {'before': 'b' * 40}, {'before': f'{tip}~1', 'forced': True}):
            self.assertEqual(self.plan('push', {**push, **unclear}, game='q2')['scope'], 'full')

    def test_only_dispatch_selects_mac_jobs(self):
        for game, config in ci.GAMES.items():
            paid = {job for job in config['groups'] if job.startswith('mac')}
            for name in ('workflow_dispatch', 'schedule', 'push', 'pull_request'):
                with self.subTest(game=game, name=name):
                    event = self.pull(self.base) if name == 'pull_request' else {'before': '0' * 40}
                    out = self.plan(name, event, ('ci:full',), game=game)
                    manual = name == 'workflow_dispatch'
                    self.assertEqual({job for job in paid if out[job]}, paid if manual else set())
                    self.assertEqual(out['reused'], '')
                    if game == 'q1':
                        self.assertEqual(set(out['excluded'].split()), set() if manual else paid)
                    if game != 'kit':
                        self.assertTrue(out['linux'])


class Reuse(unittest.TestCase):
    def setUp(self):
        self.run = {'event': 'pull_request', 'status': 'completed', 'conclusion': 'success', 'html_url': 'url',
                    'path': '.github/workflows/q1-metal.yml', 'head_repository': {'full_name': REPO}}
        self.names = {f'ci-proof-q1-full-{TREE}-linux'}
        self.expired = False

    def fetch(self, path):
        if '/artifacts?name=' in path:
            name = path.split('name=')[1].split('&')[0]
            found = [{'name': name, 'expired': self.expired, 'workflow_run': {'id': 1}}] if name in self.names else []
            return {'artifacts': found}
        self.assertEqual(path, f'repos/{REPO}/actions/runs/1')
        return self.run

    def left(self, *files, fetch=None, tree=TREE):
        out = ci.classify('q1', files, True)
        ci.reuse('q1', out, REPO, tree, fetch or self.fetch)
        self.reused = out['reused']
        return {group for group in ci.GAMES['q1']['groups'] if out[group]}

    def prove(self, scope, *groups):
        self.names = {f'ci-proof-q1-{scope}-{TREE}-{group}' for group in groups or ci.GAMES['q1']['groups']}

    def test_only_proven_jobs_are_skipped(self):
        path = 'games/quake/scripts/q1-metal.zsh'
        self.assertEqual(self.left(path), everything('q1') - {'linux'})
        self.assertEqual(self.reused, 'linux')
        self.prove('full')
        self.assertEqual(self.left(path), set())
        self.assertEqual(self.reused.split(), list(ci.GAMES['q1']['groups']))

    def test_the_release_job_needs_the_builds_of_its_own_run(self):
        self.prove('full', 'linux', 'mac-ezquake', 'mac-ironwail', 'mac-launcher')
        self.assertEqual(self.left('LICENSING.md'), everything('q1') - {'linux'})
        self.assertEqual(self.reused, 'linux')
        self.prove('full', 'mac-ezquake', 'mac-release')
        self.assertEqual(self.left('LICENSING.md'), {'linux', 'mac-ironwail', 'mac-launcher'})

    def test_scope_must_match(self):
        for scope in ('ironwail', 'launcher', 'full'):
            self.prove(scope)
            self.assertEqual(self.left('LICENSING.md', KIT), everything('q1'))
        self.prove('ironwail')
        self.assertEqual(self.left('games/quake/iwmtl/a.c'), everything('q1'))
        self.prove('renders-kit')
        self.assertEqual(self.left(KIT), {'mac-launcher'})
        self.prove('full-kit')
        self.assertEqual(self.left('games/quake/iwmtl/a.c'), set())
        self.assertEqual(self.left(KIT), set())

    def test_anything_unclear_runs(self):
        both = everything('q1')
        path = 'games/quake/scripts/q1-metal.zsh'
        self.assertEqual(self.left(path, tree='b' * 40), both)
        for change in ({'conclusion': 'failure'}, {'conclusion': None}, {'status': 'in_progress'}, {'event': 'push'},
                       {'path': '.github/workflows/q2-metal.yml'}, {'head_repository': None},
                       {'head_repository': {'full_name': 'someone/onmac-io'}}):
            good = self.run
            self.run = {**good, **change}
            with self.subTest(change=change):
                self.assertEqual(self.left(path), both)
            self.run = good
        self.run = {}
        self.assertEqual(self.left(path), both)
        self.expired = True
        self.assertEqual(self.left(path), both)

        def broken(_):
            raise subprocess.CalledProcessError(1, 'gh')
        self.assertEqual(self.left(path, fetch=broken), both)


class Gate(unittest.TestCase):
    def needs(self, outputs, **results):
        return {'scope': {'result': 'success', 'outputs': outputs},
                **{job: {'result': result} for job, result in results.items()}}

    def test_results_must_match_the_scope(self):
        outputs = {'linux': 'true', 'docs': 'false'}
        self.assertEqual(gate.problems(self.needs(outputs, linux='success', docs='skipped')), [])
        for result in ('failure', 'cancelled', 'skipped'):
            self.assertEqual(len(gate.problems(self.needs(outputs, linux=result, docs='skipped'))), 1)
        for result in ('failure', 'cancelled', 'success'):
            self.assertEqual(len(gate.problems(self.needs(outputs, linux='success', docs=result))), 1)
        for result in ('success', 'skipped'):
            self.assertEqual(len(gate.problems(self.needs({}, linux=result))), 1)
        for result in ('failure', 'cancelled', 'skipped'):
            needs = {**self.needs({}, linux='skipped'), 'scope': {'result': result, 'outputs': {}}}
            self.assertEqual(gate.problems(needs), [f'scope: {result}'])

    def test_every_job_is_gated(self):
        for game in GAMES:
            text = (here.parent / 'workflows' / ci.GAMES[game]['workflow']).read_text(encoding='utf-8')
            found = dict(re.findall(r'^  ([\w-]+):\n((?:(?:    .*)?\n)+)', text.split('\njobs:\n')[1], re.M))
            with self.subTest(game=game):
                self.assertEqual(set(found), {'scope', 'docs', 'gate', *ci.GAMES[game]['groups']})
                needs = re.search(r'^    needs: \[(.*)\]$', found['gate'], re.M).group(1).split(', ')
                self.assertEqual(set(needs), set(found) - {'gate'})
                self.assertIn('\n    if: always()\n', '\n' + found['gate'])
                for job in set(needs) - {'scope'}:
                    self.assertIn(f'      {job}: ${{{{ steps.diff.outputs.{job} }}}}\n', found['scope'])
                    self.assertIn(f"needs.scope.outputs.{job} == 'true'", found[job])


class Sites(unittest.TestCase):
    def select(self, name, event=None, files=None):
        return ci.select_sites(name, event or {}, files)

    def test_changed_files(self):
        everything = list(ci.SITES)
        for name in ('push', 'pull_request'):
            self.assertEqual(self.select(name, files=['sites/quake1/a.ts', 'games/quake/a']), ['quake1'])
            self.assertEqual(self.select(name, files=['sites/quake/a.ts', 'sites/hub/a.ts']), ['hub', 'quake'])
            for site in ('swtor', 'gw2'):
                self.assertEqual(self.select(name, files=[f'sites/{site}/src/a.ts', 'games/quake/a']), [site])
            self.assertEqual(self.select(name, files=['sites/README.md', 'games/quake/a']), [])
            self.assertEqual(self.select(name, files=None), everything)
            for path in ('packages/shared/src/a.ts', 'package.json', 'pnpm-lock.yaml', 'pnpm-workspace.yaml'):
                self.assertEqual(self.select(name, files=[path]), everything)
        self.assertEqual(self.select('pull_request', files=['.github/workflows/deploy.yml']), everything)
        self.assertEqual(self.select('push', files=['.github/workflows/deploy.yml']), [])

    def test_releases_and_dispatches(self):
        release = {'tag_name': 'quake1-v1.0.0', 'draft': False, 'prerelease': False}
        self.assertEqual(self.select('release', {'release': release}), ['quake1', 'quake', 'hub'])
        for change in ({'draft': True}, {'prerelease': True}, {'tag_name': 'kit-v1.0.1'}):
            self.assertEqual(self.select('release', {'release': {**release, **change}}), [])
        for payload, expected in (({'repo': 'jdrly/ql-on-mac'}, ['quakelive', 'quake', 'hub']),
                                  ({'tag': 'quake4-v1.0.0', 'repo': 'x/y'}, ['quake4', 'quake', 'hub']),
                                  ({'repo': 'jdrly/swtor-on-mac', 'tag': 'v1.0.0'}, ['swtor', 'hub']),
                                  ({'repo': 'jdrly/gw2-on-mac', 'tag': 'v1.0.0'}, ['gw2', 'hub']),
                                  ({'repo': 'x/y'}, []), (None, [])):
            self.assertEqual(self.select('repository_dispatch', {'client_payload': payload}), expected)
        for site in ('hub', 'swtor', 'gw2'):
            self.assertEqual(self.select('workflow_dispatch', {'inputs': {'site': site}}), [site])
        everything = self.select('workflow_dispatch', {'inputs': {'site': 'all'}})
        self.assertEqual(everything, list(ci.SITES))
        self.assertLessEqual({'swtor', 'gw2'}, set(everything))


if __name__ == '__main__':
    unittest.main(buffer=True)
