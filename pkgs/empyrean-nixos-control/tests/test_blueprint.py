"""Reading and editing the config: only the asked-for words may change, and nothing is written that does not evaluate."""

import subprocess

import pytest

from empyrean_control import paths
from empyrean_control.engine import blueprint, nixos
from empyrean_control.engine.nixfile import EditError, NixFile, paint, to_nix

HOST = """{ pkgs, ... }:
{
  # ── Apps ──
  arctic = {
    apps.brave = true; # the browser
    apps.tor = false;
    network.names = [ "one" "two" ];
  };
}
"""
MODULE = """{ config, lib, pkgs, ... }:
let cfg = config.arctic.apps; in
{
  options.arctic.apps.tor = lib.mkEnableOption "Tor";
  config = lib.mkIf cfg.enable {
    # Things for the terminal
    environment.systemPackages = with pkgs; [
      bat # nicer cat
      eza
    ] ++ lib.optionals cfg.tor [ tor-browser ];
    services.thing.port = 80;
    services.thing.name = "a ${toString 1} b";
  };
}
"""
FILE = "modules/nixos/apps.nix"
HOSTFILE = "hosts/testhost/default.nix"
PACKAGES = "config.environment.systemPackages"


def entry(text, key):
    return next(e for e in NixFile(text).public() if e["key"] == key)


def test_reading():
    assert entry(HOST, "arctic.apps.brave")["value"] is True
    assert entry(MODULE, "config.services.thing.port")["value"] == 80
    assert NixFile(MODULE).broken_line() is None and NixFile("{ a = ; }").broken_line()
    assert "\n".join("".join(t for _, t in line) for line in paint(NixFile(MODULE))) == MODULE


@pytest.mark.parametrize("value", [True, 7, "", 'a "b" ${c} \\ $', "''${x}\nline\n", ["x", 1], None])
def test_values_survive_the_trip(value):
    assert entry("{ a = " + to_nix(value) + "; }", "a")["value"] == value


@pytest.fixture
def config(monkeypatch):
    flake = paths.flake_dir()
    for name, text in ((FILE, MODULE), (HOSTFILE, HOST), ("flake.nix", "{ }\n")):
        (flake / name).parent.mkdir(parents=True, exist_ok=True)
        (flake / name).write_text(text)
    subprocess.run(["git", "init", "-q", flake], check=True)
    subprocess.run(["git", "-C", flake, "add", "."], check=True)
    monkeypatch.setattr(nixos, "options", lambda: [])
    monkeypatch.setattr(nixos, "read_options", lambda where: [])
    monkeypatch.setattr(nixos, "run_check", lambda where: None)
    return flake


def test_each_edit_changes_only_its_own_words(config):
    def after(edit):
        texts, errors, _ = blueprint.plan([edit | {"file": FILE}])
        assert errors == [""]
        return texts[FILE]

    assert after({"op": "set", "key": "config.services.thing.port", "value": 81}) == MODULE.replace("80", "81")
    assert after({"op": "remove", "key": PACKAGES, "group": 0, "item": "eza"}) == MODULE.replace("      eza\n", "")
    assert after({"op": "add", "key": PACKAGES, "group": 0, "item": "fd"}) == MODULE.replace("      eza\n", "      eza\n      fd\n")
    assert after({"op": "code", "key": "config.services.thing.port", "code": "40 + 2"}) == MODULE.replace("80", "40 + 2")


@pytest.mark.parametrize(
    "edit",
    [
        {"op": "set", "file": "../outside.nix", "key": "a", "value": 1},
        {"op": "set", "file": "/etc/passwd", "key": "a", "value": 1},
        {"op": "set", "file": FILE, "key": "config.nope", "value": 1},
        {"op": "code", "file": FILE, "key": "config.services.thing.port", "code": "1; evil = 2"},
        {"op": "code", "file": FILE, "key": "config.services.thing.port", "code": "(1"},
        {"op": "add", "file": FILE, "key": PACKAGES, "group": 0, "item": "a ]; b = ["},
        {"op": "option", "name": "arctic.nope", "value": True},
        {"op": "nonsense", "file": FILE},
        {"op": "set"},
    ],
)
def test_bad_edits_are_refused(config, edit):
    texts, errors, _ = blueprint.plan([edit])
    assert errors[0] and not texts
    with pytest.raises(EditError):
        blueprint.save([edit])
    assert (config / FILE).read_text() == MODULE


EDIT = {"op": "set", "file": FILE, "key": "config.services.thing.port", "value": 81}


def test_save_checks_a_copy_and_can_be_undone(config, monkeypatch):
    def check(where):
        assert "81" in (paths.Path(where.removeprefix("path:")) / FILE).read_text()
        assert (config / FILE).read_text() == MODULE  # the real one waits

    monkeypatch.setattr(nixos, "run_check", check)
    assert blueprint.save([EDIT])["files"] == [FILE]
    assert (config / FILE).read_text() == MODULE.replace("80", "81")
    assert blueprint.undo() == [FILE]
    assert (config / FILE).read_text() == MODULE
    with pytest.raises(EditError):
        blueprint.undo()


def test_a_config_that_does_not_evaluate_is_never_written(config, monkeypatch):
    def check(where):
        raise RuntimeError("assertion failed")

    monkeypatch.setattr(nixos, "run_check", check)
    with pytest.raises(RuntimeError):
        blueprint.save([EDIT])
    assert (config / FILE).read_text() == MODULE


def test_a_file_changed_meanwhile_is_not_overwritten(config, monkeypatch):
    monkeypatch.setattr(nixos, "run_check", lambda where: (config / FILE).write_text(MODULE + "# mine\n"))
    with pytest.raises(EditError):
        blueprint.save([EDIT])
    assert (config / FILE).read_text() == MODULE + "# mine\n"


def test_undo_refuses_after_a_later_edit(config):
    blueprint.save([EDIT])
    (config / FILE).write_text("{ }\n")
    with pytest.raises(EditError):
        blueprint.undo()
    assert (config / FILE).read_text() == "{ }\n"


def test_numbers_from_the_window(config):
    """JavaScript sends 81 as 81.0 and list number 0 as 0.0."""
    port, add = blueprint.edits_from([EDIT | {"value": 81.0}, {"op": "add", "file": FILE, "key": PACKAGES, "group": 1.0, "item": "fd"}])
    texts, errors, _ = blueprint.plan([port, add])
    assert errors == ["", ""]
    assert texts[FILE] == MODULE.replace("80", "81").replace("[ tor-browser ]", "[ tor-browser fd ]")
    (config / FILE).write_text("{ speed = 0.75; }\n")
    texts, _, _ = blueprint.plan(blueprint.edits_from([{"op": "set", "file": FILE, "key": "speed", "value": 1.0}]))
    assert texts[FILE] == "{ speed = 1.0; }\n"
