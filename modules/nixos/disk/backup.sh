# empyrean-backup: encrypted snapshots with restic, copied to Proton Drive with
# Proton's own command-line tool. Packaged by backup.nix, which sets the BACKUP_*
# variables and puts restic, proton-drive, jq and friends on PATH.
#
# Two stages on purpose:
#   1. restic writes to a repository on this disk. Works offline, gives history.
#   2. the finished repository files are uploaded. restic never rewrites a file
#      (names are content hashes), so "skip what is already there" is a correct
#      incremental upload and a half-finished run can simply be repeated.
#
# Upload order matters: data before index before snapshots. If an upload dies
# halfway, the copy on Proton Drive still opens and still holds every snapshot
# it listed before.

state="${EMPYREAN_BACKUP_STATE:-$HOME/.local/share/empyrean-backup}"
repo="$state/repo"
status_file="$state/status.json"
remote_root="/my-files"
remote="$remote_root/$BACKUP_REMOTE"

export RESTIC_REPOSITORY="$repo"
export RESTIC_PASSWORD_FILE="$state/password"
umask 077

say() { printf '%s\n' "$*"; }
die() { printf 'empyrean-backup: %s\n' "$*" >&2; exit 1; }

# note KEY JSON-VALUE: update one field of the status file, atomically.
note() {
  mkdir -p "$state"
  [ -s "$status_file" ] || echo '{}' > "$status_file"
  jq --arg k "$1" --argjson v "$2" '.[$k] = $v' "$status_file" > "$status_file.new"
  mv "$status_file.new" "$status_file"
}
note_text() { note "$1" "$(jq -n --arg v "$2" '$v')"; }

ready() { [ -s "$state/password" ] && [ -e "$repo/config" ]; }
need_ready() { ready || die "not set up yet. Run: empyrean-backup setup"; }

signed_in() { proton-drive filesystem list "$remote_root" --json > /dev/null 2>&1; }

# "Not found" and "could not look" must not be confused: taking a network error
# for an empty Proton Drive would start a second backup beside the first.
remote_has_backup() {
  local answer
  answer=$(proton-drive filesystem info "$remote/config" --json 2>&1) && return 0
  case "${answer,,}" in *"not found"*) return 1 ;; esac
  note_text upload "failed"
  note_text error "Could not look at Proton Drive."
  die "could not look at Proton Drive, so nothing was done: ${answer##*$'\n'}"
}

lock() {
  mkdir -p "$state"
  exec 9> "$state/lock"
  flock -n 9 || die "another backup is already running"
}

cmd_setup() {
  [ -t 0 ] || die "setup asks questions, so run it in a terminal"
  mkdir -p "$state"
  # Without a keyring the login below would open a browser and then be lost.
  local answer
  answer=$(proton-drive filesystem list "$remote_root" --json 2>&1) || true
  if [[ "$answer" == *"session from secrets"* ]]; then
    die "KDE's password storage is not reachable, and Proton Drive keeps its login there.
Log out and back in, then try again. If it stays like this, look at
[org.freedesktop.secrets] in ~/.config/kwalletrc: apiEnabled must be true."
  fi
  # Sign in first: only then can we see whether a backup is already up there.
  if signed_in; then
    say "Proton Drive: already signed in."
  else
    say "First: sign in to Proton. Your browser will open."
    proton-drive auth login
    signed_in || die "not signed in to Proton Drive yet. Run setup again."
  fi
  if ready; then
    say "The local backup already exists. Keeping its password."
  elif remote_has_backup; then
    cmd_recover
    return
  else
    if [ ! -s "$state/password" ]; then
      # 160 random bits, in groups that are easy to copy onto paper.
      head -c 20 /dev/urandom | base32 | tr -d '=\n' | fold -w 4 | paste -sd- > "$state/password"
    fi
    say ""
    say "This is your BACKUP PASSWORD. Write it on paper now:"
    say ""
    say "    $(cat "$state/password")"
    say ""
    say "Without it nobody can open the backup, including you. Do not keep it only"
    say "on this computer or only in your password database: the backup is what"
    say "you will need if both are gone."
    say ""
    answer=""
    while [ "$answer" != "$(tail -c 5 "$state/password" | tr -d '\n')" ]; do
      printf 'Type the LAST 4 characters from your paper to continue: '
      read -r answer || die "cancelled"
      answer="${answer^^}"
    done
    restic init
  fi
  say ""
  say "Setup finished. Start the first backup with: empyrean-backup run"
}

