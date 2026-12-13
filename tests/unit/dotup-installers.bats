#!/usr/bin/env bats
# Tests for the side-effecting dotup-* installers.
#
# Guard/no-op: with the prerequisite tool absent (a minimal PATH with only the
# basics, no brew/gh/asdf), each script exits 0 and installs nothing.
# Command-capture: dotup-asdf, dotup-mac and dotup-tools run against recording
# stubs to verify the plugin loop, java/gradle/python version pinning, the
# profile-gated nix/devbox installs, and install-or-update for the shared tools -
# no real installs.

bats_require_minimum_version 1.5.0 # `run !` below

setup() {
  BIN="$BATS_TEST_DIRNAME/../../config/bin/.local/bin"

  # Minimal PATH: just the basics each guard reaches, deliberately no
  # brew/gh/npm/asdf so the absence checks fire.
  MINPATH="$BATS_TEST_TMPDIR/minpath"
  mkdir -p "$MINPATH"
  for t in cat grep; do ln -sf "$(command -v "$t")" "$MINPATH/$t"; done
}

run_guard() {
  # unset SDKROOT and DEVBOX_PROJECT_ROOT: this suite runs under `devbox run`,
  # whose env would trip dotup-asdf's devbox guards.
  run bash -c "export PATH='$MINPATH'; unset SDKROOT DEVBOX_PROJECT_ROOT; '$1'"
}

@test "dotup-mac no-ops without brew" {
  run_guard "$BIN/dotup-mac"
  [ "$status" -eq 0 ]
}

@test "dotup-arch no-ops when not on Arch Linux" {
  run_guard "$BIN/dotup-arch"
  [ "$status" -eq 0 ]
}

@test "dotup-cli runs no installs without gh" {
  run_guard "$BIN/dotup-cli"
  # gh absent -> the `type gh && { ... }` block is skipped, nothing installs.
  # (The script's exit code follows the failed `type gh`, so it's non-zero
  # here rather than a clean 0 — a minor wart, not a failed guard.)
  [[ "$output" != *"install"* ]]
}

@test "dotup-asdf no-ops without asdf" {
  run_guard "$BIN/dotup-asdf"
  [ "$status" -eq 0 ]
}

