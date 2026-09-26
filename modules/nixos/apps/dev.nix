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
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      kitty # GPU-accelerated terminal (configured in home-manager)
      claude-code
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
    ];
  };
}