# New disk or new computer: bring the existing backup back instead of starting a
# second one. A new repository would have a new password and a new master key,
# and uploading it into the same folder would mix two backups into one.
cmd_recover() {
  [ -t 0 ] || die "this asks for your backup password, so run it in a terminal"
  ! ready || die "this computer already has its backup. To get files out: empyrean-backup restore FOLDER"
  local tmp copy answer
  tmp=$(mktemp -d "$state/recover.XXXXXX")
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmp'" EXIT
  copy="$tmp/${BACKUP_REMOTE##*/}"
  say ""
  say "Proton Drive already holds a backup of this computer. Bringing it back."
  say "(To start over instead: press Ctrl+C, rename the folder \"$BACKUP_REMOTE\""
  say "on drive.proton.me, and run setup again.)"
  say ""
  say "Downloading it now. This can take a while."
  proton-drive filesystem download -f skip -d merge "$remote" "$tmp"
  [ -s "$copy/config" ] || die "the download is not complete. Nothing was changed; run setup again."
  while :; do
    printf 'Type the BACKUP PASSWORD from your paper: '
    read -r answer || die "cancelled"
    printf '%s\n' "${answer^^}" | tr -d ' ' > "$tmp/password"
    if RESTIC_REPOSITORY="$copy" RESTIC_PASSWORD_FILE="$tmp/password" restic cat config --no-cache > /dev/null 2>&1; then break; fi
    say "That does not open it. Check the paper and try again."
  done
  say "Checking the download"
  RESTIC_REPOSITORY="$copy" RESTIC_PASSWORD_FILE="$tmp/password" restic check --no-cache
  mv "$tmp/password" "$state/password"
  mv "$copy" "$repo"
  say ""
  say "Your backup is back. Get your files out with:"
  say "    empyrean-backup restore ~/Restored"
  say "Copy what you need from there. The daily backup goes on from here."
}