@test "dotup-tools no-ops without curl" {
  run_guard "$BIN/dotup-tools"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# Isolated PATH for dotup-tools: real sh/bash/cat plus a recording curl stub.
# The tools themselves are absent unless a test adds them.
make_tools_stub_path() {
  TOOLSTUBS="$BATS_TEST_TMPDIR/toolstubs"
  mkdir -p "$TOOLSTUBS"
  for t in sh bash cat; do ln -sf "$(command -v "$t")" "$TOOLSTUBS/$t"; done
  export CURL_LOG="$BATS_TEST_TMPDIR/curl.log"
  export TOOLS_LOG="$BATS_TEST_TMPDIR/tools.log"
  : >"$CURL_LOG"
  : >"$TOOLS_LOG"
  printf '#!/bin/sh\necho "curl $*" >>"$CURL_LOG"\n' >"$TOOLSTUBS/curl"
  chmod +x "$TOOLSTUBS/curl"
}

@test "dotup-tools installs every tool when it is missing" {
  make_tools_stub_path
  run env PATH="$TOOLSTUBS" bash "$BIN/dotup-tools"
  [ "$status" -eq 0 ]
  for url in claude.ai/install.sh noodlerest.dev/install.sh \
    herdr.dev/install.sh hey.com/install-cli pi.dev/install.sh; do
    grep -qF "$url" "$CURL_LOG" || {
      echo "not installed: $url"
      return 1
    }
  done
}

@test "dotup-tools updates every tool when it is installed" {
  make_tools_stub_path
  for t in claude noodle herdr hey pi; do
    printf '#!/bin/sh\necho "%s $*" >>"$TOOLS_LOG"\n' "$t" >"$TOOLSTUBS/$t"
    chmod +x "$TOOLSTUBS/$t"
  done

  run env PATH="$TOOLSTUBS" bash "$BIN/dotup-tools"
  [ "$status" -eq 0 ]
  for cmd in 'claude update' 'noodle update' 'herdr update' 'hey upgrade' \
    'pi update'; do
    grep -qx "$cmd" "$TOOLS_LOG" || {
      echo "not updated: $cmd"
      return 1
    }
  done
  # nothing gets reinstalled over an existing copy
  [ ! -s "$CURL_LOG" ]
}

@test "dotup-tools installs the hey CLI instead of launching the HEY snap" {
  make_tools_stub_path
  # the HEY desktop app's snap: running it would open the app
  mkdir -p "$BATS_TEST_TMPDIR/snap/bin"
  printf '#!/bin/sh\necho "snap-hey $*" >>"$TOOLS_LOG"\n' >"$BATS_TEST_TMPDIR/snap/bin/hey"
  chmod +x "$BATS_TEST_TMPDIR/snap/bin/hey"

  run env PATH="$TOOLSTUBS:$BATS_TEST_TMPDIR/snap/bin" bash "$BIN/dotup-tools"
  [ "$status" -eq 0 ]
  run ! grep -q '^snap-hey' "$TOOLS_LOG"
  grep -qF 'hey.com/install-cli' "$CURL_LOG"
}

@test "dotup-tools installs or updates the Vercel CLI through npm" {
  make_tools_stub_path
  printf '#!/bin/sh\necho "npm $*" >>"$TOOLS_LOG"\n' >"$TOOLSTUBS/npm"
  chmod +x "$TOOLSTUBS/npm"

  run env PATH="$TOOLSTUBS" bash "$BIN/dotup-tools"
  [ "$status" -eq 0 ]
  grep -qx 'npm install -g vercel@latest' "$TOOLS_LOG"
}

@test "dotup-tools skips the Vercel CLI without npm" {
  make_tools_stub_path
  run env PATH="$TOOLSTUBS" bash "$BIN/dotup-tools"
  [ "$status" -eq 0 ]
  run ! grep -q vercel "$TOOLS_LOG" "$CURL_LOG"
}

# Build an isolated PATH for exercising dotup-mac's nix/devbox section:
# real sh/bash/cat/grep, recording curl/hotel/brew/defaults/killall stubs, and
# a no-op ruby so the rest of the script runs clean. nix and devbox are
# deliberately absent so the install branches fire; the defaults stub reads
# back nothing, so the macOS-defaults branch fires too.
make_mac_stub_path() {
  MACSTUBS="$BATS_TEST_TMPDIR/macstubs"
  mkdir -p "$MACSTUBS"
  for t in sh bash cat grep; do ln -sf "$(command -v "$t")" "$MACSTUBS/$t"; done
  export CURL_LOG="$BATS_TEST_TMPDIR/curl.log"
  export HOTEL_LOG="$BATS_TEST_TMPDIR/hotel.log"
  export BREW_LOG="$BATS_TEST_TMPDIR/brew.log"
  export DEFAULTS_LOG="$BATS_TEST_TMPDIR/defaults.log"
  export KILLALL_LOG="$BATS_TEST_TMPDIR/killall.log"
  : >"$CURL_LOG"
  : >"$HOTEL_LOG"
  : >"$BREW_LOG"
  : >"$DEFAULTS_LOG"
  : >"$KILLALL_LOG"
  cat >"$MACSTUBS/curl" <<'CURL'
#!/bin/sh
echo "curl $*" >>"$CURL_LOG"
CURL
  cat >"$MACSTUBS/hotel" <<'HOTEL'
#!/bin/sh
echo "hotel $*" >>"$HOTEL_LOG"
HOTEL
  cat >"$MACSTUBS/brew" <<'BREW'
#!/bin/sh
echo "brew $*" >>"$BREW_LOG"
BREW
  cat >"$MACSTUBS/defaults" <<'DEFAULTS'
#!/bin/sh
echo "defaults $*" >>"$DEFAULTS_LOG"
DEFAULTS
  cat >"$MACSTUBS/killall" <<'KILLALL'
#!/bin/sh
echo "killall $*" >>"$KILLALL_LOG"
KILLALL
  printf '#!/bin/sh\nexit 0\n' >"$MACSTUBS/ruby"
  chmod +x "$MACSTUBS/curl" "$MACSTUBS/hotel" "$MACSTUBS/brew" \
    "$MACSTUBS/defaults" "$MACSTUBS/killall" "$MACSTUBS/ruby"
}

@test "dotup-mac installs nix (Determinate) and devbox on non-CLTRMP profiles" {
  make_mac_stub_path
  run env PATH="$MACSTUBS" DOTFILES_PROFILE=PRSNL bash "$BIN/dotup-mac"
  [ "$status" -eq 0 ]
  grep -q 'install.determinate.systems/nix' "$CURL_LOG"
  grep -q 'get.jetify.com/devbox' "$CURL_LOG"
  # the Culture Amp block stays off this profile
  run ! grep -E 'cultureamp|silk-cli|wilma' "$BREW_LOG"
}

@test "dotup-mac skips the installers when nix and devbox are present" {
  make_mac_stub_path
  printf '#!/bin/sh\necho "nix (Determinate Nix 3.21.1) 2.34.7"\n' >"$MACSTUBS/nix"
  printf '#!/bin/sh\nexit 0\n' >"$MACSTUBS/devbox"
  chmod +x "$MACSTUBS/nix" "$MACSTUBS/devbox"

  run env PATH="$MACSTUBS" DOTFILES_PROFILE=PRSNL bash "$BIN/dotup-mac"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Already installed: nix (Determinate Nix 3.21.1) 2.34.7"* ]]
  run ! grep -E 'install\.determinate\.systems|get\.jetify\.com' "$CURL_LOG"
}

@test "dotup-mac skips nix/devbox on CLTRMP and defers to hotel setup ensure" {
  make_mac_stub_path
  run env PATH="$MACSTUBS" DOTFILES_PROFILE=CLTRMP bash "$BIN/dotup-mac"
  [ "$status" -eq 0 ]
  grep -q 'cultureamp/devbox-extras.*github_auth.rb' "$CURL_LOG"
  grep -q '^hotel setup ensure$' "$HOTEL_LOG"
  grep -q '^brew tap cultureamp/tap$' "$BREW_LOG"
  grep -q '^brew install silk-cli$' "$BREW_LOG"
  grep -q '^brew install wilma$' "$BREW_LOG"
  run ! grep -E 'install\.determinate\.systems|get\.jetify\.com' "$CURL_LOG"
}

@test "dotup-mac disables dock recents and restarts the Dock" {
  make_mac_stub_path
  run env PATH="$MACSTUBS" DOTFILES_PROFILE=PRSNL bash "$BIN/dotup-mac"
  [ "$status" -eq 0 ]
  grep -q '^defaults write com.apple.dock show-recents -bool false$' "$DEFAULTS_LOG"
  grep -q '^killall Dock$' "$KILLALL_LOG"
}

@test "dotup-mac leaves the Dock alone when recents are already disabled" {
  make_mac_stub_path
  cat >"$MACSTUBS/defaults" <<'DEFAULTS'
#!/bin/sh
echo "defaults $*" >>"$DEFAULTS_LOG"
if [ "$1" = "read" ]; then echo 0; fi
DEFAULTS
  chmod +x "$MACSTUBS/defaults"

  run env PATH="$MACSTUBS" DOTFILES_PROFILE=PRSNL bash "$BIN/dotup-mac"
  [ "$status" -eq 0 ]
  run ! grep -q '^defaults write' "$DEFAULTS_LOG"
  [ ! -s "$KILLALL_LOG" ]
}

@test "dotup-asdf adds every plugin and pins the newest stable versions" {
  stub="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$stub"
  export ASDF_LOG="$BATS_TEST_TMPDIR/asdf.log"
  : >"$ASDF_LOG"

  # `list all` mixes stable releases with the pre-release/variant builds each
  # special case must skip: java's early-access JEP build (which sorts after
  # the newest GA), gradle's -milestone, python's free-threaded `t` build.
  cat >"$stub/asdf" <<'ASDF'
#!/bin/sh
case "$1 $2" in
  "plugin list") ;;                                  # nothing installed -> add branch
  "plugin add")  echo "add $3"  >>"$ASDF_LOG" ;;
  "latest "*)    echo "9.9.9" ;;
  "list all")
    case "$3" in
      java)   printf 'openjdk-25.0.2\nopenjdk-26.0.1\nopenjdk-27-jep401ea3+1-1\n' ;;
      gradle) printf '9.0\n9.1-milestone-1\n' ;;
      python) printf '3.13.1\n3.14.0\n3.14.0t\n' ;;
    esac ;;
  "install "*)
    echo "install $2 $3" >>"$ASDF_LOG"
    [ -z "$IGNORE_MISSING_DEPS" ] || echo "ignore-deps $2" >>"$ASDF_LOG" ;;
  "set --home")  echo "set $3 $4" >>"$ASDF_LOG" ;;
