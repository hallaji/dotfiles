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
  mkdir -p "$STUB" "$XDG"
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

@test "tmux-reset -y kills the server, then clears the XDG snapshot dir" {
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -d "$XDG" ]
  assert_cleared "$XDG"
  grep -qx "kill-server" "$LOG"
  grep -qx "snapshots-present-at-kill" "$LOG"
}

@test "tmux-reset uses ~/.tmux/resurrect when it exists, as tmux-resurrect does" {
  mkdir -p "$LEGACY"
  touch "$LEGACY/tmux_resurrect_20260101T000000.txt"
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  assert_cleared "$LEGACY"
  [ -L "$XDG/last" ]
}

@test "tmux-reset still clears when run inside tmux and its output goes away" {
  # Inside tmux the pane or job pipe closes with the server; `| true` closes
  # the pipe before the script writes its progress.
  run bash -c 'TMUX=/tmp/sock,1,0 bash "$1" -y | true' _ "$SCRIPT"
  assert_cleared "$XDG"
}

@test "tmux-reset clears only the configured @resurrect-dir, and only resurrect's files" {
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
  [ -L "$XDG/last" ]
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

@test "tmux-reset uses TMUX_RESURRECT_DIR when no server runs" {
  mkdir -p "$HOME/custom" "$LEGACY"
  touch "$HOME/custom/tmux_resurrect_x.txt" "$LEGACY/tmux_resurrect_x.txt"
  TMUX_RESURRECT_DIR="$HOME/custom" NO_SERVER=1 run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  assert_cleared "$HOME/custom"
  # The old default is cleared too, or .tmux.conf would move it back on start.
  assert_cleared "$LEGACY"
  [ -L "$XDG/last" ]
}

@test ".tmux.conf takes @resurrect-dir from TMUX_RESURRECT_DIR, which ~/.env sets" {
  root="$BATS_TEST_DIRNAME/../.."
  grep -qx 'set -g @resurrect-dir "$TMUX_RESURRECT_DIR"' "$root/config/tmux/.tmux.conf"
  grep -q '^export TMUX_RESURRECT_DIR=' "$root/config/env/.env"
}

@test "tmux-reset clears a snapshot dir that is a symlink, keeping its target" {
  mkdir -p "$HOME/storage" "$HOME/.tmux"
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
  [ -e "$XDG/tmux_resurrect_20260102T000000.txt" ]
  [ -L "$XDG/last" ]
  ! grep -qx "kill-server" "$LOG"
}

@test "tmux-reset proceeds when the prompt is confirmed" {
  run bash "$SCRIPT" <<<"y"
  [ "$status" -eq 0 ]
  assert_cleared "$XDG"
  grep -qx "kill-server" "$LOG"
}

@test "tmux-reset waits for an in-flight background save before clearing" {
  # A save still running after the kill writes a snapshot 2s later; the stub
  # pgrep reports it running until it has finished.
  marker="$BATS_TEST_TMPDIR/saving"
  touch "$marker"
  printf '#!/bin/sh\n[ -e "%s" ]\n' "$marker" >"$STUB/pgrep"
  chmod +x "$STUB/pgrep"
  (
    sleep 2
    touch "$XDG/tmux_resurrect_late.txt"
    rm -f "$marker"
  ) &
  run bash "$SCRIPT" -y
  wait
  [ "$status" -eq 0 ]
  assert_cleared "$XDG"
}

@test "tmux-reset deletes nothing if a save never finishes" {
  printf '#!/bin/sh\nexit 0\n' >"$STUB/pgrep"
  printf '#!/bin/sh\n' >"$STUB/sleep"
  chmod +x "$STUB/pgrep" "$STUB/sleep"
  run bash "$SCRIPT" -y
  [ "$status" -eq 1 ]
  [ -L "$XDG/last" ]
}

@test "tmux-reset also clears TMUX_RESURRECT_DIR when the server uses another dir" {
  mkdir -p "$HOME/live" "$HOME/next"
  touch "$HOME/live/tmux_resurrect_x.txt" "$HOME/next/tmux_resurrect_y.txt"
  RESURRECT_DIR="$HOME/live" TMUX_RESURRECT_DIR="$HOME/next" run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  assert_cleared "$HOME/live"
  assert_cleared "$HOME/next"
}

@test "tmux-reset rejects an unknown argument even after -y" {
  run bash "$SCRIPT" -y --nope
  [ "$status" -eq 2 ]
  [ -L "$XDG/last" ]
}

@test "tmux-reset rejects unknown arguments" {
  run bash "$SCRIPT" --nope
  [ "$status" -eq 2 ]
  [ ! -e "$LOG" ] || ! grep -qx "kill-server" "$LOG"
  [ -L "$XDG/last" ]
}
