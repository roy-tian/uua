#!/bin/sh
# Installer integration tests: isolated HOME/PATH, no network or real sudo/APT.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
on_exit() {
  # A failed assertion aborts under set -eu before reporting which test
  # broke; this trap is the last chance to keep its installer output.
  status=$?
  if [ "$status" -ne 0 ]; then
    printf 'FAILED (exit %s); installer output follows:\n' "$status" >&2
    [ -n "${home:-}" ] && [ -f "$home/output" ] && sed 's/^/  /' "$home/output" >&2
  fi
  rm -rf -- "$TMP"
}
trap on_exit 0
passed=0

setup() {
  home="$TMP/home-$passed"
  bin="$TMP/bin-$passed"
  mkdir -p "$home" "$bin"
  for tool in mkdir mktemp rm grep cat dirname chmod mv zsh flock timeout sleep; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  printf '#!/bin/sh\nprintf "%%s\\n" "${FAKE_OS:-Linux}"\n' >"$bin/uname"
  printf '#!/bin/sh\necho 1000\n' >"$bin/id"
  cat >"$bin/curl" <<'STUB'
#!/bin/sh
all=" $* "
while [ "$#" -gt 0 ]; do
  if [ "$1" = -o ]; then dest=$2; break; fi
  shift
done
case "${DOWNLOAD:-ok}" in
  fail) printf 'partial' >"$dest"; exit 22 ;;
  empty) : >"$dest" ;;
  invalid) printf 'if\n' >"$dest" ;;
  wrong) printf 'echo not-uua\n' >"$dest" ;;
  down) printf 'partial' >"$dest"; exit 28 ;;
  flaky)
    # Drops the first transfer; the second has to come as a resumed one.
    calls=$(cat "$HOME/curl-calls" 2>/dev/null)
    calls=$((${calls:-0} + 1))
    echo "$calls" >"$HOME/curl-calls"
    [ "$calls" -ge 2 ] || { printf 'partial' >"$dest"; exit 28; }
    case "$all" in *' --continue-at - '*) ;; *) exit 99 ;; esac
    /bin/cp "$ROOT/uua" "$dest" ;;
  *) /bin/cp "$ROOT/uua" "$dest" ;;
esac
STUB
  chmod +x "$bin/uname" "$bin/id" "$bin/curl"
}

run() {
  env -i HOME="$home" PATH="$bin" SHELL=/bin/bash ROOT="$ROOT" "$@" \
    /bin/sh "$ROOT/install.sh" >"$home/output" 2>&1
}

ok() {
  passed=$((passed + 1))
  printf 'PASS: %s\n' "$1"
}

setup
run
[ -x "$home/.local/bin/uua" ]
cmp "$ROOT/uua" "$home/.local/bin/uua"
grep -q 'UUA: user-local commands' "$home/.bashrc"
cp "$home/.bashrc" "$home/rc-before"
run
cmp "$home/rc-before" "$home/.bashrc"
# Simulate a fresh shell loading its startup file twice.
actual=$(env -i HOME="$home" PATH=/usr/bin /bin/sh -c '. "$HOME/.bashrc"; . "$HOME/.bashrc"; printf "%s" "$PATH"')
[ "$actual" = "$home/.local/bin:/usr/bin" ]
ok 'install, repeat upgrade and idempotent PATH'

setup
mkdir -p "$home/.local/bin"
printf 'original checkout\n' >"$home/source"
ln -s "$home/source" "$home/.local/bin/uua"
run
[ ! -L "$home/.local/bin/uua" ]
[ "$(cat "$home/source")" = 'original checkout' ]
ok 'replace development symlink without modifying checkout'

for mode in fail empty invalid wrong; do
  setup
  mkdir -p "$home/.local/bin"
  printf 'previous installation\n' >"$home/.local/bin/uua"
  if run DOWNLOAD="$mode"; then
    printf 'FAIL: accepted %s download\n' "$mode" >&2
    exit 1
  fi
  [ "$(cat "$home/.local/bin/uua")" = 'previous installation' ]
  [ "$(find "$home/.local/bin" -name '.uua-install.*' | wc -l)" -eq 0 ]
  ok "reject $mode download and preserve old installation"
done

setup
mkdir -p "$home/.local/bin"
printf 'previous installation\n' >"$home/.local/bin/uua"
if run DOWNLOAD=down; then exit 1; fi
grep -q 'Download failed after 4 attempts' "$home/output"
[ "$(cat "$home/.local/bin/uua")" = 'previous installation' ]
[ "$(find "$home/.local/bin" -name '.uua-install.*' | wc -l)" -eq 0 ]
ok 'give up after four failed downloads, preserving the old installation'

setup
# The first transfer drops; the next resumes and installs the whole file.
run DOWNLOAD=flaky
cmp "$ROOT/uua" "$home/.local/bin/uua"
[ "$(cat "$home/curl-calls")" = 2 ]
ok 'resume a download that dropped once'

setup
# A zsh whose modules are off the compiled-in path reports them on stderr
# while the version is captured; that noise must not reach the user, the
# probe at the end reports it with its reason.
real_zsh=$(command -v zsh)
rm "$bin/zsh"
cat >"$bin/zsh" <<STUB
#!/bin/sh
if [ "\$1" = -f ] && [ "\$3" = --version ]; then
  echo "\$2:32: failed to load module STUB-MODULE-NOISE" >&2
  echo "UUA 0.0.0"
  exit 0
fi
exec "$real_zsh" "\$@"
STUB
chmod +x "$bin/zsh"
run
[ -x "$home/.local/bin/uua" ]
if grep -q 'STUB-MODULE-NOISE' "$home/output"; then
  printf 'FAIL: module errors reached the user\n' >&2
  exit 1
