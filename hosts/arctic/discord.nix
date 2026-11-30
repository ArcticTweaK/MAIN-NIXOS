# Equicord plugins for arctic's Equibop → arctic.discord.plugins.
#
# Migrated 2026-11-30 from ~/.config/equibop/settings/settings.json (kept as
# settings.json.hm-bak after the first switch). Every plugin that was enabled
# there is enabled here. Settings appear ONLY where the old value differed
# from nixcord's evaluated default, so each line below is a real choice, not
# noise. Comparison done key by key with `nix eval`. The 14 `*API` plugins are
# omitted because Equicord turns them on itself.
#
# This file is the only place plugin changes stick. Toggling a plugin in the
# app reverts on the next launch (see modules/home/discord.nix).
{
  accountPanelServerProfile.enable = true;
  autoJumpToMessage.enable = true;
  betterBlockedUsers.enable = true;
  betterFolders.enable = true;
  betterForwards.enable = true;
  betterInvites.enable = true;
  betterSettings.enable = true;
  clientSideBlock.enable = true;
  concatenatedComponentExtractor.enable = true;
  crashHandler.enable = true;
  customRpc.enable = true;
  declutter.enable = true;
  disableDeepLinks.enable = true;
  equiTweaks.enable = true;
  equicordHelper.enable = true;
  favoriteAnything.enable = true;
  fixDiscordCss.enable = true;
  invisibleChat.enable = true;
  noPushToTalk.enable = true;
  noTrack.enable = true;
  settings.enable = true;
  showHiddenThings.enable = true;
  showMeYourName.enable = true;
  supportHelper.enable = true;
  vesktopPatches.enable = true;
  voiceMessageTranscriber.enable = true;
  webContextMenus.enable = true;
  webScreenShareFixes.enable = true;

  messageLogger = {
    enable = true;
    ignoreBots = false; # log bots' deleted/edited messages too
  };

  questify = {
    enable = true;
    disableQuestsEverything = true;
    # Questify's own bookkeeping. With a read-only settings file it cannot
    # record these itself, so without them it would re-run its v1→v2
    # migration and re-show both quest-ban warnings on every launch.
    migrationVersion = 2;
    acknowledgedNotices = {
      "quest-ban-warning-2026-08-07" = true;
      "quest-ban-warning-2026-08-26" = true;
    };
  };

  # The old file also had defaultAllowedUsersAndRolesDropdownState = true;
  # nixcord warns that the setting was removed upstream and is ignored.
  showHiddenChannels.enable = true;

  silentTyping = {
    enable = true;
    # One server where typing is shown, i.e. silent typing is OFF there.
    disabledLocations = "505905463980720158";
  };

  webKeybinds = {
    enable = true;
    overrideCommonKeybinds = true;
  };
}
