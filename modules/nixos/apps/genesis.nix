{ config, lib, pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Empyrean Code Editor: this repository's own code editor.
#  Source: pkgs/empyrean-genesis (README.md there has the keys and the design).
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.apps.genesis;
  user = config.arctic.core.users.primary.name;
in
{
  options.arctic.apps.genesis.enable = lib.mkEnableOption ''
    Empyrean Code Editor, a light code editor: files, tabs, search, a Run button,
    problems while you type, a terminal and Claude. It runs as you, has no
    background service, and does not replace VS Code
  '';

  config = lib.mkIf cfg.enable {
    # Per user on purpose, like Empyrean Control Center.
    users.users.${user}.packages = [ pkgs.empyrean-genesis ];
  };
}
