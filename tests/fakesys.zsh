#!/usr/bin/env zsh

# Builds a fake system for uua under directory $1: stub apt-get, apt,
# apt-mark, sudo, curl and dpkg-query, an nvm with Node 22 installed and
# 24 out, npm, Bun, the five AI CLIs, rustup with two toolchains, uv with
# two Python versions and two tools, and Oh My Zsh with two plugins (git
# clones of local remotes), each with an update waiting and a pause where
# the real one would download. `make demo` runs uua against it, and the
# tests drive it; nothing outside $1 is touched.
# FAKE_SPEED scales the pauses (1 is demo speed). Run uua with the
# environment `fakesys.zsh $1 env` prints.

F="${1:?usage: fakesys.zsh <dir> [env]}"

if [[ "${2:-}" == env ]]; then
  F="${F:A}"
  print -r -- "HOME=$F/home"
  print -r -- "NVM_DIR=$F/home/.nvm"
  print -r -- "XDG_STATE_HOME=$F/state"
  print -r -- "PATH=$F/bin:$F/home/.local/bin:$F/home/.bun/bin:/usr/bin:/bin:/usr/sbin"
  exit 0
fi

REAL_NODE="$(command -v node)" || { print -u2 "fakesys: node is needed"; exit 1 }

mkdir -p "$F"
F="${F:A}"

NODES="$F/home/.nvm/versions/node"
MODS="$NODES/v22.0.0/lib/node_modules"
BUNG="$F/home/.bun/install/global"

mkdir -p "$F"/{bin,db,latest,state} "$F/home/.local/bin" "$F/home/.nvm/alias" \
  "$NODES/v22.0.0/bin" "$F/home/.bun/bin" "$BUNG/node_modules"


put() {
  mkdir -p "${1:h}"
  print -r -- "$2" >"$1"
}


# Writes executable $1 from stdin, with @F@ and @NODE@ filled in.
script_to() {
  mkdir -p "${1:h}"
  sed -e "s#@F@#$F#g" -e "s#@NODE@#$REAL_NODE#g" >"$1"
  chmod +x "$1"
}


# The registry's releases, and what is installed.
put "$F/latest/npm" 10.2.0
put "$F/latest/typescript" 5.1.0
put "$F/latest/typescript-language-server" 4.1.0
put "$F/latest/bun" 1.2.0
put "$F/latest/@anthropic-ai/claude-code" 2.1.0
put "$F/latest/codex" 0.50.0
put "$F/latest/agy" 1.6.0
put "$F/latest/@opencode/cli" 1.1.0
put "$F/latest/@earendil-works/pi-coding-agent" 1.0.0
put "$F/latest/rustup" 1.29.0
put "$F/latest/rust-stable" 1.99.0
put "$F/latest/rust-nightly" 1.104.0-nightly
put "$F/latest/uv" 0.13.10
put "$F/latest/uv-pythons" $'cpython-3.14.2-linux-x86_64-gnu\ncpython-3.13.11-linux-x86_64-gnu\ncpython-3.12.12-linux-x86_64-gnu'
put "$F/latest/uv-tools" $'ruff 0.14.6\npre-commit 4.5.0'

put "$F/db/apt-pending" 12
put "$F/db/apt-unused" 2
put "$F/db/bun" 1.1.0
put "$F/db/claude" 2.0.0
put "$F/db/codex" 0.50.0
put "$F/db/agy" 1.5.0
put "$F/db/rustup" 1.28.0
put "$F/db/rust-stable" 1.98.0
put "$F/db/rust-nightly" 1.103.0-nightly
put "$F/db/uv" 0.13.9
put "$F/db/uv-pythons" $'cpython-3.13.9-linux-x86_64-gnu\ncpython-3.12.11-linux-x86_64-gnu'
put "$F/db/uv-tools" $'ruff 0.14.0\npre-commit 4.3.0'

put "$MODS/npm/version" 10.0.0
put "$MODS/typescript/version" 5.0.0
put "$MODS/@earendil-works/pi-coding-agent/version" 0.9.0
put "$F/home/.nvm/alias/default" v22.0.0

