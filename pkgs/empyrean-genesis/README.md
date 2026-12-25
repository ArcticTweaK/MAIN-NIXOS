# Empyrean Genesis

A light code editor for this computer: C++ on the engine of KDE's Kate
(KTextEditor), with Konsole as the terminal. No web browser inside, and nothing
is sent anywhere unless you start Claude.

| Key | What it does |
|---|---|
| F5 / Shift+F5 | run the open file / stop it |
| F7 | check the file now (the only check C# has: it builds the project) |
| Ctrl+P | go to a file |
| Ctrl+Shift+F | search in all files |
| Ctrl+Shift+E / M | file list / problems |
| Ctrl+` | terminal |
| Ctrl+Shift+A | Claude, in the open folder |
| Ctrl+Shift+K | put the selected lines in Claude's prompt; you type the question |

Files save when you leave the window, press F5, search or open Claude. If a file
changed on disk while you were editing it, saving stops until you choose.

## Add or change a language

**Run → Change how languages run…** makes your own copy at
`~/.config/empyrean-genesis/languages.json`. An entry there replaces the shipped
one with the same `name`. No rebuild, only a restart of Genesis.

- `run`: a shell command for F5. `check`: a command that prints problems.
- `live`: check while you type. Leave it off when checking runs project code.
- `errors`: a pattern with the groups `file`, `line`, `text`, and maybe `col`, `level`.
- Commands can use `$FILE`, `$DIR`, `$ROOT` (open folder), `$NAME`, `$OUT` (an empty
  folder for output), `$LIVE` (a copy with your unsaved text), `$PROJECT` (the
  .csproj), and for Java `$CLASS` and `$SRC`. Always put them in double quotes.

## The code

| File | Job |
|---|---|
| `src/languages.*` | commands, variables, reading errors |
| `src/problems.*` | wavy lines and messages in the text |
| `src/terminal.*` | one Konsole terminal |
| `src/window.*` | the window: files, search, run, Claude |
| `data/` | languages, colours, icon |
| `tests/tests.cpp` | runs in the build; the terminal tests need a desktop and are skipped there |

Settings: `~/.config/empyrean-genesisrc`.

C# uses the system's .NET on purpose: a copy downloaded into the home folder
(`dotnetup`) comes first on PATH here and cannot start on NixOS. C and C++ need
`gcc`, which is only on PATH inside a dev shell.
