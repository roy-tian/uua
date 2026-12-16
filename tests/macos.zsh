#!/usr/bin/env zsh
# Run the Darwin paths on both platforms. Only the OS, package
# managers, downloads and process listings are fixtures. ps, pgrep,
# Zsh file locking, the scheduler and the terminal code are real.
ROOT="${0:A:h:h}"
F="$(mktemp -d)" || exit 1
F="${F:A}"
trap 'rm -rf -- "$F"' EXIT
zsh "$ROOT/tests/fakesys.zsh" "$F" || exit 1
typeset -a base
base=("${(@f)$(zsh "$ROOT/tests/fakesys.zsh" "$F" env)}" FAKE_OS=Darwin
      FAKE_SPEED=0.08 NO_COLOR=1 LANG="${LANG:-en_US.UTF-8}" FIXTURE="$F")
integer passed=0 failed=0

expect() {
  if [[ "$2" == "$3" ]]; then
    (( ++passed ))
  else
    (( ++failed ))
    print -u2 -r -- "FAIL $1: expected ${(q+)2}, got ${(q+)3}"
  fi
}

run() {
  : >"$F/brew.log"
  out="$(env -i "$base[@]" FAKE_ARCH="${arch:-arm64}" zsh "$ROOT/uua" "$@" 2>&1)"
  rc=$?
  calls="$(<"$F/brew.log")"
}

# Avoid any access to real packages or sudo, even on a Linux host.
for tool in sudo apt-get dpkg-query timeout flock; do
  print -rl -- '#!/bin/sh' 'echo "$0 $*" >>"$FIXTURE/unexpected"; exit 1' >"$F/bin/$tool"
  chmod +x "$F/bin/$tool"
done

cat >"$F/bin/lsof" <<'EOF'
#!/bin/sh
[ ! -e "$FIXTURE/no-access" ] || exit 1
printf 'p1\nftxt\nn/bin/zsh\n'
[ ! -s "$FIXTURE/busy" ] || printf 'p2\nftxt\nn%s\n' "$(cat "$FIXTURE/busy")"
EOF
chmod +x "$F/bin/lsof"

# No Homebrew. A full update exercises the portable lock, npm
# timeouts, log streaming, and both regular and filtered execution.
run --apt
expect "APT rejected before startup" 2 "$rc"
run --check --ai
expect "independent AI check" 100 "$rc"
expect "check left agy alone" 1.5.0 "$(<"$F/db/agy")"
run --verbose --prune
expect "all groups without brew" 0 "$rc"
expect "no APT job" 12 "$(<"$F/db/apt-pending")"
expect "verbose labelled" yes "$([[ "$out" == *'[npm-install] '* ]] && print yes)"
expect "old Node gone" v24.1.0 "$(ls "$F/home/.nvm/versions/node")"
expect "npm globals" 5.1.0 "$(<"$F/home/.nvm/versions/node/v24.1.0/lib/node_modules/typescript/version")"
expect "Bun and AI" "1.2.0 1.6.0" "$(<"$F/db/bun") $(<"$F/db/agy")"
expect "Rust and Python" "1.99.0 0.13.10" "$(<"$F/db/rust-stable") $(<"$F/db/uv")"

# Exercise physical APFS data-volume names as well as the ordinary
# paths. A current directory that is not a symlink gives no evidence
# of which release to preserve.
pkg="$F/home/.codex/packages/standalone"
mkdir -p "$pkg/releases"/{new,used,idle} "$pkg/current"
touch "$pkg/releases"/{new,used,idle}/codex-package.json
run --ai --prune-only
expect "unresolved current keeps all" 3 "$(print -l "$pkg/releases"/* | grep -c .)"
rmdir "$pkg/current"
ln -s releases/new "$pkg/current"
print -r -- "/System/Volumes/Data$pkg/releases/used/codex" >"$F/busy"
run --ai --prune-only --check
expect "one idle Codex" 100 "$rc"
expect "busy Codex excluded" yes "$([[ "$out" == *'1 old release(s)'* ]] && print yes)"
run --ai --prune-only
expect "current and busy Codex retained" $'new\nused' "$(ls "$pkg/releases")"
rm "$F/busy"
touch "$F/no-access"
run --ai --prune-only
expect "unverified Codex kept" yes "$([[ -d "$pkg/releases/used" && "$out" == *'could not verify'* ]] && print yes)"
rm "$F/no-access"