put "$BUNG/package.json" '{"dependencies": {"typescript-language-server": "^4.0.0", "@opencode/cli": "^1.0.0"}}'
put "$BUNG/node_modules/typescript-language-server/package.json" '{"version": "4.0.0"}'
put "$BUNG/node_modules/@opencode/cli/package.json" '{"version": "1.0.0"}'


script_to "$F/lib.sh" <<'EOF'
nap() {
  sleep "$(awk -v s="$1" -v k="${FAKE_SPEED:-1}" 'BEGIN { print s * k }')"
}
EOF


script_to "$F/bin/sudo" <<'EOF'
#!/bin/sh
case "$1" in
  -v) exit 0 ;;
  -n) shift; [ "$1" = true ] && exit 0 ;;
esac
exec "$@"
EOF


script_to "$F/bin/dpkg-query" <<'EOF'
#!/bin/sh
exit 1
EOF


script_to "$F/bin/uname" <<'EOF'
#!/bin/sh
case "$1" in
  -s) if [ -n "$FAKE_OS" ]; then echo "$FAKE_OS"; else /usr/bin/uname -s; fi ;;
  *) echo "${FAKE_ARCH:-x86_64}" ;;
esac
EOF


script_to "$F/bin/ldd" <<'EOF'
#!/bin/sh
echo "ldd (GNU libc) 2.39"
EOF


script_to "$F/bin/apt-get" <<'EOF'
#!/bin/sh
. @F@/lib.sh
pending=$(cat @F@/db/apt-pending)
unused=$(cat @F@/db/apt-unused)

case " $* " in
  *" -s upgrade "*)
    i=0; while [ $i -lt $pending ]; do echo "Inst libfake$i (1.$i)"; i=$((i + 1)); done ;;
  *" -s autoremove "*)
    i=0; while [ $i -lt $unused ]; do echo "Remv oldfake$i"; i=$((i + 1)); done ;;
  *" update "*)
    for i in 1 2 3 4 5 6; do
      echo "Get:$i http://archive.ubuntu.com/ubuntu noble-updates/main amd64 Packages [$((i * 317)) kB]"
      nap 0.35
    done
    echo "Reading package lists..." ;;
  *" upgrade "*)
    i=0
    while [ $i -lt $pending ]; do
      echo "Unpacking libfake$i (1.$i) over (1.0) ..."; nap 0.12
      echo "Setting up libfake$i (1.$i) ..."; nap 0.12
      i=$((i + 1))
    done
    echo 0 >@F@/db/apt-pending ;;
  *" autoremove "*)
    i=0; while [ $i -lt $unused ]; do echo "Removing oldfake$i ..."; nap 0.3; i=$((i + 1)); done
    echo 0 >@F@/db/apt-unused ;;
esac
EOF


# Every installed package is in an enabled source and none is held.
script_to "$F/bin/apt" <<'EOF'
#!/bin/sh
case " $* " in
  *" list "*) echo "Listing..." ;;
esac
EOF


script_to "$F/bin/apt-mark" <<'EOF'
#!/bin/sh
exit 0
EOF


script_to "$F/bin/curl" <<'EOF'
#!/bin/sh
. @F@/lib.sh
for a; do case "$a" in http*) url=$a ;; esac; done

case "$url" in
  */index.tab)
    nap 0.4
    printf 'version\tdate\tfiles\tnpm\tv8\tuv\tzlib\topenssl\tmodules\tlts\tsecurity\n'
    printf 'v25.0.0\t2026-09-01\t-\t11.0.0\t-\t-\t-\t-\t-\t-\tfalse\n'
    printf 'v24.1.0\t2026-08-01\t-\t10.1.0\t-\t-\t-\t-\t-\tKrypton\tfalse\n'
    printf 'v22.0.0\t2026-01-01\t-\t10.0.0\t-\t-\t-\t-\t-\tJod\tfalse\n' ;;
  */oven-sh/bun/releases/latest)
    nap 0.5
    printf 'https://github.com/oven-sh/bun/releases/tag/bun-v%s' "$(cat @F@/latest/bun)" ;;
  */codex/channels/latest)
    nap 0.6
    printf '{"tag_name": "rust-v%s"}\n' "$(cat @F@/latest/codex)" ;;
  */manifests/linux_*.json|*/manifests/darwin_*.json)
    nap 0.5
    printf '{"version": "%s"}\n' "$(cat @F@/latest/agy)" ;;
  */claude-code-releases/latest)
    nap 0.6
    cat @F@/latest/@anthropic-ai/claude-code ;;
  */rustup/release-stable.toml)
    nap 0.4
    printf "schema-version = '1'\nversion = '%s'\n" "$(cat @F@/latest/rustup)" ;;
  */versions/main/v1/uv.ndjson)
    nap 0.4
    printf '{"version":"%s","date":"2026-11-24T21:15:44Z","artifacts":[]}\n' "$(cat @F@/latest/uv)" ;;
  *)
    exit 22 ;;
