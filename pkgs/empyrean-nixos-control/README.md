# Empyrean Control Center

Called Empyrean NixOS Control until 2026-12-25. Package, command, service and
data folder keep the old names, so nothing you have is lost.

The desktop app that shows, changes and looks after this computer. It does what
`manage` does, plus live stats, history, health checks, the Blueprint (the whole
config as a map you can edit),
storage, backups, security, the sandbox account and gaming.

`nix-manage.sh` stays. It is the way in when there is no desktop.

Turned on by `arctic.apps.control.enable`. Module: `modules/nixos/apps/control.nix`.

## The parts

```
  window (PySide6 + QML)          empyrean-control
        |  JSON lines over a socket only this user can open
  engine (Python, no Qt)          empyrean-control engine   [user service]
        |  pkexec: the password, every time
  helper (root, ~100 lines)       /nix/store/...-empyrean-control-helper
```

| Part | Where | Job |
|---|---|---|
| Engine | `empyrean_control/engine/` | Samples, remembers, checks, runs jobs. Always on. |
| Window | `empyrean_control/ui/`, `qml/`, `pages/` | Draws. Holds no data of its own. |
| Helper | `data/helper.py` | The only code that runs as root. |

The engine is separate from the window so that history has no gaps when the
window is closed, and a build goes on when you close it.

Measured 2026-12-24 on this computer:

| | Memory | Processor (one core) |
|---|---|---|
| Engine, nobody watching (samples every 10 s) | 37 MB | 0.14% |
| Engine, window open (samples every 2 s) | 38 MB | 6.2% |
| Window hidden in the tray | 127 MB | 0% |
| Window open on Home | 178 MB | 3% |

## Rules that keep it safe

1. **Actions are a fixed list** (`ACTIONS` in `engine/jobs.py`). The window names
   an action. It can never send a command.
2. **The helper accepts fixed verbs only.** It activates a system only if the
   path is a valid store path named after this host. No shell, and `python3 -I`
   ignores the caller's environment.
3. **The password is asked every time.** The polkit rule is `auth_admin`, never
   `auth_admin_keep`, and only for the active local session. The one exception is
   `arctic.apps.control.passwordlessCleanup`: deleting generations, cleaning, the
   disk check and clearing failed markers. Those cannot put new code on the system.
4. **Review before apply.** "Build" runs as you and changes nothing. "Apply" uses
   exactly the build you were shown, not a new one.
5. **Config edits are tried on a copy first.** The files are written only when the
   whole system evaluates with the edits, and only if nobody changed them
   meanwhile. The last save can be undone. Secret settings (passwords, hashes,
   tokens) are never shown in a control or changed by one.
6. **Things that need typing open a real terminal**: backup password, Proton
   sign-in, sandbox reset. The app never sees a password.
7. **QML has no network.** `Offline` in `ui/app.py` blocks every non-local request.
   The only part that goes online is Claude, through Claude Code (below).
8. **Exit code 4 from a switch means "applied, but a unit complained".** It is
   shown as a warning, not a failure (this happened on 2026-12-23).

## The Blueprint

`pages/config/`, `engine/nixfile.py`, `engine/blueprint.py`, `qml/Empyrean/Plan.qml`.

Nothing in it is a hand-written list of settings. It reads the config itself:

- `nixfile.py` parses each `.nix` file with tree-sitter and knows every value's
  exact place, so an edit replaces those characters and nothing else. Comments
  and layout stay.
- `blueprint.py` sorts files into areas (`AREAS`), names them (`NAMES`), and turns
  a list of edits into new file texts (`plan`). `save` checks and writes them.
- Option types, defaults and descriptions come from evaluating the flake, system
  and home-manager both.
- `Plan.qml` holds unsaved changes, so they survive a page change.

A value that is computed (`if`, `map`, `cfg.x ++ [ ]`) gets no control, only its
code. A new module file shows up by itself; add it to `NAMES` for a nicer name.

A program already running as you can do anything you can do without a password,
with or without this app. These rules are about not adding a way to root.

## Claude

`pages/claude/`, `engine/claude.py`. The engine runs the installed `claude`
program (`-p`, JSON lines both ways) in the config folder, with the EMPYREAN
folder added. It uses the account Claude Code is signed in to; this app holds no key.

- **What it knows:** `BRIEF` in `claude.py`, plus `empyrean-control look <topic>`,
  which reads what the engine knows and is the one command allowed without asking.
  A new topic is a line in `LOOK` (`engine/server.py`) and a `call_*` that only reads.
- **What it may do:** Claude Code decides what needs asking; the question becomes a
  card. "Allow for this chat" is sent as a session rule, never written to
  `~/.claude/settings.json`. There is no "skip all permissions" mode on purpose.
- MCP servers are left out (`--strict-mcp-config`): they cost tokens on every message.
- The process closes after 15 idle minutes and resumes with the next message.
- If the messages change shape in a new Claude Code, start with `hear()`.

