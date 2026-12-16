#!/usr/bin/env zsh

# Tests for uua. They source the script (which then runs nothing) and
# drive its functions against stub commands, so no network, sudo or real
# package manager is touched. Run with `make test`.

ROOT="${0:A:h:h}"
TMP="$(mktemp -d)" || exit 1
TMP="${TMP:A}"
trap 'rm -rf -- "$TMP"' EXIT

export XDG_STATE_HOME="$TMP/state"
export NO_COLOR=1
mkdir -p "$XDG_STATE_HOME/uua" "$TMP/bin"

source "$ROOT/uua"
host_os="$_UUA_OS"

_init_colors
path=("$TMP/bin" $path)

integer passed=0 failed=0


expect() {
  local name="$1"
  local want="$2"
  local got="$3"

  if [[ "$want" == "$got" ]]; then
    (( passed++ ))
  else
    (( failed++ ))
    print -r -- "FAIL: $name"
    print -r -- "  want: ${(q+)want}"
    print -r -- "  got:  ${(q+)got}"
  fi
}


has() {
  [[ "$1" == *"$2"* ]] && print yes || print no
}


# Writes an executable stub script.
stub() {
  print -r -- "#!/bin/sh" >"$TMP/bin/$1"
  print -r -- "$2" >>"$TMP/bin/$1"
  chmod +x "$TMP/bin/$1"
}


# The real apt and apt-mark would read this machine's packages: every
# package is in a source and none is held, unless a test says otherwise.
stub apt 'exit 0'
stub apt-mark 'exit 0'


# ── Version comparison ──────────────────────────────────────

needs() {
  _ver_needs_update "$1" "$2" && print yes || print no
}

expect "patch bump"               yes "$(needs 1.2.3 1.2.4)"
expect "older latest"             no  "$(needs 1.2.4 1.2.3)"
expect "equal"                    no  "$(needs 1.2.3 1.2.3)"
expect "numeric, not lexical"     yes "$(needs 2.0.9 2.0.10)"
expect "prerelease to its final"  yes "$(needs 1.3.0-beta.1 1.3.0)"
expect "prerelease ahead"         no  "$(needs 1.3.0-beta.1 1.2.9)"
expect "prerelease behind"        yes "$(needs 1.2.0-rc.1 1.3.0)"
expect "prerelease target refused" no "$(needs 1.2.3 1.3.0-beta.1)"
expect "build metadata ignored"   no  "$(needs 1.2.3+build5 1.2.3)"
expect "unknown current"          no  "$(needs '' 1.0.0)"

expect "version from a banner" 0.46.0  "$(_uua_ver print 'codex-cli 0.46.0')"
expect "version with v prefix" 24.21.0 "$(_uua_ver print v24.21.0)"
expect "version before a name" 2.1.284 "$(_uua_ver print '2.1.284 (Claude Code)')"


# ── nvm default alias ───────────────────────────────────────

# What "nvm version default" resolves to, for _default_should_follow.
nvm() {
  [[ "$1" == version ]] && print -r -- "$FAKE_DEFAULT"
}

follows() {
  FAKE_DEFAULT="$2"
  _default_should_follow "$1" "$3" && print move || print keep
}

expect "alias: unset"                     move "$(follows ''         N/A)"
expect "alias: dangling"                  move "$(follows 22         N/A)"
expect "alias: pinned major"              keep "$(follows 22         v22.20.0)"
expect "alias: pinned LTS line"           keep "$(follows lts/iron   v20.19.0)"
expect "alias: system"                    keep "$(follows system     system)"
expect "alias: the replaced release"      move "$(follows v22.20.0   v22.20.0 22.20.0)"
expect "alias: that release, no upgrade"  keep "$(follows v22.20.0   v22.20.0)"
expect "alias: another release"           keep "$(follows v20.1.0    v20.1.0  22.20.0)"

unfunction nvm


# ── Global package listings ─────────────────────────────────

# An executable, not a function: the listing runs under flock.
stub npm 'cat "'"$TMP"'/npm-ls.json"'

cat >"$TMP/npm-ls.json" <<'EOF'
{
  "dependencies": {
    "linked":     { "version": "1.0.0", "resolved": "file:../../../code/linked" },
    "from-git":   { "version": "1.0.0", "resolved": "git+ssh://git@github.com/a/b.git#abc" },
    "is-odd":     { "version": "2.0.0" },
    "typescript": { "version": "5.0.0", "resolved": "https://registry.npmjs.org/typescript/-/typescript-5.0.0.tgz" },
    "missing":    { "required": "^1.0.0", "missing": true }
  }
}
EOF

expect "npm: registry packages only" \
  $'is-odd 2.0.0\ntypescript 5.0.0' "$(_npm_global_packages)"

print -r -- "not json" >"$TMP/npm-ls.json"
_npm_global_packages >/dev/null 2>&1
expect "npm: unreadable listing fails" 1 $?

# A quote in the path would have broken the old string-spliced script.
BUN_INSTALL="$TMP/bun's"
mkdir -p "$BUN_INSTALL/install/global/node_modules/typescript" \
  "$BUN_INSTALL/install/global/node_modules/@tobilu/qmd"

cat >"$BUN_INSTALL/install/global/package.json" <<'EOF'
{
  "dependencies": {
    "@tobilu/qmd": "https://github.com/tobi/qmd",
    "typescript": "^5.0.0",
    "linked": "link:linked",
    "shorthand": "user/repo"
  }
}
EOF

print -r -- '{"version": "5.1.0"}' \
  >"$BUN_INSTALL/install/global/node_modules/typescript/package.json"
print -r -- '{"version": "0.3.0"}' \
  >"$BUN_INSTALL/install/global/node_modules/@tobilu/qmd/package.json"

expect "bun: registry packages only" "typescript 5.1.0" "$(_bun_global_packages)"

unset BUN_INSTALL


# ── Outdated detection ──────────────────────────────────────

stub npm '
case "$1" in
  view)
    case "$2" in
      foo) echo 2.0.0 ;;
      bar) echo 1.0.0 ;;
      @anthropic-ai/claude-code) echo 2.0.0 ;;
    esac ;;
  root) echo "'"$TMP"'/npm-root" ;;
esac'

expect "outdated: owned packages skipped" "foo 1.0.0 2.0.0" \
  "$(print -l 'foo 1.0.0' 'bar 1.0.0' '@anthropic-ai/claude-code 1.0.0' 'npm 1.0.0' |
       _outdated_packages)"

print 'unknown 1.0.0' | _outdated_packages >/dev/null
expect "outdated: registry unreachable fails" 1 $?

lister() {
  print -l 'foo 2.0.0' 'bar 1.0.0'
}

expect "still outdated: missing or behind" gone \
  "$(_still_outdated lister $'foo 1.0.0 2.0.0\nbar 0.9.0 1.0.0\ngone 1.0.0 2.0.0')"


# ── Prefetched queries ──────────────────────────────────────

_UUA_CACHE="$TMP/cache"
mkdir -p "$_UUA_CACHE"

_prefetch slow 5 sh -c 'sleep 0.3; echo 1.2.3'
expect "fetch: waits for the prefetched answer" 1.2.3 "$(_fetch slow 5 print live)"
expect "fetch: no prefetch, asked now" live "$(_fetch other 5 print live)"

_prefetch broken 5 false
out="$(_fetch broken 5 print live)"
expect "fetch: a failed prefetch is not asked again" "1 " "$? $out"

started=$SECONDS
_limited 1 sh -c 'echo early; sleep 20' >"$TMP/limited.out"
expect "limited: time limit" 124 $?
expect "limited: stopped promptly" 1 "$(( SECONDS - started < 5 ))"
expect "limited: output passes through" early "$(<"$TMP/limited.out")"

# The prefetched "foo 3.0.0" wins over the registry's 2.0.0; bar, which
# the prefetch lacks, is looked up; baz's lookup failed and stays failed.
_prefetch globals 5 print -l 'foo 3.0.0' 'baz -'
expect "outdated: prefetched releases used" "foo 1.0.0 3.0.0" \
  "$(print -l 'foo 1.0.0' 'bar 0.5.0' 'baz 1.0.0' | _outdated_packages globals | head -n 1)"
expect "outdated: missing ones looked up" "bar 0.5.0 1.0.0" \
  "$(print -l 'foo 1.0.0' 'bar 0.5.0' 'baz 1.0.0' | _outdated_packages globals | tail -n 1)"

_UUA_CACHE=""


# ── Tool owners ─────────────────────────────────────────────

stub native-tool 'echo 1.0.0'

mkdir -p "$TMP/nvm/versions/node/v1.0.0/bin" "$TMP/bun/install/global/node_modules/x" "$TMP/links"
print -r -- '#!/bin/sh' >"$TMP/nvm/versions/node/v1.0.0/bin/npm-tool"
print -r -- '#!/bin/sh' >"$TMP/bun/install/global/node_modules/x/bun-tool"
chmod +x "$TMP/nvm/versions/node/v1.0.0/bin/npm-tool" "$TMP/bun/install/global/node_modules/x/bun-tool"
ln -s "$TMP/bun/install/global/node_modules/x/bun-tool" "$TMP/links/bun-tool"

owner() {
  NVM_DIR="$TMP/nvm" BUN_INSTALL="$TMP/bun" _tool_owner "$1"
  print -r -- "$REPLY"
}

path=("$TMP/nvm/versions/node/v1.0.0/bin" "$TMP/links" $path)

expect "owner: nvm's npm"       npm    "$(owner npm-tool)"
expect "owner: bun global"      bun    "$(owner bun-tool)"
expect "owner: own installer"   native "$(owner native-tool)"
expect "owner: not installed"   absent "$(owner no-such-tool)"

# A native install follows its own release channel, the others the
# registry (here a stand-in for either).
_fake_registry() { print 2.1.0 }
_fake_channel() { print 2.0.0 }

latest_of() {
  NVM_DIR="$TMP/nvm" BUN_INSTALL="$TMP/bun" _latest_version _fake_registry "${2-_fake_channel}" "$1"
}

expect "latest: native install follows its channel" 2.0.0 "$(latest_of native-tool)"
expect "latest: nvm's npm follows the registry"     2.1.0 "$(latest_of npm-tool)"
expect "latest: bun global follows the registry"    2.1.0 "$(latest_of bun-tool)"
expect "latest: no channel, the registry"           2.1.0 "$(latest_of native-tool "")"

path=(${path:#$TMP/nvm/versions/node/v1.0.0/bin})
path=(${path:#$TMP/links})


# ── Claude Code's release channel ───────────────────────────

stub curl '
for a; do url="$a"; done
case "$url" in
  */claude-code-releases/latest) printf 2.0.0 ;;
  */claude-code-releases/stable) printf "1.9.0\n" ;;
  *) exit 22 ;;
esac'

export CLAUDE_CONFIG_DIR="$TMP/claude"
mkdir -p "$CLAUDE_CONFIG_DIR"

expect "claude channel: latest by default" 2.0.0 "$(_claude_latest)"

print -r -- '{"autoUpdatesChannel": "latest"}' >"$CLAUDE_CONFIG_DIR/settings.json"
expect "claude channel: latest chosen" 2.0.0 "$(_claude_latest)"

print -r -- '{"autoUpdatesChannel": "stable"}' >"$CLAUDE_CONFIG_DIR/settings.json"
expect "claude channel: stable chosen" 1.9.0 "$(_claude_latest)"

rm -f "$CLAUDE_CONFIG_DIR/settings.json"
unset CLAUDE_CONFIG_DIR

stub curl 'exit 22'
expect "claude channel: unreachable" "" "$(_claude_latest)"

# The first two attempts drop, the third gets through.
rm -f "$TMP/curl-tries"
stub curl '
echo x >>"'"$TMP"'/curl-tries"
[ "$(wc -l <"'"$TMP"'/curl-tries")" -lt 3 ] && exit 28
printf 2.0.0'
expect "claude channel: a dropped request is retried" 2.0.0 "$(_claude_latest)"


# ── Antigravity CLI's release manifest ──────────────────────

stub curl '
for a; do case "$a" in http*) url=$a ;; esac; done
echo "$url" >"'"$TMP"'/agy-url"
case "$url" in
  */manifests/linux_amd64.json)      printf "{\"version\": \"1.6.0\", \"url\": \"https://example.com/a.tar.gz\"}\n" ;;
  */manifests/linux_arm64.json)      printf "{\"version\":\"v1.6.1\"}\n" ;;
  */manifests/linux_amd64_musl.json) printf "{\"version\": \"1.6.2\"}\n" ;;
  */manifests/linux_arm64_musl.json) printf "{\"version\": \"1.6.3\"}\n" ;;
  */manifests/darwin_arm64.json)     printf "{\"version\": \"1.6.4\"}\n" ;;
  */manifests/darwin_amd64.json)     printf "{\"version\": \"1.6.5\"}\n" ;;
  *) exit 22 ;;
esac'

_UUA_LIB_DIR="$TMP/agy-lib"
_UUA_OS=Linux
mkdir -p "$_UUA_LIB_DIR"

stub uname 'echo x86_64'
stub ldd 'echo "ldd (Ubuntu GLIBC 2.39)"'
rehash

expect "agy manifest: x86_64 glibc" 1.6.0 "$(_agy_latest)"
expect "agy manifest: linux_amd64 URL" yes \
  "$(has "$(<"$TMP/agy-url")" "/manifests/linux_amd64.json")"

stub uname 'echo aarch64'
expect "agy manifest: aarch64 and v prefix" 1.6.1 "$(_agy_latest)"

touch "$_UUA_LIB_DIR/libc.musl-x86_64.so.1"
stub uname 'echo x86_64'
expect "agy manifest: musl from /lib/libc.musl" 1.6.2 "$(_agy_latest)"
rm -f "$_UUA_LIB_DIR/libc.musl-x86_64.so.1"

stub uname 'echo arm64'
stub ldd 'echo "musl libc (aarch64)" >&2; exit 1'
expect "agy manifest: musl from ldd" 1.6.3 "$(_agy_latest)"
expect "agy manifest: Apple Silicon ignores ldd" 1.6.4 "$(_UUA_OS=Darwin; _agy_latest)"
stub uname 'echo x86_64'
expect "agy manifest: Intel Mac" 1.6.5 "$(_UUA_OS=Darwin; _agy_latest)"