esac
EOF


# Enough of nvm for uua, over the releases under $NVM_DIR/versions/node.
script_to "$F/home/.nvm/nvm.sh" <<'EOF'
_fake_resolve() {
  case "$1" in
    'lts/*') ls "$NVM_DIR/versions/node" | sort -t v -k2,2n | tail -n 1 ;;
    default) _fake_resolve "$(cat "$NVM_DIR/alias/default" 2>/dev/null)" ;;
    '') echo N/A ;;
    *)
      _fake_d=$(ls "$NVM_DIR/versions/node" | grep "^v${1#v}" | sort -t v -k2,2n | tail -n 1)
      echo "${_fake_d:-N/A}" ;;
  esac
}

nvm() {
  _fake_cmd="$1"
  shift

  case "$_fake_cmd" in
    current)
      _fake_v=$(printf '%s' "$PATH" | tr ':' '\n' |
        sed -n "s#^$NVM_DIR/versions/node/\(v[^/]*\)/bin\$#\1#p" | head -n 1)
      echo "${_fake_v:-none}" ;;
    version)
      _fake_resolve "$1" ;;
    version-remote)
      echo v24.1.0 ;;
    install)
      . @F@/lib.sh
      echo "Downloading and installing node v24.1.0..." >&2
      for p in 12 37 64 88 100; do echo "######################## $p.0%" >&2; nap 0.3; done
      cp -a "$NVM_DIR/versions/node/v22.0.0" "$NVM_DIR/versions/node/v24.1.0"
      echo "Now using node v24.1.0" ;;
    use)
      _fake_v=$(_fake_resolve "$1")
      [ -d "$NVM_DIR/versions/node/$_fake_v" ] ||
        { echo "N/A: version $1 is not installed" >&2; return 3; }
      PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v "^$NVM_DIR/versions/node/" | tr '\n' ':')
      PATH="$NVM_DIR/versions/node/$_fake_v/bin:${PATH%:}"
      NVM_BIN="$NVM_DIR/versions/node/$_fake_v/bin"
      export PATH NVM_BIN
      echo "Now using node $_fake_v" ;;
    alias)
      echo "$2" >"$NVM_DIR/alias/default" ;;
    uninstall)
      rm -rf "$NVM_DIR/versions/node/v${1#v}"
      echo "Uninstalled node v${1#v}" ;;
  esac
}
EOF


script_to "$NODES/v22.0.0/bin/node" <<'EOF'
#!/bin/sh
case "$1" in
  --version) v=$(cd "$(dirname "$0")/.." && pwd); echo "${v##*/}" ;;
  *) exec @NODE@ "$@" ;;
esac
EOF


# Knows its Node release from where it lives.
script_to "$NODES/v22.0.0/bin/npm" <<'EOF'
#!/bin/sh
. @F@/lib.sh
bin=$(cd "$(dirname "$0")" && pwd)
mods="${bin%/bin}/lib/node_modules"

case "$1" in
  --version) cat "$mods/npm/version" ;;
  root) echo "$mods" ;;
  view) nap 0.3; cat "@F@/latest/$2" 2>/dev/null ;;
  ls)
    printf '{"dependencies":{'
    sep=""
    for f in "$mods"/*/version "$mods"/@*/*/version; do
      [ -f "$f" ] || continue
      name=${f#$mods/}
      name=${name%/version}
      printf '%s"%s":{"version":"%s","resolved":"https://registry.npmjs.org/%s"}' \
        "$sep" "$name" "$(cat "$f")" "$name"
      sep=","
    done
    printf '}}\n' ;;
  install)
    shift
    for spec; do
      case "$spec" in -*) continue ;; esac
      name=${spec%@latest}
      echo "npm http fetch GET 200 https://registry.npmjs.org/$name" >&2
      nap 0.6
      mkdir -p "$mods/$name"
      cat "@F@/latest/$name" >"$mods/$name/version"
    done
    echo "changed $# packages in 1s" ;;