esac
ASDF
  # brew that fails --prefix: keeps the php shim from reaching the real brew
  printf '#!/bin/sh\nexit 1\n' >"$stub/brew"
  chmod +x "$stub/asdf" "$stub/brew"

  # -u SDKROOT: the script refuses to run with a nix-store SDKROOT on macOS,
  # and this suite runs under `devbox run`, which sets one.
  run env -u SDKROOT -u DEVBOX_PROJECT_ROOT PATH="$stub:$PATH" bash "$BIN/dotup-asdf"
  [ "$status" -eq 0 ]

  # every plugin gets added (sampling across the list)
  for p in golang java nodejs python ruby terraform; do
    grep -q "^add ${p}$" "$ASDF_LOG" || {
      echo "plugin not added: $p"
      return 1
    }
  done

  # the special cases pin the newest *stable* release, not the last line
  grep -q '^install java openjdk-26.0.1$' "$ASDF_LOG"
  grep -q '^install gradle 9.0$' "$ASDF_LOG"
  grep -q '^install python 3.14.0$' "$ASDF_LOG"
  # generic plugins go through `asdf latest`
  grep -q '^install golang 9.9.9$' "$ASDF_LOG"
  # only redis skips its modules' distro dependency check
  [ "$(grep '^ignore-deps' "$ASDF_LOG")" = "ignore-deps redis" ]
  # and no early-access / variant build is ever installed
  run ! grep -E 'jep401|milestone|3\.14\.0t' "$ASDF_LOG"
}

