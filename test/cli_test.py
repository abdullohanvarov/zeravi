#!/usr/bin/env python3
"""Tests for cli/zeravi with the real ssh programs and the sandboxed test server.

Run with: python3 test/cli_test.py   Needs python3-asyncssh, bubblewrap and rsync.
"""
import json
import os
from pathlib import Path
import pty
import select
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLI = str(ROOT / 'cli/zeravi')
SECRET = 'zeravi-test-only'


class CliTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = Path(tempfile.mkdtemp(prefix='zc-'))
        cls.addClassCleanup(shutil.rmtree, cls.temp, True)
        cls.host = subprocess.Popen([sys.executable, '-W', 'ignore', ROOT / 'tool/test_ssh_server.py'],
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        cls.addClassCleanup(cls.host.stdout.close)
        cls.addClassCleanup(cls.host.wait)
        cls.addClassCleanup(cls.host.terminate)
        cls.fixture = json.loads(Path(cls.host.stdout.readline().strip()).read_text())
        cls.remote = Path(cls.fixture['root'])

    def setUp(self):
        home = Path(tempfile.mkdtemp(dir=self.temp))
        (home / 'run').mkdir(mode=0o700)
        self.home = home
        self.env = {
            'PATH': '/usr/bin:/bin', 'HOME': str(home), 'XDG_DATA_HOME': str(home / 'data'),
            'XDG_STATE_HOME': str(home / 'state'), 'XDG_RUNTIME_DIR': str(home / 'run'), 'LANG': 'C.UTF-8',
            # libsecret's own test backend, so the real keyring is never touched.
            'SECRET_BACKEND': 'file', 'SECRET_FILE_TEST_PATH': str(home / 'keyring'),
            'SECRET_FILE_TEST_PASSWORD': 'x'}
        folder = home / 'data/com.example.zeravi'
        folder.mkdir(parents=True)
        self.db = sqlite3.connect(folder / 'zeravi.sqlite', isolation_level=None)
        self.addCleanup(self.db.close)
        self.addCleanup(lambda: self.cli('disconnect'))
        # The tables exactly as lib/data/app_store.dart creates them.
        self.db.executescript("""
          CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
          CREATE TABLE connections (id TEXT PRIMARY KEY, name TEXT NOT NULL, host TEXT NOT NULL,
            username TEXT NOT NULL, port INTEGER NOT NULL, auth_method TEXT NOT NULL, key_path TEXT NOT NULL,
            vscode_alias TEXT NOT NULL, grp TEXT NOT NULL DEFAULT '', label TEXT NOT NULL DEFAULT 'none',
            favorite INTEGER NOT NULL DEFAULT 0, jump_id TEXT NOT NULL DEFAULT '',
            last_used INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE trusted_hosts (host TEXT NOT NULL, port INTEGER NOT NULL, key_type TEXT NOT NULL,
            fingerprint TEXT NOT NULL, PRIMARY KEY(host, port));""")
        self.server('1', 'Shop Web', key=self.fixture['keyPath'])
        self.server('2', 'Billing')
        self.trust(self.fixture['fingerprint'])

    def server(self, number, name, key='', jump='', user='tester'):
        self.db.execute(
            "INSERT INTO connections (id, name, host, username, port, auth_method, key_path, vscode_alias, jump_id)"
            " VALUES (?, ?, '127.0.0.1', ?, ?, ?, ?, '', ?)",
            (number, name, user, self.fixture['port'], 'privateKey' if key else 'password', key, jump))

    def trust(self, fingerprint):
        self.db.execute("INSERT OR REPLACE INTO trusted_hosts VALUES ('127.0.0.1', ?, 'ssh-ed25519', ?)",
                        (self.fixture['port'], fingerprint))

    def keep_password(self, number, secret=SECRET):
        code = ("import sys, importlib.machinery as m, importlib.util as u; sys.dont_write_bytecode = True\n"
                "l = m.SourceFileLoader('z', sys.argv[1]); z = u.module_from_spec(u.spec_from_loader('z', l))\n"
                "l.exec_module(z); z.Keyring().put(sys.argv[2], sys.stdin.read())")
        subprocess.run([sys.executable, '-c', code, CLI, number], env=self.env, input=secret, text=True, check=True)

    def cli(self, *args, data='', code=None, env=None):
        done = subprocess.run([CLI, *args], env={**self.env, **(env or {})}, input=data, text=True,
                              capture_output=True, timeout=30, start_new_session=True)
        if code is not None:
            self.assertEqual(done.returncode, code, done.stdout + done.stderr)
        self.assertNotIn(SECRET, done.stdout + done.stderr)
        return done

    def terminal(self, args, steps, env=None):
        """Run in a real terminal; [steps] pairs what to wait for with what to type."""
        pid, master = pty.fork()
        if pid == 0:
            os.execve(CLI, [CLI, *args], {**self.env, 'TERM': 'xterm', **(env or {})})
        seen, steps, end = '', list(steps), time.time() + 20
        while time.time() < end:
            if not select.select([master], [], [], .2)[0]:
                continue
            try:
                data = os.read(master, 65536)
            except OSError:
                break
            if not data:
                break
            seen += data.decode(errors='replace')
            if steps and steps[0][0] in seen:
                os.write(master, steps.pop(0)[1].encode())
        os.close(master)
        code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        self.assertEqual(steps, [], seen)
        return code, seen

    # ssh itself

    def test_ssh_forms_exit_codes_and_input(self):
        self.assertEqual(self.cli('shop-web', 'echo', 'hi', code=0).stdout, 'hi\n')
        self.assertEqual(self.cli('shop', 'exit 7').returncode, 7)
        self.assertEqual(self.cli('ssh', '-T', 'Shop Web', 'cat', data='piped', code=0).stdout, 'piped')
        self.assertEqual(self.cli('-o', 'LogLevel=ERROR', 'shop', '-T', '--', 'echo', '-n', 'x', code=0).stdout, 'x')
        self.assertEqual(self.cli('ssh', f"ssh://tester@shop-web:{self.fixture['port']}", 'echo 1', code=0).stdout, '1\n')

    def test_ssh_options_from_the_user_win(self):
        config = self.cli('shop', '-G', '-L', '8080:localhost:80', '-A', '-p', '2200', '-oUser=other', code=0).stdout
        for line in ['user other', 'port 2200', 'forwardagent yes', 'localforward 8080 [localhost]:80',
                     f"identityfile {self.fixture['keyPath']}"]:
            self.assertIn(line + '\n', config)

    def test_unknown_names(self):
        self.assertIn('hostname elsewhere.invalid\n', self.cli('ssh', '-G', 'elsewhere.invalid', code=0).stdout)
        self.assertIn('Saved servers: billing, shop-web', self.cli('nope', code=2).stderr)
        self.server('3', 'Shop database')
        self.assertIn('several servers', self.cli('shop', code=2).stderr)

    def test_interactive_shell_and_picker(self):
        code, seen = self.terminal([], [('cancel):', '2\n'), ('$ ', 'echo a""b; exit 3\n')])
        self.assertEqual(code, 3, seen)
        self.assertIn('ab', seen)

    # Signing in

    def test_saved_password_is_used_but_never_shown(self):
        self.assertIn('zeravi password billing', self.cli('run', 'billing', 'true', code=255).stderr)
        self.keep_password('2')
        self.assertEqual(self.cli('run', 'billing', 'echo ok', code=0).stdout, 'ok\n')
        self.assertEqual(self.cli('billing', 'echo ok', code=0).stdout, 'ok\n')
        self.assertEqual(self.cli('billing', '-v', 'env', code=0).stdout.count(SECRET), 0)
        helper = subprocess.run([ROOT / 'cli/shims/zeravi-askpass', 'password:'], capture_output=True, text=True,
                                env={**self.env, 'ZERAVI_ASKPASS_SERVER': '2'})
        self.assertEqual((helper.returncode, helper.stdout), (1, ''))

    def test_saved_password_is_not_sent_for_another_user(self):
        self.keep_password('2')
        self.assertNotIn('SSH_ASKPASS', self.cli('ssh', '-G', 'root@billing', code=0).stdout)
        self.assertIn('Permission denied', self.cli('ssh', 'root@billing', 'true', code=255).stderr)

    def test_locked_key(self):
        self.server('4', 'Locked', key=self.fixture['lockedKeyPath'])
        self.assertEqual(self.cli('run', 'locked', 'true').returncode, 255)
        self.keep_password('4')
        self.assertEqual(self.cli('run', 'locked', 'echo open', code=0).stdout, 'open\n')

    def test_typing_and_saving_a_password(self):
        code, seen = self.terminal(['password', 'billing'], [('Password for', 'wrong\n')])
        self.assertIn('not saved', seen)
        code, seen = self.terminal(['password', 'billing'], [('Password for', SECRET + '\n')])
        self.assertEqual(code, 0, seen)
        self.assertNotIn(SECRET, seen)
        self.cli('run', 'billing', 'true', code=0)
        self.cli('password', 'billing', '--forget', code=0)
        self.cli('run', 'billing', 'true', code=255)

    def test_jump_host_with_its_own_password(self):
        self.keep_password('2')
        self.server('5', 'Inner', key=self.fixture['keyPath'], jump='2')
        self.assertEqual(self.cli('run', 'inner', 'echo through', code=0).stdout, 'through\n')
        self.server('6', 'Loop', jump='7')
        self.server('7', 'Pool', jump='6')
        self.assertIn('point at each other', self.cli('loop', code=2).stderr)

    def test_host_keys(self):
        self.trust('SHA256:somethingelse')
        self.assertIn('different key', self.cli('run', 'shop', 'true', code=255).stderr)
        self.assertIn('different key', self.cli('shop', 'true', code=255).stderr)
        self.db.execute('DELETE FROM trusted_hosts')
        self.assertIn('verification failed', self.cli('run', 'shop', 'true', code=255).stderr)
        # ssh ignores $HOME, so keep the answer out of the real ~/.ssh/known_hosts.
        hosts = self.home / 'known_hosts'
        own = ['-o', f'UserKnownHostsFile={hosts}']
        code, seen = self.terminal([*own, 'shop', 'echo', 'in'], [('(yes/no', 'yes\n')])
        self.assertEqual(code, 0, seen)
        # The same question must reach a person when a saved password answers ssh.
        self.keep_password('2')
        hosts.unlink()
        code, seen = self.terminal([*own, 'billing', 'echo', 'in'], [('(yes/no', 'yes\n')])
        self.assertEqual(code, 0, seen)

    # Copying

    def test_copy_programs(self):
        self.keep_password('2')
        source = self.home / 'a file.txt'
        source.write_text('content')
        for server in ['shop-web', 'billing']:
            self.cli('scp', '-q', str(source), f'{server}:/tmp/scp.txt', code=0)
            self.cli('scp', '-q', f'{server}:/tmp/scp.txt', str(self.home / 'back.txt'), code=0)
            self.assertEqual((self.home / 'back.txt').read_text(), 'content')
            self.cli('rsync', '-a', str(source), f'{server}:/tmp/rsync.txt', code=0)
            self.assertEqual((self.remote / 'tmp/rsync.txt').read_text(), 'content')
            self.assertIn('hello.txt', self.cli('sftp', '-q', '-b', '-', server, data='ls /\n', code=0).stdout)
        self.assertIn('hello.txt', self.cli('with', 'rsync', 'shop-web:/', code=0).stdout)

    # Scripts and agents

    def test_run_as_json_reuses_the_connection(self):
        first = json.loads(self.cli('run', '--json', 'shop', 'echo out; echo err >&2; exit 4', code=4).stdout)
        self.assertEqual((first['exit_code'], first['stdout'], first['stderr']), (4, 'out\n', 'err\n'))
        self.assertEqual(len(list((self.home / 'run/zeravi').iterdir())), 1)
        begin = time.monotonic()
        self.cli('run', 'shop', 'true', code=0)
        self.assertLess(time.monotonic() - begin, 1)
        self.assertEqual(json.loads(self.cli('run', '--json', 'shop', 'cat', data='x', code=0).stdout)['stdout'], 'x')
        slow = json.loads(self.cli('run', '--json', '--timeout', '1', 'shop', 'echo a; sleep 9', code=124).stdout)
        self.assertEqual((slow['timed_out'], slow['stdout']), (True, 'a\n'))
        self.assertIn('Closed Shop Web', self.cli('disconnect', code=0).stdout)

    def test_agents_only_reach_allowed_servers(self):
        self.assertIn('Only a person', self.cli('agents', 'allow', 'shop', code=2).stderr)

        def ask(*calls):
            lines = [{'jsonrpc': '2.0', 'id': 0, 'method': 'initialize', 'params': {'protocolVersion': '2025-06-18'}},
                     {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
                     {'jsonrpc': '2.0', 'id': 99, 'method': 'tools/list'}]
            lines += [{'jsonrpc': '2.0', 'id': i, 'method': 'tools/call', 'params': {'name': name, 'arguments': given}}
                      for i, (name, given) in enumerate(calls, 1)]
            answers = {a['id']: a for a in map(json.loads, self.cli(
                'mcp', data='\n'.join(map(json.dumps, lines)) + '\n', code=0).stdout.splitlines())}
            self.assertEqual(answers[0]['result']['protocolVersion'], '2025-06-18')
            self.assertEqual(len(answers[99]['result']['tools']), 6)
            return [(answers[i]['result']['isError'], answers[i]['result']['content'][0]['text'])
                    for i in range(1, len(calls) + 1)]

        self.assertTrue(ask(('list_servers', {}))[0][0])
        code, seen = self.terminal(['agents', 'allow', 'shop'], [])
        self.assertEqual(code, 0, seen)
        local = self.home / 'up.txt'
        local.write_text('sent')
        listed, ran, denied, bad = ask(
            ('list_servers', {}), ('run_command', {'server': 'shop-web', 'command': 'echo hi; exit 5'}),
            ('run_command', {'server': 'billing', 'command': 'true'}), ('read_file', {'server': 'shop-web'}))
        self.assertEqual([s['name'] for s in json.loads(listed[1])], ['shop-web'])
        self.assertNotIn('127.0.0.1', listed[1])
        self.assertEqual(json.loads(ran[1]), {'exit_code': 5, 'stdout': 'hi\n', 'stderr': ''})
        self.assertTrue(denied[0] and bad[0])
        path, text = "/tmp/it's $HOME.txt", 'one\n"two" $x ü\n'
        shutil.rmtree(self.home / 'down', True)
        self.assertEqual(ask(('write_file', {'server': 'shop', 'path': path, 'content': text}))[0][0], False)
        self.assertEqual((self.remote / path[1:]).read_text(), text)
        os.chmod(self.remote / path[1:], 0o600)
        self.assertEqual(ask(('write_file', {'server': 'shop', 'path': path, 'content': 'new'}))[0], (False, 'Wrote 3 bytes.'))
        self.assertEqual((self.remote / path[1:]).stat().st_mode & 0o777, 0o600)
        self.assertEqual([f.name for f in (self.remote / 'tmp').glob("it's*")], ["it's $HOME.txt"])
        read, missing, up = ask(('read_file', {'server': 'shop', 'path': path}), ('read_file', {'server': 'shop', 'path': '/none'}),
                                ('upload', {'server': 'shop', 'local_path': str(local), 'remote_path': '/tmp/up.txt'}))
        self.assertEqual((read, missing[0], up[0]), ((False, 'new'), True, False), up)
        self.assertEqual(ask(('download', {'server': 'shop', 'remote_path': '/tmp/up.txt', 'local_path': str(self.home / 'down')}))[0][0], False)
        self.assertEqual((self.home / 'down').read_text(), 'sent')
        log = self.cli('agents', 'log', code=0).stdout
        self.assertIn('echo hi; exit 5', log)
        self.assertEqual((self.home / 'state/zeravi/agents.log').stat().st_mode & 0o777, 0o600)

    def test_add_and_list(self):
        self.cli('add', 'New One', f"tester@127.0.0.1:{self.fixture['port']}", '-i', self.fixture['keyPath'],
                 '--group', 'Lab', code=0)
        self.assertEqual(self.cli('new-one', 'echo yes', code=0).stdout, 'yes\n')
        self.assertIn('already exists', self.cli('add', 'new one', 'a@b', code=2).stderr)
        self.assertEqual(self.cli('add', 'broken', 'nohost').returncode, 2)
        listed = {s['name']: s for s in json.loads(self.cli('list', '--json', code=0).stdout)}
        self.assertEqual((listed['new-one']['group'], listed['new-one']['sign_in']), ('Lab', 'key'))
        self.assertNotIn(self.fixture['keyPath'], json.dumps(listed))

    def test_completion(self):
        script = self.cli('completion', 'bash', code=0).stdout + '''
          PATH=%s:$PATH; COMP_WORDS=(zeravi run sh); COMP_CWORD=2; _zeravi; echo "${COMPREPLY[@]}"
          COMP_WORDS=(zeravi bi); COMP_CWORD=1; _zeravi; echo "${COMPREPLY[@]}"''' % (ROOT / 'cli')
        done = subprocess.run(['bash', '-c', script], env=self.env, capture_output=True, text=True)
        self.assertEqual(done.stdout, 'shop-web\nbilling\n', done.stderr)


if __name__ == '__main__':
    unittest.main()