esac
EOF


script_to "$MODS/@earendil-works/pi-coding-agent/cli.sh" <<'EOF'
#!/bin/sh
. @F@/lib.sh
dir=$(cd "$(dirname "$0")/$(dirname "$(readlink "$0")")" && pwd)

case "$1 $2" in
  "--version ") cat "$dir/version" ;;
  "update --self")
    echo "Updating pi..."; nap 0.8
    cat @F@/latest/@earendil-works/pi-coding-agent >"$dir/version"
    echo "Updated" ;;
  "update --extensions")
    echo "Updating pi-web-search"; nap 0.5; echo "Updated" ;;
esac
EOF

ln -s ../lib/node_modules/@earendil-works/pi-coding-agent/cli.sh "$NODES/v22.0.0/bin/pi"


script_to "$F/home/.local/bin/claude" <<'EOF'
#!/bin/sh
. @F@/lib.sh
case "$1" in
  --version) echo "$(cat @F@/db/claude) (Claude Code)" ;;
  update)
    echo "Current version: $(cat @F@/db/claude)"
    echo "Checking for updates..."; nap 0.6
    for p in 25 50 75 100; do echo "Downloading native build... $p%"; nap 0.4; done
    cat @F@/latest/@anthropic-ai/claude-code >@F@/db/claude
    echo "Successfully updated" ;;
esac
EOF


script_to "$F/home/.local/bin/codex" <<'EOF'
#!/bin/sh
. @F@/lib.sh
case "$1" in
  --version) echo "codex-cli $(cat @F@/db/codex)" ;;
  update) nap 1; cat @F@/latest/codex >@F@/db/codex ;;
esac
EOF


script_to "$F/home/.local/bin/agy" <<'EOF'
#!/bin/sh
. @F@/lib.sh
case "$1" in
  --version) cat @F@/db/agy ;;
  update)
    echo "Checking for updates... (current version $(cat @F@/db/agy))"
    nap 0.4
    echo "Found new version $(cat @F@/latest/agy)."
    echo "Downloading update..."; nap 0.6
    echo "Extracting files..."; nap 0.3
    echo "Installing update..."; nap 0.2
    cat @F@/latest/agy >@F@/db/agy
    echo "Update successful! Please restart agy." ;;
esac
EOF


script_to "$F/home/.bun/bin/bun" <<'EOF'
#!/bin/sh
. @F@/lib.sh
g=@F@/home/.bun/install/global

case "$1" in
  --version) cat @F@/db/bun ;;
  upgrade)
    echo "Bun v$(cat @F@/latest/bun) is out! You're on v$(cat @F@/db/bun)"
    for p in 20 40 60 80 100; do echo "[$p%] Downloading bun-linux-x64.zip"; nap 0.3; done
    cat @F@/latest/bun >@F@/db/bun
    echo "Upgraded." ;;
  update)
    shift
    for a; do
      case "$a" in -*) continue ;; esac
      echo "installed $a@$(cat "@F@/latest/$a")"; nap 0.4
      printf '{"version": "%s"}\n' "$(cat "@F@/latest/$a")" >"$g/node_modules/$a/package.json"
    done ;;
esac
EOF


script_to "$BUNG/node_modules/@opencode/cli/bin/opencode" <<'EOF'
#!/bin/sh
. @F@/lib.sh
dir=$(cd "$(dirname "$0")/$(dirname "$(readlink "$0")")/.." && pwd)

case "$1" in
  --version) sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$dir/package.json" ;;
  upgrade)
    echo "Upgrading opencode..."; nap 1
    printf '{"version": "%s"}\n' "$(cat @F@/latest/@opencode/cli)" >"$dir/package.json"
    echo "Upgrade complete" ;;
esac
EOF


