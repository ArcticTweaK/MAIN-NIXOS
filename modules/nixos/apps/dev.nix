{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.apps.dev;
in
{
  options.arctic.apps.dev = {
    enable = lib.mkEnableOption "development applications";

    editors = lib.mkEnableOption "GUI editors and IDEs" // { default = true; };
    dotnet = lib.mkEnableOption ".NET SDK";

    ai = lib.mkEnableOption ''
      local AI app launcher (Pinokio).

      Its own toggle rather than part of the default set, and off by default,
      because of what it is rather than what it costs: Pinokio is a browser
      that fetches community install scripts at RUNTIME and runs them, then
      builds its own conda/python environments under ~/pinokio. Nothing it
      installs is declared here, reproducible, or reviewed by this config —
      the store path only pins the launcher. Treat everything it pulls in the
      way you would treat `curl | sh`, and turn this on per host that wants it
    '';

    chatgpt = lib.mkEnableOption ''
      the official ChatGPT desktop app.

      Its own toggle rather than part of `ai`, because the two are not the same
      kind of thing: `ai` is Pinokio, a launcher that builds local model
      environments, and its security note does not apply here. This is a
      first-party cloud client, and it sits in this module next to
      `claude-code` — the other AI assistant in the base set — rather than in
      apps/utilities.nix with the chat clients.

      Genuinely OpenAI's own build, not a community Electron wrapper: nixpkgs
      repackages the .deb OpenAI publishes at
      persistent.oaistatic.com/codex-app-prod/linux/deb/. Verified 2026-11-27
      at version 26.1023.50603, `meta.platforms` covering x86_64-linux. (The
      separate `chatgpt-classic` attribute is aarch64-darwin ONLY, so it is
      not an option on this host — do not reach for it when this one breaks.)

      UNFREE, so it needs `arctic.core.nix.allowUnfree` — true by default, and
      true here. It is also a PREBUILT BINARY pinned to an upstream URL rather
      than built from source, which is the real maintenance risk: OpenAI
      rotates those paths on their own schedule, so a `flake.lock` bump is
      what fixes a 404 here, not anything in this repo.

      COST, AND IT IS NOT SMALL. Measured on arctic 2026-11-27: 2.9 GiB
      closure, of which 1.9 GiB was new to this system — the whole system
      closure goes 35G -> 37G. That is because the app is not just a chat
      window; `codex` (610 MiB), `tectonic` (a full LaTeX engine, 23 MiB) and
      `git-minimal` (57 MiB) are all genuine runtime dependencies inside its
      closure, which is consistent with it being built from OpenAI's Codex app
      pipeline. Worth knowing before enabling it on a host that is tight on
      disk, and worth re-measuring rather than trusting this number after any
      major version bump
    '';
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      kitty # GPU-accelerated terminal (configured in home-manager)
      claude-code
      # Live terminal view of Claude Code token use, cost and limit resets,
      # read from ~/.claude's local logs. Added 2026-12-07. Run `claude-monitor`
      # (short aliases: cmonitor, ccm).
      claude-monitor
      gh # was an imperative `nix profile` install until 2026-12-03
      devtoolbox
    ]
    ++ lib.optionals cfg.editors [
      vscodium
      jetbrains.pycharm
    ]
    ++ lib.optionals cfg.dotnet [
      dotnet-sdk_10
    ]
    ++ lib.optionals cfg.ai [
      pinokio
    ]
    ++ lib.optionals cfg.chatgpt [
      chatgpt
      # The CLI on PATH. The same store path is already inside chatgpt's
      # closure (codex-0.172.0, checked 2026-12-02), so this adds 0 bytes.
      codex
    ];
  };
}