## The EMPYREAN pages

`pages/empyrean/`, `engine/site.py`. Serves `~/EMPYREAN` at `http://localhost:5500`
and reloads open pages on save.

- **Keep that exact address.** It is the one VS Code's Five Server opens, and the
  browser stores the K/R/N marks per address (`localhost` and `127.0.0.1` differ).
- If Five Server already has the port, the page uses it instead of starting its own.
- Every connection's owner is looked up in `/proc/net/tcp`: other accounts get 403.

## Add a page

Make a folder with two files:

```
~/.config/empyrean-control/plugins/hello/page.json
~/.config/empyrean-control/plugins/hello/Page.qml
```

```json
{ "title": "Hello", "icon": "sparkles", "about": "My first page", "find": "extra search words" }
```

```qml
import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    title: "Hello"
    intro: "A page of my own."
    Fetch { id: got; call: "accounts" }
    Panel {
        title: "Accounts"
        Repeater {
            model: got.value || []
            Line {
                required property var modelData
                title: modelData.name
                Label { text: modelData.active ? "logged in" : "away"; color: Theme.mute }
            }
        }
    }
    Empty { fetch: got }
}
```

Switch it on under **Preferences**. It is off until then because a page runs with
the app's rights. Only add pages you wrote or read.

Built-in pages use the same two files in `empyrean_control/pages/`, plus `group`
and `order` in `page.json` for the sidebar.

- What a page can ask for: the `call_*` methods in `engine/server.py`.
- What it can start: `App.run("<action>", {})` with a name from `ACTIONS`.
- Icons: names in `qml/Empyrean/Icons.js`. To add one, edit `NAMES` in
  `data/make-icons.py` and run it with Lucide's font file.
- Colours and sizes: `qml/Empyrean/Theme.qml`, taken from
  `~/EMPYREAN/0-root/empyrean-theme.css`.

Two QML traps, each hit once:

- A `Label` delegate must not declare `required property string text`. It hides
  the real property and the row draws blank. A test guards this.
- `top`, `bottom`, `left` and `right` are taken on Qt Quick items (functions too), and a property named `on...` reads as a signal
  handler.

## Add an action

Add an entry to `ACTIONS` and a `do_<name>` method next to the others. If it
needs root, it also needs a verb in `data/helper.py`. Keep the verb exact: no
free-form arguments.

## Test

`nix build .#empyrean-nixos-control` runs all the tests. While working on it, run
from this folder with `pyside6`, `psutil` and `pytest` available:

```
python -m pytest -q                      # about 4 seconds
python -m empyrean_control engine        # an engine from source
python tests/shots.py OUTDIR 1280x840    # a picture of every page, fails on QML warnings
```

Set these first, or a test engine shares the real one's socket and history:

| Variable | Replaces |
|---|---|
| `EMPYREAN_CONTROL_DATA` | `~/.local/share/empyrean-control` |
| `EMPYREAN_CONTROL_GRAMMAR` | required from source: `$(nix eval --raw .#empyrean-nixos-control.grammar)` |
| `EMPYREAN_CONTROL_RUNTIME` | `$XDG_RUNTIME_DIR/empyrean-control` |
| `EMPYREAN_CONTROL_PLUGINS` | `~/.config/empyrean-control/plugins` |
| `EMPYREAN_CONTROL_FLAKE` / `_HOST` | the config folder / the host name |
| `EMPYREAN_CONTROL_PROJECT` / `_PORT` | the EMPYREAN folder / its port |

Admin actions are refused when running from source, because there is no helper.

## Where it keeps things

| Path | What |
|---|---|
| `~/.local/share/empyrean-control/history.sqlite3` | 90 days of machine history, 30 days per app |
| `~/.local/share/empyrean-control/candidate` | keeps the waiting build from being garbage collected |
| `~/.local/share/empyrean-control/flake.lock.before-update` | what "Undo the last update" puts back |
| `~/.local/share/empyrean-control/chats/` | the last 60 Claude chats, as shown (Claude Code keeps its own copy in `~/.claude`) |
| `~/.config/empyrean-control/settings.json` | window preferences |
| `$XDG_RUNTIME_DIR/empyrean-control/engine.sock` | the socket |

## When something is wrong

```
empyrean-control status                              # ask the engine from a terminal
journalctl --user -u empyrean-control-engine -b      # its log
systemctl --user restart empyrean-control-engine     # also how to load a new version
```

The engine does not restart by itself after a switch, so that an apply started
from the app cannot kill the app halfway. The new version loads at the next login.

## Later: the local AI as a page

Claude has a page. The model in `~/EMPYREAN/empyrean-ai` does not, only a button
in Preferences. It nearly fills this card's 8 GB, so it must load on demand and
unload when idle, never while a game runs.
