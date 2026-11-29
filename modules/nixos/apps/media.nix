{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.apps.media;
in
{
  options.arctic.apps.media = {
    enable = lib.mkEnableOption "media applications";

    creation = lib.mkEnableOption "recording, image and video editing" // { default = true; };
    server = lib.mkEnableOption "self-hosted media server tooling";
    torrent = lib.mkEnableOption "BitTorrent client" // { default = true; };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      vlc
    ]
    ++ lib.optionals cfg.creation [
      obs-studio
      gimp

      # Two video editors on purpose, not an oversight. Both drive the same
      # MLT backend, so this is one engine with two front ends rather than two
      # stacks: kdenlive is the full timeline (proxies, effect stack, Qt/KDE,
      # so it matches the Plasma desktop), shotcut is the one to reach for on a
      # trim-and-export job that does not deserve a project file.
      #
      # kdePackages.kdenlive, NOT a bare `kdenlive` — there is no top-level
      # attribute for it in this nixpkgs, and the KDE-set one is the Qt6 build
      # that belongs with plasma6.
      kdePackages.kdenlive
      shotcut
    ]
    ++ lib.optionals cfg.server [
      navidrome # Subsonic-compatible music server
      jellyfin-desktop
    ]
    ++ lib.optionals cfg.torrent [
      qbittorrent
    ];
  };
}