stub uname 'echo riscv64'
expect "agy manifest: unsupported arch" "" "$(_agy_latest)"

stub uname 'echo x86_64'
stub curl 'exit 22'
expect "agy manifest: unreachable" "" "$(_agy_latest)"

_UUA_LIB_DIR=/lib
_UUA_OS="$host_os"
rm -f "$TMP/bin/uname" "$TMP/bin/ldd"
rehash

# AI CLI table order: Claude Code, Codex, Antigravity, OpenCode, Pi.
tool_order=()
for row in $_UUA_TOOLS; do
  _tool_fields "$row"
  tool_order+=("$reply[1]:$reply[2]")
done
expect "tools: order and labels" \
  "claude:Claude Code|codex:Codex|agy:Antigravity|opencode:OpenCode|pi:Pi" \
  "${(j:|:)tool_order}"


# ── AI CLI workers ──────────────────────────────────────────

_UUA_RUN_DIR="$TMP/run"
mkdir -p "$_UUA_RUN_DIR"

stub faketool '
case "$1" in
  --version) cat "'"$TMP"'/fake-version" ;;
  update)
    echo "fake updater says hi"
    [ -f "'"$TMP"'/fake-bump" ] && echo 2.0.0 >"'"$TMP"'/fake-version"
    exit 0 ;;
esac'

stub fakeext 'echo "Updating ext-a"; echo Updated'
stub brokenext 'exit 1'

_fake_latest() {
  print 2.0.0
}

worker() {
  rm -f "$_UUA_RUN_DIR"/fake*(N)
  _worker_tool fake "$1" _fake_latest self "faketool update" "${2:-}" "" "" "${3:-}"
  print -r -- "$(<"$_UUA_RUN_DIR/fake.result")"
}

print 1.0.0 >"$TMP/fake-version"
touch "$TMP/fake-bump"
expect "worker: upgraded" "updated|1.0.0|2.0.0|" "$(worker faketool)"

print 1.0.0 >"$TMP/fake-version"
rm -f "$TMP/fake-bump"
expect "worker: updater that does not move" \
  "failed|1.0.0|2.0.0|updater finished but faketool is still 1.0.0" "$(worker faketool)"

print 2.0.0 >"$TMP/fake-version"
expect "worker: up to date" "ok|2.0.0|2.0.0|" "$(worker faketool)"

# The registry is ahead (2.0.0) of the channel the tool's own installer
# follows (1.0.0): there is nothing for the updater to fetch.
_fake_lagging_channel() {
  print 1.0.0
}

print 1.0.0 >"$TMP/fake-version"
touch "$TMP/fake-bump"
expect "worker: registry ahead of the native channel" "ok|1.0.0|1.0.0|" \
  "$(worker faketool "" _fake_lagging_channel)"
rm -f "$TMP/fake-bump"

print 1.0.0 >"$TMP/fake-version"
_UUA_CHECK_ONLY=1
expect "worker: check mode" "available|1.0.0|2.0.0|" "$(worker faketool)"
_UUA_CHECK_ONLY=0

expect "worker: not installed" "absent" "$(worker no-such-tool)"

print 2.0.0 >"$TMP/fake-version"
worker faketool fakeext >/dev/null
expect "extensions: upgraded" updated "$(<"$_UUA_RUN_DIR/fake-ext.result")"

expect "extensions: failure leaves the tool alone" "ok|2.0.0|2.0.0|" \
  "$(worker faketool brokenext)"
expect "extensions: failure is its own result" failed \
  "$(<"$_UUA_RUN_DIR/fake-ext.result")"

out="$(_report_tool fake)"
expect "report: row" yes "$(has "$out" "✓ 2.0.0 · up to date")"
expect "report: extensions failure" yes "$(has "$out" "✗ extensions update failed")"


# ── rustup ──────────────────────────────────────────────────

# The channel file, quoted either way TOML allows, and fetched from the
# mirror RUSTUP_UPDATE_ROOT names when there is one.
stub curl '
for a; do case "$a" in http*) url=$a ;; esac; done
echo "$url" >"'"$TMP"'/curl-url"
cat "'"$TMP"'/rustup-release.toml"'

printf "schema-version = '1'\nversion = '1.29.2'\n" >"$TMP/rustup-release.toml"
expect "rustup channel: the version served" 1.29.2 "$(_rustup_latest)"
expect "rustup channel: the channel's URL" yes \
  "$(has "$(<"$TMP/curl-url")" "static.rust-lang.org/rustup/release-stable.toml")"

RUSTUP_UPDATE_ROOT=https://example.com/rustup-mirror
expect "rustup channel: the mirror followed" 1.29.2 "$(_rustup_latest)"
expect "rustup channel: the mirror's URL" yes \
  "$(has "$(<"$TMP/curl-url")" "example.com/rustup-mirror/release-stable.toml")"
unset RUSTUP_UPDATE_ROOT

printf 'version = "1.30.0"\n' >"$TMP/rustup-release.toml"
expect "rustup channel: double quotes too" 1.30.0 "$(_rustup_latest)"

stub curl 'exit 22'
expect "rustup channel: unreachable" "" "$(_rustup_latest)"

# Found on PATH, or where the installer puts it when the shell has not
# picked that up.
mkdir -p "$TMP/cargo-home/bin" "$TMP/empty"
print -r -- '#!/bin/sh' >"$TMP/cargo-home/bin/rustup"
chmod +x "$TMP/cargo-home/bin/rustup"

find_rustup() (
  CARGO_HOME="$1"
  PATH="$TMP/empty"
  _load_rustup && command -v rustup
)

expect "load: in CARGO_HOME, off PATH" "$TMP/cargo-home/bin/rustup" \
  "$(find_rustup "$TMP/cargo-home")"
expect "load: nothing to find" "" "$(find_rustup "$TMP/nowhere")"

# A rustup stub: the version in a file "self update" replaces, the
# toolchains, and what check and update report, in files too.
printf "version = '1.29.0'\n" >"$TMP/rustup-release.toml"
stub curl 'cat "'"$TMP"'/rustup-release.toml"'

stub rustup '
case "$1 $2" in
  "--version ") cat "'"$TMP"'/rustup-version" ;;
  "self update")
    echo "info: self update finished"
    echo 1.29.0 >"'$TMP'/rustup-version" ;;
  "toolchain list") cat "'$TMP'/rustup-toolchains" ;;
  "check ")
    cat "'$TMP'/rustup-check"
    exit "$(cat "'$TMP'/rustup-check-rc")" ;;
  "update --no-self-update")
    [ -f "'$TMP'/rustup-fail" ] && { echo "error: network down" >&2; exit 1; }
    cat "'$TMP'/rustup-update-out" ;;
esac'

print -l "stable-x86_64-unknown-linux-gnu (active, default)" \
  "nightly-x86_64-unknown-linux-gnu" >"$TMP/rustup-toolchains"
expect "rustup: names apart from markers" \
  $'stable-x86_64-unknown-linux-gnu\nnightly-x86_64-unknown-linux-gnu' \
  "$(_rustup_toolchains)"

job_run() {
  _UUA_UPTODATE=0 _UUA_UPDATED=0 _UUA_AVAILABLE=0 _UUA_FAILED_STEPS=0
  "$@"
  print -r -- "counts:$_UUA_UPTODATE $_UUA_UPDATED $_UUA_AVAILABLE $_UUA_FAILED_STEPS"
}

# The rustup job: self-update against the channel's release.
print 1.28.0 >"$TMP/rustup-version"

out="$(job_run _step_rustup)"
expect "rustup job: upgraded" yes "$(has "$out" "↑ 1.28.0 → 1.29.0 · upgraded")"
expect "rustup job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

print 1.29.0 >"$TMP/rustup-version"
out="$(job_run _step_rustup)"
expect "rustup job: up to date" yes "$(has "$out" "✓ 1.29.0 · up to date")"
expect "rustup job: nothing changed" 1.29.0 "$(<"$TMP/rustup-version")"

print 1.28.0 >"$TMP/rustup-version"
_UUA_CHECK_ONLY=1
out="$(job_run _step_rustup)"
expect "rustup job: check mode" yes "$(has "$out" "↑ 1.28.0 → 1.29.0 · update available")"
expect "rustup job: check counts" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "rustup job: check changes nothing" 1.28.0 "$(<"$TMP/rustup-version")"
_UUA_CHECK_ONLY=0

# A rustup dpkg owns is apt's, and a version query that fails is a
# failure, not "current". The rehash drops the real dpkg-query the
# earlier owner tests left in the command hash.
_UUA_OS=Linux
stub dpkg-query 'exit 0'
rehash
out="$(job_run _step_rustup)"
expect "rustup job: apt's to update" yes "$(has "$out" "· managed by apt")"
expect "rustup job: apt's counted done" "counts:1 0 0 0" "${${(f)out}[-1]}"

# The plan: rust waits for rustup, and rustup for apt when apt owns it.
rust_plan() {
  _UUA_PLAN=() _UUA_J_NAME=() _UUA_J_GROUP=() _UUA_J_DEPS=()
  _UUA_FILTERED=1 _UUA_WANT_RUST=1
  _plan_build
}

rust_plan
expect "plan: apt's rustup after apt" apt "$_UUA_J_DEPS[rustup]"
expect "plan: rust after rustup" rustup "$_UUA_J_DEPS[rust]"
_UUA_OS="$host_os"

rm -f "$TMP/bin/dpkg-query"
rehash

rust_plan
expect "plan: rustup on its own" "" "$_UUA_J_DEPS[rustup]"
_UUA_FILTERED=0 _UUA_WANT_RUST=0

stub curl 'exit 22'
out="$(job_run _step_rustup)"
expect "rustup job: channel unreachable" yes "$(has "$out" "✗ unable to detect the version")"
expect "rustup job: failure counted" "counts:0 0 0 1" "${${(f)out}[-1]}"
stub curl 'cat "'"$TMP"'/rustup-release.toml"'

# The toolchain job: update, and check against "rustup check". The
# banners rustup pads into columns — the shorter name gets the wider
# padding — and the status spelling moved between releases; both are
# covered, and the "rustup - ..." line check also prints is the rustup
# job's to report, not this one's.
cat >"$TMP/rustup-update-out" <<'EOF'

     stable-x86_64-unknown-linux-gnu updated - 1.99.0 (58cf8f9c3 2026-02-01) (from 1.98.0 (hash 2026-01-01))
  nightly-x86_64-unknown-linux-gnu unchanged - 1.104.0-nightly (hash 2026-02-01)
EOF

out="$(job_run _step_rust)"
expect "rust job: one of two upgraded" yes "$(has "$out" "↑ 1 toolchain(s) upgraded")"
expect "rust job: which one" yes \
  "$(has "$out" "↑ stable-x86_64-unknown-linux-gnu 1.99.0 (58cf8f9c3 2026-02-01) (from 1.98.0")"
expect "rust job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

cat >"$TMP/rustup-update-out" <<'EOF'

   stable-x86_64-unknown-linux-gnu unchanged - 1.99.0 (58cf8f9c3 2026-02-01)
  nightly-x86_64-unknown-linux-gnu unchanged - 1.104.0-nightly (hash 2026-02-01)
EOF

out="$(job_run _step_rust)"
expect "rust job: nothing to do" yes "$(has "$out" "✓ up to date")"
expect "rust job: up to date counted" "counts:1 0 0 0" "${${(f)out}[-1]}"

touch "$TMP/rustup-fail"
out="$(job_run _step_rust)"
expect "rust job: update failure" yes "$(has "$out" "✗ update failed")"
expect "rust job: failure counted" "counts:0 0 0 1" "${${(f)out}[-1]}"
rm -f "$TMP/rustup-fail"

cat >"$TMP/rustup-check" <<'EOF'
stable-x86_64-unknown-linux-gnu - update available: 1.98.0 (hash 2026-01-01) -> 1.99.0 (58cf8f9c3 2026-02-01)
nightly-x86_64-unknown-linux-gnu - Update available : 1.103.0-nightly (hash 2026-01-01) -> 1.104.0-nightly (hash 2026-02-01)
rustup - Update available : 1.28.0 -> 1.29.0
EOF
print 100 >"$TMP/rustup-check-rc"

_UUA_CHECK_ONLY=1
out="$(job_run _step_rust)"
expect "rust job: check mode" yes "$(has "$out" "↑ 2 update(s) available")"
expect "rust job: check details" yes \
  "$(has "$out" "↑ stable-x86_64-unknown-linux-gnu 1.98.0 (hash 2026-01-01) -> 1.99.0")"
expect "rust job: check details, the old spelling" yes \
  "$(has "$out" "↑ nightly-x86_64-unknown-linux-gnu 1.103.0-nightly (hash 2026-01-01) -> 1.104.0-nightly")"
expect "rust job: rustup's own line left to its job" no \
  "$(has "$out" "rustup 1.28.0")"
expect "rust job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"

cat >"$TMP/rustup-check" <<'EOF'
stable-x86_64-unknown-linux-gnu - up to date: 1.99.0 (58cf8f9c3 2026-02-01)
nightly-x86_64-unknown-linux-gnu - Up to date : 1.104.0-nightly (hash 2026-02-01)
rustup - Up to date : 1.29.0
EOF
print 0 >"$TMP/rustup-check-rc"

out="$(job_run _step_rust)"
expect "rust job: check up to date" yes "$(has "$out" "✓ up to date")"
expect "rust job: check nothing counted" "counts:1 0 0 0" "${${(f)out}[-1]}"

print 1 >"$TMP/rustup-check-rc"
out="$(job_run _step_rust)"
expect "rust job: check failure" yes "$(has "$out" "✗ unable to check for updates")"
_UUA_CHECK_ONLY=0

print "no installed toolchains" >"$TMP/rustup-toolchains"
out="$(job_run _step_rust)"
expect "rust job: no toolchains" yes "$(has "$out" "– no toolchains installed")"
expect "rust job: absent not counted" "counts:0 0 0 0" "${${(f)out}[-1]}"

rm -f "$TMP/bin/rustup"


# ── uv / Python ─────────────────────────────────────────────

# A home of its own, so the receipt and ~/.local/bin/uv of the machine
# running the tests stay out of it.
uv_saved=("$HOME" "${XDG_CONFIG_HOME-}" "${XDG_BIN_HOME-}")
HOME="$TMP/uvhome"
unset XDG_CONFIG_HOME XDG_BIN_HOME AXOUPDATER_CONFIG_PATH
mkdir -p "$HOME/.config/uv"

# The manifest "uv self update" reads, newest release first: from
# Astral's mirror, from GitHub when that mirror fails, or only from the
# mirror UV_ASTRAL_MIRROR_URL names.
stub curl '
for a; do case "$a" in http*) url=$a ;; esac; done
echo "$url" >>"'"$TMP"'/curl-urls"
case "$url" in
  *releases.astral.sh*) [ -f "'"$TMP"'/astral-down" ] && exit 22 ;;