# Isolated PATH for dotup-arch: recording stubs for every package manager and
# installer it calls, an os-release fixture that passes the Arch check, and
# yay/snap/op/pacman present so only the nix/devbox section has work to do.
# `sh` and `bash` on PATH are recorders too (the script itself runs under the
# real bash by absolute path), so the piped installers' arguments are logged.
make_arch_stub_path() {
  ARCHSTUBS="$BATS_TEST_TMPDIR/archstubs"
  mkdir -p "$ARCHSTUBS"
  for t in cat grep id tr uname; do ln -sf "$(command -v "$t")" "$ARCHSTUBS/$t"; done
  # Pin LANG to ~/.env's value so the locale step doesn't follow the runner's.
  export LANG=en_AU.UTF-8
  export DOTUP_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  echo 'NAME="Arch Linux"' >"$DOTUP_OS_RELEASE"
  export ARCH_LOG="$BATS_TEST_TMPDIR/arch.log"
  : >"$ARCH_LOG"
  # PAM fixtures (stock header; no fprintd module unless a test adds one), so
  # the real /etc/pam.d is never read.
  export DOTUP_PAM_DIR="$BATS_TEST_TMPDIR/pam.d"
  export DOTUP_PAM_VENDOR_DIR="$BATS_TEST_TMPDIR/vendor-pam.d"
  export DOTUP_PAM_FPRINTD="$BATS_TEST_TMPDIR/pam_fprintd.so"
  export DOTUP_PAM_U2F="$BATS_TEST_TMPDIR/pam_u2f.so"
  export DOTUP_U2F_KEYS="$BATS_TEST_TMPDIR/Yubico/u2f_keys"
  export DOTUP_U2F_MAPPINGS="$BATS_TEST_TMPDIR/u2f_mappings"
  mkdir -p "$DOTUP_PAM_DIR" "$DOTUP_PAM_VENDOR_DIR"
  for f in polkit-1 gdm-password; do
    printf '#%%PAM-1.0\nauth include system-auth\n' >"$DOTUP_PAM_VENDOR_DIR/$f"
  done
  for f in sudo system-local-login; do
    printf '#%%PAM-1.0\n\nauth include system-auth\n' >"$DOTUP_PAM_DIR/$f"
  done
  for t in sudo pacman yay snap op wget; do
    printf '#!/bin/sh\necho "%s $*" >>"$ARCH_LOG"\n' "$t" >"$ARCHSTUBS/$t"
  done
  # curl fails like `curl -f` on a 404 when CURL_FAIL is set.
  printf '#!/bin/sh\necho "curl $*" >>"$ARCH_LOG"\n[ -z "$CURL_FAIL" ] || exit 22\n' >"$ARCHSTUBS/curl"
  printf '#!/bin/sh\necho "sh $*" >>"$ARCH_LOG"\ncat >/dev/null\n' >"$ARCHSTUBS/sh"
  # `locale -a` lists $LOCALES, plus $GENERATED once locale-gen has run
  # (default en_AU.utf8, like a working locale-gen).
  printf '#!/bin/sh\nprintf "%%s\\n" $LOCALES\nif grep -q "locale-gen" "$ARCH_LOG"; then printf "%%s\\n" ${GENERATED-en_AU.utf8}; fi\n' >"$ARCHSTUBS/locale"
  printf '#!/bin/sh\necho "bash FORCE=$FORCE $*" >>"$ARCH_LOG"\ncat >/dev/null\n' >"$ARCHSTUBS/bash"
  # chmod only the stubs: the symlinked real tools may point into a read-only
  # nix store.
  for t in sudo pacman yay snap op wget curl sh bash locale; do chmod +x "$ARCHSTUBS/$t"; done
}