# Apple's field output escapes the UTF-8 bytes in the C locale and
# doubles literal backslashes. Keep the busy release, remove the idle one.
base+=(LC_ALL=C CODEX_HOME="$F/工具\tools")
pkg="$F/工具\tools/packages/standalone"
mkdir -p "$pkg/releases"/{new,used,idle}
touch "$pkg/releases"/{new,used,idle}/codex-package.json
ln -s releases/new "$pkg/current"
print -r -- "$F"'/\xe5\xb7\xa5\xe5\x85\xb7\\tools/packages/standalone/releases/used/codex' >"$F/busy"
run --ai --prune-only
expect "escaped live Codex survives" $'new\nused' "$(ls "$pkg/releases")"
print -r -- '/tmp/bad\xz' >"$F/busy"
run --ai --prune-only
expect "malformed listing blocks removal" yes "$([[ -d "$pkg/releases/used" && "$out" == *'could not verify'* ]] && print yes)"
rm "$F/busy"
base[-2,-1]=()

# A custom prefix, formula and cask owners, and a cask wrapper without
# a symlink. The simulated brew fails any unrecognised invocation.
mkdir -p "$F/Cellar" "$F/Caskroom/antigravity-cli" "$F/opt/nvm"
cat >"$F/bin/brew" <<'EOF'
#!/bin/sh
set -eu
cd "$FIXTURE"
[ "$HOMEBREW_NO_SUDO" = 1 ] || exit 6
[ "$HOMEBREW_NO_INSTALL_CLEANUP" = 1 ] && [ "$HOMEBREW_NO_AUTO_UPDATE" = 1 ] || exit 3
case "$1" in
  --prefix) pwd; exit 0 ;;
  --cellar) echo "$FIXTURE/Cellar"; exit 0 ;;
  --caskroom) echo "$FIXTURE/Caskroom"; exit 0 ;;
esac
echo "$*" >>brew.log
case "$*" in
  update)
    if [ -e slow ]; then
      sleep 15 &
      echo "$!" >child
      wait
    fi ;;
  "outdated --formula --verbose")
    [ ! -e unavailable ] || exit 4
    echo "held (1) < 2 [pinned at 1]"
    if [ -e formula ]; then echo 'uv (1) < 2'; fi ;;
  "outdated --cask --verbose")
    if [ -e cask ]; then echo 'codex (1) < 2'; fi ;;
  "upgrade --formula") [ -e stuck ] || rm -f formula ;;
  "upgrade --cask")
    if [ -e privileged ]; then echo 'sudo disabled' >&2; exit 1; fi
    rm -f cask ;;
  "cleanup --dry-run")
    if [ -e stale ]; then echo 'Would remove: some/old/1.0'; fi
    if [ -e deps ]; then
      echo '==> Would autoremove 2 unneeded formulae:'
      echo libfoo
      [ -e truncated ] || echo vendor/tap/tool@2
    fi ;;
  cleanup) rm -f stale deps ;;
  *) exit 5 ;;
esac
EOF
chmod +x "$F/bin/brew"

touch "$F"/{formula,cask,stale}
run --brew --check
expect "available formula" 100 "$rc"
expect "check never updates" "outdated --formula --verbose" "$calls"
expect "ignore pinned formula" yes "$([[ "$out" == *'1 update(s) available'* && "$out" != *held* ]] && print yes)"
run --check --prune-only --brew
expect "cleanup available" 100 "$rc"
expect "cleanup preview only" 'cleanup --dry-run' "$calls"
expect "preview leaves files" yes "$([[ -e "$F/stale" ]] && print yes)"
run
expect "default with Homebrew" 0 "$rc"
expect "default only upgrades formulae" $'update\noutdated --formula --verbose\nupgrade --formula\noutdated --formula --verbose' "$calls"
expect "no implicit cleanup or cask" yes "$([[ -e "$F/stale" && -e "$F/cask" ]] && print yes)"
run --check --brew
expect "pinned only" 0 "$rc"
run --cask --prune
expect "cask succeeds" 0 "$rc"
expect "only casks" $'update\noutdated --cask --verbose\nupgrade --cask\noutdated --cask --verbose' "$calls"
run --cask --prune-only
expect "cask-only never cleans the whole prefix" "" "$calls"
run --brew --prune-only
expect "prune only" 0 "$rc"
expect "preview then cleanup" $'cleanup --dry-run\ncleanup' "$calls"
run --brew --prune-only --check
expect "clean prefix" 0 "$rc"

touch "$F/deps"
run --check --prune-only --brew
expect "autoremove alone is actionable" 100 "$rc"
expect "all formula names shown" yes "$([[ "$out" == *libfoo*vendor/tap/tool@2* ]] && print yes)"
touch "$F/stale"
run --check --prune-only --brew
expect "mixed preview includes both" yes "$([[ "$out" == *some/old*libfoo*vendor/tap/tool@2* ]] && print yes)"
touch "$F/truncated"
run --prune-only --brew
expect "truncated preview rejected" 1 "$rc"
expect "no cleanup after incomplete list" 'cleanup --dry-run' "$calls"
rm "$F/truncated" "$F/stale"
run --prune-only --brew
expect "autoremove runs on its own" $'cleanup --dry-run\ncleanup' "$calls"
touch "$F"/{privileged,cask}
run --cask
expect "privileged cask fails without prompting" 1 "$rc"
expect "manual cask guidance and package" yes "$([[ "$out" == *'brew upgrade --cask manually'*codex* ]] && print yes)"
rm "$F/privileged"