esac
cat "'"$TMP"'/uv-manifest"'

print -l \
  '{"version":"0.13.10","date":"2026-11-24T21:15:44Z","artifacts":[{"platform":"x86_64-unknown-linux-gnu","variant":"default","url":"https://github.com/astral-sh/uv/releases/download/0.13.10/uv-x86_64-unknown-linux-gnu.tar.gz"}]}' \
  '{"version":"0.13.9","date":"2026-11-20T10:00:00Z","artifacts":[]}' >"$TMP/uv-manifest"

: >"$TMP/curl-urls"
expect "uv manifest: the newest release" 0.13.10 "$(_uv_latest)"
expect "uv manifest: Astral's mirror first" \
  "https://releases.astral.sh/github/versions/main/v1/uv.ndjson" "$(<"$TMP/curl-urls")"

touch "$TMP/astral-down"
: >"$TMP/curl-urls"
expect "uv manifest: GitHub when the mirror fails" 0.13.10 "$(_uv_latest)"
expect "uv manifest: GitHub's copy" yes \
  "$(has "$(<"$TMP/curl-urls")" "https://raw.githubusercontent.com/astral-sh/versions/main/v1/uv.ndjson")"
rm -f "$TMP/astral-down"

UV_ASTRAL_MIRROR_URL=https://nexus.example.com/astral/
: >"$TMP/curl-urls"
expect "uv manifest: a mirror of one's own" 0.13.10 "$(_uv_latest)"
expect "uv manifest: only that mirror" \
  "https://nexus.example.com/astral/github/versions/main/v1/uv.ndjson" "$(<"$TMP/curl-urls")"
unset UV_ASTRAL_MIRROR_URL

stub curl 'exit 22'
expect "uv manifest: unreachable" "" "$(_uv_latest)"
stub curl 'cat "'"$TMP"'/uv-manifest"'

# A uv stub: its version in a file "self update" replaces, and what
# the python and tool commands list and change, in files too.
stub uv '
d="'"$TMP"'"
case "$*" in
  --version) echo "uv $(cat "$d/uv-version") (0dc9556ad 2025-12-30)" ;;
  "self update")
    [ -f "$d/uv-self-fail" ] && { echo "error: network down" >&2; exit 1; }
    echo "info: Checking for updates..." >&2
    [ -f "$d/uv-self-stuck" ] || echo 0.13.10 >"$d/uv-version"
    echo "success: Upgraded uv to v0.13.10!" >&2 ;;
  "python upgrade --help")
    [ -f "$d/uv-no-python-upgrade" ] && { echo "error: unrecognized subcommand" >&2; exit 2; }
    echo "Upgrade installed Python versions" ;;
  "python list --managed-python") cat "$d/uv-pythons" ;;
  "python upgrade")
    [ -f "$d/uv-python-fail" ] && { echo "error: download failed" >&2; exit 1; }
    cp "$d/uv-pythons-after" "$d/uv-pythons" ;;
  "tool list")
    [ -f "$d/uv-tools-warn" ] && cat "$d/uv-tools-warn" >&2
    [ -s "$d/uv-tools" ] || echo "No tools installed" >&2
    cat "$d/uv-tools" ;;
  "tool list --outdated --show-version-specifiers")
    [ -f "$d/uv-tools-warn" ] && cat "$d/uv-tools-warn" >&2
    cat "$d/uv-tools-outdated" ;;
  "tool upgrade --all")
    [ -f "$d/uv-tools-fail" ] && { echo "error: build failed" >&2; exit 1; }
    cp "$d/uv-tools-after" "$d/uv-tools" ;;
  *) echo "uv stub: $*" >&2; exit 2 ;;
esac'

# dpkg owns nothing until a test says it does.
stub dpkg-query 'exit 1'
rehash

receipt() {
  print -r -- "{\"binaries\":[\"uv\",\"uvx\"],\"install_layout\":\"${2:-flat}\",\"install_prefix\":\"$1\",\"modify_path\":true,\"provider\":{\"source\":\"cargo-dist\",\"version\":\"0.30.2\"},\"source\":{\"app_name\":\"uv\",\"name\":\"uv\",\"owner\":\"astral-sh\",\"release_type\":\"github\"},\"version\":\"0.9.21\"}" \
    >"${3:-$HOME/.config/uv}/uv-receipt.json"
}

uv_owner() {
  _uv_owner
  print -r -- "$REPLY"
}

# Standalone only when the receipt names where uv runs from, as uv
# itself decides: directly, or as the prefix of a bin directory.
receipt "$TMP/bin"
expect "uv owner: the standalone installer's" native "$(uv_owner)"

receipt "$TMP" hierarchical
expect "uv owner: a prefix with bin under it" native "$(uv_owner)"

receipt "$HOME/.local/bin"
expect "uv owner: a receipt for another copy" other "$(uv_owner)"

rm -f "$HOME/.config/uv/uv-receipt.json"
expect "uv owner: no receipt" other "$(uv_owner)"

mkdir -p "$TMP/xdg-config/uv"
receipt "$TMP/bin" flat "$TMP/xdg-config/uv"
expect "uv owner: the receipt under XDG_CONFIG_HOME" native \
  "$(XDG_CONFIG_HOME="$TMP/xdg-config"; uv_owner)"
expect "uv owner: AXOUPDATER_CONFIG_PATH overrides" native \
  "$(AXOUPDATER_CONFIG_PATH="$TMP/xdg-config/uv"; uv_owner)"
rm -rf "$TMP/xdg-config"

expect "uv owner: not installed" absent "$(PATH="$TMP/empty"; uv_owner)"

stub dpkg-query 'exit 0'
rehash
expect "uv owner: apt's" apt "$(_UUA_OS=Linux; uv_owner)"
stub dpkg-query 'exit 1'
rehash

# Found on PATH, or where the receipt or the installer's default puts
# it when the shell has not picked that up.
find_uv() (
  PATH="$TMP/empty"
  _load_uv && command -v uv
)

mkdir -p "$TMP/uv-prefix" "$HOME/.local/bin"
cp "$TMP/bin/uv" "$TMP/uv-prefix/uv"
receipt "$TMP/uv-prefix"
expect "load uv: from the receipt, off PATH" "$TMP/uv-prefix/uv" "$(find_uv)"

rm -f "$HOME/.config/uv/uv-receipt.json"
cp "$TMP/bin/uv" "$HOME/.local/bin/uv"
expect "load uv: the installer's default, off PATH" "$HOME/.local/bin/uv" "$(find_uv)"

rm -rf "$TMP/uv-prefix" "$HOME/.local/bin/uv"
expect "load uv: nothing to find" "" "$(find_uv)"

# The uv job: self-update against the manifest's release, for the
# standalone install only.
receipt "$TMP/bin"
print 0.9.21 >"$TMP/uv-version"

out="$(job_run _step_uv)"
expect "uv job: upgraded" yes "$(has "$out" "↑ 0.9.21 → 0.13.10 · upgraded")"
expect "uv job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

out="$(job_run _step_uv)"
expect "uv job: up to date" yes "$(has "$out" "✓ 0.13.10 · up to date")"

print 0.9.21 >"$TMP/uv-version"
_UUA_CHECK_ONLY=1
out="$(job_run _step_uv)"
expect "uv job: check mode" yes "$(has "$out" "↑ 0.9.21 → 0.13.10 · update available")"
expect "uv job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "uv job: check changes nothing" 0.9.21 "$(<"$TMP/uv-version")"
_UUA_CHECK_ONLY=0

touch "$TMP/uv-self-fail"
out="$(job_run _step_uv)"
expect "uv job: self-update failure" yes "$(has "$out" "✗ self-update failed")"
expect "uv job: its error shown" yes "$(has "$out" "error: network down")"
expect "uv job: failure counted" "counts:0 0 0 1" "${${(f)out}[-1]}"
rm -f "$TMP/uv-self-fail"

touch "$TMP/uv-self-stuck"
out="$(job_run _step_uv)"
expect "uv job: an update that did not move" yes \
  "$(has "$out" "✗ update finished but the version is still 0.9.21")"
rm -f "$TMP/uv-self-stuck"

rm -f "$HOME/.config/uv/uv-receipt.json"
out="$(job_run _step_uv)"
expect "uv job: another installer's" yes "$(has "$out" "✓ 0.9.21 · not from the standalone installer")"
expect "uv job: left alone" 0.9.21 "$(<"$TMP/uv-version")"
expect "uv job: another installer's counted done" "counts:1 0 0 0" "${${(f)out}[-1]}"

stub dpkg-query 'exit 0'
rehash
out="$(_UUA_OS=Linux; job_run _step_uv)"
expect "uv job: apt's to update" yes "$(has "$out" "✓ 0.9.21 · managed by apt")"
stub dpkg-query 'exit 1'
rehash

receipt "$TMP/bin"
stub curl 'exit 22'
out="$(job_run _step_uv)"
expect "uv job: manifest unreachable" yes "$(has "$out" "✗ unable to detect the version")"
stub curl 'cat "'"$TMP"'/uv-manifest"'

# Off PATH, with no receipt and nothing where the installer would put
# it.
rm -f "$HOME/.config/uv/uv-receipt.json"
out="$(PATH="$TMP/empty"; job_run _step_uv)"
expect "uv job: not installed" yes "$(has "$out" "– uv not installed")"
expect "uv job: absent not counted" "counts:0 0 0 0" "${${(f)out}[-1]}"

# The Python job. uv lists every release it can install beside the
# ones it has: the newest of each series, final releases only, and the
# patch releases an upgrade replaced, which it keeps. PyPy, which uv
# does not upgrade, and prereleases, which cannot be ordered, are left
# out.
cat >"$TMP/uv-pythons" <<'EOF'
cpython-3.15.0a3-linux-x86_64-gnu                 <download available>
cpython-3.15.0a2-linux-x86_64-gnu                 /py/cpython-3.15.0a2-linux-x86_64-gnu/bin/python3.15
cpython-3.14.2-linux-x86_64-gnu                   <download available>
cpython-3.14.2+freethreaded-linux-x86_64-gnu      <download available>
cpython-3.14.1+freethreaded-linux-x86_64-gnu      /py/cpython-3.14.1+freethreaded-linux-x86_64-gnu/bin/python3.14t
cpython-3.13.11-linux-x86_64-gnu                  <download available>
cpython-3.13.9-linux-x86_64-gnu                   /py/cpython-3.13.9-linux-x86_64-gnu/bin/python3.13
cpython-3.12.12-linux-x86_64-gnu                  /py/cpython-3.12.12-linux-x86_64-gnu/bin/python3.12
cpython-3.12.11-linux-x86_64-gnu                  /py/cpython-3.12.11-linux-x86_64-gnu/bin/python3.12
pypy-3.11.13-linux-x86_64-gnu                     <download available>
pypy-3.11.11-linux-x86_64-gnu                     /py/pypy-3.11.11-linux-x86_64-gnu/bin/pypy3.11
EOF

cat >"$TMP/uv-pythons-after" <<'EOF'
cpython-3.15.0a3-linux-x86_64-gnu                 <download available>
cpython-3.15.0a2-linux-x86_64-gnu                 /py/cpython-3.15.0a2-linux-x86_64-gnu/bin/python3.15
cpython-3.14.2-linux-x86_64-gnu                   <download available>
cpython-3.14.2+freethreaded-linux-x86_64-gnu      /py/cpython-3.14.2+freethreaded-linux-x86_64-gnu/bin/python3.14t
cpython-3.14.1+freethreaded-linux-x86_64-gnu      /py/cpython-3.14.1+freethreaded-linux-x86_64-gnu/bin/python3.14t
cpython-3.13.11-linux-x86_64-gnu                  /py/cpython-3.13.11-linux-x86_64-gnu/bin/python3.13
cpython-3.13.9-linux-x86_64-gnu                   /py/cpython-3.13.9-linux-x86_64-gnu/bin/python3.13
cpython-3.12.12-linux-x86_64-gnu                  /py/cpython-3.12.12-linux-x86_64-gnu/bin/python3.12
cpython-3.12.11-linux-x86_64-gnu                  /py/cpython-3.12.11-linux-x86_64-gnu/bin/python3.12
pypy-3.11.13-linux-x86_64-gnu                     <download available>
pypy-3.11.11-linux-x86_64-gnu                     /py/pypy-3.11.11-linux-x86_64-gnu/bin/pypy3.11
EOF

expect "uv pythons: series, release, installed, key" \
  "cpython-3.14+freethreaded-linux-x86_64-gnu 3.14.1 1 cpython-3.14.1+freethreaded-linux-x86_64-gnu" \
  "$(_uv_cpython "$TMP/uv-pythons" | grep 'freethreaded' | grep ' 1 ')"
expect "uv pythons: no prerelease, no PyPy" nono \
  "$(has "$(_uv_cpython "$TMP/uv-pythons")" "3.15")$(has "$(_uv_cpython "$TMP/uv-pythons")" "pypy")"

cp "$TMP/uv-pythons" "$TMP/uv-pythons-before"

