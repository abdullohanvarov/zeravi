# Architecture

Zeravi runs entirely on the desktop. `dartssh2` connects to the server, SFTP handles
files, and ordinary commands over SSH collect metrics and manage services. There is no
backend and no agent on the server.

| Location | Responsibility |
| --- | --- |
| `lib/data` | Profiles, snippets, tunnels, preferences, SQLite store, SSH config parser |
| `lib/services/remote_session.dart` | One SSH/SFTP connection: trust, commands, file operations |
| `lib/services/server_monitor.dart` | Metric probe, parsing, history and polling |
| `lib/services/server_admin.dart` | systemd, Docker, ports and logs |
| `lib/services/tunnels.dart` | Local port forwards |
| `lib/services/file_transfer.dart` | Recursive copies with preflight and staging |
| `lib/services/credentials.dart` | System keyring access |
| `lib/state` | `AppModel`, one `ServerSession` per open server, terminals, transfer queue |
| `cli/zeravi` | Terminal command and MCP server. Python 3 standard library only |
| `lib/ui` | Widgets. `kit.dart` is the single Material import, `theme.dart` holds the colours, `logo.dart` the mark and tile pattern |

State lives in `ChangeNotifier`s. A `ServerSession` outlives its connection, so tabs,
open documents and the current folder survive a reconnect. The state layer asks for
input (trust, passwords, confirmations) through the `AppPrompts` interface, which keeps
it testable without a window.

## Security

- Unknown host keys need explicit trust. A changed key blocks the connection until the
  user forgets the old one on purpose.
- With a jump host, the target is still authenticated end to end inside the tunnel.
- Passwords and passphrases go to the keyring only when the user asks for it. The
  database holds key file paths, never key contents.
- Every remote path or name is quoted before it reaches a shell command.
- Tunnels listen on the loopback interface only.

## Terminal command

`cli/zeravi` reads the same database and keyring item as the app and starts the system's
OpenSSH programs. `cli/shims/ssh` points back at it, so scp, rsync and git resolve saved
names too. Host keys approved in the app are enforced through `KnownHostsCommand`.
Saved passwords travel only from the keyring to `ssh`, through `SSH_ASKPASS`.

## Files

Uploads and downloads check for collisions first, copy to a temporary name and rename
when complete. The editor compares the server's copy before it saves. Keys are unlocked
in a background isolate, because the work is deliberately slow.

Dragging out to a file manager downloads a complete copy, then hands over its address.
Those copies are cleaned up after 24 hours.

## Data

`zeravi.sqlite` is in the application data directory
(`~/.local/share/com.example.zeravi` on Linux). Databases from 0.2 are upgraded in place.
