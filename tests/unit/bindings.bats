#!/usr/bin/env bats
# Unit tests for the clipboard mirroring in config/zsh/.config/zsh/bindings.zsh.
# Sourced in a zsh subprocess with `zle`/`bindkey` stubbed (no line editor
# outside an interactive shell) and stub clipboard binaries on PATH.

setup() {
  BINDINGS_ZSH="$BATS_TEST_DIRNAME/../../config/zsh/.config/zsh/bindings.zsh"
  STUB="$BATS_TEST_TMPDIR/stubs"
  CLIP="$BATS_TEST_TMPDIR/clip"
  mkdir -p "$STUB"
  for bin in pbcopy wl-copy xclip; do
    # Copy records "<bin> <args>" then stdin; `xclip ... -o` is a paste instead.
    printf '#!/bin/sh\ncase "$*" in *-o) printf "from-%s"; exit ;; esac\necho "%s $*" >"%s"; cat >>"%s"\n' \
      "$bin" "$bin" "$CLIP" "$CLIP" >"$STUB/$bin"
  done
  printf '#!/bin/sh\nprintf "from-wl-paste"\n' >"$STUB/wl-paste"
  chmod +x "$STUB"/*
}

# Source bindings.zsh with OSTYPE forced, yank "hello", then paste.
yank_and_put() {
  zsh -c "zle() { :; }; bindkey() { :; }
    OSTYPE='$1'
    source '$BINDINGS_ZSH'
    CUTBUFFER=hello; _clip-vi-yank
    _clip-vi-put-after; print -r -- \"put=\$CUTBUFFER\""
}

@test "linux on wayland copies via wl-copy and pastes via wl-paste" {
  PATH="$STUB:/usr/bin:/bin" WAYLAND_DISPLAY=wayland-0 DISPLAY='' run yank_and_put linux-gnu
  [ "$status" -eq 0 ]
  [ "$output" = "put=from-wl-paste" ]
  [ "$(head -n1 "$CLIP")" = "wl-copy " ]
  [ "$(tail -n1 "$CLIP")" = "hello" ]
}

@test "linux on x11 copies via xclip to the clipboard selection" {
  PATH="$STUB:/usr/bin:/bin" WAYLAND_DISPLAY='' DISPLAY=:0 run yank_and_put linux-gnu
  [ "$output" = "put=from-xclip" ]
  [ "$(head -n1 "$CLIP")" = "xclip -selection clipboard" ]
  [ "$(tail -n1 "$CLIP")" = "hello" ]
}

@test "macOS copies via pbcopy" {
  PATH="$STUB:/usr/bin:/bin" run yank_and_put darwin24.0
  [ "$(head -n1 "$CLIP")" = "pbcopy " ]
}

@test "no clipboard backend leaves the default vi widgets untouched" {
  PATH="/usr/bin:/bin" WAYLAND_DISPLAY='' DISPLAY='' run zsh -c "zle() { :; }; bindkey() { :; }
    OSTYPE=linux-gnu; source '$BINDINGS_ZSH'
    (( \$+functions[_clip-vi-yank] )) && echo defined || echo undefined"
  [ "$output" = "undefined" ]
}
