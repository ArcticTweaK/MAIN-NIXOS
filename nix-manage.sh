#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────────────────────────────────
#  NIX-MANAGE — Arctic's NixOS management script
#  Usage: bash ~/nixos-config/nix-manage.sh   OR   manage (shell alias)
# ─────────────────────────────────────────────────────────────────────────────

FLAKE_PATH="$HOME/nixos-config"
FLAKE_NAME="arctic"

# ── Colors ────────────────────────────────────────────────────────────────────
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

# ── Helpers ───────────────────────────────────────────────────────────────────
# The menu lives on the terminal's second screen, like nvim or less do. Drawn on
# the normal one, every redraw pushed the top of the box into the scrollback,
# where it showed up after `clear`. Command output stays on the normal screen,
# so a build log can still be scrolled after the script ends.
MENU_ON=0
menu_on()  { printf '\033[?1049h\033[H\033[2J'; MENU_ON=1; }
menu_off() { if (( MENU_ON )); then printf '\033[?1049l'; MENU_ON=0; fi; }
trap menu_off EXIT

header() {
  menu_on
  echo -e "${BLUE}${BOLD}╔═══════════════════════════════════════════════╗${NC}"
  echo -e "${BLUE}${BOLD}║   NIX-MANAGE  ·  config: ${FLAKE_NAME}               ║${NC}"
  echo -e "${BLUE}${BOLD}╚═══════════════════════════════════════════════╝${NC}"
  echo -e "${DIM}  flake: ${FLAKE_PATH}${NC}\n"
}

ok()   { echo -e "${GREEN}${BOLD}✔ $*${NC}"; }
err()  { echo -e "${RED}${BOLD}✘ $*${NC}"; }
info() { echo -e "${CYAN}▶ $*${NC}"; }
warn() { echo -e "${YELLOW}⚠ $*${NC}"; }

pause() {
  echo -e "\n${DIM}Press Enter to return to menu...${NC}"
  read -r
}

# Stage git changes — flakes require files to be tracked
stage_changes() {
  if [[ -d "$FLAKE_PATH/.git" ]]; then
    info "Staging changes in $FLAKE_PATH..."
    git -C "$FLAKE_PATH" add --all
  else
    warn "Not a git repo — untracked files may not be included in the build."
  fi
}

# Shared by every rebuild below. `bar` keeps a one-line progress bar
# (done/running/expected builds and downloads) at the bottom of the screen
# instead of a scrolling wall of output, and still prints errors in full.
REBUILD_FLAGS=(--log-format bar)

# ── Retention policy ─────────────────────────────────────────────────────────
#  The policy is declared in the NixOS config (arctic.core.nix.gc), NOT here.
#  This script reads it back off the RUNNING system so the two can never drift:
#  whatever nix-gc.service is actually configured to do is what the menu says
#  and what the menu does. Nothing below hard-codes a number.
#
#  Read the active system rather than `nix eval` on the flake on purpose — the
#  working tree is usually dirty and ahead of what is deployed, and this menu
#  must describe what is ENFORCED right now, not what the next rebuild will do.

# Count limit, from the ExecStartPre added by core/nix.nix. Empty = not set.
gen_limit() {
  systemctl show nix-gc.service -p ExecStartPre 2>/dev/null \
    | grep -o -- '--delete-generations +[0-9]\+' \
    | grep -o '[0-9]\+' | head -n1
}

# Age limit, which lives inside the generated nix-gc script. Empty = not set.
age_limit() {
  local script
  script=$(systemctl show nix-gc.service -p ExecStart 2>/dev/null \
    | grep -o 'path=[^ ;]*' | head -n1 | cut -d= -f2-)
  [[ -r "$script" ]] && grep -o -- '--delete-older-than [0-9]*d' "$script" | head -n1
}

# Counts the profile symlinks directly instead of asking nix-env, which needs
# root for the profile lock. This gets called inside command substitutions for
# the menu and the prompts, where a sudo password prompt would be swallowed.
gen_count() {
  local n=0 link
  for link in /nix/var/nix/profiles/system-*-link; do
    [[ -L "$link" ]] && n=$(( n + 1 ))
  done
  echo "$n"
}

# One line describing the policy in force, for the menu and the status page.
policy_line() {
  local count age
  count=$(gen_limit)
  age=$(age_limit)
  if [[ -n "$count" && -n "$age" ]]; then
    echo "keep ${count} generations AND ${age#--delete-older-than } — two rules, stricter wins"
  elif [[ -n "$count" ]]; then
    echo "keep ${count} newest generations"
  elif [[ -n "$age" ]]; then
    echo "keep anything newer than ${age#--delete-older-than }"
  else
    echo "no generation limit configured — GC frees unreachable paths only"
  fi
}

