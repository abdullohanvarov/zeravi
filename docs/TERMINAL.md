# Terminal and AI agents

`zeravi` is a thin layer over the OpenSSH programs on your computer. It fills in the
address, port, user, key, jump host, trusted host key and saved password of a server you
saved in Zeravi. Everything else is plain ssh.

## Everyday use

| Command | What it does |
| --- | --- |
| `zeravi` | Pick a server and open a shell |
| `zeravi web` | Open a shell on the server called "web" |
| `zeravi web uptime` | Run one command |
| `zeravi web -L 5432:localhost:5432 -N` | Use any ssh option, here a tunnel |
| `zeravi scp`, `sftp`, `rsync` | Copy files, with `web:/path` for the server |
| `zeravi with git clone web:/srv/repo` | Run any program that uses ssh |
| `zeravi list` | Show saved servers |
| `zeravi add web root@203.0.113.7 -i ~/.ssh/id_ed25519` | Save a server |
| `zeravi password web` | Check a password and save it in the keyring |

Case does not matter in names, spaces can be dashes, and the first few letters are enough
when only one server matches. Options you type win over what is saved. `zeravi ssh` takes
exactly what ssh takes, including servers that are not saved.

Bash completion is installed with the app. For zsh, add
`source <(zeravi completion zsh)` to `~/.zshrc`.

## Scripts

`zeravi run` never asks questions. It returns the exit code of the command, and keeps the
connection open for five minutes, so the next command starts at once.

```sh
zeravi run web 'df -h /'
zeravi run --json --timeout 30 web 'systemctl is-active caddy'
```

With `--json` it prints `server`, `exit_code`, `timed_out`, `seconds`, `stdout` and
`stderr`. Exit code 255 means that the connection failed, 124 that time ran out.

## AI agents

1. Choose the servers, in your own terminal: `zeravi agents allow web`
2. Connect the agent. For Claude Code:

   ```sh
   claude mcp add --scope user zeravi -- zeravi mcp
   ```

   For other agents, add an MCP server with the command `zeravi` and the argument `mcp`.

The agent can list the allowed servers, run commands, read and write files, upload and
download. It is given names, never addresses, passwords or keys. `zeravi agents log` shows
what it did, and `zeravi agents deny web` ends its access.

What this does not do:

- An allowed agent can do whatever that server's user can do. For less power, save a
  second server entry with a limited user and allow only that one.
- The list covers MCP. An agent that can run commands in your own shell acts as you: it
  can call `zeravi run`, and could read your key files or keyring by itself. Limit such an
  agent with its own permission settings.