# An off-PATH uv prepends ~/.local/bin after Homebrew was selected.
print -rl -- '#!/bin/sh' 'echo wrong-brew >>"$FIXTURE/unexpected"; exit 7' >"$F/home/.local/bin/brew"
chmod +x "$F/home/.local/bin/brew"
touch "$F"/{formula,stale}
env -i "$base[@]" PATH="$F/bin:/usr/bin:/bin" zsh -fc '
  source "$1"
  _brew_init || exit 1
  _load_uv || exit 1
  [[ "$(whence -p brew)" == "$HOME/.local/bin/brew" ]] || exit 2
  _brew_cmd upgrade --formula && _brew_cmd cleanup
' zsh "$ROOT/uua"
expect "pinned brew survives PATH change" 0 $?
expect "pinned brew used for upgrade and cleanup" yes "$([[ ! -f "$F/formula" && ! -f "$F/stale" ]] && print yes)"
rm "$F/home/.local/bin/brew"

touch "$F"/{formula,cask,stale}
run --brew --cask --prune
expect "combined" 0 "$rc"
expect "single refresh, both upgrades, single cleanup" $'update\noutdated --formula --verbose\nupgrade --formula\noutdated --formula --verbose\noutdated --cask --verbose\nupgrade --cask\noutdated --cask --verbose\ncleanup --dry-run\ncleanup' "$calls"
touch "$F"/{formula,unavailable}
run --check --brew
expect "query error" 1 "$rc"
rm "$F/unavailable"
touch "$F/stuck"
run --brew
expect "upgrade did not move" 1 "$rc"
rm "$F/stuck"

# Brew-owned tools cannot self-update, even with a group filter.
for tool in codex uv rustup bun agy; do
  case "$tool" in
    codex) dir="$F/Caskroom/codex/1" ;;
    agy) dir="$F/bin" ;;
    *) dir="$F/Cellar/$tool/1/bin" ;;
  esac
  mkdir -p "$dir"
  cat >"$dir/$tool" <<'EOF'
#!/bin/sh
case "$*" in
  --version) echo 1.0.0 ;;
  "toolchain list"|"python upgrade --help"|"python list --managed-python"|"tool list") exit 0 ;;
  *) echo "$0 $*" >>"$FIXTURE/unexpected"; exit 1 ;;
esac
EOF
  chmod +x "$dir/$tool"
  [[ "$dir" == "$F/bin" ]] || ln -s "$dir/$tool" "$F/bin/$tool"
done
run --ai --python --rust
expect "brew-managed filtered tools" 0 "$rc"
expect "filtered run does not upgrade brew" "" "$calls"
expect "reported owners" 4 "$(print -r -- "$out" | grep -c 'managed by Homebrew')"

# nvm from a formula keeps its data in the user's NVM_DIR. Running a
# Node job should still identify a copy of npm bundled with Homebrew,
# while preserving ordinary npm global installs in the same prefix.
mv "$F/home/.nvm/nvm.sh" "$F/opt/nvm/nvm.sh"
mkdir -p "$F/Cellar/node" "$F/lib/node_modules"/{npm,standalone}/bin
for tool in npm standalone; do
  cp /bin/echo "$F/lib/node_modules/$tool/bin/$tool"
  ln -s "../lib/node_modules/$tool/bin/$tool" "$F/bin/$tool"
done
owners="$(env -i "$base[@]" zsh -fc '
  source "$1"
  _brew_init
  _load_nvm && print nvm
  _UUA_NPM_ROOT="$FIXTURE/lib/node_modules"
  for tool in npm standalone bun codex agy; do
    _tool_owner "$tool"
    print "$tool=$REPLY"
  done
  _plan_build
  print "$_UUA_J_DEPS[node] $_UUA_J_DEPS[bun] $_UUA_J_DEPS[uv] $_UUA_J_DEPS[rustup] $_UUA_J_DEPS[ai-codex]"
' zsh "$ROOT/uua")"
expect "nvm and package ownership" $'nvm\nnpm=brew\nstandalone=npm\nbun=brew\ncodex=brew\nagy=brew\nbrew brew brew brew brew' "$owners"