_UUA_CHECK_ONLY=1
out="$(job_run _step_python)"
expect "python job: check mode" yes "$(has "$out" "↑ 2 update(s) available")"
expect "python job: check details" yes \
  "$(has "$out" "↑ cpython-3.13.9-linux-x86_64-gnu → 3.13.11")"
expect "python job: a variant is its own series" yes \
  "$(has "$out" "↑ cpython-3.14.1+freethreaded-linux-x86_64-gnu → 3.14.2")"
expect "python job: a replaced release is not behind" no "$(has "$out" "3.12.11")"
expect "python job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "python job: check changes nothing" "$(<"$TMP/uv-pythons-before")" "$(<"$TMP/uv-pythons")"
_UUA_CHECK_ONLY=0

out="$(job_run _step_python)"
expect "python job: upgraded" yes "$(has "$out" "↑ 2 version(s) upgraded")"
expect "python job: which, and from what" yes \
  "$(has "$out" "↑ cpython-3.13.11-linux-x86_64-gnu (from 3.13.9)")"
expect "python job: the variant too" yes \
  "$(has "$out" "↑ cpython-3.14.2+freethreaded-linux-x86_64-gnu (from 3.14.1)")"
expect "python job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

out="$(job_run _step_python)"
expect "python job: nothing to do" yes "$(has "$out" "✓ up to date")"
expect "python job: up to date counted" "counts:1 0 0 0" "${${(f)out}[-1]}"

_UUA_CHECK_ONLY=1
out="$(job_run _step_python)"
expect "python job: check up to date" yes "$(has "$out" "✓ up to date")"
_UUA_CHECK_ONLY=0

cp "$TMP/uv-pythons-before" "$TMP/uv-pythons"
touch "$TMP/uv-python-fail"
out="$(job_run _step_python)"
expect "python job: upgrade failure" yes "$(has "$out" "✗ upgrade failed")"
expect "python job: its error shown" yes "$(has "$out" "error: download failed")"
expect "python job: failure counted" "counts:0 0 0 1" "${${(f)out}[-1]}"
rm -f "$TMP/uv-python-fail"

grep -v '^cpython-.*/py/' "$TMP/uv-pythons-before" >"$TMP/uv-pythons"
out="$(job_run _step_python)"
expect "python job: no CPython from uv" yes "$(has "$out" "– no Python installed by uv")"
expect "python job: absent not counted" "counts:0 0 0 0" "${${(f)out}[-1]}"

# A uv older than "uv python upgrade" is named as the reason, not left
# to fail on the unknown subcommand.
cp "$TMP/uv-pythons-before" "$TMP/uv-pythons"
touch "$TMP/uv-no-python-upgrade"
out="$(job_run _step_python)"
expect "python job: uv too old" yes "$(has "$out" "✗ upgrading Python versions needs a newer uv")"
expect "python job: uv too old counted" "counts:0 0 0 1" "${${(f)out}[-1]}"
rm -f "$TMP/uv-no-python-upgrade"

# The tools job: what moved is read from the listings before and after
# the upgrade, whatever uv says while it runs.
cat >"$TMP/uv-tools" <<'EOF'
black v24.2.0
- black
- blackd
cowsay v5.0
- cowsay
ruff v0.6.0
- ruff
EOF

cat >"$TMP/uv-tools-after" <<'EOF'
black v24.3.0
- black
- blackd
cowsay v6.1
- cowsay
ruff v0.6.0
- ruff
EOF

expect "uv tools: name and version" $'black 24.2.0\ncowsay 5.0\nruff 0.6.0' \
  "$(_uv_tools "$TMP/uv-tools")"

cp "$TMP/uv-tools" "$TMP/uv-tools-before"
out="$(job_run _step_uv_tools)"
expect "tools job: upgraded" yes "$(has "$out" "↑ 2 tool(s) upgraded")"
expect "tools job: which" yesyes \
  "$(has "$out" "↑ black 24.2.0 → 24.3.0")$(has "$out" "↑ cowsay 5.0 → 6.1")"
expect "tools job: the pinned one not named" no "$(has "$out" "ruff")"
expect "tools job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

out="$(job_run _step_uv_tools)"
expect "tools job: nothing to do" yes "$(has "$out" "✓ up to date")"

cp "$TMP/uv-tools-before" "$TMP/uv-tools"
touch "$TMP/uv-tools-fail"
out="$(job_run _step_uv_tools)"
expect "tools job: upgrade failure" yes "$(has "$out" "✗ upgrade failed")"
expect "tools job: its error shown" yes "$(has "$out" "error: build failed")"
rm -f "$TMP/uv-tools-fail"

