#!/usr/bin/env zsh

# Tests for uua. They source the script (which then runs nothing) and
# drive its functions against stub commands, so no network, sudo or real
# package manager is touched. Run with `make test`.

ROOT="${0:A:h:h}"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

export XDG_STATE_HOME="$TMP/state"
export NO_COLOR=1
mkdir -p "$XDG_STATE_HOME/uua" "$TMP/bin"

source "$ROOT/uua"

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
  *) exit 22 ;;
esac'

_UUA_LIB_DIR="$TMP/agy-lib"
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

stub uname 'echo riscv64'
expect "agy manifest: unsupported arch" "" "$(_agy_latest)"

stub uname 'echo x86_64'
stub curl 'exit 22'
expect "agy manifest: unreachable" "" "$(_agy_latest)"

_UUA_LIB_DIR=/lib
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
  _plan_build
}

prune_plan 1 0 0 0
expect "plan: prune-only apt" "_step_apt_prune" "$_UUA_J_FUNC[apt]"
expect "plan: prune-only apt alone" 1 "$#_UUA_PLAN"

prune_plan 0 1 0 0
expect "plan: prune-only node" "_step_node_prune" "$_UUA_J_FUNC[prune]"
expect "plan: prune-only node alone" 1 "$#_UUA_PLAN"

prune_plan 0 0 1 0
expect "plan: prune-only rust has nothing" 0 "$#_UUA_PLAN"

prune_plan 0 0 0 1
expect "plan: prune-only ai" "ai-codex _job_ai_prune codex" "$_UUA_PLAN[1] ${_UUA_J_FUNC[ai-codex]}"
expect "plan: prune-only ai just codex" 1 "$#_UUA_PLAN"

_UUA_PRUNE_ONLY=0 _UUA_FILTERED=0
_UUA_WANT_APT=0 _UUA_WANT_NODE=0 _UUA_WANT_RUST=0 _UUA_WANT_AI=0
_UUA_PRUNE=0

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

expect "cli: version" "UUA 0.1.8" "$(zsh "$ROOT/uua" --version)"
expect "cli: --verbose accepted" "UUA 0.1.8" "$(zsh "$ROOT/uua" --verbose --version)"

zsh "$ROOT/uua" --bogus 2>/dev/null
expect "cli: unknown option" 2 $?

zsh "$ROOT/uua" --prune --prune-only 2>/dev/null
expect "cli: --prune with --prune-only refused" 2 $?

out="$(zsh "$ROOT/uua" --prune-only --rust 2>/dev/null)"
expect "cli: prune-only rust exits clean" 0 $?
expect "cli: prune-only rust says so" yes \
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
  out="$(
    PATH="$TMP/bin:/usr/bin:/bin" NVM_DIR="$TMP/no-nvm" \
      script -qec "stty cols 100 rows 30; zsh '$ROOT/uua' --check --ai" /dev/null 2>/dev/null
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


# ── A whole run ─────────────────────────────────────────────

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
expect "run: the header, without the version" "UUA · 14 jobs" "${${(f)out}[1]}"

mods="$F/home/.nvm/versions/node/v24.1.0/lib/node_modules"
expect "run: every tool upgraded" "0 1.2.0 2.1.0 1.6.0 1.0.0 10.2.0 5.1.0" \
  "$(<"$F/db/apt-pending") $(<"$F/db/bun") $(<"$F/db/claude") $(<"$F/db/agy") $(<"$mods/@earendil-works/pi-coding-agent/version") $(<"$mods/npm/version") $(<"$mods/typescript/version")"
expect "run: rustup and both toolchains upgraded" "1.29.0 1.99.0 1.104.0-nightly" \
  "$(<"$F/db/rustup") $(<"$F/db/rust-stable") $(<"$F/db/rust-nightly")"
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
expect "prune-only: nothing updated" "12 2.0.0 1.28.0" \
  "$(<"$F/db/apt-pending") $(<"$F/db/claude") $(<"$F/db/rustup")"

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
