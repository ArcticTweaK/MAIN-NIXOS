import json
import subprocess
import sys
from pathlib import Path

import pytest

from empyrean_control import paths
from empyrean_control.engine import nixos, storage
from empyrean_control.engine.jobs import ACTIONS, Jobs, NixProgress

HOST = '''
{ config, lib, pkgs, ... }:
{
  # arctic.commented.out = true;
  arctic = {
    apps = {
      browsers = { enable = true; ladybird = false; }; # enable = false;
      list = [ { enable = true; } "a.b = true;" ];
      text = "enable = true; }";
      long = \'\'
        fake = true; ${lib.optionalString true "x = false;"} }
      \'\';
      computed = if true then true else false;
      forced = lib.mkForce true;
    };
    "quoted-name".on = true;
    disk.health.scrub.enable = false;
    twice.x = true;
  };
  arctic.twice.x = true;
  users = lib.mkIf true { hidden = true; };
}
'''


def test_reader_finds_only_plain_literals():
    found = {k: [v[2] for v in places] for k, places in nixos.booleans(HOST).items()}
    assert found == {
        "arctic.apps.browsers.enable": [True],
        "arctic.apps.browsers.ladybird": [False],
        "arctic.quoted-name.on": [True],
        "arctic.disk.health.scrub.enable": [False],
        "arctic.twice.x": [True, True],
    }


def test_edit_changes_one_word_only():
    after = nixos.with_boolean(HOST, "arctic.apps.browsers.ladybird", True)
    assert after == HOST.replace("ladybird = false", "ladybird = true")
    for name in ("arctic.twice.x", "arctic.apps.forced", "arctic.nope"):
        with pytest.raises(ValueError):
            nixos.with_boolean(HOST, name, False)


@pytest.fixture
def host_file():
    file = paths.host_file()
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(HOST)
    return file


NAME = "arctic.apps.browsers.ladybird"


def fake_options(file, override=None):
    def read():
        value = nixos.booleans(file.read_text())[NAME][0][2]
        return [{"name": NAME, "value": value if override is None else override}, {"name": "arctic.other", "value": value}]

    return read


def test_set_boolean_reports_what_follows(host_file, monkeypatch):
    monkeypatch.setattr(nixos, "options", fake_options(host_file))
    monkeypatch.setattr(nixos, "run_check", lambda: None)
    assert nixos.set_boolean(NAME, True) == {"changed": True, "side_effects": ["arctic.other"]}
    assert nixos.set_boolean(NAME, True)["changed"] is False


@pytest.mark.parametrize("breakage", ["ignored", "check"])
def test_failed_edit_puts_the_file_back(host_file, monkeypatch, breakage):
    def broken():
        raise RuntimeError("assertion failed")

    monkeypatch.setattr(nixos, "options", fake_options(host_file, False if breakage == "ignored" else None))
    monkeypatch.setattr(nixos, "run_check", broken if breakage == "check" else lambda: None)
    with pytest.raises(RuntimeError):
        nixos.set_boolean(NAME, True)
    assert host_file.read_text() == HOST
    assert list(host_file.parent.iterdir()) == [host_file]


NVD = """<<< /nix/store/a
>>> /nix/store/b
Version changes:
[U.]  #1  brave       1.100.62 -> 1.101.63
[D*]  #2  nvidia-x11  620.85 -> 595.112
Added packages:
[A.]  #1  restic  0.20.0
[A.]  #2  empyrean-backup  <none>
Removed packages:
[R.]  #1  zoom  6.1
Closure size: 3000 -> 3010 (20 paths added, 10 paths removed, delta +10, disk usage +161.3MiB).
"""


def test_compare_reads_nvd(monkeypatch):
    monkeypatch.setattr(nixos, "run", lambda *a, **k: (0, NVD, ""))
    result = nixos.compare("a", "b")
    assert result["changed"][0] == {"name": "brave", "from": "1.100.62", "to": "1.101.63", "kind": "U."}
    assert len(result["changed"]) == 2
    assert [(r["name"], r["to"]) for r in result["added"]] == [("restic", "0.20.0"), ("empyrean-backup", "")]
    assert result["removed"][0]["to"] == "6.1"
    assert result["size"] == "+161.3MiB"