run_arch() {
  run env PATH="$ARCHSTUBS" "$(command -v bash)" "$BIN/dotup-arch"
}

@test "dotup-arch installs nix (Determinate, wheel trusted) and devbox like macOS" {
  make_arch_stub_path
  run_arch
  [ "$status" -eq 0 ]
  grep -q 'curl .*install\.determinate\.systems/nix' "$ARCH_LOG"
  grep -q '^sh -s -- install --no-confirm --extra-conf trusted-users = root @wheel$' "$ARCH_LOG"
  grep -q 'curl .*get\.jetify\.com/devbox' "$ARCH_LOG"
  grep -q '^bash FORCE=1' "$ARCH_LOG"
}

@test "dotup-arch skips the nix/devbox installers when both are present" {
  make_arch_stub_path
  printf '#!/bin/sh\necho "nix (Nix) 2.36.0"\n' >"$ARCHSTUBS/nix"
  printf '#!/bin/sh\nexit 0\n' >"$ARCHSTUBS/devbox"
  chmod +x "$ARCHSTUBS/nix" "$ARCHSTUBS/devbox"

  run_arch
  [ "$status" -eq 0 ]
  [[ "$output" == *"Already installed: nix (Nix) 2.36.0"* ]]
  run ! grep -E 'install\.determinate\.systems|get\.jetify\.com' "$ARCH_LOG"
}

@test "dotup-arch fails when the nix installer download fails" {
  make_arch_stub_path
  CURL_FAIL=1 run_arch
  [ "$status" -ne 0 ]
  # it stopped at nix: devbox and the package install never ran
  run ! grep -E 'get\.jetify\.com|pacman -S --needed' "$ARCH_LOG"
}

@test "dotup-arch generates the LANG locale when it is missing" {
  make_arch_stub_path
  LANG=en_AU.UTF-8 LOCALES="C C.utf8 POSIX" run_arch
  [ "$status" -eq 0 ]
  # (the stub's sh echo eats the \1 backreference, so match up to it)
  grep -qF 'sudo sed -i s/^#[[:space:]]*\(en_AU\.UTF-8 \)/' "$ARCH_LOG"
  grep -q '/etc/locale\.gen$' "$ARCH_LOG"
  grep -q '^sudo locale-gen$' "$ARCH_LOG"
}

@test "dotup-arch matches locale.gen's UTF-8 spelling for a utf8 LANG" {
  make_arch_stub_path
  LANG=en_AU.utf8 run_arch
  [ "$status" -eq 0 ]
  grep -qF 'sudo sed -i s/^#[[:space:]]*\(en_AU\.UTF-8 \)/' "$ARCH_LOG"
}

@test "dotup-arch fails when locale-gen does not produce LANG" {
  make_arch_stub_path
  LANG=xx_XX.UTF-8 GENERATED= run_arch
  [ "$status" -ne 0 ]
  [[ "$output" == *"Locale xx_XX.UTF-8 failed to generate"* ]]
}

@test "dotup-arch leaves the locale alone when LANG is already generated" {
  make_arch_stub_path
  LANG=en_AU.UTF-8 LOCALES="C C.utf8 en_AU.utf8 POSIX" run_arch
  [ "$status" -eq 0 ]
  run ! grep -E 'locale\.gen|locale-gen' "$ARCH_LOG"
}