# ── Main loop ────────────────────────────────────────────────────────────────
while true; do
  header
  echo -e "${BOLD}SYSTEM OPS${NC}"
  echo -e "  ${GREEN}1)${NC} Rebuild & switch        ${DIM}(apply all changes)${NC}"
  echo -e "  ${GREEN}2)${NC} Test build               ${DIM}(apply but don't set boot default)${NC}"
  echo -e "  ${GREEN}3)${NC} Update flake inputs      ${DIM}(refresh nixpkgs, HM, etc.)${NC}"
  echo -e "  ${GREEN}4)${NC} Diff last two builds     ${DIM}(what changed?)${NC}"

  echo -e "\n${BOLD}MAINTENANCE${NC}"
  echo -e "  ${GREEN}5)${NC} View generations         ${DIM}(boot history)${NC}"
  echo -e "  ${GREEN}6)${NC} Clean now                ${DIM}(apply the configured policy)${NC}"
  echo -e "  ${GREEN}7)${NC} Emergency clean          ${DIM}(OVERRIDES config — keeps only current)${NC}"
  echo -e "  ${GREEN}8)${NC} Optimise store           ${DIM}(already automatic — see note)${NC}"
  echo -e "     ${DIM}policy: $(policy_line)${NC}"

  echo -e "\n${BOLD}INFO${NC}"
  echo -e "  ${GREEN}9)${NC} System status            ${DIM}(kernel, GPU, disk)${NC}"
  echo -e "  ${RED}q)${NC} Exit"
  echo -e "\n${DIM}─────────────────────────────────────────────────${NC}"
  read -rp "  Selection: " choice
  [[ "$choice" == [1-9qQ] ]] && menu_off

  case $choice in
    # ── Rebuild & switch ──────────────────────────────────────────────────────
    1)
      stage_changes
      info "Building and activating system..."
      if sudo nixos-rebuild switch "${REBUILD_FLAGS[@]}" --flake "${FLAKE_PATH}#${FLAKE_NAME}"; then
        ok "Rebuild successful!"
      else
        err "Rebuild failed — check errors above."
      fi
      pause
      ;;

    # ── Test build ────────────────────────────────────────────────────────────
    2)
      stage_changes
      info "Building and testing (will not persist across reboot)..."
      if sudo nixos-rebuild test "${REBUILD_FLAGS[@]}" --flake "${FLAKE_PATH}#${FLAKE_NAME}"; then
        ok "Test build active — reboot to revert, or do a full switch to keep it."
      else
        err "Test build failed."
      fi
      pause
      ;;

    # ── Update flake inputs ───────────────────────────────────────────────────
    3)
      info "Updating flake.lock (fetching latest commits for all inputs)..."
      nix flake update --flake "$FLAKE_PATH"
      ok "flake.lock updated. Run option 1 to apply."
      pause
      ;;

    # ── Diff ─────────────────────────────────────────────────────────────────
    4)
      info "Comparing last two system generations..."
      GENS=$(sudo nix-env -p /nix/var/nix/profiles/system --list-generations \
        | awk '{print $1}' | tail -n 2)
      PREV=$(echo "$GENS" | head -n 1)
      CURR=$(echo "$GENS" | tail -n 1)
      if [[ -z "$PREV" || "$PREV" == "$CURR" ]]; then
        warn "Need at least two generations to diff."
      else
        nix store diff-closures \
          "/nix/var/nix/profiles/system-${PREV}-link" \
          "/nix/var/nix/profiles/system-${CURR}-link" \
          | head -80
      fi
      pause
      ;;

    # ── View generations ──────────────────────────────────────────────────────
    5)
      echo -e "${BLUE}${BOLD}Current system generations:${NC}\n"
      sudo nix-env -p /nix/var/nix/profiles/system --list-generations
      pause
      ;;

    # ── Clean now (the configured policy, on demand) ──────────────────────────
    #  Starts the real nix-gc.service rather than reimplementing it. That unit
    #  already trims generations, collects, and refreshes the (signed) boot
    #  entries in the right order — running its commands by hand here would be
    #  a second copy of the policy, free to rot.
    6)
      info "Policy in force: $(policy_line)"
      info "Generations before: $(gen_count)"
      info "Running nix-gc.service (trim → collect → refresh boot entries)..."
      if sudo systemctl start nix-gc.service; then
        ok "Done. Generations now: $(gen_count)"
      else
        err "nix-gc.service failed:"
        sudo journalctl -u nix-gc.service -n 20 --no-pager
      fi
      pause
      ;;

    # ── Emergency clean ───────────────────────────────────────────────────────
    #  Deliberately STRICTER than the configured policy, and labelled as such.
    #  This is the "disk is full and I need space now" lever, not routine
    #  maintenance — for routine maintenance use 6, which does what the config
    #  says. Kept because a policy you cannot override in an emergency is not a
    #  policy, it is a trap.
    7)
      echo -e "${RED}${BOLD}WARNING: this IGNORES the configured policy.${NC}"
      warn "Configured: $(policy_line)"
      warn "This instead keeps ONLY the running generation ($(gen_count) exist now)."
      warn "Every rollback target disappears, including the last one known to boot."
      echo -e "${DIM}  For normal cleanup press Enter to cancel and choose 6 instead.${NC}"
      read -rp "  Type 'override' to proceed: " confirm
      if [[ "$confirm" == "override" ]]; then
        info "Deleting all generations but the current one..."
        sudo nix-collect-garbage -d
        nix-collect-garbage -d
        # Deleted generations must also leave the boot menu, or the firmware
        # offers entries whose store paths are gone. Under lanzaboote this
        # re-signs what remains.
        info "Rewriting boot entries..."
        sudo /run/current-system/bin/switch-to-configuration boot
        ok "Emergency clean complete. Generations: $(gen_count)"
        warn "You are now outside the configured policy until the next rebuild."
      else
        info "Cancelled."
      fi
      pause
      ;;

    # ── Optimise store ────────────────────────────────────────────────────────
    #  Kept, but it is close to a no-op here: the config sets
    #  `auto-optimise-store = true`, so the daemon hard-links duplicates as
    #  they are written. A full pass only finds what predates that setting.
    8)
      if grep -q '^auto-optimise-store = true' /etc/nix/nix.conf 2>/dev/null; then
        warn "auto-optimise-store is ON — the daemon already dedups on write."
        warn "A manual pass is slow and will usually free very little."
        read -rp "  Run it anyway? (yes/no): " confirm
        [[ "$confirm" == "yes" ]] || { info "Skipped."; pause; continue; }
      fi
      info "Deduplicating /nix/store (this may take a while)..."
      nix-store --optimise
      ok "Store optimised."
      pause
      ;;

    # ── System status ─────────────────────────────────────────────────────────
    9)
      echo -e "\n${BLUE}${BOLD}── System ───────────────────────────────────────${NC}"
      echo -e "  NixOS   : $(nixos-version)"
      echo -e "  Kernel  : $(uname -r)"
      echo -e "  Uptime  : $(uptime -p)"

      echo -e "\n${BLUE}${BOLD}── GPU ──────────────────────────────────────────${NC}"
      NVDRIVER=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null || echo "not found")
      NVGPU=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null || echo "")
      echo -e "  Driver  : $NVDRIVER"
      [[ -n "$NVGPU" ]] && echo -e "  GPU     : $NVGPU"

      echo -e "\n${BLUE}${BOLD}── Storage ──────────────────────────────────────${NC}"
      df -h / /boot | tail -n +1

      echo -e "\n${BLUE}${BOLD}── Nix store ────────────────────────────────────${NC}"
      STORE_SIZE=$(du -sh /nix/store 2>/dev/null | cut -f1)
      GEN_COUNT=$(gen_count)
      GEN_LIMIT=$(gen_limit)
      echo -e "  Store   : $STORE_SIZE"
      if [[ -n "$GEN_LIMIT" ]]; then
        # Over the limit is normal between the last rebuild and the next GC —
        # the trim happens on the timer, not at switch time.
        if (( GEN_COUNT > GEN_LIMIT )); then
          echo -e "  Gens    : $GEN_COUNT ${YELLOW}(limit $GEN_LIMIT — trims on next GC, or option 6)${NC}"
        else
          echo -e "  Gens    : $GEN_COUNT ${DIM}(limit $GEN_LIMIT)${NC}"
        fi
      else
        echo -e "  Gens    : $GEN_COUNT"
      fi
      echo -e "  Policy  : $(policy_line)"
      NEXT_GC=$(systemctl show nix-gc.timer -p NextElapseUSecRealtime --value 2>/dev/null)
      [[ -n "$NEXT_GC" && "$NEXT_GC" != "n/a" ]] && echo -e "  Next GC : $NEXT_GC"
      pause
      ;;

    # ── Exit ──────────────────────────────────────────────────────────────────
    q|Q)
      echo -e "\n${GREEN}Stay frosty, Arctic.${NC}\n"
      exit 0
      ;;

    *)
      warn "Invalid option: '$choice'"
      sleep 1
      ;;
  esac
done