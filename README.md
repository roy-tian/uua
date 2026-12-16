# UUA — Universal Update All

English | [简体中文](README_zh.md)

Update APT or Homebrew packages, Node.js, npm, Bun, global npm/bun packages, Rust toolchains, uv with its Python versions and tools, Oh My Zsh with its plugins, and AI coding CLIs in one parallel run on Linux or macOS.

![UUA live terminal demo](assets/demo.svg)

## What It Updates

- **System packages** include APT packages on Debian/Ubuntu and Homebrew formulae on macOS. Casks require `--cask`.
- **Node.js & Bun**: Latest Node.js LTS via `nvm` (respecting pinned `default` aliases), `npm`, `bun`, and global registry packages (`npm -g`, `bun -g`)
- **Rust**: `rustup` and tracked toolchains (`stable`, `beta`, `nightly`, etc.; pinned versions and `cargo install` binaries are left untouched)
- **Python**: `uv` (self-update for the standalone install; a uv from pip, pipx, or another package manager is left to it), the CPython versions uv installed (`uv python upgrade`, to the latest patch release), and tools installed with `uv tool` (`uv tool upgrade --all`, within each tool's version requirement)
- **Zsh**: Oh My Zsh (through its own upgrade script) and the plugins and themes cloned with git into its custom directory, each fast-forwarded to its remote branch (a clone that is pinned, or has changes or commits of its own, is left alone)
- **AI Coding CLIs**: Claude Code (`claude`), Codex (`codex`), Antigravity (`agy`), OpenCode (`opencode`), and Pi (`pi` + extensions)

Tools that are not installed on your machine are silently skipped. Independent steps run in parallel on a live terminal progress board (or print one summary line per job when piped or logged). `sudo` is requested once up front, and only when the APT group runs (outside `--check`).

## Requirements

- **Linux** with `zsh` 5.0+, `curl`, `flock` (`util-linux`), and `timeout` (`coreutils`).
- **macOS** on Apple Silicon or Intel with the system Zsh, `curl`, `ps` and `pgrep`. Pruning Node.js and Codex releases also uses `lsof`. Homebrew is optional. No additional GNU coreutils or `flock` installation is required.

## Install

Run as your normal user (not with `sudo`):

```sh
curl -fsSL https://raw.githubusercontent.com/roy-tian/uua/master/install.sh | sh
```

The installer places `uua` in `~/.local/bin/uua`, installs missing runtime dependencies via APT on Debian/Ubuntu if needed, and adds `~/.local/bin` to `PATH` in `.bashrc`, `.zshrc`, or `.profile` (shells like Fish need manual `PATH` configuration).

On macOS the installer runs without `sudo` and leaves Homebrew installation up to you. To update Homebrew packages, make sure `brew` is on your `PATH`.

UUA keeps using the `brew` executable selected at startup, even if another tool changes `PATH`. It disables `sudo` for Homebrew. If a cask needs administrator access, run `brew upgrade --cask` interactively in a terminal.

- **Upgrade UUA**: Run the same install command again.
- **Uninstall**: `rm ~/.local/bin/uua`

### From a Git Checkout

```sh
make install     # installs to ~/.local/bin/uua (override with PREFIX=/usr/local)
make uninstall
```

## Usage

```sh
uua                 # update applicable groups, skipping casks by default
uua --check         # check for available updates without changing anything (no sudo)
uua --prune         # also prune old releases and run APT or Homebrew cleanup
uua --prune-only    # only run that removal; nothing is updated (combine with group flags)
uua --apt           # only APT packages (Linux)
uua --brew          # only Homebrew formulae (macOS)
uua --cask          # only Homebrew casks (macOS)
uua --brew --cask   # both Homebrew formulae and casks
uua --node          # only node, npm, bun, and global npm/bun packages
uua --rust          # only rustup and Rust toolchains
uua --python        # only uv, its Python versions, and its tools
uua --zsh           # only Oh My Zsh and its plugins
uua --ai            # only AI coding CLIs
uua --verbose       # stream live command output above the board
uua --keep-logs     # keep run logs in ~/.local/state/uua/ (kept automatically on failure)
uua --no-color      # disable colors (NO_COLOR is also respected)
uua --help          # full option and behavior reference
```

- **Combine filters** with `uua --apt --ai` or `uua --brew --ai`, for example.
- **On macOS** UUA uses the first `brew` on `PATH`. `--check` runs `brew outdated` without refreshing metadata. Updates run `brew update` once and respect pins. Tools installed through Homebrew are left to that manager even with a filter such as `--ai`. Use `uua --cask` for tools installed as casks, including Codex if installed that way. UUA leaves macOS itself alone.
- **Homebrew cleanup** belongs to the formula group. Preview it with `uua --check --prune-only --brew`. Running `uua --prune-only --brew` invokes `brew cleanup` across the active prefix, including old versions, caches and potentially unused dependencies. Selecting only `--cask` skips this cleanup. If `lsof` cannot verify running executables, UUA warns and keeps the affected Node.js and standalone Codex releases.
- **Cleanup** requires `--prune` or `--prune-only`. UUA removes Node.js releases older than the current LTS, older standalone Codex releases, and unused APT dependencies (`apt-get autoremove`). It keeps the default Node version, running Node.js and Codex releases, Rust toolchains, and Python patch releases that virtual environments may still use. Use `--prune-only` to skip updates or `--check --prune-only` for a preview. Both accept group filters.
- **Packages nothing updates**: The APT group warns, on one line with a few examples, about installed packages whose version no enabled source has, such as those from a third-party source that a release upgrade disabled, a removed PPA, or a `.deb` installed by hand, since they get no updates, security fixes included. `--verbose` lists them all with their versions. Packages held with `apt-mark hold` are left out.
- **Safe interruption (`Ctrl-C`)**: Cancels active jobs and pending APT downloads immediately; if `dpkg` is already running, UUA waits for it to finish safely.

### Exit Codes

| Code | Meaning |
|------|---------|
| `0` | Everything is up to date or was updated |
| `1` | A step failed, or another `uua` run is already active |
| `2` | Invalid command-line option |
| `100` | Updates are available (`--check`); with `--prune-only`, things to remove |
| `130` | Interrupted with `Ctrl-C` |

## Development

```sh
make link        # symlink ./uua to ~/.local/bin/uua
make demo        # preview the live board on a fake system (SPEED=0.5 for faster playback)
make demo-svg    # re-record assets/demo.svg from that fake system
make test        # run syntax checks and offline test suite
```

`make demo`, `make demo-svg` and `make test` require `node` and `git` on `PATH`. `make demo-svg` also needs [uv](https://docs.astral.sh/uv/), which brings its Python packages, and downloads its font once (19 MB, into `~/.cache/uua`).

## License

MIT — see [LICENSE](LICENSE).
