import json
import subprocess
import sys
from pathlib import Path

import pytest

from empyrean_control.engine import nixos, storage
from empyrean_control.engine.jobs import ACTIONS, Jobs, NixProgress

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
        ["delete-generation"],
        ["delete-generation", "999999"],
        ["delete-generation", "+3"],
        ["delete-generation", "old"],
        ["delete-generation", "1", "2"],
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


# ── deleting one generation, with a stand-in profile ─────────────────────────
def test_helper_never_deletes_the_default_generation(tmp_path):
    source = HELPER.read_text().replace("/nix/var/nix/profiles/system", str(tmp_path / "system"))
    script = tmp_path / "helper.py"
    script.write_text(source.replace("path = system_path(path)", "path = path").replace("default = system_path(default)", "pass"))
    for number in (1, 2):
        (tmp_path / f"sys{number}").mkdir()
        (tmp_path / f"system-{number}-link").symlink_to(tmp_path / f"sys{number}")
    (tmp_path / "system").symlink_to("system-2-link")

    def ask(number):
        done = subprocess.run([sys.executable, "-I", script, "--dry-run", "delete-generation", number], capture_output=True, text=True)
        return done.returncode, done.stdout

    assert ask("2") == (64, "")
    code, said = ask("1")
    assert code == 0 and "--delete-generations 1\n" in said and f"{tmp_path}/sys2/bin/switch-to-configuration boot" in said


def test_every_helper_verb_has_its_own_polkit_action():
    """pkexec takes the first action that fits: one without a verb could shadow the strict ones."""
    import re
    import xml.etree.ElementTree as ET

    verbs = set(re.findall(r'case \["([a-z-]+)"', HELPER.read_text()))
    actions = ET.parse(HELPER.with_name("policy.xml")).getroot().findall("action")
    named = {a.get("id").removeprefix("org.empyrean.control."): a for a in actions}
    assert set(named) == verbs
    for verb, action in named.items():
        notes = {n.get("key").rsplit(".", 1)[1]: n.text for n in action.findall("annotate")}
        assert notes == {"path": "@helper@", "argv1": verb}
        assert [d.text for d in action.find("defaults")] == ["no", "no", "auth_admin"]