# rustup, where its installer puts it and off the fake PATH, so uua has
# to find it there. Two toolchains, each a release behind.
script_to "$F/home/.cargo/bin/rustup" <<'EOF'
#!/bin/sh
. @F@/lib.sh

case "$1 $2" in
  "--version ")
    echo "rustup $(cat @F@/db/rustup) (e6f2f6dcd 2026-01-01)" ;;
  "self update")
    echo "info: checking for self-updates"
    nap 0.4
    for p in 25 50 75 100; do echo "######################## $p.0%"; nap 0.15; done
    cat @F@/latest/rustup >@F@/db/rustup
    echo "info: self update finished" ;;
  "toolchain list")
    echo "stable-x86_64-unknown-linux-gnu (active, default)"
    echo "nightly-x86_64-unknown-linux-gnu" ;;
  "check ")
    code=0
    for t in stable nightly; do
      cur=$(cat @F@/db/rust-$t)
      new=$(cat @F@/latest/rust-$t)
      if [ "$cur" = "$new" ]; then
        echo "$t-x86_64-unknown-linux-gnu - up to date: $cur (hash 2026-02-01)"
      else
        echo "$t-x86_64-unknown-linux-gnu - update available: $cur (hash 2026-01-01) -> $new (hash 2026-02-01)"
        code=100
      fi
    done
    cur=$(cat @F@/db/rustup)
    new=$(cat @F@/latest/rustup)
    [ "$cur" = "$new" ] || { echo "rustup - update available : $cur -> $new"; code=100; }
    exit $code ;;
  "update --no-self-update")
    for t in stable nightly; do
      echo "info: syncing channel updates for '$t-x86_64-unknown-linux-gnu'" >&2
      cur=$(cat @F@/db/rust-$t)
      new=$(cat @F@/latest/rust-$t)
      for p in 25 50 75 100; do echo "  $p.0%"; nap 0.15; done
      pad=""
      [ "$t" = stable ] && pad=" "
      echo "  $pad$t-x86_64-unknown-linux-gnu updated - $new (hash 2026-02-01) (from $cur (hash 2026-01-01))"
      cat @F@/latest/rust-$t >@F@/db/rust-$t
    done
    echo "info: cleaning up downloads & temporaries" >&2 ;;
esac
EOF

ln -s ../install/global/node_modules/@opencode/cli/bin/opencode "$F/home/.bun/bin/opencode"


# uv from its standalone installer, as its receipt says, with two Python
# versions a patch release behind (a third series it knows of is not
# installed) and two tools behind their index.
put "$F/home/.config/uv/uv-receipt.json" \
  "{\"binaries\":[\"uv\",\"uvx\"],\"install_layout\":\"flat\",\"install_prefix\":\"$F/home/.local/bin\",\"modify_path\":true,\"source\":{\"app_name\":\"uv\",\"name\":\"uv\",\"owner\":\"astral-sh\",\"release_type\":\"github\"},\"version\":\"0.13.9\"}"

script_to "$F/home/.local/bin/uv" <<'EOF'
#!/bin/sh
. @F@/lib.sh
py=@F@/home/.local/share/uv/python

# A build's series: its key without the patch release.
series() {
  sed -E 's/^(cpython-[0-9]+\.[0-9]+)\.[0-9]+/\1/'
}

