#!/usr/bin/env bats
# tmux-reset: kills the tmux server and deletes the saved sessions.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../../config/bin/.local/bin/tmux-reset"
  export HOME="$BATS_TEST_TMPDIR/home"
  export TMUX_RESURRECT_DIR="$HOME/.local/share/tmux/resurrect"
  STUB="$BATS_TEST_TMPDIR/stubs"
  export LOG="$BATS_TEST_TMPDIR/tmux.log"
  mkdir -p "$STUB" "$TMUX_RESURRECT_DIR"
  touch "$TMUX_RESURRECT_DIR/tmux_resurrect_1.txt"
  ln -s tmux_resurrect_1.txt "$TMUX_RESURRECT_DIR/last"
  printf '#!/bin/sh\necho "$*" >>"$LOG"\n' >"$STUB/tmux"
  printf '#!/bin/sh\n' >"$STUB/sleep"
  chmod +x "$STUB/tmux" "$STUB/sleep"
  export PATH="$STUB:$PATH"
}

@test "tmux-reset -y kills the server and empties the snapshot dir" {
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  grep -qx "kill-server" "$LOG"
  [ -d "$TMUX_RESURRECT_DIR" ]
  [ -z "$(ls -A "$TMUX_RESURRECT_DIR")" ]
}

@test "tmux-reset deletes only tmux-resurrect files" {
  touch "$TMUX_RESURRECT_DIR/pane_contents.tar.gz" "$TMUX_RESURRECT_DIR/notes.txt"
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ "$(ls -A "$TMUX_RESURRECT_DIR")" = "notes.txt" ]
}

@test "tmux-reset still clears when run inside tmux and its output goes away" {
  run bash -c 'TMUX=/tmp/sock,1,0 bash "$1" -y | true' _ "$SCRIPT"
  [ -z "$(ls -A "$TMUX_RESURRECT_DIR")" ]
}

@test "tmux-reset keeps everything when the prompt is declined" {
  run bash "$SCRIPT" <<<"n"
  [ "$status" -eq 1 ]
  [ -L "$TMUX_RESURRECT_DIR/last" ]
  [ ! -e "$LOG" ]
}

@test "tmux-reset proceeds when the prompt is confirmed" {
  run bash "$SCRIPT" <<<"y"
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$TMUX_RESURRECT_DIR")" ]
}

@test "tmux-reset rejects unknown arguments" {
  run bash "$SCRIPT" -y --nope
  [ "$status" -eq 2 ]
  [ -L "$TMUX_RESURRECT_DIR/last" ]
}

@test "tmux-reset refuses to run without TMUX_RESURRECT_DIR" {
  TMUX_RESURRECT_DIR= run bash "$SCRIPT" -y
  [ "$status" -ne 0 ]
  [ ! -e "$LOG" ]
}

@test ".tmux.conf takes @resurrect-dir from TMUX_RESURRECT_DIR, which ~/.env sets" {
  root="$BATS_TEST_DIRNAME/../.."
  grep -qx 'set -g @resurrect-dir "$TMUX_RESURRECT_DIR"' "$root/config/tmux/.tmux.conf"
  grep -q '^export TMUX_RESURRECT_DIR=' "$root/config/env/.env"
}