# --check: a tool is behind when its index has a newer release, a
# requirement it was installed with shown beside it, except when that
# requirement rules the upgrade out: a pin to one release, or a direct
# reference, which never moves to an index release.
cat >"$TMP/uv-tools-outdated" <<'EOF'
black v24.2.0 [latest: 24.3.0]
- black
- blackd
cowsay v5.0 [required: >=5] [latest: 6.1]
- cowsay
httpie v3.2.1 [required: @ git+https://github.com/httpie/cli] [latest: 3.2.4]
- http
ruff v0.6.0 [required: ==0.6.0] [latest: 0.9.1]
- ruff
EOF

print 0.13.10 >"$TMP/uv-version"
_UUA_CHECK_ONLY=1
out="$(job_run _step_uv_tools)"
expect "tools job: check mode" yes "$(has "$out" "↑ 2 update(s) available")"
expect "tools job: check details" yes "$(has "$out" "↑ black 24.2.0 → 24.3.0")"
expect "tools job: a range counted, shown" yes \
  "$(has "$out" "↑ cowsay 5.0 → 6.1 (required: >=5)")"
expect "tools job: a pin named" yes \
  "$(has "$out" "· ruff 0.6.0: 0.9.1 is out; pinned to ==0.6.0")"
expect "tools job: a direct reference named" yes \
  "$(has "$out" "· httpie 3.2.1: 3.2.4 is on its index; installed from git+https://github.com/httpie/cli")"
expect "tools job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "tools job: check changes nothing" "$(<"$TMP/uv-tools-before")" "$(<"$TMP/uv-tools")"

grep -vE 'black|cowsay' "$TMP/uv-tools-outdated" >"$TMP/uv-tools-outdated.new"
mv "$TMP/uv-tools-outdated.new" "$TMP/uv-tools-outdated"
out="$(job_run _step_uv_tools)"
expect "tools job: only a pin and a reference behind" yes "$(has "$out" "✓ up to date")"
expect "tools job: still named" yes "$(has "$out" "· ruff 0.6.0: 0.9.1 is out")"
expect "tools job: up to date counted" "counts:1 0 0 0" "${${(f)out}[-1]}"

# A pin with a wildcard or a second clause is a range.
print -l 'ruff v0.6.0 [required: ==0.6.*] [latest: 0.9.1]' '- ruff' >"$TMP/uv-tools-outdated"
out="$(job_run _step_uv_tools)"
expect "tools job: a wildcard pin counted" yes "$(has "$out" "↑ ruff 0.6.0 → 0.9.1 (required: ==0.6.*)")"

# A tool uv cannot read is left out of the listings, with a warning.
print -r -- 'warning: Tool `cowsay` environment not found (run `uv tool install cowsay --reinstall` to reinstall)' \
  >"$TMP/uv-tools-warn"
out="$(job_run _step_uv_tools)"
expect "tools job: an unreadable tool warned of" yes \
  "$(has "$out" "⚠ Tool \`cowsay\` environment not found")"
rm -f "$TMP/uv-tools-warn"

print 0.10.9 >"$TMP/uv-version"
out="$(job_run _step_uv_tools)"
expect "tools job: check needs a newer uv" yes \
  "$(has "$out" "✗ checking for tool updates needs uv 0.10.10 or later (this is 0.10.9)")"
_UUA_CHECK_ONLY=0

: >"$TMP/uv-tools"
out="$(job_run _step_uv_tools)"
expect "tools job: no tools" yes "$(has "$out" "– no tools installed")"
expect "tools job: absent not counted" "counts:0 0 0 0" "${${(f)out}[-1]}"

# Every tool unreadable: an empty list, but not "none installed".
print -r -- 'warning: Tool `cowsay` environment not found (run `uv tool install cowsay --reinstall` to reinstall)' \
  >"$TMP/uv-tools-warn"
out="$(job_run _step_uv_tools)"
expect "tools job: every tool unreadable" yes "$(has "$out" "✗ unable to read the installed tools")"
expect "tools job: uv's warning shown" yes "$(has "$out" "environment not found")"
expect "tools job: unreadable counted failed" "counts:0 0 0 1" "${${(f)out}[-1]}"
rm -f "$TMP/uv-tools-warn"

# The plan: the Python versions and the tools wait for uv, and uv for
# apt when apt owns it.
python_plan() {
  _UUA_PLAN=() _UUA_J_NAME=() _UUA_J_GROUP=() _UUA_J_DEPS=() _UUA_J_OWNER=()
  _UUA_FILTERED=1 _UUA_WANT_PYTHON=1
  _plan_build
}

receipt "$TMP/bin"
python_plan
expect "plan: the Python group's jobs" "uv python uv-tools" "$_UUA_PLAN"
expect "plan: uv on its own" "" "$_UUA_J_DEPS[uv]"
expect "plan: python after uv" uv "$_UUA_J_DEPS[python]"
expect "plan: uv tools after uv" uv "$_UUA_J_DEPS[uv-tools]"
expect "plan: the standalone uv" native "$_UUA_J_OWNER[uv]"

stub dpkg-query 'exit 0'
rehash
_UUA_OS=Linux python_plan
expect "plan: apt's uv after apt" apt "$_UUA_J_DEPS[uv]"

rm -f "$TMP/bin/dpkg-query" "$TMP/bin/uv"
rehash
expect "plan: without uv, nothing shown" "absent absent absent" \
  "$(PATH="$TMP/empty"; python_plan; print -r -- "$_UUA_J_OWNER[uv] $_UUA_J_OWNER[python] $_UUA_J_OWNER[uv-tools]")"
_UUA_FILTERED=0 _UUA_WANT_PYTHON=0

HOME="$uv_saved[1]"
[[ -n "$uv_saved[2]" ]] && export XDG_CONFIG_HOME="$uv_saved[2]"
[[ -n "$uv_saved[3]" ]] && export XDG_BIN_HOME="$uv_saved[3]"
unset uv_saved


# ── Oh My Zsh ───────────────────────────────────────────────

# Real git, on repositories under $TMP: a bare "remote" each, with a
# working clone that commits to it. No git configuration of the
# machine's reaches them.
omz_saved=("${ZSH-}" "${ZSH_CUSTOM-}")
unset ZSH_CUSTOM
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
G="$TMP/git"
mkdir -p "$G"

# remote <name>: a remote with one commit, and a working clone of it.
remote() {
  git init -q --bare -b master "$G/$1.git"
  git clone -q "$G/$1.git" "$G/$1.work" 2>/dev/null
  print one >"$G/$1.work/file"
  git -C "$G/$1.work" add file
  git -C "$G/$1.work" commit -qm one
  git -C "$G/$1.work" push -q origin master 2>/dev/null
}

# advance <name> [n]: n more commits on the remote.
advance() {
  local i

  for i in {1..${2:-1}}; do
    print "$i" >>"$G/$1.work/file"
    git -C "$G/$1.work" commit -qam "commit $i"
  done

  git -C "$G/$1.work" push -q origin master 2>/dev/null
}

head_of() {
  git -C "$1" rev-parse HEAD
}

# Oh My Zsh: its own checkout, with an upgrade script that pulls.
remote omz
cat >"$G/omz.work/oh-my-zsh.sh" <<'EOF'
# oh-my-zsh
EOF
mkdir -p "$G/omz.work/tools"
cat >"$G/omz.work/tools/upgrade.sh" <<EOF
cd "\$ZSH" || exit 1
[ -f "$TMP/omz-fail" ] && { echo 'There was an error updating. Try again later?'; exit 1; }
echo "Updating Oh My Zsh (\$*)"
git pull --quiet --rebase origin master
EOF
git -C "$G/omz.work" add oh-my-zsh.sh tools/upgrade.sh
git -C "$G/omz.work" commit -qm "oh my zsh"
git -C "$G/omz.work" push -q origin master 2>/dev/null

ZSH="$TMP/omz"
git clone -q "$G/omz.git" "$ZSH" 2>/dev/null
mkdir -p "$ZSH/custom/plugins/example" "$ZSH/custom/themes"

# The plugins: one behind its remote by two commits, one current, one
# pinned, one with local changes, one with a commit of its own, and a
# theme behind by one. "example" is no git checkout at all.
for p in behind current pinned dirty diverged theme; do
  remote "$p"
done

for p in behind current pinned dirty diverged; do
  git clone -q "$G/$p.git" "$ZSH/custom/plugins/$p" 2>/dev/null
done
git clone -q "$G/theme.git" "$ZSH/custom/themes/theme" 2>/dev/null

git -C "$ZSH/custom/plugins/pinned" checkout -q --detach
print local >>"$ZSH/custom/plugins/dirty/file"
print own >"$ZSH/custom/plugins/diverged/mine"
git -C "$ZSH/custom/plugins/diverged" add mine
git -C "$ZSH/custom/plugins/diverged" commit -qm mine

advance behind 2
advance theme
advance pinned
advance dirty
advance diverged

# git asks nobody for a password: a prompt is off, and ssh is in batch
# mode unless something else chose the ssh command.
expect "git quiet: no terminal prompt" "GIT_TERMINAL_PROMPT=0" \
  "$(_git_quiet "$ZSH" env | grep '^GIT_TERMINAL_PROMPT=')"
expect "git quiet: ssh in batch mode" "GIT_SSH_COMMAND=ssh -o BatchMode=yes" \
  "$(_git_quiet "$ZSH" env | grep '^GIT_SSH_COMMAND=')"
git -C "$ZSH/custom/plugins/current" config core.sshCommand "ssh -i key"
expect "git quiet: a chosen ssh command kept" "" \
  "$(_git_quiet "$ZSH/custom/plugins/current" env | grep '^GIT_SSH_COMMAND=')"
git -C "$ZSH/custom/plugins/current" config --unset core.sshCommand

# --check asks the remotes and fetches nothing.
before_behind="$(head_of "$ZSH/custom/plugins/behind")"
_UUA_CHECK_ONLY=1
out="$(job_run _step_omz_plugins)"
expect "plugins job: check mode" yes "$(has "$out" "↑ 2 update(s) available")"
expect "plugins job: check details" yes \
  "$(has "$out" "↑ behind ${before_behind[1,7]} → $(head_of "$G/behind.work" | cut -c1-7)")"
expect "plugins job: a theme too" yes "$(has "$out" "↑ theme (theme) ")"
expect "plugins job: pinned left alone" yes "$(has "$out" "· pinned: pinned at ")"
expect "plugins job: local changes left alone" yes "$(has "$out" "· dirty: has local changes; left alone")"
expect "plugins job: commits of its own left alone" yes \
  "$(has "$out" "· diverged: has commits of its own; left alone")"
expect "plugins job: current not named" no "$(has "$out" "current")"
expect "plugins job: not git, not named" no "$(has "$out" "example")"
expect "plugins job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "plugins job: check fetches nothing" "$before_behind" \
  "$(git -C "$ZSH/custom/plugins/behind" rev-parse '@{upstream}')"
_UUA_CHECK_ONLY=0

out="$(job_run _step_omz_plugins)"
expect "plugins job: upgraded" yes "$(has "$out" "↑ 2 plugin(s) upgraded")"
expect "plugins job: how far" yesyes "$(has "$out" "↑ behind ${before_behind[1,7]} → ")$(has "$out" "(2 commit(s))")"
expect "plugins job: at its remote" "$(head_of "$G/behind.work")" "$(head_of "$ZSH/custom/plugins/behind")"
expect "plugins job: the theme at its remote" "$(head_of "$G/theme.work")" "$(head_of "$ZSH/custom/themes/theme")"
expect "plugins job: the held ones untouched" "pinned dirty diverged" \
  "$( for p in pinned dirty diverged; do
        [[ "$(head_of "$ZSH/custom/plugins/$p")" != "$(head_of "$G/$p.work")" ]] && print -n "$p "
      done | sed 's/ $//' )"
expect "plugins job: local changes kept" yes "$(has "$(<"$ZSH/custom/plugins/dirty/file")" local)"
expect "plugins job: still named" yes "$(has "$out" "· diverged: has commits of its own; left alone")"
expect "plugins job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

out="$(job_run _step_omz_plugins)"
expect "plugins job: nothing to do" yes "$(has "$out" "✓ up to date")"
expect "plugins job: up to date counted" "counts:1 0 0 0" "${${(f)out}[-1]}"

# A remote that cannot be reached is a failure, named with git's words.
remote broken
git clone -q "$G/broken.git" "$ZSH/custom/plugins/broken" 2>/dev/null
git -C "$ZSH/custom/plugins/broken" remote set-url origin "$G/nowhere.git"

out="$(job_run _step_omz_plugins)"
expect "plugins job: fetch failure" yes "$(has "$out" "✗ unable to update 1 of 7")"
expect "plugins job: which one" yes "$(has "$out" "✗ broken")"
expect "plugins job: git's words" yes "$(has "$out" "nowhere.git")"
expect "plugins job: failure counted" "counts:0 0 0 1" "${${(f)out}[-1]}"

_UUA_CHECK_ONLY=1
out="$(job_run _step_omz_plugins)"
expect "plugins job: check failure" yes "$(has "$out" "✗ unable to check 1 of 7")"
_UUA_CHECK_ONLY=0
rm -rf "$ZSH/custom/plugins/broken"

# Oh My Zsh itself, through its upgrade script, minimal and quiet.
old_omz="$(head_of "$ZSH")"
advance omz

_UUA_CHECK_ONLY=1
out="$(job_run _step_omz)"
expect "omz job: check mode" yes \
  "$(has "$out" "↑ ${old_omz[1,7]} → $(head_of "$G/omz.work" | cut -c1-7) · update available")"
expect "omz job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "omz job: check changes nothing" "$old_omz" "$(head_of "$ZSH")"
_UUA_CHECK_ONLY=0

out="$(job_run _step_omz)"
expect "omz job: upgraded" yes \
  "$(has "$out" "↑ ${old_omz[1,7]} → $(head_of "$G/omz.work" | cut -c1-7) · upgraded")"
expect "omz job: how far" yes "$(has "$out" "· 1 commit(s)")"
expect "omz job: its script, minimal" yes "$(has "$(<"$_UUA_RUN_DIR/omz-upgrade.log")" "(-v minimal)")"
expect "omz job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"

out="$(job_run _step_omz)"
expect "omz job: up to date" yes "$(has "$out" "✓ $(head_of "$ZSH" | cut -c1-7) · up to date")"

_UUA_CHECK_ONLY=1
out="$(job_run _step_omz)"
expect "omz job: check up to date" yes "$(has "$out" "· up to date")"
_UUA_CHECK_ONLY=0

touch "$TMP/omz-fail"
advance omz
out="$(job_run _step_omz)"
expect "omz job: update failure" yes "$(has "$out" "✗ update failed")"
expect "omz job: its words" yes "$(has "$out" "There was an error updating")"
rm -f "$TMP/omz-fail"

# Not a git checkout, and not installed.
mkdir -p "$TMP/omz-copy"
print >"$TMP/omz-copy/oh-my-zsh.sh"
out="$(ZSH="$TMP/omz-copy"; job_run _step_omz)"
expect "omz job: a copy left alone" yes "$(has "$out" "✓ not a git checkout; left alone")"

out="$(ZSH="$TMP/no-omz"; job_run _step_omz)"
expect "omz job: not installed" yes "$(has "$out" "– oh-my-zsh not installed")"
expect "omz job: absent not counted" "counts:0 0 0 0" "${${(f)out}[-1]}"

out="$(ZSH="$TMP/omz-copy"; job_run _step_omz_plugins)"
expect "plugins job: none cloned" yes "$(has "$out" "– no plugins cloned with git")"

# The plan: two jobs side by side, both hidden without Oh My Zsh.
zsh_plan() {
  _UUA_PLAN=() _UUA_J_NAME=() _UUA_J_GROUP=() _UUA_J_DEPS=() _UUA_J_OWNER=()
  _UUA_FILTERED=1 _UUA_WANT_ZSH=1
  _plan_build
}

zsh_plan
expect "plan: the zsh group's jobs" "omz omz-plugins" "$_UUA_PLAN"
expect "plan: nothing waits" "" "$_UUA_J_DEPS[omz]$_UUA_J_DEPS[omz-plugins]"
expect "plan: shown with Oh My Zsh" "" "$_UUA_J_OWNER[omz]$_UUA_J_OWNER[omz-plugins]"
expect "plan: hidden without it" "absent absent" \
  "$(ZSH="$TMP/no-omz"; zsh_plan; print -r -- "$_UUA_J_OWNER[omz] $_UUA_J_OWNER[omz-plugins]")"
_UUA_FILTERED=0 _UUA_WANT_ZSH=0

unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL \
  GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL G
if [[ -n "$omz_saved[1]" ]]; then ZSH="$omz_saved[1]"; else unset ZSH; fi
[[ -n "$omz_saved[2]" ]] && ZSH_CUSTOM="$omz_saved[2]"
unset omz_saved


# ── Pruning ─────────────────────────────────────────────────

export CODEX_HOME="$TMP/codex"
releases="$CODEX_HOME/packages/standalone/releases"

for r in r1 r2 r3; do
  mkdir -p "$releases/$r/bin"
  touch "$releases/$r/codex-package.json"
done

mkdir -p "$releases/not-a-release"
ln -s "$releases/r3" "$CODEX_HOME/packages/standalone/current"

expect "codex: stale releases counted" 2 "$(_codex_prune count)"

# A process running from r1 keeps it.
cp "$(command -v sleep)" "$releases/r1/bin/sleep"
"$releases/r1/bin/sleep" 30 &
busy=$!
sleep 0.2

expect "codex: count skips the in-use release" 1 "$(_codex_prune count)"

expect "codex: releases in use kept" 1 "$(_codex_prune remove)"
expect "codex: what is left" "not-a-release r1 r3" "${(j: :)${(@f)$(ls "$releases")}}"

kill "$busy" 2>/dev/null
wait "$busy" 2>/dev/null

expect "codex: count once the process is gone" 1 "$(_codex_prune count)"

unset CODEX_HOME


# ── Prune-only steps ───────────────────────────────────────

# The Node prune step on its own: without a node job to leave the
# list, it works the stale releases out itself and its outcome counts.
prune_nvm="$TMP/prune-nvm"
rm -rf -- "$prune_nvm"
mkdir -p "$prune_nvm/alias" "$prune_nvm/versions/node"/{v18.0.0,v20.0.0,v22.0.0}
print -r -- v22.0.0 >"$prune_nvm/alias/default"

nvm() {
  case "$1" in
    version)
      if [[ "$2" == default ]]; then
        print -r -- "$(<"$NVM_DIR/alias/default")"
      else
        print v22.0.0
      fi ;;
    uninstall) rm -rf -- "$NVM_DIR/versions/node/v${2#v}" ;;
  esac
}

node_prune_run() {
  rm -f "$_UUA_RUN_DIR/node-stale"
  NVM_DIR="$prune_nvm" job_run _step_node_prune
}

_UUA_PRUNE=1 _UUA_PRUNE_ONLY=1
out="$(node_prune_run)"
expect "node prune-only: stale releases removed" yes \
  "$(has "$out" "↑ 2 old release(s) removed")"
expect "node prune-only: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"
expect "node prune-only: what is left" "v22.0.0" "$(ls "$prune_nvm/versions/node")"

# The default's release is kept even when it is not the LTS.
mkdir -p "$prune_nvm/versions/node"/{v18.0.0,v20.0.0}
print -r -- v20.0.0 >"$prune_nvm/alias/default"
out="$(node_prune_run)"
expect "node prune-only: the default's release kept" "v20.0.0 v22.0.0" \
  "${(j: :)${(@f)$(ls "$prune_nvm/versions/node")}}"
expect "node prune-only: one removed" yes "$(has "$out" "↑ 1 old release(s) removed")"

mkdir -p "$prune_nvm/versions/node/v18.0.0"
_UUA_CHECK_ONLY=1
out="$(node_prune_run)"
expect "node prune-only check: reported" yes \
  "$(has "$out" "↑ 1 old release(s): 18.0.0")"
expect "node prune-only check: counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "node prune-only check: nothing removed" "v18.0.0 v20.0.0 v22.0.0" \
  "${(j: :)${(@f)$(ls "$prune_nvm/versions/node")}}"
_UUA_CHECK_ONLY=0

unfunction nvm
unset NVM_DIR

# The APT prune step: unused packages go, nothing else.
if [[ "$host_os" == Linux ]]; then
stub sudo '[ "$1" = -n ] && shift; [ "$1" = true ] && exit 0; exec "$@"'
stub apt-get "case \" \$* \" in
  *' -s autoremove '*) echo 'Remv old-a'; echo 'Remv old-b' ;;
  *' autoremove '*) echo done >$TMP/apt-autoremoved ;;
esac"

out="$(job_run _step_apt_prune)"
expect "apt prune-only: removed" yes "$(has "$out" "↑ 2 unused package(s) removed")"
expect "apt prune-only: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"
expect "apt prune-only: autoremove ran" yes \
  "$( [[ -e "$TMP/apt-autoremoved" ]] && print yes || print no)"

_UUA_CHECK_ONLY=1
rm -f "$TMP/apt-autoremoved"
out="$(job_run _step_apt_prune)"
expect "apt prune-only check: reported" yes \
  "$(has "$out" "↑ 2 package(s) no longer needed")"
expect "apt prune-only check: counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "apt prune-only check: nothing removed" no \
  "$( [[ -e "$TMP/apt-autoremoved" ]] && print yes || print no)"
_UUA_CHECK_ONLY=0

rm -f "$TMP/bin/apt-get" "$TMP/bin/sudo"

# Installed packages whose version no enabled source has get no updates,
# so the APT job counts them on one line, with up to three examples:
# source packages, the ones with the most packages first, one per name
# stem. A held one is left out, and apt's marker, which it translates,
# is read in the C locale. --verbose lists every package.
stub apt '[ "$LC_ALL" = C ] && mark=installed,local || mark="已安装，本地"
echo "Listing..."
for p in python3.14 libpython3.14 libpython3.14-stdlib postgresql-18 libpq5 \
  postgresql-common docker-ce docker-ce-cli gh mvs; do
  echo "$p/now 1.0 amd64 [$mark]"
done
echo "linux-image-6.8.0-40-generic/now 6.8.0-40.40 amd64 [$mark]"
echo "bash/resolute,now 5.3-1 amd64 [installed]"
echo "zsh/resolute,now 5.9-8 amd64 [installed,upgradable to: 5.9-9]"'
stub apt-mark '[ "$1" = showhold ] && echo mvs:i386'
stub dpkg-query 'for p; do case $p in
  -*) ;;
  python3.14|libpython3.14*) echo "$p python3.14" ;;
  postgresql-18|libpq5) echo "$p postgresql-18" ;;
  docker-ce*) echo "$p docker-ce" ;;
  *) echo "$p $p" ;;
esac; done'
rehash

expect "stranded: one line, three examples" \
  "   ⚠ 9 package(s) get no updates: python3.14, docker-ce, postgresql-18, ..." \
  "$(_apt_stranded_report)"

out="$(_UUA_VERBOSE=1; _apt_stranded_report)"
expect "stranded: verbose lists every package" 9 \
  "$(print -r -- "$out" | grep -c '^   \[apt-local\] ')"
expect "stranded: verbose, with the version" yes "$(has "$out" "   [apt-local] libpq5 1.0")"
expect "stranded: verbose, not the held one" no "$(has "$out" "mvs")"
expect "stranded: verbose, not an old kernel" no "$(has "$out" "linux-image")"
expect "stranded: verbose, the line still there" yes "$(has "$out" "⚠ 9 package(s) get no updates")"

# Fewer than three, no ellipsis; without dpkg-query, the packages'
# own names.
stub apt 'echo "docker-ce/now 1.0 amd64 [installed,local]"
echo "gh/now 2.0 amd64 [installed,local]"'
expect "stranded: all of them named" \
  "   ⚠ 2 package(s) get no updates: docker-ce, gh" "$(_apt_stranded_report)"

stub dpkg-query 'exit 1'
stub apt 'for p in docker-ce docker-ce-cli libpq5; do echo "$p/now 1.0 amd64 [installed,local]"; done'
expect "stranded: package names without dpkg-query" \
  "   ⚠ 3 package(s) get no updates: docker-ce, libpq5, ..." "$(_apt_stranded_report)"

# In the job, after the upgrade and in check mode alike, under a row
# that still says what the upgrade did.
stub apt 'echo "docker-ce/now 1.0 amd64 [installed,local]"'
stub sudo '[ "$1" = -n ] && shift; [ "$1" = true ] && exit 0; exec "$@"'
stub apt-get 'exit 0'

out="$(job_run _step_apt)"
expect "stranded: after the upgrade" yes "$(has "$out" "⚠ 1 package(s) get no updates")"
expect "stranded: the row unchanged" yes "$(has "$out" "✓ up to date")"
expect "stranded: counted up to date" "counts:1 0 0 0" "${${(f)out}[-1]}"

out="$(_UUA_CHECK_ONLY=1; job_run _step_apt)"
expect "stranded: in check mode" yes "$(has "$out" "⚠ 1 package(s) get no updates")"

stub apt 'exit 0'
out="$(job_run _step_apt)"
expect "stranded: none, nothing said" no "$(has "$out" "get no updates")"

stub apt-mark 'exit 0'
rm -f "$TMP/bin/apt-get" "$TMP/bin/sudo" "$TMP/bin/dpkg-query"
rehash
fi

# The Codex prune job: old standalone releases go without an update.
export CODEX_HOME="$TMP/codex-prune"
releases="$CODEX_HOME/packages/standalone/releases"
rm -rf -- "$CODEX_HOME"
for r in cur old1 old2; do
  mkdir -p "$releases/$r"
  touch "$releases/$r/codex-package.json"
done
ln -s "$releases/cur" "$CODEX_HOME/packages/standalone/current"
stub codex 'echo "codex-cli 0.50.0"'

out="$(job_run _job_ai_prune codex)"
expect "codex prune job: removed" yes "$(has "$out" "↑ 2 old release(s) removed")"
expect "codex prune job: counted" "counts:0 1 0 0" "${${(f)out}[-1]}"
expect "codex prune job: current kept" "cur" "$(ls "$releases")"

mkdir -p "$releases/again"
touch "$releases/again/codex-package.json"
_UUA_CHECK_ONLY=1
out="$(job_run _job_ai_prune codex)"
expect "codex prune job: check reports" yes "$(has "$out" "↑ 1 old release(s)")"
expect "codex prune job: check counted" "counts:0 0 1 0" "${${(f)out}[-1]}"
expect "codex prune job: check keeps them" "again cur" \
  "${(j: :)${(@f)$(ls "$releases")}}"
_UUA_CHECK_ONLY=0

# A release that cannot be deleted is a failure, not "in use; kept".
mkdir -p "$releases/stuck"
touch "$releases/stuck/codex-package.json"
chmod 500 "$releases"
out="$(job_run _job_ai_prune codex)"
chmod 755 "$releases"
expect "codex prune job: rm failure reported" yes \
  "$(has "$out" "✗ unable to remove the old release(s)")"
expect "codex prune job: failure counted" "counts:0 0 0 1" "${${(f)out}[-1]}"
expect "codex prune job: the stuck release kept" "again cur stuck" \
  "${(j: :)${(@f)$(ls "$releases")}}"

# The plan under --prune-only: only removal jobs, only for the groups
# that have any.
prune_plan() {
  _UUA_PLAN=() _UUA_J_NAME=() _UUA_J_GROUP=() _UUA_J_DEPS=() _UUA_J_FUNC=() _UUA_J_OWNER=()
  _UUA_PRUNE_ONLY=1 _UUA_FILTERED=1
  _UUA_WANT_APT="$1" _UUA_WANT_NODE="$2" _UUA_WANT_RUST="$3" _UUA_WANT_AI="$4"
  _UUA_WANT_PYTHON="${5:-0}" _UUA_WANT_ZSH="${6:-0}"
  _plan_build
}

_UUA_OS=Linux prune_plan 1 0 0 0
expect "plan: prune-only apt" "_step_apt_prune" "$_UUA_J_FUNC[apt]"
expect "plan: prune-only apt alone" 1 "$#_UUA_PLAN"

prune_plan 0 1 0 0
expect "plan: prune-only node" "_step_node_prune" "$_UUA_J_FUNC[prune]"
expect "plan: prune-only node alone" 1 "$#_UUA_PLAN"

prune_plan 0 0 1 0
expect "plan: prune-only rust has nothing" 0 "$#_UUA_PLAN"

prune_plan 0 0 0 0 1
expect "plan: prune-only python has nothing" 0 "$#_UUA_PLAN"

prune_plan 0 0 0 0 0 1
expect "plan: prune-only zsh has nothing" 0 "$#_UUA_PLAN"

prune_plan 0 0 0 1
expect "plan: prune-only ai" "ai-codex _job_ai_prune codex" "$_UUA_PLAN[1] ${_UUA_J_FUNC[ai-codex]}"
expect "plan: prune-only ai just codex" 1 "$#_UUA_PLAN"

_UUA_PRUNE_ONLY=0 _UUA_FILTERED=0
_UUA_WANT_APT=0 _UUA_WANT_NODE=0 _UUA_WANT_RUST=0 _UUA_WANT_AI=0
_UUA_WANT_PYTHON=0 _UUA_WANT_ZSH=0 _UUA_PRUNE=0

rm -f "$TMP/bin/codex"
unset CODEX_HOME releases


# ── Processes ───────────────────────────────────────────────

(
  sh -c 'sleep 31.5 & sleep 31.5'
  :
) &
tree=$!
sleep 0.2

_kill_tree "$tree"
wait "$tree" 2>/dev/null
expect "kill tree: no grandchild survives" "" "$(pgrep -f 'sleep 31.5')"

started=$SECONDS
_run_task "slow" "$TMP/slow.log" 1 sleep 20
expect "task: time limit" 124 $?
expect "task: stopped promptly" 1 "$(( SECONDS - started < 5 ))"
expect "task: limit logged" "uua: stopped after 1s without finishing" "$(<"$TMP/slow.log.err")"

_run_task "quick" "$TMP/quick.log" 0 sh -c 'echo out; echo err >&2; exit 3'
expect "task: foreground status" 3 $?
expect "task: stdout apart from stderr" "out" "$(<"$TMP/quick.log")"

sleep 30 &
child=$!
expect "child: own child recognized" 0 "$(_is_my_child "$child"; print $?)"
kill "$child"
wait "$child" 2>/dev/null
expect "child: reaped pid refused" 1 "$(_is_my_child "$child"; print $?)"
expect "child: unrelated process refused" 1 "$(_is_my_child 1; print $?)"


# ── --verbose ───────────────────────────────────────────────

_UUA_VERBOSE=1

out="$(_run_task "loud" "$TMP/loud.log" 5 sh -c 'echo out; echo err >&2; printf last')"
expect "verbose: stdout shown" yes "$(has "$out" "   [loud] out")"
expect "verbose: stderr shown" yes "$(has "$out" "   [loud] err")"
expect "verbose: unterminated last line shown" yes "$(has "$out" "   [loud] last")"
expect "verbose: stdout log" $'out\nlast' "$(<"$TMP/loud.log")"
expect "verbose: stderr log" err "$(<"$TMP/loud.log.err")"
expect "verbose: no follower left behind" "" "$_UUA_FOLLOW"

out="$(_run_task "loud fg" "$TMP/loud-fg.log" 0 sh -c 'echo fg-out; exit 4'; print "rc=$?")"
expect "verbose: foreground output shown" yes "$(has "$out" "   [loud-fg] fg-out")"
expect "verbose: foreground status kept" yes "$(has "$out" "rc=4")"

out="$(_run_task "loud slow" "$TMP/loud-slow.log" 1 sh -c 'echo before; sleep 20'; print "rc=$?")"
expect "verbose: time limit still applies" yes "$(has "$out" "rc=124")"
expect "verbose: output before the limit shown" yes "$(has "$out" "   [loud-slow] before")"

_UUA_VERBOSE=0

out="$(_run_task "quiet" "$TMP/quiet.log" 5 sh -c 'echo hidden')"
expect "quiet: output only in the log" "" "$out"


# ── Progress ────────────────────────────────────────────────

pbar() {
  _pbar "$1" 10 ""
  print -r -- "$REPLY"
}

expect "bar: not started"            "----------" "$(pbar 0)"
expect "bar: half done"              "=====-----" "$(pbar 0.5)"
expect "bar: done"                   "==========" "$(pbar 1)"
expect "bar: unfinished never full"  "=========-" "$(pbar 0.999)"
expect "bar: started shows"          "=---------" "$(pbar 0.01)"

# In color: one line, its done part in the given color over a faint
# track.
expect "bar: in color" $'\e[32m━━━\e[90m━\e[0m' \
  "$(C_RESET=$'\e[0m'; _UUA_GC[track]=$'\e[90m'; _pbar 0.75 4 $'\e[32m'; print -r -- "$REPLY")"

_UUA_JOB_DIR="$TMP/watch"
mkdir -p "$_UUA_JOB_DIR"

# How far a job has got, from what its log shows.
watch() {
  print -r -- "$2" >"$_UUA_JOB_DIR/$1.act"
  _UUA_J_TAILAT[$1]=0
  _job_watch "$1"
  printf '%.2f' "$_UUA_J_PROG[$1]"
}

print -l "Unpacking a" "Setting up a" "Unpacking b" "Setting up b" >"$TMP/apt.log"
expect "progress: lines counted" 0.65 \
  "$(watch apt "installing"$'\t'"$TMP/apt.log"$'\t0.35\t0.95\t10\tSetting up\t4')"

print -r -- "######################## 40.0%" >"$TMP/dl.log"
expect "progress: a printed percentage" 0.42 \
  "$(watch dl "downloading"$'\t'"$TMP/dl.log"$'\t0.1\t0.9\t8\t\t0')"

watch up "one"$'\t\t0.5\t0.6\t100\t\t0' >/dev/null
expect "progress: never shrinks" 0.50 "$(watch up "two"$'\t\t0\t0.1\t100\t\t0')"

watch slow "waiting"$'\t\t0.2\t0.5\t0.2\t\t0' >/dev/null
sleep 0.6
_job_watch slow
expect "progress: eased in over time" 1 "$(( _UUA_J_PROG[slow] > 0.45 && _UUA_J_PROG[slow] <= 0.5 ))"

# A torn read (the new line, then the tail of a longer old one) once
# put part of a path into arithmetic and ended the run.
watch torn "one"$'\t\t0.5\t0.6\t100\t\t0' >/dev/null
print -r -- "two"$'\t\t0\t0.3\t1\t\t0\nuua/run-20261002/claude.log\t0.3\t0.88\t8\t\t0' \
  >"$_UUA_JOB_DIR/torn.act"
expect "progress: a torn line passed over" one \
  "$(_job_watch torn 2>&1; print -r -- "${_UUA_J_ACT[torn]%%$'\t'*}")"

(
  _UUA_JOB=act _UUA_PHASE=(0.1 0.2 3 "" 0)
  _activity "doing" "$TMP/act.log"
)
expect "activity: the whole line" "doing"$'\t'"$TMP/act.log"$'\t0.1\t0.2\t3\t\t0' \
  "$(<"$_UUA_JOB_DIR/act.act")"
expect "activity: no temporary file left" no "$([[ -e "$_UUA_JOB_DIR/act.act.tmp" ]] && print yes || print no)"

for t in 0.04:0.0s 12.34:12.3s 65.2:1m05s 3725:1h02m; do
  _fmt_secs "${t%%:*}"
  expect "time: ${t%%:*}" "${t#*:}" "$REPLY"
done


# ── Jobs ────────────────────────────────────────────────────

_UUA_JOB_DIR="$TMP/jobs"

reset_plan() {
  _UUA_PLAN=()
  _UUA_J_NAME=() _UUA_J_GROUP=() _UUA_J_DEPS=() _UUA_J_FUNC=() _UUA_J_LIMIT=()
  _UUA_J_OWNER=() _UUA_J_STATE=() _UUA_J_PID=() _UUA_J_START=() _UUA_J_END=()
  _UUA_J_ROW=() _UUA_J_ACT=() _UUA_J_TAIL=() _UUA_J_TAILAT=()
  _UUA_UPTODATE=0 _UUA_UPDATED=0 _UUA_AVAILABLE=0 _UUA_FAILED_STEPS=0
  rm -rf -- "$_UUA_JOB_DIR"
  mkdir -p "$_UUA_JOB_DIR"
}

_job_slow_a() {
  _activity "working"
  sleep 1
  TEST_VAR=from-a
  _job_export TEST_VAR
  _row ok "a done"
  _mark_uptodate
}

_job_slow_b() {
  sleep 1
  _row updated "b done"
  _sub note "a detail"
  _mark_updated
}

_job_after_a() {
  _row ok "saw $TEST_VAR"
  _mark_uptodate
}

reset_plan
_plan_add a one a "" _job_slow_a
_plan_add b one b "" _job_slow_b
_plan_add c two c a _job_after_a
_plan_add d two d "c not-planned" _job_after_a

_plan_run >"$TMP/plan.out"
out="$(<"$TMP/plan.out")"

expect "jobs: independent ones run side by side" 1 "$(( _UUA_T_END - _UUA_T0 < 1.8 ))"
expect "jobs: a dependent waits" 1 "$(( _UUA_J_START[c] >= _UUA_J_END[a] ))"
expect "jobs: variables handed on" "ok|saw from-a" "$_UUA_J_ROW[c]"
expect "jobs: unplanned dependency ignored" "ok|saw from-a" "$_UUA_J_ROW[d]"
expect "jobs: outcomes counted" "3 1 0" "$_UUA_UPTODATE $_UUA_UPDATED $_UUA_FAILED_STEPS"
expect "jobs: printed when done" yes "$(has "$out" "↑ b            b done")"
expect "jobs: sub-lines printed" yes "$(has "$out" "· a detail")"

_job_stuck() {
  _run_task "stuck" "$TMP/stuck.log" 0 sh -c 'echo "last words"; sleep 20'
}

_job_dies() {
  exit 3
}

reset_plan
_plan_add stuck one stuck "" _job_stuck 1
_plan_add dies one dies "" _job_dies

started=$SECONDS
_plan_run >/dev/null

expect "jobs: time limit" "failed|stopped after 1s without finishing" "$_UUA_J_ROW[stuck]"
expect "jobs: stopped promptly" 1 "$(( SECONDS - started < 5 ))"
expect "jobs: the log tail kept" yes "$(has "$(<"$_UUA_JOB_DIR/stuck.sub")" "tail|last words")"
expect "jobs: a job that died" "failed|ended without a result" "$_UUA_J_ROW[dies]"
expect "jobs: both counted as failures" 2 "$_UUA_FAILED_STEPS"
expect "jobs: nothing left running" "" "$(pgrep -f 'last words')"

# A text too long for its column is cut and ends in "..."; a column
# too narrow for that gets the dots that fit.
fit() {
  _fit "$1" "$2"
  print -r -- "$REPLY"
}

expect "fit: padded to its column"  "abc  "   "$(fit abc 5)"
expect "fit: cut ends in ..."       "ab..."   "$(fit abcdef 5)"
expect "fit: narrower than ..."     ".."      "$(fit abcdef 2)"
expect "fit: no column at all"      ""        "$(fit abcdef 0)"

# Every board line fits the terminal, whatever its width.
reset_plan
_plan_add a one "a job" "" _job_slow_b
_plan_add r two "running" "" _job_slow_b
_plan_add w two "a waiting job with a long name" "r" _job_slow_b
_plan_add s two "never ran" "r" _job_slow_b
(( _UUA_T0 = EPOCHREALTIME - 10, _UUA_T_END = EPOCHREALTIME ))
_UUA_J_STATE[a]=done _UUA_J_ROW[a]="updated|$(printf 'x%.0s' {1..200})"
(( _UUA_J_START[a] = _UUA_T0, _UUA_J_END[a] = _UUA_T0 + 4 ))
_UUA_J_STATE[r]=run
(( _UUA_J_START[r] = _UUA_T0 + 2 ))
print -r -- "note|a sub-line" >"$_UUA_JOB_DIR/a.sub"
print -r -- "installing"$'\t'"$TMP/progress.log" >"$_UUA_JOB_DIR/r.act"
print -r -- $'Get:1 first\rGet:2 \e[1msecond\e[0m\r' >"$TMP/progress.log"

# The board's lines without their escape sequences (colors, and the
# column numbers each column starts at).
plain() {
  setopt localoptions extendedglob
  print -r -- "${(F)${@//$'\e'\[[0-9;?]#[A-Za-z]/}}"
}

for cols in 120 100 80 60 40 26; do
  _UUA_COLS=$cols
  _board_lines 0
  widest=0

  for line in "${(@f)$(plain "${reply[@]}")}"; do
    (( ${#line} > widest )) && widest=${#line}
  done

  expect "board: fits $cols columns" 1 "$(( widest < cols ))"
done

_UUA_COLS=100
_board_lines 0
expect "board: a waiting row" yes "$(has "$(plain $reply)" "◌  a waiting... waiting for running")"
expect "board: the latest log line" yes "$(has "$(plain $reply)" "installing  Get:2 second")"
expect "board: columns placed" yes "$(has "$reply[3]" $'\e[12G')"

# A log line in Chinese is cut by its width on screen, not its length.
print -r -- "正在设置软件包正在设置软件包正在设置软件包正在设置软件包正在设置软件包" >"$TMP/progress.log"
_UUA_J_TAILAT[r]=0
_UUA_COLS=80
_board_lines 0
line="$(plain "$reply[4]")"
expect "board: wide characters fit" 1 "$(( ${(m)#line} < 80 ))"

_UUA_J_STATE[r]=done _UUA_J_ROW[r]="ok|fine" _UUA_J_END[r]=$_UUA_T_END
_UUA_J_STATE[w]=done _UUA_J_ROW[w]="absent|not installed"
_UUA_J_START[w]=$_UUA_T_END _UUA_J_END[w]=$_UUA_T_END
_UUA_J_STATE[s]=done _UUA_J_ROW[s]="stopped|not started"
_UUA_J_START[s]=$_UUA_T_END _UUA_J_END[s]=$_UUA_T_END
_UUA_COLS=100
_board_lines 1
expect "board: the header" yes "$(has "$reply[1]" " ✓ UUA  ==")"
expect "board: sub-lines in the last frame" yes "$(has "$(plain $reply)" "· a sub-line")"
expect "board: a full bar when done" yes "$(has "$(plain $reply)" "...  ===================  ")"
expect "board: the run's bar" yes "$(has "$(plain $reply[1])" " ✓ UUA  ===")"
expect "board: absent rows are hidden" no "$(has "$(plain $reply)" "not installed")"
expect "board: a never-started row stays" yes "$(has "$(plain $reply)" "not started")"

# The AI CLI jobs, with the updater's output streamed under --verbose.
print 1.0.0 >"$TMP/fake-version"
touch "$TMP/fake-bump"
rm -f "$_UUA_RUN_DIR"/fake*(N)
reset_plan

out="$(
  _UUA_TOOLS=('fake|Fake|faketool|_fake_latest|self|faketool update|||')
  _UUA_FILTERED=1 _UUA_WANT_AI=1 _UUA_VERBOSE=1
  _UUA_STREAM="$TMP/stream.log"
  : >"$_UUA_STREAM"
  _plan_build
  _plan_run
)"
expect "verbose: job output labelled" yes "$(has "$out" "   [fake] fake updater says hi")"
expect "verbose: job still reported" yes "$(has "$out" "Fake         1.0.0 → 2.0.0 · upgraded")"

# The APT job asks for a reboot only when its own upgrade wrote the
# flag, not for one an earlier upgrade left behind.
if [[ "$host_os" == Linux ]]; then
stub sudo '[ "$1" = -n ] && shift; [ "$1" = true ] && exit 0; exec "$@"'
stub apt-get "case \" \$* \" in
  *' -s upgrade '*) [ -e $TMP/apt-pending ] && echo 'Inst libfake (1.1)' ;;
  *' upgrade '*)
    rm -f $TMP/apt-pending
    [ -e $TMP/apt-wants-reboot ] && echo '*** System restart required ***' >$TMP/reboot-required ;;
esac
exit 0"

apt_reboot() {
  _UUA_REBOOT_FLAG="$TMP/reboot-required"
  _UUA_REBOOT=0
  reset_plan
  _plan_add apt system apt "" _step_apt 0
  _plan_run >/dev/null
  print -r -- "$_UUA_REBOOT $_UUA_J_ROW[apt]"
}

old_flag() {
  touch -d '2 days ago' "$TMP/reboot-required"
}

rm -f "$TMP/reboot-required" "$TMP/apt-wants-reboot"
touch "$TMP/apt-pending"
expect "reboot: none asked for" "0 updated|1 package(s) upgraded" "$(apt_reboot)"

old_flag
touch "$TMP/apt-pending"
expect "reboot: an earlier upgrade's flag" "0 updated|1 package(s) upgraded" "$(apt_reboot)"
expect "reboot: nothing to upgrade" "0 ok|up to date" "$(apt_reboot)"
expect "reboot: not in check mode" "0 ok|up to date · metadata not refreshed" \
  "$(_UUA_CHECK_ONLY=1; apt_reboot)"

touch "$TMP/apt-pending" "$TMP/apt-wants-reboot"
expect "reboot: asked for by this upgrade" "1 updated|1 package(s) upgraded" "$(apt_reboot)"

touch "$TMP/apt-pending"
expect "reboot: in the summary" yes "$(has "$(apt_reboot >/dev/null; _summary)" "A reboot is required")"
expect "reboot: not in the next run's" no "$(has "$(apt_reboot >/dev/null; _summary)" "A reboot is required")"
rm -f "$TMP/bin/apt-get" "$TMP/bin/sudo"
fi


# ── Run lock ────────────────────────────────────────────────

_acquire_run_lock
expect "lock: acquired" 0 $?

_UUA_HAVE_RUN_LOCK=0
_acquire_run_lock
expect "lock: held by a live run" "1 $$" "$? $REPLY"

true &
dead=$!
wait "$dead"
print -r -- "$dead" >"$_UUA_RUN_LOCK/pid"

_acquire_run_lock
expect "lock: reclaimed from a dead run" 0 $?

_release_run_lock
expect "lock: released" no "$([[ -e "$_UUA_RUN_LOCK" ]] && print yes || print no)"


# ── Command line ────────────────────────────────────────────

expect "cli: version" "UUA 0.2.0" "$(zsh "$ROOT/uua" --version)"
expect "cli: --verbose accepted" "UUA 0.2.0" "$(zsh "$ROOT/uua" --verbose --version)"

zsh "$ROOT/uua" --bogus 2>/dev/null
expect "cli: unknown option" 2 $?

zsh "$ROOT/uua" --prune --prune-only 2>/dev/null
expect "cli: --prune with --prune-only refused" 2 $?

out="$(zsh "$ROOT/uua" --prune-only --rust 2>/dev/null)"
expect "cli: prune-only rust exits clean" 0 $?
expect "cli: prune-only rust says so" yes \
  "$(has "$out" "Nothing to prune for the selected groups")"

out="$(zsh "$ROOT/uua" --prune-only --python 2>/dev/null)"
expect "cli: prune-only python exits clean" 0 $?
expect "cli: prune-only python says why" yes \
  "$(has "$out" "Node.js and Codex have old releases to remove")"

out="$(zsh "$ROOT/uua" --prune-only --zsh 2>/dev/null)"
expect "cli: prune-only zsh exits clean" 0 $?
expect "cli: prune-only zsh says so" yes \
  "$(has "$out" "Nothing to prune for the selected groups")"

stub claude 'echo "1.0.0 (Claude Code)"'
stub curl 'printf 2.0.0'

# No nvm here: an AI-only run switches to nvm's default Node, which
# would pull the real tools and npm back onto PATH.
out="$(PATH="$TMP/bin:/usr/bin:/bin" NVM_DIR="$TMP/no-nvm" zsh "$ROOT/uua" --check --ai 2>/dev/null)"
expect "cli: --check exits 100 when updates exist" 100 $?
expect "cli: --check reports the update" yes \
  "$(has "$out" "Claude Code  1.0.0 → 2.0.0 · update available")"
expect "cli: absent tools are hidden" no "$(has "$out" "not installed")"
expect "cli: absent tools are not named" no "$(has "$out" "Codex")"
expect "cli: absent tools are not counted" yes "$(has "$out" "Summary  1 item(s)")"

# The same run on a terminal: the live board, its last frame kept.
if command -v script >/dev/null 2>&1; then
  terminal=(script -qec "stty cols 100 rows 30; zsh '$ROOT/uua' --check --ai" /dev/null)
  if [[ "$OSTYPE" == darwin* ]]; then
    terminal=(script -q /dev/null /bin/sh -c "stty cols 100 rows 30; zsh '$ROOT/uua' --check --ai")
  fi
  out="$(
    TERM=xterm PATH="$TMP/bin:/usr/bin:/bin" NVM_DIR="$TMP/no-nvm" \
      "$terminal[@]" 2>/dev/null
  )"
  expect "live: exit status kept" 100 $?
  expect "live: cursor hidden, then shown" yes \
    "$([[ "$out" == *$'\e[?25l'*$'\e[?25h'* ]] && print yes || print no)"
  expect "live: no autowrap while redrawing" yes \
    "$([[ "$out" == *$'\e[?7l'*$'\e[?7h'* ]] && print yes || print no)"
  expect "live: the last frame" yes "$(has "$(plain "$out")" "1.0.0 → 2.0.0 · update available")"
  expect "live: the progress bars" yes "$(has "$out" "=====")"
  expect "live: the summary" yes "$(has "$out" "Summary  1 item(s)")"
fi


# ── Terminal width ──────────────────────────────────────────

# A terminal that draws "━" two columns wide says so when asked where
# the cursor went: zpty plays the terminal, answering the query.
if zmodload zsh/zpty 2>/dev/null; then
  probe() {
    local out

    zpty probe "zsh -c 'source ${(q)ROOT}/uua; stty -echo -icanon; _ambiguous_wide && print WIDE || print NARROW'"
    zpty -r probe out '*'$'\e''\[6n'
    zpty -w -n probe $'\e[1;'"$1"R
    zpty -r probe out '*(WIDE|NARROW)*'
    zpty -d probe

    [[ "$out" == *WIDE* ]] && print wide || print narrow
  }

  expect "probe: a terminal drawing it wide" wide "$(probe 3)"
  expect "probe: a terminal drawing it narrow" narrow "$(probe 2)"

  # A key pressed instead of an answer: no hang, narrow after the wait.
  stray() {
    local out

    zpty probe "zsh -c 'source ${(q)ROOT}/uua; stty -echo -icanon; _ambiguous_wide && print WIDE || print NARROW'"
    zpty -r probe out '*'$'\e''\[6n'
    zpty -w -n probe x
    zpty -r probe out '*(WIDE|NARROW)*'
    zpty -d probe

    [[ "$out" == *WIDE* ]] && print wide || print narrow
  }

  started=$EPOCHREALTIME
  expect "probe: a stray key does not hang it" narrow "$(stray)"
  expect "probe: gives up in time" 1 "$(( EPOCHREALTIME - started < 3 ))"

  # A whole board on such a terminal, in color: its bars are drawn with
  # "-", which is narrow everywhere.
  wide_board() {
    local out all=""

    zpty board "stty cols 100 rows 30; env -u NO_COLOR TERM=xterm-256color PATH=${(q)TMP}/bin:/usr/bin:/bin NVM_DIR=${(q)TMP}/no-nvm zsh ${(q)ROOT}/uua --check --ai"
    zpty -r board out '*'$'\e''\[6n'
    all+="$out"
    zpty -w -n board $'\e[1;3R'

    while zpty -r board out; do
      all+="$out"
      [[ "$out" == *"Summary"* ]] && break
    done

    zpty -d board
    print -r -- "$all"
  }

  out="$(wide_board)"
  expect "wide: bars drawn with -" yes "$(has "$out" "---")"
  expect "wide: no ━ bars" no "$(has "$out" "━━")"
fi


# ── A whole Linux run (the Darwin runs are in macos.zsh) ────

if [[ "$host_os" != Linux ]]; then
  print -r -- "$passed passed, $failed failed"
  exit $(( failed != 0 ))
fi

# Against the fake system of tests/fakesys.zsh: every tool behind, Node
# 22 installed with 24 out.
fake_build() {
  rm -rf -- "$1"
  zsh "$ROOT/tests/fakesys.zsh" "$1"
  fake_env=($(zsh "$ROOT/tests/fakesys.zsh" "$1" env) LANG=C.UTF-8 NO_COLOR=1)
}

fake_run() {
  fake_build "$1"
  shift
  env -i $fake_env "$@"
}

F="$TMP/fake"
out="$(fake_run "$F" FAKE_SPEED=0.1 zsh "$ROOT/uua" --prune)"
expect "run: succeeds" 0 $?
expect "run: the header, without the version" "UUA · 19 jobs" "${${(f)out}[1]}"

mods="$F/home/.nvm/versions/node/v24.1.0/lib/node_modules"
expect "run: every tool upgraded" "0 1.2.0 2.1.0 1.6.0 1.0.0 10.2.0 5.1.0" \
  "$(<"$F/db/apt-pending") $(<"$F/db/bun") $(<"$F/db/claude") $(<"$F/db/agy") $(<"$mods/@earendil-works/pi-coding-agent/version") $(<"$mods/npm/version") $(<"$mods/typescript/version")"
expect "run: rustup and both toolchains upgraded" "1.29.0 1.99.0 1.104.0-nightly" \
  "$(<"$F/db/rustup") $(<"$F/db/rust-stable") $(<"$F/db/rust-nightly")"
expect "run: uv upgraded" 0.13.10 "$(<"$F/db/uv")"
expect "run: both Python versions upgraded, the old ones kept" \
  "cpython-3.12.11 cpython-3.12.12 cpython-3.13.11 cpython-3.13.9" \
  "${(j: :)${(@o)${(@f)$(sed 's/-linux.*//' "$F/db/uv-pythons")}}}"
expect "run: the series not installed left out" no "$(has "$(<"$F/db/uv-pythons")" 3.14)"
expect "run: both uv tools upgraded" $'ruff 0.14.6\npre-commit 4.5.0' "$(<"$F/db/uv-tools")"
expect "run: Oh My Zsh and both plugins at their remotes" "omz zsh-autosuggestions zsh-syntax-highlighting" \
  "$( print -n omz
      [[ "$(git -C "$F/home/.oh-my-zsh" rev-parse HEAD)" == "$(git -C "$F/git/omz.git" rev-parse master)" ]] || print -n " (omz behind)"
      for p in zsh-autosuggestions zsh-syntax-highlighting; do
        [[ "$(git -C "$F/home/.oh-my-zsh/custom/plugins/$p" rev-parse HEAD)" == "$(git -C "$F/git/$p.git" rev-parse master)" ]] &&
          print -n " $p"
      done )"
expect "run: the plugins reported" yes "$(has "$out" "2 plugin(s) upgraded")"
expect "run: bun globals and bun's CLI" yes \
  "$(grep -q 4.1.0 "$F/home/.bun/install/global/node_modules/typescript-language-server/package.json" &&
     grep -q 1.1.0 "$F/home/.bun/install/global/node_modules/@opencode/cli/package.json" && print yes)"
expect "run: the old Node pruned" v24.1.0 "$(ls "$F/home/.nvm/versions/node")"
expect "run: the default follows lts/*" 'lts/*' "$(<"$F/home/.nvm/alias/default")"

# Jobs print as they finish, so the order shows who waited for whom.
order=(${(f)"$(print -r -- "$out" | sed -n 's/^[✓↑✗] \([A-Za-z -]*[a-z]\)  .*/\1/p')"})
before() {
  (( ${order[(i)$1]} < ${order[(i)$2]} )) && print yes || print "no: ${(j:, :)order}"
}

expect "run: npm after node"      yes "$(before node npm)"
expect "run: npm -g after npm"    yes "$(before npm "npm -g")"
expect "run: Pi after npm"        yes "$(before npm Pi)"
expect "run: OpenCode after bun"  yes "$(before bun OpenCode)"
expect "run: bun -g after node"   yes "$(before node "bun -g")"
expect "run: rust after rustup"   yes "$(before rustup rust)"
expect "run: python after uv"     yes "$(before uv python)"
expect "run: uv tools after uv"   yes "$(before uv "uv tools")"
expect "run: prune last"          prune "$order[-1]"
expect "run: jobs overlapped" yes \
  "$([[ "$out" =~ '([0-9.]+)× in parallel' ]] && (( match[1] > 1.5 )) && print yes)"

# --prune-only against the fake system, seeded with an old Node
# release and stale Codex releases: they and the unused APT packages
# go, and nothing is updated. The seeding goes in after fake_build:
# fake_run would rebuild the system and wipe it out again.
prune_fixture() {
  fake_build "$F"
  cp -a "$F/home/.nvm/versions/node/v22.0.0" "$F/home/.nvm/versions/node/v18.0.0"
  codexrel="$F/home/.codex/packages/standalone/releases"
  mkdir -p "$codexrel"/{cur,old1,old2}
  touch "$codexrel"/{cur,old1,old2}/codex-package.json
  ln -s "$codexrel/cur" "$F/home/.codex/packages/standalone/current"
}

prune_fixture
out="$(env -i $fake_env FAKE_SPEED=0.1 zsh "$ROOT/uua" --prune-only)"
expect "prune-only: succeeds" 0 $?
expect "prune-only: three jobs" "UUA · 3 jobs" "${${(f)out}[1]}"
expect "prune-only: the old Node release removed" "v22.0.0" \
  "$(ls "$F/home/.nvm/versions/node")"
expect "prune-only: the stale Codex releases removed" "cur" "$(ls "$codexrel")"
expect "prune-only: the unused APT packages removed" 0 "$(<"$F/db/apt-unused")"
expect "prune-only: nothing updated" "12 2.0.0 1.28.0 0.13.9" \
  "$(<"$F/db/apt-pending") $(<"$F/db/claude") $(<"$F/db/rustup") $(<"$F/db/uv")"

# --check --prune-only: reports the removals, removes nothing.
prune_fixture
out="$(env -i $fake_env FAKE_SPEED=0.1 zsh "$ROOT/uua" --check --prune-only)"
expect "prune-only check: exits 100" 100 $?
expect "prune-only check: the Node release reported" yes \
  "$(has "$out" "1 old release(s): 18.0.0")"
expect "prune-only check: the Codex releases reported" yes \
  "$(has "$out" "2 old release(s)")"
expect "prune-only check: the packages reported" yes \
  "$(has "$out" "2 package(s) no longer needed")"
expect "prune-only check: nothing removed" "v18.0.0 v22.0.0" \
  "${(j: :)${(@f)$(ls "$F/home/.nvm/versions/node")}}"
expect "prune-only check: apt untouched" 2 "$(<"$F/db/apt-unused")"

# The Rust group against a fresh fake system, checked: everything is
# reported and nothing installed.
out="$(fake_run "$F" FAKE_SPEED=0.1 zsh "$ROOT/uua" --check --rust)"
expect "check: rust exits 100 when updates exist" 100 $?
expect "check: rustup reported" yes "$(has "$out" "1.28.0 → 1.29.0 · update available")"
expect "check: toolchains reported" yes "$(has "$out" "2 update(s) available")"
expect "check: nothing installed" "1.28.0 1.98.0" "$(<"$F/db/rustup") $(<"$F/db/rust-stable")"

# The same for the Python group.
out="$(fake_run "$F" FAKE_SPEED=0.1 zsh "$ROOT/uua" --check --python)"
expect "check: python exits 100 when updates exist" 100 $?
expect "check: uv reported" yes "$(has "$out" "0.13.9 → 0.13.10 · update available")"
expect "check: Python versions reported" yes \
  "$(has "$out" "cpython-3.13.9-linux-x86_64-gnu → 3.13.11")"
expect "check: uv tools reported" yes "$(has "$out" "ruff 0.14.0 → 0.14.6")"
expect "check: python nothing installed" "0.13.9 2 ruff 0.14.0" \
  "$(<"$F/db/uv") $(grep -c . "$F/db/uv-pythons") $(head -n 1 "$F/db/uv-tools")"

# And for the zsh group: the remotes are asked, nothing is fetched.
out="$(fake_run "$F" FAKE_SPEED=0.1 zsh "$ROOT/uua" --check --zsh)"
expect "check: zsh exits 100 when updates exist" 100 $?
expect "check: Oh My Zsh reported" yes "$(has "$out" "· update available")"
expect "check: the plugins reported" yes "$(has "$out" "2 update(s) available")"
plugin="$F/home/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
expect "check: the plugin still behind" 4 \
  "$(git -C "$F/git/zsh-autosuggestions.git" rev-list --count "$(git -C "$plugin" rev-parse HEAD)..master")"
expect "check: nothing fetched" "$(git -C "$plugin" rev-parse HEAD)" \
  "$(git -C "$plugin" rev-parse '@{upstream}')"
unset plugin

# Stopped halfway: model APT's protected dpkg phase by ignoring INT.
# It must finish the command it is running and start nothing more.
fake_build "$F"
sed -i "2i trap '' INT" "$F/bin/apt-get"
env -i $fake_env FAKE_SPEED=0.5 zsh "$ROOT/uua" >"$TMP/stopped.out" &
main=$!

# Once APT's metadata refresh is under way.
for i in {1..100}; do
  logs=("$F"/state/uua/run-*/apt-update.log(NL+0))
  (( $#logs )) && break
  sleep 0.05
done

kill -TERM "$main"
wait "$main"
expect "stop: exit status" 143 $?
out="$(<"$TMP/stopped.out")"
expect "stop: jobs interrupted" yes "$(has "$out" "✗ Claude Code  interrupted")"
expect "stop: the update not finished" 2.0.0 "$(<"$F/db/claude")"
expect "stop: APT started nothing more" yes "$(has "$out" "· not started: installing 12 update(s)")"
expect "stop: nothing left running" "" "$(pgrep -f "$F/")"

# A real terminal Ctrl-C must cancel a pending APT download. A POSIX
# shell, like sudo/apt, preserves an inherited ignored SIGINT; the INT
# trap below only works if uua resets that disposition before exec.
if zmodload zsh/zpty 2>/dev/null; then
  fake_build "$F"
  cat >"$F/bin/apt-get" <<'EOF'
#!/bin/sh
case " $* " in
  *" update "*)
    trap 'echo interrupted >"$HOME/apt-interrupted"; exit 130' INT
    echo "$$" >"$HOME/apt-pid"
    echo 'Downloading packages'
    while [ ! -e "$HOME/release" ]; do sleep 0.05; done
    ;;
  *) echo started >"$HOME/apt-next" ;;
esac
EOF

  # The outer shell catches INT so it can report uua's exit status.
  zpty -b interrupt "trap - EXIT; trap ':' INT; stty cols 100 rows 30; env -i ${(j: :)${(@q)fake_env}} TERM=xterm zsh ${(q)ROOT}/uua --apt; print EXIT:\$?"
  all="" sent=0 completed=0
  started=$EPOCHREALTIME

  while (( EPOCHREALTIME - started < 8 )); do
    if zpty -r interrupt out; then
      all+="$out"
      [[ "$all" == *EXIT:* ]] && { completed=1; break }
    fi
    if (( ! sent )) && [[ -s "$F/home/apt-pid" ]]; then
      zpty -w -n interrupt $'\x03'
      sent=1
    fi
    sleep 0.02
  done

  expect "Ctrl-C: reached the download" 1 "$sent"
  expect "Ctrl-C: exits without finishing the download" 1 "$completed"
  expect "Ctrl-C: exit status" yes "$(has "$all" 'EXIT:130')"
  expect "Ctrl-C: APT received INT" yes "$([[ -e "$F/home/apt-interrupted" ]] && print yes || print no)"
  expect "Ctrl-C: APT started nothing more" no "$([[ -e "$F/home/apt-next" ]] && print yes || print no)"
  expect "Ctrl-C: terminal restored" yes "$(has "$all" $'\e[?25h\e[?7h')"

  # Release the fixture even on failure so the test cannot leave a
  # blocked download behind, then drain the terminal before closing it.
  : >"$F/home/release"
  started=$EPOCHREALTIME
  while (( ! completed && EPOCHREALTIME - started < 5 )); do
    if zpty -r interrupt out; then
      [[ "$out" == *EXIT:* ]] && completed=1
    fi
    sleep 0.02
  done
  zpty -d interrupt
  expect "Ctrl-C: nothing left running" "" "$(pgrep -f "$F/")"
fi

# --verbose on a terminal: the commands' output scrolls above the board.
if command -v script >/dev/null 2>&1; then
  out="$(fake_run "$F" FAKE_SPEED=0.1 TERM=xterm \
    script -qec "stty cols 90 rows 30; zsh '$ROOT/uua' --verbose" /dev/null 2>/dev/null)"
  expect "live verbose: succeeds" 0 $?
  expect "live verbose: output streamed" yes "$(has "$out" "[apt-update] Get:1 http")"
  expect "live verbose: the last frame" yes "$(has "$out" "12 package(s) upgraded")"
fi


print -r -- "$passed passed, $failed failed"
(( failed == 0 ))
