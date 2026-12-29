"""Loopback SSH/SFTP fixture for integration tests and previews.

Needs asyncssh and bubblewrap. Commands run for real, but only inside a
bubblewrap sandbox without network or access to this computer's files: its root
is a temporary folder, and /usr is read-only. systemctl, docker, ss and sudo are
small stand-ins with synthetic data. Everything is deleted when it stops.

Usage: test_ssh_server.py [port]   Prints the path of a fixture.json file.
"""
import asyncio
import fcntl
import json
import os
from pathlib import Path
import pty
import signal
import struct
import sys
import tempfile
import termios

import asyncssh

FAKES = {
    'sudo': '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n',
    'systemctl': r'''#!/bin/sh
state=/opt/fixture/state
case "$1" in
  list-units)
    worker=$(cat $state/worker 2>/dev/null || echo "failed failed")
    cat <<EOF
caddy.service            loaded active   running Caddy web server
cron.service             loaded active   running Regular background program processing daemon
docker.service           loaded active   running Docker Application Container Engine
invoice-worker.service   loaded $worker  Invoice queue worker
postgresql.service       loaded active   exited  PostgreSQL RDBMS
redis-server.service     loaded active   running Advanced key-value store
ssh.service              loaded active   running OpenBSD Secure Shell server
ufw.service              loaded inactive dead    Uncomplicated firewall
EOF
    ;;
  restart|start) mkdir -p $state; echo "active running" > $state/worker ;;
  stop) mkdir -p $state; echo "inactive dead" > $state/worker ;;
  *) exit 0 ;;
esac
''',
    'journalctl': '''#!/bin/sh
echo "2026-12-28T09:14:02+0000 web-01 worker[812]: starting queue consumer"
echo "2026-12-28T09:14:05+0000 web-01 worker[812]: error: could not reach redis, retrying"
echo "2026-12-28T09:14:09+0000 web-01 worker[812]: connected, 14 jobs waiting"
''',
    'docker': r'''#!/bin/sh
case "$1" in
  ps) cat <<'EOF'
{"ID":"aaaaaaaaaaaaaaaaaaaaaaaa","Names":"shop-web","Image":"node:22-alpine","State":"running","Status":"Up 6 days","Ports":"127.0.0.1:3000->3000/tcp"}
{"ID":"bbbbbbbbbbbbbbbbbbbbbbbb","Names":"shop-db","Image":"postgres:17","State":"running","Status":"Up 6 days","Ports":"5432/tcp"}
{"ID":"cccccccccccccccccccccccc","Names":"nightly-report","Image":"shop/report:latest","State":"exited","Status":"Exited (0) 9 hours ago","Ports":""}
EOF
  ;;
  logs) echo "listening on :3000" ;;
  *) exit 0 ;;
esac
''',
    'ss': r'''#!/bin/sh
cat <<'EOF'
tcp LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:* users:(("postgres",pid=640,fd=6))
tcp LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=512,fd=3))
tcp LISTEN 0 4096 *:443 *:* users:(("caddy",pid=701,fd=8))
tcp LISTEN 0 511 127.0.0.1:6379 0.0.0.0:* users:(("redis-server",pid=655,fd=6))
EOF
''',
    'uname': '#!/bin/sh\n[ "$1" = -n ] && echo web-01 || echo "Linux 6.8.0-test"\n',
}


def populate(remote):
    tools = remote / 'opt' / 'fixture' / 'bin'
    tools.mkdir(parents=True)
    for name, body in FAKES.items():
        (tools / name).write_text(body)
        (tools / name).chmod(0o755)
    for name in ['folder', 'tmp', 'srv', 'etc', 'usr', 'proc', 'dev']:
        (remote / name).mkdir(exist_ok=True)
    for link, target in {'bin': 'usr/bin', 'lib': 'usr/lib', 'lib64': 'usr/lib64'}.items():
        (remote / link).symlink_to(target)
    (remote / 'etc' / 'os-release').write_text('PRETTY_NAME="Ubuntu 24.04 LTS"\n')
    (remote / 'etc' / 'passwd').write_text(f'tester:x:{os.getuid()}:{os.getgid()}::/:/bin/bash\n')
    (remote / 'hello.txt').write_text('Hello from the test server!\n')
    (remote / 'binary.bin').write_bytes(b'\x00\x01\xff')


