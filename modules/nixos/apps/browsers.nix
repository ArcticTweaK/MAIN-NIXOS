{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.apps.browsers;
in
{
  options.arctic.apps.browsers = {
    enable = lib.mkEnableOption "web browsers";

    brave = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Brave, the primary browser.

        Deliberately NOT accompanied by a `programs.chromium.extraOpts` managed
        policy block. Brave Origin is installable from inside Brave itself now,
        which supersedes the hand-written policy JSON that used to live here —
        and managed policy is a worse mechanism anyway, since it silently wins
        over the in-browser UI and drifts from what upstream ships.
      '';
    };

    tor = lib.mkEnableOption "Tor Browser (bundles its own tor daemon)" // { default = true; };

    ladybird = lib.mkEnableOption ''
      Ladybird, the independent browser built on SerenityOS's LibWeb engine.

      Off by default, unlike the other two, and the reason is its maturity
      rather than any doubt about the project: nixpkgs versions it
      `0-unstable-<date>`, upstream ships no stable release, and it is not
      something to point at a bank. Interesting precisely because its engine is
      neither Blink nor Gecko — worth having, worth not defaulting on for every
      host this config can build.

      A curiosity and a compatibility check, NOT a replacement for `brave`
    '';
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      # Brave's wrapper exports LD_LIBRARY_PATH with its own Qt, and every app
      # it opens a link in inherits that. Measured 2026-12-25: Roblox's Play
      # button started Cellar, which has another Qt version, and it died with
      # "undefined symbol ... Qt_6_PRIVATE_API" and no window. An app opened by
      # a link must not get the browser's libraries.
      (lib.hiPrio (writeShellScriptBin "xdg-open" ''
        unset LD_LIBRARY_PATH
        exec ${xdg-utils}/bin/xdg-open "$@"
      ''))
    ]
      ++ lib.optional cfg.brave brave
      ++ lib.optional cfg.tor tor-browser
      ++ lib.optional cfg.ladybird ladybird;
  };
}
