# Zeravi

A desktop SSH client for people who look after Linux servers. Terminals, files, a
code editor, services, containers, tunnels and live metrics sit in one window, and
nothing has to be installed on the server.

![The list of saved servers](docs/images/servers.png)

![Server overview with a terminal beside it](docs/images/overview.png)

*Screenshots use a disposable test server.*

## What it does

**Servers**
- Several servers open at once, with groups, colour labels and favourites.
- Import from `~/.ssh/config`; key or password sign-in; jump hosts.
- Passwords and passphrases can be kept in the system keyring. They are never
  written to Zeravi's own database.
- Host fingerprints are confirmed on first use and checked every time after that.
- Reconnects by itself when a connection drops.

**Terminal**
- Tabs per server, docked right or below, or maximized. Search, rename, save output.
- Snippets: saved commands you can run from the palette or the terminal.

**Files and editor**
- Browse, filter, sort, bookmark, rename, copy, move, delete, change permissions,
  compress, extract and search a whole folder tree.
- Drag files in from your file manager and out to it.
- Transfers queue with progress, speed and cancel.
- Tabbed editor with syntax colouring, find and replace, and a warning when the
  file changed on the server. Open folders in VS Code with Remote - SSH.

**Server**
- Overview: CPU, memory, network, disks and the busiest processes.
- Processes: sort, filter, stop or kill.
- Services: start, stop, restart, enable and read logs of systemd units.
- Containers: start, stop, restart, logs and a shell for Docker containers.
- Network: listening ports, and tunnels that bring a private port to this computer.

![Editing a file next to a terminal](docs/images/editor.png)

## In the terminal

The `zeravi` command uses the same saved servers, keys, passwords and jump hosts:

```sh
zeravi                                  # pick a server
zeravi web                              # open a shell
zeravi web systemctl status caddy       # run a command
zeravi web -L 5432:localhost:5432 -N    # any ssh option works
zeravi scp backup.sql web:/tmp/         # also sftp, rsync, git, sshfs
```

AI agents can use the servers you choose, without seeing a password or key.
See [Terminal and AI agents](docs/TERMINAL.md).

## Shortcuts

| Shortcut | Action |
| --- | --- |
| Ctrl+K, or Ctrl+Shift+P in a terminal | Command palette |
| Ctrl+1 to Ctrl+6 | Switch section |
| Ctrl+` | Show or hide the terminal |
| Ctrl+Shift+T | New terminal in the current folder |
| Ctrl+Shift+F / C / V | Search, copy, paste in the terminal |
| Ctrl+B | Collapse the section list |
| Ctrl+, | Settings |
| Ctrl+S / Ctrl+F | Save, find in the editor |
| Ctrl+L / Ctrl+F / Ctrl+H | Path, filter, hidden files in the file list |
| F2, Delete, Ctrl+C / X / V | Rename, delete, copy, cut, paste files |
| Alt+Left / Alt+Right, F5 | Back, forward, refresh |

## Build

Tested on Debian 13 with Flutter 3.50.3. Linux is the only supported platform; the
other platform folders are Flutter scaffolding.

```sh
sudo apt install clang cmake ninja-build pkgconf lld libgtk-3-dev libsecret-1-dev
flutter pub get
flutter run -d linux
```

To install it, see [packaging](docs/PACKAGING.md).

## Test

```sh
flutter analyze
flutter test
python3 test/cli_test.py
```

The SSH tests need a server. `tool/test_ssh_server.py` starts one on the loopback
interface with throwaway keys. It needs `python3-asyncssh` and `bubblewrap`, and runs
commands inside a sandbox that cannot see your files. It prints the path of a JSON file:

```sh
python3 tool/test_ssh_server.py
flutter test --dart-define=SSH_FIXTURE=/printed/path/fixture.json test tool/preview_test.dart
```

The preview test also writes screenshots to `build/previews/`.

## Good to know

- Managing services needs root or `sudo` without a password prompt. Zeravi tells you
  when the server refuses.
- Downloads by drag are prepared as a complete local copy first, so large ones take a
  moment before the file manager receives them.
- Copies skip symbolic links and do not carry over permissions.
- Interrupted transfers start again from the beginning.

[Architecture and data handling](docs/ARCHITECTURE.md)

Made by [Abdulloh Anvarov](https://anvarov.me). More about [Zeravi](https://anvarov.me/zeravi).
