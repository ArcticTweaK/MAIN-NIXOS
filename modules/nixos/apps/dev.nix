{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.apps.dev;
in
{
  options.arctic.apps.dev = {
    enable = lib.mkEnableOption "development applications";

    editors = lib.mkEnableOption ''
      GUI editors and IDEs: VS Code and PyCharm.

      VS Code is the one editor since 2026-12-17. It replaced VSCodium, which
      cannot run Microsoft's Unity, C# Dev Kit or Pylance extensions (licensed
      for VS Code only, and absent from Open VSX). Every extension VSCodium had
      is also on Microsoft's marketplace, so nothing was lost by dropping it.
      Telemetry is off in the user's settings.json (`telemetry.telemetryLevel`),
      which is not managed here.

      Plain `vscode`, NOT `vscode-fhs`. The FHS build was used for a few
      hours on 2026-12-17 and broke two things. It runs VS Code inside a
      bubblewrap user namespace that maps only uid 1000, so the Nix store
      shows as owned by `nobody` to everything launched from it (terminal,
      Source Control, Claude Code). (1) ssh refuses ~/.ssh/config, a
      home-manager symlink into the store, with "Bad owner or permissions",
      so `git push` failed. (2) setuid does not work in that namespace, so
      `sudo`, and with it `manage`, cannot run from VS Code's terminal.

      The FHS build existed for the C# and Unity extensions, which download a
      generic Linux .NET runtime that needs ICU. Instead, the user's
      settings.json points them at the system .NET from `dotnet` (dotnet-sdk_10
      carries the runtime they need) via
      `dotnetAcquisitionExtension.sharedExistingDotnetPath`, so nothing is
      downloaded. That needs `dotnet = true` on any host that uses gamedev.
      It installs as `code`
    '' // { default = true; };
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

    gamedev = lib.mkEnableOption ''
      Unity game development: Unity Hub. Its C# editor is VS Code, from
      `editors`.

      Visual Studio itself does not exist for Linux (Windows only, and Visual
      Studio for Mac was retired in 2024). The two real options here were
      JetBrains Rider and Microsoft's VS Code, and Unity supports both.

      VS Code, because Rider was not shippable on 2026-12-17: nixpkgs' rider
      is 2026.2.4, marked insecure (CVE-2026-111497, in its bundled .NET
      runtime, and CVE-2026-114938). The fixed 2026.3 depends on libsoup 2.4 and
      webkitgtk 4.0, both removed from nixpkgs (nixpkgs#590447, still open).
      Same rule as Ladybird: no insecure-package exception for an editor when
      a clean one exists. Revisit Rider once nixpkgs carries a 2026.3 build.

      Extensions are installed from inside VS Code: search "Unity" (publisher
      Microsoft), which pulls in C# Dev Kit and C#.

      Unity Hub is the launcher only. The Editor itself (several GiB per
      version) is downloaded by the Hub into ~/Unity/Hub/Editor, outside this
      config. UNFREE. Measured 2026-12-17 on arctic: the system
      closure went 37.0 -> 39.3 GiB (VS Code 932 MiB, the clang toolchain the
      Hub's FHS env carries 882 MiB, Unity Hub 504 MiB). The Editor comes on
      top of that, in $HOME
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
      # Nix language server for the editor's Nix IDE extension. Without it,
      # .nix files got colours only: no errors, completion or go-to-definition.
      # Added 2026-12-17. Its NixOS/home-manager option completion is pointed
      # at this flake in the user's VS Code settings.json. NOT used to format:
      # this repo is not nixfmt-formatted, so format-on-save is off for nix.
      nixd
    ]
    ++ lib.optionals cfg.editors [
      vscode # `code`; see the option for why not vscode-fhs
      jetbrains.pycharm
    ]
    ++ lib.optionals cfg.dotnet [
      dotnet-sdk_10
    ]
    ++ lib.optionals cfg.ai [
      pinokio
    ]
    ++ lib.optionals cfg.gamedev [
      unityhub
    ]
    ++ lib.optionals cfg.chatgpt [
      chatgpt
      # The CLI on PATH. The same store path is already inside chatgpt's
      # closure (codex-0.172.0, checked 2026-12-02), so this adds 0 bytes.
      codex
    ];
  };
}
