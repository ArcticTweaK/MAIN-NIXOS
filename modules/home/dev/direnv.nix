{ config, lib, ... }:

let
  cfg = config.arctic.dev.direnv;
in
{
  options.arctic.dev.direnv = {
    enable = lib.mkEnableOption ''
      direnv with nix-direnv: entering a directory that has an `.envrc` loads
      its Nix dev shell, in fish and in editors.

      Why it exists: the editor has `mkhl.direnv` installed (pulled in by
      `pinage404.nix-extension-pack`), which shells out to a `direnv` binary.
      Nothing provided one, so every launch showed "direnv: command not
      found". Seen in VSCodium on arctic 2026-11-30; VS Code (since
      2026-12-17) has the same extension. nix-direnv caches the evaluated
      shell and GC-roots it, so re-entering a project is instant and
      `nix-collect-garbage` does not delete a shell in use.

      This repo's own `.envrc` (`use flake`) loads `devShells.default`
      (nixfmt, statix, deadnix, nom, nvd, sops, age). The first time, it
      needs a one-off `direnv allow` in the repo; direnv refuses to run an
      `.envrc` it has not been told to trust
    '' // { default = true; };
  };

  config = lib.mkIf cfg.enable {
    programs.direnv = {
      enable = true;
      nix-direnv.enable = true;
      # Fish integration is on by default when programs.fish is enabled.
      # Silences the per-cd "direnv: loading / export +FOO" chatter.
      silent = true;
    };
  };
}