fi
ok 'keep module errors out of the captured version'

setup
if run FAKE_OS=Darwin; then exit 1; fi
[ ! -e "$home/.local/bin/uua" ]
ok 'reject unsupported OS'

setup
if run SUDO_USER=someone; then exit 1; fi
grep -q 'Run without sudo' "$home/output"
ok 'reject sudo installation into the wrong HOME'

setup
rm "$bin/zsh"
if run; then exit 1; fi
grep -q 'Install these packages with your package manager' "$home/output"
ok 'missing dependency without APT produces actionable error'

setup
rm "$bin/zsh" "$bin/flock"
cat >"$bin/sudo" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$HOME/apt-log"
[ "$1" != -v ] || exit 0
exec "$@"
STUB
cat >"$bin/apt-get" <<'STUB'
#!/bin/sh
[ "${APT_FAIL:-0}" = 0 ] || exit 1
if [ "$1" = install ]; then
  /bin/ln -s "$REAL_ZSH" "${PATH}/zsh"
  /bin/ln -s "$REAL_FLOCK" "${PATH}/flock"
fi
STUB
chmod +x "$bin/sudo" "$bin/apt-get"
if run APT_FAIL=1; then exit 1; fi
[ ! -e "$home/.local/bin/uua" ]
run REAL_ZSH="$(command -v zsh)" REAL_FLOCK="$(command -v flock)"
grep -qx 'apt-get install -y zsh util-linux' "$home/apt-log"
[ -x "$home/.local/bin/uua" ]
ok 'install only missing packages; stop on APT failure'

setup
# -f reads no rc file, so fpath is what the binary and the environment
# provide; for a zsh installed rootless from a .deb, none of its functions.
# FPATH stands in for that here: the version check must not need is-at-least.
run FPATH=/nonexistent
[ -x "$home/.local/bin/uua" ]
ok 'install with a zsh whose fpath lacks is-at-least'

setup
# zsh 4.3 for the version probe alone; every other call is the real zsh.
real_zsh=$(command -v zsh)
rm "$bin/zsh"
cat >"$bin/zsh" <<STUB
#!/bin/sh
[ "\$1" = -fc ] && exec "$real_zsh" -fc "ZSH_VERSION=4.3.17; \$2"
exec "$real_zsh" "\$@"
STUB
chmod +x "$bin/zsh"
if run; then exit 1; fi
grep -q 'zsh 5.0 or newer is required (found 4.3.17)' "$home/output"
[ ! -e "$home/.local/bin/uua" ]
ok 'reject an old zsh, naming the version found'

setup
# A zsh that does not run at all is reported as that, not as too old.
rm "$bin/zsh"
printf '#!/bin/sh\nexit 127\n' >"$bin/zsh"
chmod +x "$bin/zsh"
if run; then exit 1; fi
grep -q 'this zsh does not run' "$home/output"
[ ! -e "$home/.local/bin/uua" ]
ok 'report a zsh that does not run'

setup
# Every zsh reads .zshenv, scripts included, so without the modules there
# uua cannot run; the installer finishes and says so.
printf 'module_path=(/nonexistent)\n' >"$home/.zshenv"
run
[ -x "$home/.local/bin/uua" ]
grep -q 'cannot load the modules UUA needs' "$home/output"
ok 'warn when zsh cannot load the modules uua needs'

# The installer's probe names the modules uua loads unconditionally.
probed=$(sed -n 's/^zmodload \(-F \)\{0,1\}//p' "$ROOT/uua" | grep -v '2>/dev/null' | cut -d' ' -f1)
[ -n "$probed" ] || { printf 'FAIL: no unconditional zmodload lines found in uua\n' >&2; exit 1; }
for m in $probed; do
  grep -q "$m" "$ROOT/install.sh" || { printf 'FAIL: %s is not probed\n' "$m" >&2; exit 1; }
done
ok 'probe names every module uua loads unconditionally'

setup
run SHELL=/bin/zsh ZDOTDIR="$home/custom-zsh"
[ -f "$home/custom-zsh/.zshrc" ]
[ ! -e "$home/.bashrc" ]
ok 'respect zsh ZDOTDIR'

setup
mkdir -p "$home/custom zsh"
printf 'ZDOTDIR="$HOME/custom zsh"\n' >"$home/.zshenv"
printf '# Existing user configuration\n' >"$home/custom zsh/.zshrc"
# Zsh honors this variable, but the installer child sh does not inherit it.
env -i HOME="$home" PATH="$bin" SHELL=/bin/zsh ROOT="$ROOT" \
  zsh -c '/bin/sh "$ROOT/install.sh"' >"$home/output" 2>&1
[ ! -e "$home/.zshrc" ]
grep -q 'UUA: user-local commands' "$home/custom zsh/.zshrc"
actual=$(env -i HOME="$home" PATH="$bin" SHELL=/bin/zsh \
  zsh -ic 'command -v uua')
  [ "$actual" = "$home/.local/bin/uua" ]
ok 'resolve unexported ZDOTDIR from .zshenv and find uua in a fresh shell'

setup
printf 'echo "loading dev environment"\n' >"$home/.zshenv"
run SHELL=/bin/zsh
[ -x "$home/.local/bin/uua" ]
grep -q 'UUA: user-local commands' "$home/.zshrc"
ok 'ignore .zshenv output when reading the version'

setup
printf '[[ $- != *i* ]] && exit\n' >"$home/.zshenv"
run SHELL=/bin/zsh
[ -x "$home/.local/bin/uua" ]
grep -q 'UUA: user-local commands' "$home/.zshrc"
ok 'default the rc location when .zshenv quits non-interactive shells'

printf '\n%s installer tests passed.\n' "$passed"