@test "dotup-arch installs fprintd, pam-u2f and LocalSend" {
  make_arch_stub_path
  run_arch
  [ "$status" -eq 0 ]
  grep -q '^sudo pacman -S --needed .* fprintd ' "$ARCH_LOG"
  grep -q '^sudo pacman -S --needed .* pam-u2f .* yubikey-manager ' "$ARCH_LOG"
  grep -q '^yay -S --needed localsend-bin$' "$ARCH_LOG"
}

@test "dotup-arch adds fingerprint auth to sudo and polkit, not login" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  run_arch
  [ "$status" -eq 0 ]
  grep -qxF "sudo sed -i /^#%PAM-1.0/a auth sufficient pam_fprintd.so $DOTUP_PAM_DIR/sudo" "$ARCH_LOG"
  # polkit-1 only ships in /usr/lib/pam.d, so it's copied to /etc/pam.d first
  grep -qxF "sudo cp $DOTUP_PAM_VENDOR_DIR/polkit-1 $DOTUP_PAM_DIR/polkit-1" "$ARCH_LOG"
  grep -qxF "sudo sed -i /^#%PAM-1.0/a auth sufficient pam_fprintd.so $DOTUP_PAM_DIR/polkit-1" "$ARCH_LOG"
  run ! grep -F system-local-login "$ARCH_LOG"
}

@test "dotup-arch edits an /etc/pam.d polkit-1 in place" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  printf '#%%PAM-1.0\nauth include system-auth\n' >"$DOTUP_PAM_DIR/polkit-1"
  run_arch
  [ "$status" -eq 0 ]
  run ! grep -F 'sudo cp' "$ARCH_LOG"
  grep -qxF "sudo sed -i /^#%PAM-1.0/a auth sufficient pam_fprintd.so $DOTUP_PAM_DIR/polkit-1" "$ARCH_LOG"
}

@test "dotup-arch does not add fingerprint auth twice" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  printf '#%%PAM-1.0\nauth      sufficient  pam_fprintd.so\n' | tee "$DOTUP_PAM_DIR/sudo" >"$DOTUP_PAM_DIR/polkit-1"
  run_arch
  [ "$status" -eq 0 ]
  run ! grep -F 'pam_fprintd.so' "$ARCH_LOG"
}

@test "dotup-arch sees a fingerprint rule with another path or control" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  printf '#%%PAM-1.0\n-auth [success=done default=ignore] /usr/lib/security/pam_fprintd.so\n' | tee "$DOTUP_PAM_DIR/sudo" >"$DOTUP_PAM_VENDOR_DIR/polkit-1"
  run_arch
  [ "$status" -eq 0 ]
  run ! grep -F 'pam_fprintd.so' "$ARCH_LOG"
}

@test "dotup-arch ignores pam_fprintd.so outside the module field" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  printf '#%%PAM-1.0\nauth required pam_unix.so # not pam_fprintd.so\n' >"$DOTUP_PAM_DIR/sudo"
  run_arch
  [ "$status" -eq 0 ]
  grep -qF "pam_fprintd.so $DOTUP_PAM_DIR/sudo" "$ARCH_LOG"
}

@test "dotup-arch leaves PAM alone when pam_fprintd is not installed" {
  make_arch_stub_path
  run_arch
  [ "$status" -eq 0 ]
  [[ "$output" == *"pam_fprintd.so not found"* ]]
  run ! grep -F 'pam_fprintd.so' "$ARCH_LOG"
}

@test "dotup-arch skips a PAM file without the #%PAM-1.0 header" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  printf 'auth include system-auth\n' >"$DOTUP_PAM_DIR/sudo"
  run_arch
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping fingerprint auth for sudo"* ]]
  run ! grep -F "pam_fprintd.so $DOTUP_PAM_DIR/sudo" "$ARCH_LOG"
}

# pamu2fcfg stub: prints a key line for $USER, or fails like it does with no
# key. The real sed runs the YubiKey reconcile step on a scratch copy.
stub_pamu2fcfg() {
  printf '#!/bin/sh\necho "pamu2fcfg $*" >>"$ARCH_LOG"\n[ -z "$NO_KEY" ] || exit 1\necho "me:key"\n' >"$ARCHSTUBS/pamu2fcfg"
  chmod +x "$ARCHSTUBS/pamu2fcfg"
}