def sandbox(remote, *command):
    return ['bwrap', '--die-with-parent', '--unshare-all', '--clearenv',
            '--bind', str(remote), '/', '--ro-bind', '/usr', '/usr',
            '--proc', '/proc', '--dev', '/dev', '--chdir', '/',
            '--setenv', 'PATH', '/opt/fixture/bin:/usr/bin', '--setenv', 'HOME', '/',
            '--setenv', 'TERM', 'xterm-256color', '--setenv', 'PS1', r'tester@web-01:\w\$ ',
            *command]


async def execute(remote, process):
    child = await asyncio.create_subprocess_exec(
        *sandbox(remote, 'sh', '-c', process.command),
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)

    async def feed():
        try:
            while data := await process.stdin.read(65536):
                child.stdin.write(data)
                await child.stdin.drain()
        except (OSError, asyncssh.Error):
            pass
        child.stdin.close()

    async def pump(source, target):
        while data := await source.read(65536):
            target.write(data)
            await target.drain()

    feeding = asyncio.create_task(feed())
    try:
        await asyncio.gather(pump(child.stdout, process.stdout), pump(child.stderr, process.stderr))
        await child.wait()
    except (OSError, asyncssh.Error):
        child.kill()
    feeding.cancel()
    process.exit(child.returncode)


async def interactive(remote, process):
    master, slave = pty.openpty()

    def resize(width, height):
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', height or 24, width or 80, 0, 0))

    resize(*process.term_size[:2])
    child = await asyncio.create_subprocess_exec(
        *sandbox(remote, 'bash', '--norc', '--noprofile', '-i'),
        stdin=slave, stdout=slave, stderr=slave, start_new_session=True,
        preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))
    os.close(slave)
    loop = asyncio.get_running_loop()

    def output():
        try:
            data = os.read(master, 65536)
        except OSError:
            data = b''
        if data:
            process.stdout.write(data)
        else:
            loop.remove_reader(master)

    async def feed():
        while True:
            try:
                data = await process.stdin.read(65536)
            except asyncssh.TerminalSizeChanged as change:
                resize(change.width, change.height)
                continue
            if not data:
                child.terminate()
                return
            os.write(master, data)

    loop.add_reader(master, output)
    feeding = asyncio.create_task(feed())
    await child.wait()
    await asyncio.sleep(.05)
    feeding.cancel()
    loop.remove_reader(master)
    os.close(master)
    process.exit(max(child.returncode, 0))


async def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    with tempfile.TemporaryDirectory(prefix='zeravi-ssh-') as temporary:
        root = Path(temporary)
        remote = root / 'remote'
        remote.mkdir()
        populate(remote)
        host_key = asyncssh.generate_private_key('ssh-ed25519')
        client_key = asyncssh.generate_private_key('ssh-ed25519')
        key_path = root / 'client_key'
        key_path.write_bytes(client_key.export_private_key())
        key_path.chmod(0o600)
        locked_path = root / 'locked_key'
        locked_path.write_bytes(client_key.export_private_key(passphrase='zeravi-test-only', rounds=16))
        locked_path.chmod(0o600)

        class Server(asyncssh.SSHServer):
            def begin_auth(self, username): return True
            def password_auth_supported(self): return True
            def validate_password(self, username, password):
                return username == 'tester' and password == 'zeravi-test-only'
            def public_key_auth_supported(self): return True
            def validate_public_key(self, username, key):
                return username == 'tester' and key == client_key.convert_to_public()
            def connection_requested(self, dest_host, dest_port, orig_host, orig_port):
                return dest_host in ('127.0.0.1', 'localhost')

        class Files(asyncssh.SFTPServer):
            def __init__(self, channel):
                super().__init__(channel, chroot=str(remote))

            def exit(self):
                # scp treats a missing exit status as a failure.
                self.channel.exit(0)

        async def handle(process):
            await (execute if process.command else interactive)(remote, process)

        server = await asyncssh.create_server(
            Server, '127.0.0.1', port, server_host_keys=[host_key],
            process_factory=handle, encoding=None,
            sftp_factory=Files)
        fixture = root / 'fixture.json'
        fixture.write_text(json.dumps({
            'port': server.get_port(), 'keyPath': str(key_path), 'lockedKeyPath': str(locked_path),
            'root': str(remote), 'fingerprint': host_key.get_fingerprint()}))
        print(str(fixture), flush=True)
        stop = asyncio.Event()
        asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, stop.set)
        try:
            await stop.wait()
        finally:
            server.close()


if __name__ == '__main__':
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