cmd_backup() {
  need_ready
  local args=() p summary
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$HOME/$p" ]; then args+=("$HOME/$p"); else say "Skipping $p (not there)"; fi
  done <<< "$BACKUP_PATHS"
  [ "${#args[@]}" -gt 0 ] || die "none of the configured folders exist"

  note_text last_start "$(date -Is)"
  local rc=0
  summary=$(restic backup --json --quiet --exclude-caches --exclude-file "$BACKUP_EXCLUDES" \
    --tag empyrean "${args[@]}" | jq -c 'select(.message_type == "summary")') || rc=$?
  # restic exits 3 when some files could not be read; the snapshot still exists.
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
    note_text error "The snapshot failed (restic exit $rc)."
    die "snapshot failed (restic exit $rc)"
  fi
  [ -n "$summary" ] || { note_text error "restic gave no summary."; die "restic gave no summary"; }
  note last_summary "$summary"
  note_text last_snapshot "$(date -Is)"
  note unreadable "$([ "$rc" -eq 3 ] && echo true || echo false)"
  say "Snapshot saved: $(jq -r '"\(.total_files_processed) files, \(.data_added_packed // .data_added) bytes new"' <<< "$summary")"

  restic forget --quiet --tag empyrean --group-by host --prune \
    --keep-daily "$BACKUP_KEEP_DAILY" --keep-weekly "$BACKUP_KEEP_WEEKLY" --keep-monthly "$BACKUP_KEEP_MONTHLY" \
    || say "Trimming old snapshots failed; the new snapshot is fine."
  note repo_bytes "$(du -sb "$repo" | cut -f1)"
}

cmd_upload() {
  need_ready
  if ! signed_in; then
    note_text upload "signed-out"
    say "Not signed in to Proton Drive. The snapshot is safe on this disk only."
    say "Sign in with: proton-drive auth login"
    return 4
  fi
  # Never mix two backups in one folder: the config file identifies each one.
  if remote_has_backup; then
    local seen
    seen=$(mktemp -d "$state/seen.XXXXXX")
    if ! proton-drive filesystem download -f skip "$remote/config" "$seen" > /dev/null; then
      rm -rf -- "$seen"
      note_text upload "failed"
      note_text error "Could not read the backup on Proton Drive."
      return 5
    fi
    if ! cmp -s "$seen/config" "$repo/config"; then
      rm -rf -- "$seen"
      note_text upload "failed"
      note_text error "Proton Drive holds a different backup in \"$BACKUP_REMOTE\". Nothing was uploaded."
      say "The folder \"$BACKUP_REMOTE\" on Proton Drive belongs to a different backup."
      say "Nothing was uploaded. Rename that folder on drive.proton.me to keep both."
      return 6
    fi
    rm -rf -- "$seen"
  fi
  # Create the folders one level at a time; "already exists" is fine.
  local parent="$remote_root" part
  while IFS= read -r part; do
    [ -n "$part" ] || continue
    proton-drive filesystem list "$parent/$part" --json > /dev/null 2>&1 \
      || proton-drive filesystem create-folder "$parent" "$part"
    parent="$parent/$part"
  done <<< "${BACKUP_REMOTE//\//$'\n'}"

  for part in config keys data index snapshots; do
    say "Uploading $part"
    if ! proton-drive filesystem upload -f skip -d merge -t "$repo/$part" "$remote"; then
      note_text upload "failed"
      note_text error "Uploading '$part' to Proton Drive failed."
      return 5
    fi
  done
  note_text upload "ok"
  note_text last_upload "$(date -Is)"
  note error null
  say "Upload finished."
}

cmd_run() {
  lock
  cmd_backup
  cmd_upload
}

# The only proof a backup works: download it, check every byte, restore files.
cmd_test() {
  need_ready
  lock
  signed_in || die "sign in first: proton-drive auth login"
  local tmp
  tmp=$(mktemp -d "$state/test.XXXXXX")
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmp'" EXIT
  say "Downloading the whole backup from Proton Drive"
  proton-drive filesystem download -f skip -d merge "$remote" "$tmp"
  local copy="$tmp/${BACKUP_REMOTE##*/}"
  [ -e "$copy/config" ] || die "the downloaded copy has no config file"
  say "Checking every byte"
  RESTIC_REPOSITORY="$copy" restic check --read-data --no-cache
  say "Restoring the newest snapshot and comparing it with your files"
  RESTIC_REPOSITORY="$copy" restic restore latest --no-cache --target "$tmp/out" --include "$HOME/$BACKUP_CANARY"
  cmp "$tmp/out$HOME/$BACKUP_CANARY" "$HOME/$BACKUP_CANARY" \
    || die "restored $BACKUP_CANARY differs from the file on disk (did it change since the last backup?)"
  note_text last_test "$(date -Is)"
  say "PASSED: the copy on Proton Drive can be restored."
}

cmd_check() { need_ready; restic check --read-data-subset=5%; note_text last_check "$(date -Is)"; }

cmd_status() {
  if ! ready; then say "Not set up yet. Run: empyrean-backup setup"; return 0; fi
  jq -r '"Last snapshot  \(.last_snapshot // "never")",
         "Last upload    \(.last_upload // "never") (\(.upload // "not tried"))",
         "Restore test   \(.last_test // "never")",
         "Size           \((.repo_bytes // 0) / 1073741824 * 100 | round / 100) GiB",
         (if .error then "Problem        \(.error)" else empty end)' "$status_file"
}

case "${1:-status}" in
  setup) cmd_setup ;;
  recover) signed_in || proton-drive auth login; remote_has_backup || die "there is no backup of this computer on Proton Drive"; mkdir -p "$state"; cmd_recover ;;
  run) cmd_run ;;
  snapshot) lock; cmd_backup ;;
  upload) lock; cmd_upload ;;
  test) cmd_test ;;
  check) cmd_check ;;
  status) cmd_status ;;
  snapshots) need_ready; restic snapshots ;;
  restore)
    need_ready
    [ -n "${2:-}" ] || die "usage: empyrean-backup restore FOLDER [PATH-INSIDE-BACKUP]"
    [ ! -e "$2" ] || die "$2 already exists; give a new folder so nothing is overwritten"
    if [ -n "${3:-}" ]; then restic restore latest --target "$2" --include "$3"
    else restic restore latest --target "$2"; fi
    ;;
  *)
    say "empyrean-backup setup | recover | run | status | test | check | snapshots | restore FOLDER [PATH]"
    [ "$1" = help ] || [ "$1" = --help ] || exit 2
    ;;
esac
