#!/usr/bin/env python3
"""Exercise native dev watching in an isolated copy; never edit authored files."""
import contextlib
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
IMAGE = 'learning-path-dream-development-tests'
LOG = ROOT / 'test-results/dream-development.log'


def command(*args):
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL)


def wait_for(callback, label, timeout=60):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            if callback():
                print(f'Passed: {label}', flush=True)
                return
        except (OSError, urllib.error.URLError):
            pass
        time.sleep(0.2)
    raise AssertionError(f'Timed out: {label}; see {LOG}')


def main():
    (ROOT / 'test-results').mkdir(exist_ok=True)
    command('docker', 'build', '--file', str(ROOT / 'poc/ocaml-dream/Dockerfile.build'), '--target', 'development', '--tag', IMAGE, str(ROOT / 'poc/ocaml-dream'))
    with tempfile.TemporaryDirectory(prefix='dream-dev-', dir=ROOT / 'test-results') as temporary:
        fixture = Path(temporary)
        project = fixture / 'poc/ocaml-dream'
        project.mkdir(parents=True)
        original = ROOT / 'poc/ocaml-dream'
        for path in original.glob('*.ml'):
            shutil.copyfile(path, project / path.name)
        for name in ['dune', 'dune-project', 'learning_path_poc.opam']:
            shutil.copyfile(original / name, project / name)
        for name in ['public', 'compiler-data', 'compiler-patches']:
            shutil.copytree(original / name, project / name)
        (project / 'content').mkdir()
        shutil.copyfile(original / 'content/assets.json', project / 'content/assets.json')
        shutil.copytree(ROOT / 'public', fixture / 'public')
        for collection in ['notes', 'summaries', 'blog']:
            (fixture / 'src/content' / collection).mkdir(parents=True)
        notes = fixture / 'src/content/notes'
        def article(body, published=True):
            return f"---\ntitle: Development fixture\ncreated: 2024-01-01\nupdated: 2024-01-01\npublished: {str(published).lower()}\n---\n{body}\n"
        source = notes / 'fixture.mdx'
        source.write_text(article('Initial development content'))
        (notes / 'draft.mdx').write_text(article('Private draft content', False))
        with contextlib.closing(socket.socket()) as sock:
            sock.bind(('127.0.0.1', 0))
            port = sock.getsockname()[1]
        (project / f'.dev/port-{port}').mkdir(parents=True)
        name = f'learning-path-dream-development-test-{os.getpid()}'
        def response(path):
            if process.poll() is not None:
                raise AssertionError(f'Dev container exited: {LOG.read_text()}')
            try:
                with urllib.request.urlopen(f'http://127.0.0.1:{port}{path}', timeout=2) as result:
                    return result.status, result.read().decode()
            except urllib.error.HTTPError as error:
                return error.code, error.read().decode()
        def ready_count():
            return LOG.read_text().count('[dream dev] Ready at')
        with LOG.open('w') as log:
            process = subprocess.Popen([
                'docker', 'run', '--rm', '--init', '--read-only', '--name', name,
                '--user', f'{os.getuid()}:{os.getgid()}', '--tmpfs', '/tmp:rw,nosuid,size=256m',
                '--publish', f'127.0.0.1:{port}:{port}', '--env', 'DREAM_DEV_CONTAINER=1',
                '--mount', f'type=bind,source={fixture},target=/repo', '--workdir', '/repo/poc/ocaml-dream',
                IMAGE, 'exec', '--build-dir', f'/repo/poc/ocaml-dream/.dev/port-{port}/_build', './dev_cli.exe', '--', '/repo', str(port), 'drafts',
            ], stdout=log, stderr=subprocess.STDOUT)
            try:
                wait_for(lambda: ready_count() >= 1 and 'Initial development content' in response('/notes/fixture')[1], 'initial native dev startup', 120)
                assert 'Private draft content' in response('/notes/draft')[1]
                baseline = ready_count()
                for index in range(4):
                    source.write_text(article(f'Burst update {index}'))
                    time.sleep(0.03)
                wait_for(lambda: ready_count() >= baseline + 1 and 'Burst update 3' in response('/notes/fixture')[1], 'debounced content updates')
                time.sleep(1)
                assert ready_count() == baseline + 1, 'Multiple rebuilds for one save burst'
                source.write_text('---\ntitle: [broken\n---\n')
                wait_for(lambda: 'Content/asset build failed' in LOG.read_text(), 'invalid content reported')
                assert 'Burst update 3' in response('/notes/fixture')[1], 'Failed build replaced last working server'
                source.write_text(article('Recovered searchable development marker'))
                wait_for(lambda: 'Recovered searchable development marker' in response('/notes/fixture')[1], 'content error recovery')
                wait_for(lambda: 'fixture' in response('/?q=searchable')[1], 'bundled search refreshed')
                asset = fixture / 'public/development.txt'
                asset.write_text('Fresh development asset')
                wait_for(lambda: response('/development.txt') == (200, 'Fresh development asset'), 'new public asset')
                with urllib.request.urlopen(f'http://127.0.0.1:{port}/development.txt') as result:
                    assert result.headers['Cache-Control'] == 'private, no-store', 'Development asset was browser-cached'
                asset.rename(asset.with_name('renamed.txt'))
                wait_for(lambda: response('/development.txt')[0] == 404 and response('/renamed.txt')[0] == 200, 'asset rename and deletion')
                asset.with_name('renamed.txt').unlink()
                wait_for(lambda: response('/renamed.txt')[0] == 404, 'removed asset stays removed')
                stylesheet = project / 'public/styles.css'
                stylesheet.write_text(stylesheet.read_text() + '\n/* Native dev stylesheet marker */\n')
                wait_for(lambda: 'Native dev stylesheet marker' in response('/styles.css')[1], 'app stylesheet updates')
                site = project / 'site.ml'
                site_original = site.read_text()
                site.write_text(site_original + '\nthis is invalid OCaml\n')
                wait_for(lambda: 'OCaml build failed' in LOG.read_text(), 'OCaml compilation error reported')
                assert response('/notes/fixture')[0] == 200
                site.write_text(site_original.replace('let name = "Learning Path"', 'let name = "Native development rebuild"'))
                wait_for(lambda: 'Native development rebuild' in response('/notes/fixture')[1], 'incremental OCaml rebuild and recovery')
                before_failure = LOG.read_text().count('Server startup failed')
                site.write_text(site_original + '\nlet () = failwith "Development startup fixture"\n')
                wait_for(lambda: LOG.read_text().count('Server startup failed') > before_failure, 'server startup failure rolls back')
                wait_for(lambda: 'Native development rebuild' in response('/notes/fixture')[1], 'previous immutable server binary restored')
                site.write_text(site_original.replace('let name = "Learning Path"', 'let name = "Recovered native server"'))
                wait_for(lambda: 'Recovered native server' in response('/notes/fixture')[1], 'server startup error recovery')
                watches = LOG.read_text().count('[dream dev] Watching')
                supervisor = project / 'dev_cli.ml'
                supervisor.write_text(supervisor.read_text() + '\n(* Supervisor re-execution fixture. *)\n')
                wait_for(lambda: LOG.read_text().count('[dream dev] Watching') > watches and response('/notes/fixture')[0] == 200, 'supervisor recompiles and re-executes itself')
                source.rename(notes / 'moved.mdx')
                wait_for(lambda: response('/notes/fixture')[0] == 404 and response('/notes/moved')[0] == 200, 'content URL rename')
                (notes / 'moved.mdx').unlink()
                wait_for(lambda: response('/notes/moved')[0] == 404, 'content deletion')
                wait_for(lambda: len(list((project / f'.dev/port-{port}').glob('generation-*'))) == 1, 'old and failed generations cleaned up')
                assert not (project / 'content/catalog.json').exists(), 'Dev wrote production content'
                assert not (project / '.preview/content/catalog.json').exists(), 'Dev wrote standalone preview content'
                command('docker', 'kill', '--signal', 'INT', name)
                process.wait(timeout=10)
                assert '[dream dev] Stopped.' in LOG.read_text(), 'Supervisor did not clean up on shutdown'
                assert not list((project / f'.dev/port-{port}').glob('generation-*')), 'Active generation not cleaned up'
                source.write_text(article('Published development content'))
                process = subprocess.Popen([
                    'docker', 'run', '--rm', '--init', '--read-only', '--name', name,
                    '--user', f'{os.getuid()}:{os.getgid()}', '--tmpfs', '/tmp:rw,nosuid,size=256m',
                    '--publish', f'127.0.0.1:{port}:{port}', '--env', 'DREAM_DEV_CONTAINER=1',
                    '--env', f'DREAM_DEV_BUILD_DIR=/repo/poc/ocaml-dream/.dev/port-{port}/_build',
                    '--mount', f'type=bind,source={fixture},target=/repo', '--workdir', '/repo/poc/ocaml-dream',
                    IMAGE, 'exec', '--build-dir', f'/repo/poc/ocaml-dream/.dev/port-{port}/_build', './dev_cli.exe', '--', '/repo', str(port), 'published',
                ], stdout=log, stderr=subprocess.STDOUT)
                wait_for(lambda: response('/notes/fixture')[0] == 200 and response('/notes/draft')[0] == 404, 'published-only development and warm cache restart')
                manifest = project / 'learning_path_poc.opam'
                manifest.write_text(manifest.read_text() + '\n# Development toolchain change fixture\n')
                wait_for(lambda: process.poll() is not None, 'toolchain change requests container rebuild')
                assert process.returncode == 75, 'Dependency change did not request a toolchain rebuild'
                print('Native development integration passed; authored files and production artifacts untouched.', flush=True)
            finally:
                subprocess.run(['docker', 'stop', '--time', '5', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                process.wait(timeout=10)

if __name__ == '__main__':
    main()
