# The command line

Since 1.2.0. `awake-and-online` without arguments opens the app, as before. With one of these words it talks to the app on your Mac:

| Command | What it does |
|---|---|
| `awake-and-online run -- COMMAND` | Runs a command in a session of its own. The session ends with the command and records its exit status |
| `awake-and-online start` | Starts a session with the settings of the app |
| `awake-and-online status` | Describes the running session |
| `awake-and-online stop` | Ends the session, never a command |
| `awake-and-online help`, `--version` | Help, version |

`run` and `start` open the app if it isn't running, and take `--name "a name"`.

Homebrew installs the command. If you built the app yourself, use its full path, or an alias:

```sh
alias awake-and-online=/Applications/AwakeAndOnline.app/Contents/MacOS/AwakeAndOnline
```

## Examples

**A long build.** The report says when it ended, with which status, and whether the Mac slept meanwhile.

```sh
awake-and-online run --name "release build" -- make release
```

**Several steps.** `run` takes one command, so give a shell the whole line. Without it, everything after `&&` runs outside the session.

```sh
awake-and-online run --name "test and build" -- sh -c 'make test && make release'
```

**A copy to another disk.**

```sh
awake-and-online run --name "photo backup" -- rsync -a ~/Pictures/ /Volumes/Backup/Pictures/
```

**Do something with the result.** `run` returns the status of the command.

```sh
if awake-and-online run -- ./export.sh; then echo "finished"; else echo "failed or not started"; fi
```

**A coding agent or another interactive tool,** such as Claude Code or Codex. It keeps the terminal, so typing, colours and Ctrl-C work as usual. The session ends when you quit the tool, not when it finishes answering.

```sh
awake-and-online run --name "agent" -- claude
```

**Something that already runs.** Choose *Task* in the menu and then the app or command. Its exit is recorded, but not its status: macOS tells that only to the program that started it.

## Exit codes

| Command | Code | Meaning |
|---|---|---|
| `run` | that of the command | The command ran. If a signal ended it, `run` ends with the same signal |
| | 125 | There was no session, for example because one is running already. The command didn't run |
| | 126, 127 | The command can't be run, or wasn't found |
| `status` | 0, 3 | A session is running, or none |
| `start`, `stop` | 0, 1 | Done, or failed |
| all | 2 | Wrong usage |

## Good to know

- **One session at a time.** A running session is never replaced. Stop it first, or choose the task in the menu.
- **What still ends a `run` session early:** *Stop* and the battery limit. The command goes on, but the Mac may then sleep. The duration and the low-activity rule don't apply.
- **An exit isn't success.** A status of 0 is what the command reported, nothing more.
- **Closing the lid still puts the Mac to sleep,** and the command waits until it wakes.
- **Only the name of the command is stored,** never its arguments, folder, environment or output. A name you give with `--name` is stored, so don't put a password there.
- Anything that runs as you can start or stop a session this way. It can't make the app run something.

How the exit is noticed, and what can't be seen: [How it measures](MEASUREMENTS.md#tasks).
