# UUA — Universal Update All

[English](README.md) | 简体中文

一条命令并行更新 APT 软件包、Node.js、npm、Bun、npm/bun 全局包、Rust 工具链、uv 及其管理的 Python 版本与工具、Oh My Zsh 及其插件，以及常用 AI 编程 CLI。

![UUA 运行演示](assets/demo.svg)

## 支持更新的内容

- **系统软件包**：Debian/Ubuntu 上的 APT 软件包（`apt-get update` 与 `upgrade`）
- **Node.js 与 Bun**：通过 `nvm` 更新最新 Node.js LTS（保留手动固定的 `default` 别名）、`npm`、`bun` 以及全局包（`npm -g`、`bun -g`）
- **Rust**：`rustup` 及其管理的工具链（`stable`、`beta`、`nightly` 等；固定版本的工具链与 `cargo install` 二进制文件保持不变）
- **Python**：`uv` 本身（仅对官方独立安装脚本装的 uv 执行自更新；通过 pip、pipx 等包管理器安装的 uv 交由对应工具更新）、uv 安装的 CPython 版本（`uv python upgrade`，升级到最新补丁版本）以及通过 `uv tool` 安装的工具（`uv tool upgrade --all`，遵循安装时的版本约束）
- **Zsh**：Oh My Zsh（使用其自带的升级脚本）以及通过 git 克隆到其 custom 目录的插件与主题，逐个快进到远端分支（固定在某个版本、有本地改动或自有提交的克隆保持不动）
- **AI 编程 CLI**：Claude Code（`claude`）、Codex（`codex`）、Antigravity（`agy`）、OpenCode（`opencode`）、Pi（`pi` 及其扩展）

未安装的工具会自动静默跳过。互不依赖的任务会并行执行，并在终端实时展示进度面板（管道或日志环境下则按任务逐行输出）。仅在运行 APT 分组时（`--check` 除外）才会在启动前提示输入一次 `sudo` 密码。

## 环境要求

- **Linux** 系统，需具备 `zsh` 5.0+、`curl`、`flock`（`util-linux`）和 `timeout`（`coreutils`）。
- 不支持 macOS。

## 安装

以普通用户身份运行（请勿加 `sudo`）：

```sh
curl -fsSL https://raw.githubusercontent.com/roy-tian/uua/master/install.sh | sh
```

安装脚本会将 `uua` 安装到 `~/.local/bin/uua`，在 Debian/Ubuntu 上按需通过 APT 补齐运行依赖，并将 `~/.local/bin` 写入 `.bashrc`、`.zshrc` 或 `.profile` 的 `PATH`（Fish 等其他 Shell 需手动配置 `PATH`）。

- **升级 UUA**：再次运行上方安装命令即可。
- **卸载**：`rm ~/.local/bin/uua`

### 从源码目录安装

```sh
make install     # 安装到 ~/.local/bin/uua（可通过 PREFIX=/usr/local 指定前缀）
make uninstall
```

## 使用方法

```sh
uua                 # 更新所有已安装项
uua --check         # 仅检查可用更新，不执行安装或清理（无需 sudo）
uua --prune         # 更新后一并清理被替代的旧版本与无用 APT 包
uua --prune-only    # 仅执行清理，不更新任何内容（可与分组参数组合）
uua --apt           # 仅更新 APT 软件包
uua --node          # 仅更新 node、npm、bun 及全局包
uua --rust          # 仅更新 rustup 与 Rust 工具链
uua --python        # 仅更新 uv 及其管理的 Python 版本与工具
uua --zsh           # 仅更新 Oh My Zsh 及其插件
uua --ai            # 仅更新 AI 编程 CLI
uua --verbose       # 在进度面板上方实时输出各命令日志
uua --keep-logs     # 保留本次运行日志于 ~/.local/state/uua/（失败时默认保留）
uua --no-color      # 禁用彩色输出（同样支持 NO_COLOR 环境变量）
uua --help          # 查看完整选项与详细说明
```

- **组合筛选**：分组参数可自由组合（例如 `uua --apt --ai`）。
- **安全清理（`--prune` / `--prune-only`）**：不加 `--prune` 时不会删除任何内容；启用后会清理早于当前 LTS 的旧版 Node.js（保留 `default` 指向的版本及正在被进程占用的版本）、旧版 Codex 独立发行包以及无用的 APT 依赖（`apt-get autoremove`），不会删除任何 Rust 工具链，也不会删除 uv 升级后保留的旧 Python 补丁版本（虚拟环境可能仍在使用）。`uua --prune-only` 仅执行这套清理而不做任何更新；支持同样的分组参数，`--check --prune-only` 则只报告会删除什么。
- **无人更新的软件包**：已安装、但没有任何已启用的源提供该版本的软件包，例如发行版升级时被禁用的第三方源、已移除的 PPA 或手动安装的 `.deb` 带来的包，收不到任何更新（包括安全更新）。APT 分组会用一行警告提示它们的数量并举几个例子，`--verbose` 会列出全部包及其版本。用 `apt-mark hold` 锁定的包不在此列。
- **安全中断（`Ctrl-C`）**：立即停止运行中的任务与未完成的 APT 下载；若 APT 已进入 `dpkg` 安装阶段，UUA 会等待其安全结束。

### 退出码

| 退出码 | 含义 |
|--------|------|
| `0` | 全部已是最新或已完成更新 |
| `1` | 存在失败任务，或已有另一个 `uua` 实例正在运行 |
| `2` | 命令行参数无效 |
| `100` | 检测到可用更新（`--check`）；配合 `--prune-only` 时表示检测到可清理项 |
| `130` | 用户通过 `Ctrl-C` 中断 |

## 本地开发

```sh
make link        # 将 ./uua 软链接至 ~/.local/bin/uua
make demo        # 在模拟环境中演示实时面板（可设 SPEED=0.5 加快播放）
make demo-svg    # 基于同一模拟环境重新录制 assets/demo.svg
make test        # 运行语法检查与离线测试套件
```

运行 `make demo`、`make demo-svg` 与 `make test` 需确保 `node` 和 `git` 在 `PATH` 中。`make demo-svg` 还需要 [uv](https://docs.astral.sh/uv/)（由它安装所需的 Python 包），并会在首次运行时下载字体（19 MB，缓存在 `~/.cache/uua`）。

## 许可证

MIT — 详见 [LICENSE](LICENSE)。