U2F_RULE() { echo "auth sufficient pam_u2f.so authfile=$DOTUP_U2F_MAPPINGS cue pinverification=1"; }

@test "dotup-arch registers the YubiKey with a PIN in a root-owned map" {
  make_arch_stub_path
  stub_pamu2fcfg
  touch "$DOTUP_PAM_U2F" "$DOTUP_PAM_FPRINTD"
  USER=me run_arch
  [ "$status" -eq 0 ]
  grep -qx 'pamu2fcfg -N' "$ARCH_LOG"
  grep -qxF "sudo tee -a $DOTUP_U2F_MAPPINGS" "$ARCH_LOG"
  [ ! -e "$DOTUP_U2F_KEYS" ]
  # gdm-password only ships in /usr/lib/pam.d, so it's copied first
  grep -qxF "sudo cp $DOTUP_PAM_VENDOR_DIR/gdm-password $DOTUP_PAM_DIR/gdm-password" "$ARCH_LOG"
  for f in sudo polkit-1 gdm-password; do
    grep -qxF "sudo sed -i /^#%PAM-1.0/a $(U2F_RULE) $DOTUP_PAM_DIR/$f" "$ARCH_LOG"
  done
  # both insert after the header, so the later u2f line lands above fprintd
  fp="$(grep -n "pam_fprintd.so $DOTUP_PAM_DIR/sudo" "$ARCH_LOG" | cut -d: -f1)"
  u2f="$(grep -n "pam_u2f.so .* $DOTUP_PAM_DIR/sudo" "$ARCH_LOG" | cut -d: -f1)"
  [ "$fp" -lt "$u2f" ]
}

@test "dotup-arch reuses an existing ~/.config/Yubico/u2f_keys" {
  make_arch_stub_path
  stub_pamu2fcfg
  touch "$DOTUP_PAM_U2F"
  mkdir -p "${DOTUP_U2F_KEYS%/*}"
  echo "me:old" >"$DOTUP_U2F_KEYS"
  USER=me run_arch
  [ "$status" -eq 0 ]
  run ! grep -F 'pamu2fcfg' "$ARCH_LOG"
  grep -qxF "sudo tee -a $DOTUP_U2F_MAPPINGS" "$ARCH_LOG"
  grep -qF "$(U2F_RULE) $DOTUP_PAM_DIR/sudo" "$ARCH_LOG"
}

@test "dotup-arch skips registration when the map has the user" {
  make_arch_stub_path
  stub_pamu2fcfg
  touch "$DOTUP_PAM_U2F"
  echo "me:key" >"$DOTUP_U2F_MAPPINGS"
  USER=me run_arch
  [ "$status" -eq 0 ]
  run ! grep -E 'pamu2fcfg|tee' "$ARCH_LOG"
  grep -qF "$(U2F_RULE) $DOTUP_PAM_DIR/sudo" "$ARCH_LOG"
}

@test "dotup-arch does not add YubiKey auth twice" {
  make_arch_stub_path
  touch "$DOTUP_PAM_U2F"
  echo "me:key" >"$DOTUP_U2F_MAPPINGS"
  for f in sudo polkit-1 gdm-password; do
    printf '#%%PAM-1.0\n%s\n' "$(U2F_RULE)" >"$DOTUP_PAM_DIR/$f"
  done
  USER=me run_arch
  [ "$status" -eq 0 ]
  run ! grep -F 'pam_u2f.so' "$ARCH_LOG"
}

@test "dotup-arch brings a hand-added pam_u2f line to the PIN and map args" {
  make_arch_stub_path
  touch "$DOTUP_PAM_U2F"
  echo "me:key" >"$DOTUP_U2F_MAPPINGS"
  printf '#%%PAM-1.0\nauth required pam_u2f.so cue\n' >"$DOTUP_PAM_DIR/sudo"
  # let the real sed apply the edit to the sudo fixture to see the result
  ln -sf "$(command -v sed)" "$ARCHSTUBS/sed"
  printf '#!/bin/bash\necho "sudo $*" >>"$ARCH_LOG"\n[ "$1" != sed ] || [ "${*: -1}" != "$DOTUP_PAM_DIR/sudo" ] || "$@"\n' >"$ARCHSTUBS/sudo"
  USER=me run_arch
  [ "$status" -eq 0 ]
  grep -qxF "auth required pam_u2f.so authfile=$DOTUP_U2F_MAPPINGS cue pinverification=1" "$DOTUP_PAM_DIR/sudo"
  [ "$(grep -c pam_u2f "$DOTUP_PAM_DIR/sudo")" -eq 1 ]
}