case "$*" in
  --version)
    echo "uv $(cat @F@/db/uv) (2b5d65e61 2026-11-20)" ;;
  "self update")
    echo "info: Checking for updates..." >&2
    nap 0.4
    for p in 25 50 75 100; do echo "downloading uv $(cat @F@/latest/uv) $p%" >&2; nap 0.15; done
    echo "success: Upgraded uv from v$(cat @F@/db/uv) to v$(cat @F@/latest/uv)!" >&2
    cat @F@/latest/uv >@F@/db/uv ;;
  "python list --managed-python")
    for k in $(cat @F@/latest/uv-pythons); do
      grep -qx "$k" @F@/db/uv-pythons || printf '%-50s<download available>\n' "$k"
    done
    for k in $(cat @F@/db/uv-pythons); do
      printf '%-50s%s\n' "$k" "$py/$k/bin/python3"
    done ;;
  "python upgrade")
    have=$(series <@F@/db/uv-pythons)
    for k in $(cat @F@/latest/uv-pythons); do
      grep -qx "$k" @F@/db/uv-pythons && continue
      echo "$have" | grep -qx "$(echo "$k" | series)" || continue
      echo "Downloading $k (download) (32.7MiB)" >&2
      for p in 25 50 75 100; do echo "  $p%" >&2; nap 0.15; done
      echo "$k" >>@F@/db/uv-pythons
    done ;;
  "tool list")
    while read -r name v; do echo "$name v$v"; echo "- $name"; done <@F@/db/uv-tools ;;
  "tool list --outdated --show-version-specifiers")
    nap 0.5
    while read -r name v; do
      new=$(sed -n "s/^$name //p" @F@/latest/uv-tools)
      [ "$new" = "$v" ] || { echo "$name v$v [latest: $new]"; echo "- $name"; }
    done <@F@/db/uv-tools ;;
  "tool upgrade --all")
    while read -r name v; do
      new=$(sed -n "s/^$name //p" @F@/latest/uv-tools)
      [ "$new" = "$v" ] && continue
      echo "Resolved 1 package in 0.4s" >&2
      nap 0.5
      echo "Updated $name v$v -> v$new" >&2
    done <@F@/db/uv-tools
    cp @F@/latest/uv-tools @F@/db/uv-tools ;;
esac
EOF


# Oh My Zsh and two plugins, each a git clone of a remote under $F/git
# that has moved on since: Oh My Zsh by a commit, the plugins by a few.
# The commits carry fixed dates and authors, and no git configuration
# of the machine's reaches them, so every build gets the same hashes.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fake GIT_AUTHOR_EMAIL=fake@example.com
export GIT_COMMITTER_NAME=fake GIT_COMMITTER_EMAIL=fake@example.com
integer fake_day=0

# fake_commit <name> <message>: a commit of everything in the working
# clone of remote <name>, a day after the one before.
fake_commit() {
  (( fake_day++ ))
  git -C "$F/git/$1.work" add -A
  GIT_AUTHOR_DATE="2026-11-$(printf %02d $fake_day)T12:00:00Z" \
    GIT_COMMITTER_DATE="2026-11-$(printf %02d $fake_day)T12:00:00Z" \
    git -C "$F/git/$1.work" commit -qm "$2"
}

# fake_remote <name>: a remote with a first commit, and its working clone.
fake_remote() {
  git init -q --bare -b master "$F/git/$1.git"
  git init -q -b master "$F/git/$1.work"
  git -C "$F/git/$1.work" remote add origin "$F/git/$1.git"
  print -r -- "$1" >"$F/git/$1.work/README"
  fake_commit "$1" "first"
}

fake_push() {
  git -C "$F/git/$1.work" push -q origin master 2>/dev/null
}

# fake_advance <name> <n>: n more commits on the remote.
fake_advance() {
  local i

  for i in {1..$2}; do
    print -r -- "change $i" >>"$F/git/$1.work/README"
    fake_commit "$1" "change $i"
  done

  fake_push "$1"
}

mkdir -p "$F/git"

fake_remote omz
print -r -- '# oh-my-zsh' >"$F/git/omz.work/oh-my-zsh.sh"

script_to "$F/git/omz.work/tools/upgrade.sh" <<'EOF'
#!/usr/bin/env zsh
. @F@/lib.sh
cd "$ZSH" || exit 1
echo "Updating Oh My Zsh"
nap 0.6
git pull --quiet --rebase origin master || exit 1
echo "Hooray! Oh My Zsh has been updated!"
EOF

fake_commit omz "oh my zsh"
fake_push omz
git clone -q "$F/git/omz.git" "$F/home/.oh-my-zsh" 2>/dev/null
fake_advance omz 1

mkdir -p "$F/home/.oh-my-zsh/custom/plugins"

for p in zsh-autosuggestions zsh-syntax-highlighting; do
  fake_remote "$p"
  fake_push "$p"
  git clone -q "$F/git/$p.git" "$F/home/.oh-my-zsh/custom/plugins/$p" 2>/dev/null
done

fake_advance zsh-autosuggestions 4
fake_advance zsh-syntax-highlighting 2