mkdir -p "$F/opt/nvm/libexec"
mv "$F/opt/nvm/nvm.sh" "$F/opt/nvm/libexec/nvm.sh"
cat >"$F/opt/nvm/nvm.sh" <<'EOF'
mkdir -p "$NVM_DIR"
source "$FIXTURE/opt/nvm/libexec/nvm.sh"
ln -s "$FIXTURE/opt/nvm/libexec/nvm.sh" "$NVM_DIR/nvm.sh"
EOF
env -i "$base[@]" NVM_DIR="$F/uninitialized" zsh "$ROOT/uua" --check --ai >/dev/null
expect "AI check leaves uninitialized nvm alone" yes "$([[ ! -e "$F/uninitialized" ]] && print yes)"
run --check --prune-only --node
expect "check loads underlying nvm" yes "$([[ "$out" == *'no old Node.js releases'* && ! -e "$F/home/.nvm/nvm.sh" ]] && print yes)"

mkdir -p "$F/secondary/Cellar/node" "$F/secondary/lib/node_modules/npm/bin" "$F/secondary/bin"
cat >"$F/secondary/lib/node_modules/npm/bin/npm" <<'EOF'
#!/bin/sh
case "$1" in
  root) echo "$FIXTURE/secondary/lib/node_modules" ;;
  --version) echo 1.0.0 ;;
  *) echo "unexpected npm $*" >>"$FIXTURE/unexpected"; exit 1 ;;
esac
EOF
chmod +x "$F/secondary/lib/node_modules/npm/bin/npm"
ln -s ../lib/node_modules/npm/bin/npm "$F/secondary/bin/npm"
secondary="$(env -i "$base[@]" zsh -fc '
  source "$1"
  _brew_init
  _UUA_BREW_STANDARD=("$FIXTURE/secondary")
  path=("$FIXTURE/secondary/bin" $path)
  _step_npm
' zsh "$ROOT/uua")"
expect "secondary prefix protects copied npm" yes "$([[ "$secondary" == *'managed by Homebrew'* ]] && print yes)"

# Locks must remain held until the external command exits. Check that
# shared readers can overlap but a competing writer is refused.
lock_test="$(env -i "$base[@]" zsh -fc '
  source "$1"
  file="$FIXTURE/lock"
  _file_lock "$file" -s sh -c "touch \"\$FIXTURE/ready\"; sleep 0.5" &
  holder=$!
  for i in {1..100}; do [[ -f "$FIXTURE/ready" ]] && break; sleep 0.01; done
  (zsystem flock -t 0 -r "$file") && print shared
  (zsystem flock -t 0 "$file" 2>/dev/null) || print blocked
  wait "$holder"
  (zsystem flock -t 0 "$file") && print released
' zsh "$ROOT/uua")"
expect "shared/exclusive file locks" $'shared\nblocked\nreleased' "$lock_test"

# Prune refuses to remove an old release in use or one whose use
# could not be established. Check the CLI as well as the helper.
old="$F/home/.nvm/versions/node/v18.0.0"
mkdir -p "$old/bin"
print -r -- "$old/bin/node" >"$F/busy"
run --check --prune-only --node
expect "busy Node excluded from preview" 0 "$rc"
run --prune-only --node
expect "busy Node survives" yes "$([[ -d "$old" ]] && print yes)"
rm "$F/busy"
touch "$F/no-access"
run --prune-only --node
expect "unknown usage keeps Node and warns" yes "$([[ -d "$old" && "$out" == *'could not verify'* ]] && print yes)"
rm "$F/no-access"
run --prune-only --node
expect "idle release removed" yes "$([[ ! -d "$old" ]] && print yes)"

# Stop while the brew fixture has its own child. Ensure the run
# lock rejects another writer and the entire job tree is stopped.
touch "$F/slow"
env -i "$base[@]" zsh "$ROOT/uua" --brew >"$F/stopped" 2>&1 &
main=$!
for i in {1..200}; do
  [[ -s "$F/child" ]] && break
  sleep 0.02
done
expect "entered upgrade" yes "$([[ -s "$F/child" ]] && print yes)"
run --brew
expect "second updater refused" 1 "$rc"
kill -TERM "$main" 2>/dev/null
wait "$main"
expect "signal exit status" 143 $?
if [[ -s "$F/child" ]]; then
  child="$(<"$F/child")"
  expect "no live grandchild" "" "$(ps -p "$child" -o stat= | grep -v Z)"
fi
expect "lock released" yes "$([[ ! -e "$F/state/uua/lock" ]] && print yes)"
expect "no sudo, APT, GNU helpers or unintended self-update" "" "$(cat "$F/unexpected" 2>/dev/null)"

print -r -- "$passed macOS tests passed, $failed failed"
(( failed == 0 ))
