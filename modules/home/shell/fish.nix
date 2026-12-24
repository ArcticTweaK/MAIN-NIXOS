{ config, lib, ... }:

let
  cfg = config.arctic.shell.fish;
in
{
  options.arctic.shell.fish = {
    enable = lib.mkEnableOption "fish shell configuration" // { default = true; };

    modernCliAliases = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Alias ls/cat/grep to eza/bat/ripgrep.

        Deliberately scoped to the interactive user shell rather than
        /etc/profile: putting them at system level means a root shell silently
        behaves differently from a user shell, which is exactly the wrong time
        to discover that `grep` isn't grep.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.fish = {
      enable = true;

      shellAliases = lib.mkIf cfg.modernCliAliases {
        ls = "eza --icons --group-directories-first";
        ll = "eza -la --icons --group-directories-first";
        la = "eza -a --icons --group-directories-first";
        lt = "eza --tree --level=2 --icons";
        cat = "bat --style=plain";
        grep = "rg";
        cd = "z";
      };

      # Six aliases used to live here pointing at ~/scripts/{sys-check,net-scan}
      # — sys-check, net-scan, net-quick, net-full, net-net, net-ls.
      #
      # They are gone because the scripts are. ~/scripts was imperative state
      # that was never in this repo, so the reinstall deleted it and the
      # aliases became six commands that fail. Verified 2026-08-05: the
      # directory does not exist, nothing similar is on PATH, and nothing
      # matching was ever tracked in git history.
      #
      # This is the exact failure mode this repo exists to prevent, so if you
      # want them back, write them as real derivations in pkgs/ (or as
      # home.file entries) rather than dropping executables into ~/scripts
      # again — otherwise the next wipe eats them the same way.
      #
      # $HOME/scripts stays on home.sessionPath below: harmless when absent,
      # and correct the moment the directory exists again.

      # xterm-kitty's `clear` wipes the visible screen and leaves history alone,
      # on purpose. One scroll up then shows old output again (after `manage`: the
      # top of its box), which looks like a broken clear. Here clear means clear.
      functions.clear = {
        description = "Clear the screen and the scrollback";
        body = ''
          if set -q argv[1]
            command clear $argv
          else
            command clear; and printf '\e[3J'
          end
        '';
      };

      # ctrl+l is not bound here any more: the old binding ran `clear`, which would
      # now drop the history too. fish's own ctrl+l moves the screen into history.
      interactiveShellInit = ''
        zoxide init fish | source
        set fish_greeting ""
        # Stop commands from opening a pager
        set -x PAGER cat
        fish_add_path $HOME/.npm-global/bin
      '';
    };

    # Was environment.variables.PATH at system level, which also put
    # user-writable directories ahead of /run/wrappers/bin in ROOT's PATH.
    home.sessionPath = [
      "$HOME/scripts"
      "$HOME/.cargo/bin"
    ];
  };
}
