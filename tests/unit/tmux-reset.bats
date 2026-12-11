#!/usr/bin/env bats
# tmux-reset: kills the tmux server and wipes the tmux-resurrect snapshots.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../../config/bin/.local/bin/tmux-reset"
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  export XDG_CONFIG_HOME="$HOME/.config"
  STUB="$BATS_TEST_TMPDIR/stubs"
  export LOG="$BATS_TEST_TMPDIR/tmux.log"
  LEGACY="$HOME/.tmux/resurrect"
  XDG="$XDG_DATA_HOME/tmux/resurrect"
  mkdir -p "$STUB" "$LEGACY" "$XDG"
  touch "$LEGACY/tmux_resurrect_20260101T000000.txt"
  touch "$XDG/tmux_resurrect_20260102T000000.txt" "$XDG/pane_contents.tar.gz"
  ln -s tmux_resurrect_20260102T000000.txt "$XDG/last"
  mkdir -p "$XDG/restore/pane_contents"

  # Stub tmux: log every call; answer @resurrect-dir from $RESURRECT_DIR; act
  # as if no server is running when $NO_SERVER is set; on kill-server, note
  # whether the snapshots were still there (they must not be cleared yet).
  cat >"$STUB/tmux" <<'STUBEOF'
#!/bin/sh
echo "$*" >>"$LOG"
[ -n "${NO_SERVER:-}" ] && exit 1
case "$*" in
"show-options -gqv @resurrect-dir") printf '%s\n' "${RESURRECT_DIR:-}" ;;
kill-server) [ -e "$XDG_DATA_HOME/tmux/resurrect/last" ] && echo "snapshots-present-at-kill" >>"$LOG" ;;
esac
exit 0
STUBEOF
  chmod +x "$STUB/tmux"
  export PATH="$STUB:$PATH"
}

assert_cleared() {
  [ -z "$(ls -A "$1")" ]
}

@test "tmux-reset -y kills the server, then clears both default snapshot dirs" {
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -d "$LEGACY" ]
  assert_cleared "$LEGACY"
  assert_cleared "$XDG"
  grep -qx "kill-server" "$LOG"
  grep -qx "snapshots-present-at-kill" "$LOG"
}

@test "tmux-reset still clears when run inside tmux and its output goes away" {
  # Inside tmux the pane or job pipe closes with the server; `| true` closes
  # the pipe before the script writes its progress.
  run bash -c 'TMUX=/tmp/sock,1,0 bash "$1" -y | true' _ "$SCRIPT"
  assert_cleared "$LEGACY"
  assert_cleared "$XDG"
}

@test "tmux-reset leaves files tmux-resurrect did not write" {
  mkdir -p "$HOME/backups"
  mkdir -p "$HOME/backups/save/pane_contents" "$HOME/backups/restore/pane_contents"
  touch "$HOME/backups/tmux_resurrect_x.txt" "$HOME/backups/documents.tar"
  touch "$HOME/backups/save/pane_contents/pane-%1" "$HOME/backups/save/notes.txt"
  RESURRECT_DIR='~/backups' run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/backups/tmux_resurrect_x.txt" ]
  [ ! -e "$HOME/backups/save/pane_contents" ]
  [ ! -e "$HOME/backups/restore" ]
  [ -e "$HOME/backups/documents.tar" ]
  [ -e "$HOME/backups/save/notes.txt" ]
}

@test "tmux-reset expands \$HOSTNAME in a configured @resurrect-dir" {
  printf '#!/bin/sh\necho box\n' >"$STUB/hostname"
  chmod +x "$STUB/hostname"
  mkdir -p "$HOME/backups/box"
  touch "$HOME/backups/box/tmux_resurrect_x.txt"
  RESURRECT_DIR='~/backups/$HOSTNAME' run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  assert_cleared "$HOME/backups/box"
}

@test "tmux-reset reads @resurrect-dir from the tmux config when no server runs" {
  mkdir -p "$HOME/custom"
  touch "$HOME/custom/tmux_resurrect_x.txt"
  echo "set -g @resurrect-dir '~/custom'" >"$HOME/.tmux.conf"
  NO_SERVER=1 run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  assert_cleared "$HOME/custom"
  assert_cleared "$XDG"
}

@test "tmux-reset clears a snapshot dir that is a symlink, keeping its target" {
  rm -rf "$LEGACY"
  mkdir -p "$HOME/storage"
  touch "$HOME/storage/tmux_resurrect_x.txt"
  ln -s "$HOME/storage" "$LEGACY"
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -d "$HOME/storage" ]
  assert_cleared "$HOME/storage"
}

@test "tmux-reset keeps everything when the prompt is declined" {
  run bash "$SCRIPT" <<<"n"
  [ "$status" -eq 1 ]
  [ -e "$LEGACY/tmux_resurrect_20260101T000000.txt" ]
  [ -L "$XDG/last" ]
  ! grep -qx "kill-server" "$LOG"
}

@test "tmux-reset proceeds when the prompt is confirmed" {
  run bash "$SCRIPT" <<<"y"
  [ "$status" -eq 0 ]
  assert_cleared "$LEGACY"
  grep -qx "kill-server" "$LOG"
}

@test "tmux-reset rejects unknown arguments" {
  run bash "$SCRIPT" --nope
  [ "$status" -eq 2 ]
  [ ! -e "$LOG" ] || ! grep -qx "kill-server" "$LOG"
  [ -e "$LEGACY/tmux_resurrect_20260101T000000.txt" ]
}
