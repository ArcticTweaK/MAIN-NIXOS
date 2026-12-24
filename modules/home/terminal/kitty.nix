{ config, lib, ... }:

let
  cfg = config.arctic.terminal.kitty;
in
{
  options.arctic.terminal.kitty = {
    enable = lib.mkEnableOption "the kitty terminal" // { default = true; };

    fontFamily = lib.mkOption {
      type = lib.types.str;
      default = "JetBrainsMono Nerd Font";
    };

    fontSize = lib.mkOption {
      type = lib.types.int;
      default = 19;
    };

    opacity = lib.mkOption {
      type = lib.types.str;
      default = "0.90";
    };

    blur = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Blur what shows through the window. Only matters below opacity 1.

        Without it, text in the window behind stays readable through the
        terminal and looks like leftover output. kitty can ask KWin for this
        since at least 0.51.1 (0.49.2 could not). KWin's own blur effect has
        to be on, which it is by default in Plasma.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.kitty = {
      enable = true;

      font = {
        name = cfg.fontFamily;
        size = cfg.fontSize;
      };

      settings = {
        # ── Transparency ────────────────────────────────────────────────────
        background_opacity = cfg.opacity;
        dynamic_background_opacity = true;
        background_blur = if cfg.blur then 1 else 0; # on Wayland it is only on or off

        # ── Tokyo Night ─────────────────────────────────────────────────────
        foreground = "#c0caf5";
        background = "#1a1b26";
        selection_foreground = "#c0caf5";
        selection_background = "#33467c";

        color0 = "#15161e"; # black
        color8 = "#414868";
        color1 = "#f7768e"; # red
        color9 = "#f7768e";
        color2 = "#9ece6a"; # green
        color10 = "#9ece6a";
        color3 = "#e0af68"; # yellow
        color11 = "#e0af68";
        color4 = "#7aa2f7"; # blue
        color12 = "#7aa2f7";
        color5 = "#bb9af7"; # magenta
        color13 = "#bb9af7";
        color6 = "#7dcfff"; # cyan
        color14 = "#7dcfff";
        color7 = "#a9b1d6"; # white
        color15 = "#c0caf5";

        cursor = "#c0caf5";
        cursor_text_color = "#000000";
        cursor_shape = "beam";
        cursor_blink_interval = "0";

        url_color = "#7aa2f7";
        url_style = "curly";

        # ── Window ──────────────────────────────────────────────────────────
        window_padding_width = 8;
        hide_window_decorations = "no";
        # Ask before closing only when something is still running, so a stray
        # click cannot kill a rebuild. An idle prompt closes without asking.
        confirm_os_window_close = -1;

        # ── Splits ──────────────────────────────────────────────────────────
        # "splits" must be first: --location=vsplit/hsplit do nothing in any
        # other layout. "stack" is what ctrl+shift+m uses to zoom one split.
        enabled_layouts = "splits,stack";
        window_border_width = "1pt";
        active_border_color = "#7aa2f7";
        inactive_border_color = "#414868";
        inactive_text_alpha = "-0.75"; # negative: only dims when there are splits

        # ── Tabs ────────────────────────────────────────────────────────────
        tab_bar_edge = "bottom";
        tab_bar_style = "powerline";
        tab_powerline_style = "slanted";
        # Bell and activity marks, then a sign when a split is zoomed.
        tab_title_template = "{bell_symbol}{activity_symbol}{index}: {title}{' [zoom]' if layout_name == 'stack' and num_windows > 1 else ''}";
        tab_activity_symbol = "● ";
        active_tab_foreground = "#000000";
        active_tab_background = "#7aa2f7";
        active_tab_font_style = "bold";
        inactive_tab_foreground = "#545c7e";
        inactive_tab_background = "#000000";
        inactive_tab_font_style = "normal";

        # ── Performance ─────────────────────────────────────────────────────
        repaint_delay = 8;
        # Was 1. Lower values can draw a full-screen program half-updated, which
        # shows as flicker. Typing is not slower: echoes skip this delay.
        input_delay = 3;
        sync_to_monitor = "yes";

        # Ligatures are on by default in the font and in kitty.
        disable_ligatures = "never";

        # ── Bell ────────────────────────────────────────────────────────────
        enable_audio_bell = false;
        visual_bell_duration = "0";

        scrollback_lines = 20000;

        # A desktop notification when a command that took 30 s or more ends
        # while you are in another window.
        notify_on_cmd_finish = "unfocused 30";

        # ── Misc ────────────────────────────────────────────────────────────
        shell = "/run/current-system/sw/bin/fish";
        editor = "nvim";
        copy_on_select = "clipboard";
        strip_trailing_spaces = "smart";
        detect_urls = true;
      };

      keybindings = {
        # Splits
        "ctrl+shift+enter" = "new_window_with_cwd";
        "ctrl+shift+\\" = "launch --location=vsplit --cwd=current";
        "ctrl+shift+-" = "launch --location=hsplit --cwd=current";

        # Navigate splits
        "ctrl+shift+h" = "neighboring_window left";
        "ctrl+shift+l" = "neighboring_window right";
        "ctrl+shift+k" = "neighboring_window up";
        "ctrl+shift+j" = "neighboring_window down";

        "ctrl+shift+m" = "toggle_layout stack"; # zoom this split, again to go back

        # Tabs
        "ctrl+shift+t" = "new_tab_with_cwd";
        "ctrl+shift+w" = "close_window_with_confirmation ignore-shell"; # this split; the tab goes with its last one
        "ctrl+shift+q" = "close_tab";
        "ctrl+shift+right" = "next_tab";
        "ctrl+shift+left" = "previous_tab";

        # Font size (ctrl+shift+wheel is under mouseBindings)
        "ctrl+equal" = "change_font_size all +1.0";
        "ctrl+plus" = "change_font_size all +1.0";
        "ctrl+minus" = "change_font_size all -1.0";
        "ctrl+0" = "change_font_size all 0";
        "ctrl+shift+0" = "change_font_size all 0";

        # Transparency on the fly
        "ctrl+shift+a>m" = "set_background_opacity +0.1";
        "ctrl+shift+a>l" = "set_background_opacity -0.1";
        "ctrl+shift+a>1" = "set_background_opacity 1";
        "ctrl+shift+a>d" = "set_background_opacity default";

        # Scrollback
        "ctrl+shift+up" = "scroll_line_up";
        "ctrl+shift+down" = "scroll_line_down";
        "ctrl+shift+page_up" = "scroll_page_up";
        "ctrl+shift+page_down" = "scroll_page_down";

        "ctrl+shift+f" = "search_scrollback"; # n / N for next and previous, q to leave
        "ctrl+shift+b" = "show_scrollback"; # was ctrl+shift+h, which moves between splits here

        # Clear: screen and history, keeps what you are typing. Same as `clear`
        # in fish (shell/fish.nix). ctrl+l only moves the screen into history.
        # Two steps, because `to_cursor` alone left 78 of 100 test lines behind
        # (0.51.1, 2026-12-24).
        "ctrl+shift+delete" = "combine : clear_terminal to_cursor_scroll active : clear_terminal scrollback active";
      };

      mouseBindings = {
        "ctrl+shift+wheel_up" = "press grabbed,ungrabbed change_font_size all +1.0";
        "ctrl+shift+wheel_down" = "press grabbed,ungrabbed change_font_size all -1.0";
      };
    };
  };
}
