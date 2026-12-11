#!/usr/bin/env bats
# tmux-reset: wipes the tmux-resurrect snapshots and kills the tmux server.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../../config/bin/.local/bin/tmux-reset"
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  STUB="$BATS_TEST_TMPDIR/stubs"
  LOG="$BATS_TEST_TMPDIR/tmux.log"
  mkdir -p "$STUB" "$HOME/.tmux/resurrect" "$XDG_DATA_HOME/tmux/resurrect"
  touch "$HOME/.tmux/resurrect/old.txt" "$XDG_DATA_HOME/tmux/resurrect/new.txt"
  ln -s new.txt "$XDG_DATA_HOME/tmux/resurrect/last"

  # Stub tmux: log every call; answer @resurrect-dir from $RESURRECT_DIR.
  cat >"$STUB/tmux" <<STUBEOF
#!/bin/sh
echo "\$*" >>"$LOG"
case "\$*" in
"show-options -gqv @resurrect-dir") printf '%s\n' "\${RESURRECT_DIR:-}" ;;
esac
STUBEOF
  chmod +x "$STUB/tmux"
  export PATH="$STUB:$PATH"
}

@test "tmux-reset -y clears both default snapshot dirs and kills the server" {
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -d "$HOME/.tmux/resurrect" ]
  [ -z "$(ls -A "$HOME/.tmux/resurrect")" ]
  [ -z "$(ls -A "$XDG_DATA_HOME/tmux/resurrect")" ]
  grep -qx "kill-server" "$LOG"
}

@test "tmux-reset clears a configured @resurrect-dir, expanding ~" {
  mkdir -p "$HOME/custom"
  touch "$HOME/custom/snap.txt"
  RESURRECT_DIR='~/custom' run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$HOME/custom")" ]
}

@test "tmux-reset expands \$HOSTNAME in a configured @resurrect-dir" {
  printf '#!/bin/sh\necho box\n' >"$STUB/hostname"
  chmod +x "$STUB/hostname"
  mkdir -p "$HOME/backups/box"
  touch "$HOME/backups/box/snap.txt"
  RESURRECT_DIR='~/backups/$HOSTNAME' run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$HOME/backups/box")" ]
}

@test "tmux-reset clears a snapshot dir that is a symlink, keeping its target" {
  rm -rf "$HOME/.tmux/resurrect"
  mkdir -p "$HOME/storage"
  touch "$HOME/storage/snap.txt"
  ln -s "$HOME/storage" "$HOME/.tmux/resurrect"
  run bash "$SCRIPT" -y
  [ "$status" -eq 0 ]
  [ -d "$HOME/storage" ]
  [ -z "$(ls -A "$HOME/storage")" ]
}

@test "tmux-reset keeps everything when the prompt is declined" {
  run bash "$SCRIPT" <<<"n"
  [ "$status" -eq 1 ]
  [ -e "$HOME/.tmux/resurrect/old.txt" ]
  [ -e "$XDG_DATA_HOME/tmux/resurrect/new.txt" ]
  ! grep -qx "kill-server" "$LOG"
}

@test "tmux-reset proceeds when the prompt is confirmed" {
  run bash "$SCRIPT" <<<"y"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.tmux/resurrect/old.txt" ]
  grep -qx "kill-server" "$LOG"
}

@test "tmux-reset rejects unknown arguments" {
  run bash "$SCRIPT" --nope
  [ "$status" -eq 2 ]
  [ ! -e "$LOG" ] || ! grep -qx "kill-server" "$LOG"
  [ -e "$HOME/.tmux/resurrect/old.txt" ]
}