def test_nix_progress():
    progress = NixProgress()

    def send(**event):
        return progress.feed("@nix " + json.dumps(event))

    send(action="start", id=1, type=104)
    send(action="start", id=2, type=103)
    send(action="result", id=1, type=105, fields=[3, 10, 1, 0])
    send(action="result", id=2, type=105, fields=[5, 10, 1, 0])
    assert progress.state() == (0.4, "5 of 10 downloaded, 3 of 10 built")
    drv = "/nix/store/" + "a" * 32 + "-brave-1.0.drv"
    assert send(action="start", id=3, type=105, fields=[drv]) == "building brave-1.0"
    assert send(action="msg", level=0, msg="\x1b[31merror:\x1b[0m no") == "error: no"
    assert progress.feed("@nix {broken") is None and progress.feed("plain") == "plain"


# ── the root helper ──────────────────────────────────────────────────────────
HELPER = Path(__file__).parent.parent / "data/helper.py"


def helper(*argv):
    done = subprocess.run([sys.executable, "-I", HELPER, "--dry-run", *argv], capture_output=True, text=True)
    return done.returncode, done.stdout + done.stderr


@pytest.mark.parametrize(
    "argv",
    [
        [],
        ["sh", "-c", "id"],
        ["service", "sshd.service"],
        ["service", "nix-gc.service", "extra"],
        ["service", "../nix-gc.service"],
        ["activate", "switch", "/tmp/evil"],
        ["activate", "switch", "/nix/store/../../tmp/evil"],
        ["activate", "dry-activate", "/nix/store/" + "a" * 32 + "-nixos-system-x-1"],
        ["activate", "switch", "/nix/store/" + "a" * 32 + "-nixos-system-someoneelse-1"],
        ["activate", "switch", "/nix/store/" + "a" * 32 + "-nixos-system-x-1;id"],
        ["generation", "1;id"],
        ["generation", "-1"],
        ["generation", "999999"],
        ["generation", "１"],
        ["emergency-clean", "now"],
    ],
)
def test_helper_refuses(argv):
    code, output = helper(*argv)
    assert code == 64 and "would run" not in output


def test_helper_accepts_its_fixed_verbs():
    assert helper("service", "nix-gc.service") == (0, "would run: /run/current-system/sw/bin/systemctl start nix-gc.service\n")
    assert helper("reset-failed")[0] == 0


def test_helper_needs_root_without_dry_run():
    done = subprocess.run([sys.executable, "-I", HELPER, "reset-failed"], capture_output=True, text=True)
    assert done.returncode == 64 and "needs root" in done.stderr


# ── the action list ──────────────────────────────────────────────────────────
def test_every_action_has_code_and_every_risky_one_a_warning():
    for name, action in ACTIONS.items():
        assert callable(getattr(Jobs, "do_" + name.replace("-", "_"))), name
        assert action.title and action.about
        if action.params:
            assert not action.listed, f"{name} cannot be started from search without its details"
    for name in ("emergency-clean", "empty-trash", "clean", "push", "update"):
        assert ACTIONS[name].confirm, name


# ── deleting ─────────────────────────────────────────────────────────────────
@pytest.fixture
def home(tmp_path, monkeypatch):
    monkeypatch.setattr(storage, "HOME", tmp_path)
    for folder in ("Documents/old", ".ssh", ".local/share/Trash/files", ".cache/pip/http", "media"):
        (tmp_path / folder).mkdir(parents=True)
    (tmp_path / "media/clip.mp4").write_text("x")
    return tmp_path


def test_trash_guard(home, tmp_path_factory):
    outside = tmp_path_factory.mktemp("outside")
    (outside / "file").write_text("x")
    (home / "media/link").symlink_to(outside)
    assert storage.check_trashable(str(home / "media/clip.mp4"))
    assert storage.check_trashable(str(home / "Documents/old"))
    assert storage.check_trashable(str(home / "media/link")) == str(home / "media/link")  # the link, not its target
    for path in (
        home, home / ".ssh", home / "Documents", home / "nope", outside / "file", home / "media/link/file",
        home / "media/../.ssh", "/", "media/clip.mp4", home / ".local/share/Trash/files",
    ):  # fmt: skip
        with pytest.raises(ValueError):
            storage.check_trashable(str(path))


def test_clear_cache_keeps_the_folder_and_refuses_the_rest(home):
    (home / ".cache/pip/http/a").write_text("x" * 5000)
    storage.clear_cache("pip")
    assert (home / ".cache/pip").is_dir() and not any((home / ".cache/pip").iterdir())
    for wrong in ("../Documents", "Documents", "npm"):
        with pytest.raises(ValueError):
            storage.clear_cache(wrong)
    (home / "real").mkdir()
    (home / "real/keep").write_text("x")
    (home / ".cache/thumbnails").symlink_to(home / "real")
    with pytest.raises(ValueError):
        storage.clear_cache("thumbnails")
    assert (home / "real/keep").exists()
