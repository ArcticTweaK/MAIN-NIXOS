# Empyrean Code Editor

A light code editor for this computer: C++ on the engine of KDE's Kate
(KTextEditor), with Konsole as the terminal. No web browser inside, and nothing
is sent anywhere unless you start Claude.

It is called Genesis inside this repository (package, settings, command
`empyrean-genesis`), as it was on its first day.

| Key | What it does |
|---|---|
| Ctrl+Shift+P / Ctrl+P | every command / go to a file |
| F5 / Shift+F5 | run, debug when there are breakpoints, or continue / stop |
| Ctrl+F5 / Ctrl+Shift+F5 | run without debugging / restart debugging |
| F9, or a click left of the line number | breakpoint |
| F10 / F11 / Shift+F11 / F6 | step over / into / out / pause |
| Ctrl+Shift+D | Run and Debug: variables, watch, call stack, breakpoints |
| F12 or Ctrl+click / Alt+Left | where it is defined / back |
| Shift+F12 / F2 | everywhere it is used / rename everywhere |
| Ctrl+Shift+O / Ctrl+Shift+I | classes and methods in this file / format |
| Ctrl+D / Ctrl+Shift+L | also select the next / every same word |
| Ctrl+/ , Alt+Up, Alt+Down, Ctrl+Shift+K | comment, move, delete lines |
| Ctrl+Shift+E, F, G, M / Ctrl+B | files, search, Git, problems / side bar |
| Ctrl+` | terminal |
| Ctrl+Shift+A / Alt+K | Claude / put the selected lines in its prompt |
| F7 | check the file with the simple tool instead of the server |

Files save when you leave the window, press F5, search or open Claude. If a file
changed on disk while you were editing it, saving stops until you choose.

Suggestions and errors come from one language server per language, the kind VS
Code uses. It starts with the first file of its language and ends with the last.
Java and C# servers run the project's build files, so they stay off in folders
under `~/Downloads` or outside your home. When one is quiet, start the editor
with `GENESIS_TRACE=1` to see what it says.

Debugging works for Java, Python and C#, with the same kind of debuggers VS Code
uses. The program runs in the Run tab, so it can ask for input. While it stands
still: rest the mouse on a name to see its value, double-click a plain value to
change it, or type an expression in the debug console. Python uses the `.venv` of
the open folder when there is one.

With no file open, Claude fills the middle of the window. Opening a file moves it
to the side.

## Roblox

In a folder with a Rojo project (`default.project.json`):

- **Suggestions know the game**, such as `ReplicatedStorage.Kit.Bank`, and every
  Roblox class. This only reads your files. The map of the game stays in a temporary
  folder, so no `sourcemap.json` appears in the project. With several projects it
  uses the one your file is in; shared code belongs to the game you were just in.
- **Syncing starts only when you choose it:** click **Rojo: off** at the bottom left
  (or Roblox → Sync with Roblox Studio), choose the project, then press Connect in
  Studio's Rojo plugin. It changes the place that is open in Studio, also while you
  play-test. It stops with Roblox → Stop syncing, when you open another folder, and
  when the editor closes.

The Rojo plugin in Studio and `rojo` here must have the same major version (7).

Not here yet: breakpoints with a condition, debugging C++ and JavaScript, and Unity.
VS Code has them.

## Add or change a language

**Run → Change how languages run…** makes your own copy at
`~/.config/empyrean-genesis/languages.json`. An entry there replaces the shipped
one with the same `name`. No rebuild, only a restart of the editor.

- `run`: a shell command for F5. `check`: a command that prints problems.
- `live`: check while you type. Leave it off when checking runs project code.
- `server`, `id`, `settings`: the language server, its name for the language, its
  settings. `project`: it runs the project's build files.
- `debug`: `java`, `python` or `dotnet`. `build` runs before debugging; for `dotnet`,
  `start` is the program itself.
- `errors`: a pattern with the groups `file`, `line`, `text`, and maybe `col`, `level`.
- Commands can use `$FILE`, `$DIR`, `$ROOT` (open folder), `$NAME`, `$OUT` (an empty
  folder for output), `$LIVE` (a copy with your unsaved text), `$PROJECT` (the
  .csproj), and for Java `$CLASS` and `$SRC`. Always put them in double quotes.

## The code

| File | Job |
|---|---|
| `src/languages.*` | commands, variables, reading errors |
| `src/server.*`, `src/smart.*` | talks to language servers; suggestions and hover text |
| `src/debugger.*` | talks to the debuggers (Debug Adapter Protocol); their page and console |
| `src/wire.h` | how both kinds of messages are packed |
| `src/foreground.cpp` | gives the terminal back after Python's debugger |
| `data/wait.cs` | lets a C# program wait in the terminal until its debugger holds it |
| `src/rojo.*` | the map of a Roblox game, and syncing with Studio |
| `src/git.*`, `src/chooser.*` | the Git page; the box for commands and files |
| `src/explorer.*` | the file list, its icons (vscode-icons, MIT) and the bar at the left |
| `engine/glide.patch` | makes Kate's engine glide, outline the block you are in, colour brackets and pin headers |
| `src/problems.*` | wavy lines and messages in the text |
| `src/terminal.*` | one Konsole terminal |
| `src/window.*` | the window: files, search, run, Claude |
| `data/` | languages, colours, icon |
| `tests/tests.cpp` | runs in the build; the terminal tests need a desktop and are skipped there |

Settings: `~/.config/empyrean-genesisrc`. Typing that is not saved yet is kept in
`~/.local/state/empyrean-genesis/unsaved` in case of a crash.

C# uses the system's .NET on purpose: a copy downloaded into the home folder
(`dotnetup`) comes first on PATH here and cannot start on NixOS. C and C++ need
`gcc`, which is only on PATH inside a dev shell.