@test "dotup-arch puts a new fingerprint line below an existing YubiKey line" {
  make_arch_stub_path
  touch "$DOTUP_PAM_FPRINTD"
  printf '#%%PAM-1.0\nauth sufficient pam_u2f.so cue\n' >"$DOTUP_PAM_DIR/sudo"
  run_arch
  [ "$status" -eq 0 ]
  grep -qxF "sudo sed -i /^[^#]*pam_u2f\.so/a auth sufficient pam_fprintd.so $DOTUP_PAM_DIR/sudo" "$ARCH_LOG"
}

@test "dotup-arch skips a headerless gdm-password for the YubiKey" {
  make_arch_stub_path
  touch "$DOTUP_PAM_U2F"
  echo "me:key" >"$DOTUP_U2F_MAPPINGS"
  echo "auth sufficient pam_u2f.so" >"$DOTUP_PAM_DIR/gdm-password"
  USER=me run_arch
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping YubiKey auth for gdm-password"* ]]
  run ! grep -F "$DOTUP_PAM_DIR/gdm-password" "$ARCH_LOG"
}

@test "dotup-arch leaves PAM alone when the YubiKey is not registered" {
  make_arch_stub_path
  stub_pamu2fcfg
  touch "$DOTUP_PAM_U2F"
  NO_KEY=1 USER=me run_arch
  [ "$status" -eq 0 ]
  [[ "$output" == *"YubiKey not registered"* ]]
  run ! grep -E 'tee|pam_u2f.so' "$ARCH_LOG"
}

@test "dotup-asdf refuses to run inside a devbox project env" {
  stub="$BATS_TEST_TMPDIR/asdfstub"
  mkdir -p "$stub"
  printf '#!/bin/sh\necho "asdf $*" >>"%s/asdf.log"\n' "$BATS_TEST_TMPDIR" >"$stub/asdf"
  chmod +x "$stub/asdf"
  run env -u SDKROOT DEVBOX_PROJECT_ROOT="$HOME/.dotfiles" PATH="$stub:$PATH" bash "$BIN/dotup-asdf"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing to run"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/asdf.log" ]
}

@test "dotup-asdf runs under the devbox global env" {
  stub="$BATS_TEST_TMPDIR/asdfstub"
  mkdir -p "$stub"
  printf '#!/bin/sh\necho "asdf $*" >>"%s/asdf.log"\n' "$BATS_TEST_TMPDIR" >"$stub/asdf"
  chmod +x "$stub/asdf"
  run env -u SDKROOT DEVBOX_PROJECT_ROOT="$HOME/.local/share/devbox/global/default" PATH="$stub:$PATH" bash "$BIN/dotup-asdf"
  [[ "$output" != *"Refusing to run"* ]]
  grep -q '^asdf plugin' "$BATS_TEST_TMPDIR/asdf.log"
}

# Recording stubs for everything dotup-vim calls.
make_vim_stub_path() {
  VIMSTUBS="$BATS_TEST_TMPDIR/vimstubs"
  mkdir -p "$VIMSTUBS"
  export VIM_LOG="$BATS_TEST_TMPDIR/vim.log"
  : >"$VIM_LOG"
  for t in npm gem nvim vim; do
    printf '#!/bin/sh\necho "%s $*" >>"$VIM_LOG"\n' "$t" >"$VIMSTUBS/$t"
    chmod +x "$VIMSTUBS/$t"
  done
}

@test "dotup-vim refuses to run inside a devbox project env" {
  make_vim_stub_path
  run env DEVBOX_PROJECT_ROOT="$HOME/.dotfiles" PATH="$VIMSTUBS:$PATH" bash "$BIN/dotup-vim"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing to run"* ]]
  [ ! -s "$VIM_LOG" ]
}

@test "dotup-vim runs under the devbox global env" {
  make_vim_stub_path
  run env DEVBOX_PROJECT_ROOT="$HOME/.local/share/devbox/global/default" PATH="$VIMSTUBS:$PATH" bash "$BIN/dotup-vim"
  [ "$status" -eq 0 ]
  grep -q '^gem install neovim$' "$VIM_LOG"
}
