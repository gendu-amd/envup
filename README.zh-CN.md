# envup

[![CI](https://github.com/gendu-amd/envup/actions/workflows/ci.yml/badge.svg)](https://github.com/gendu-amd/envup/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-yellow.svg)](LICENSE)

[English](README.md) | **简体中文**

envup 在 macOS、Linux、WSL2 和 Docker 恢复熟悉的终端开发环境。
一个 CLI 管理独立的 shell、Git、tmux、编辑器和搜索工具模块。
已有配置先备份；个人身份、历史、会话和项目工具链仍由你管理。

## 环境要求

- Bash 4.0+、Git 2.0+。macOS 先运行 `brew install bash`，envup 自动使用它。
- 配置和安装目录可写。

Root 和网络不是必需条件，但可用 provider 决定能安装哪些工具。
配置已链接不代表工作流已经完整可用。

## 快速开始

```bash
git clone --recursive https://github.com/gendu-amd/envup.git
cd envup
./envup plan                    # 预览默认 standard 组合
./envup install
./envup status
./envup doctor
exec zsh                       # zsh 可用后加载配置
```

克隆时未带子模块，先运行 `git submodule update --init --recursive`。
仓库内用 `./envup`；安装 zsh 模块后也可直接用 `envup`。
默认不调用 sudo，不改登录 Shell，也不在 Bash 启动文件中新增跳转。
如需切换，完整安装时运行 `./envup install zsh --set-shell`。
命令通过 chsh 请求修改，受账号权限限制，升级时不会重复执行。

## 选择工具

| Profile | 内容 |
|---|---|
| `container` | git、zsh、fzf、ripgrep、fd、jq |
| `server` | container 加 tmux、bat、zoxide |
| `minimal` | zsh、git |
| `standard`（默认） | minimal + 终端、搜索与 CLI 工具 |
| `full` | standard + nvim、lazygit、yazi |
| `macos` | standard + coreutils、GitHub CLI 和 uv |

```bash
./envup plan -p server nvim
./envup install nvim --tools-only
./envup install -p server --config-only
./envup install --profile full
./envup install nvim tmux       # 只选指定模块
```

`plan` 与 `install -n` 共用本地预览。两个范围参数互斥。
只装工具时保留现有配置，跳过可能改写启动文件的厂商安装脚本，不下载编辑器插件、不导入历史。
只部署配置时使用本地文件，跳过纯工具模块。成功范围按模块合并，
本次只做请求的操作，后续检查、修复和升级沿用已记录的范围。

缺少必需工具且无法提供时安装返回 1。可选能力缺失或只部署配置时缺少工具，
会标记 `degraded`，命令仍可返回 0。

同时指定 profile 和模块时安装两者的并集。[完整模块列表](docs/guide.md#profiles-and-modules)。

已有 Homebrew 和 Bash 的 Mac 可以运行 `./envup install --profile macos`，
加 `--dry-run` 可预览。已有的 `gh` 和 `uv` 可以直接复用。Git 提交身份使用
`~/.gitconfig.local`。用 SSH 做 Git 操作时使用已有密钥，需要通过 `gh` 访问
PR 或 API 时单独运行 `gh auth login`。

用 `~/scc` 作为工作区时，把 `~/scc/*` 加入 `~/.config/envup/project-dirs`，
`ts` 和 tmux 的 `Ctrl-a`、`f` 就能找到下面的项目。文件每行写一个目录模式。

从旧版迁移前请看[升级清单](docs/guide.md#upgrade-checklist)。新版保留私有 Git 配置，
请自行核对旧版示例姓名和邮箱，并按需单独设置信任的仓库。

## 如何验收

在日常使用的仓库运行 `./envup status` 和 `./envup doctor`。
`degraded` 表示部分能力缺失，即使命令成功也要看具体模块。
用 `./envup doctor --authoring` 检查配方。在第二个工作区试用时，
按[升级清单](docs/guide.md#upgrade-checklist)准备依赖后运行
`bash tests/integration/offline.sh --nvim`。它使用临时 HOME，
覆盖重复安装、Git 身份保留、Neovim 基础编辑、断链修复和卸载。

## 日常入口

| 任务 | 命令或按键 |
|---|---|
| 接回 tmux / 选择项目 | `tm` / `ts` |
| 搜索文字 / 文件 / 历史 | `rg` / `Ctrl-t` / `Ctrl-r` |
| 跳转目录 | `z name` / `zi` |
| 编辑 / 查看 Git 改动 | `nvim file` / `lg` |
| 切换 tmux pane 与 Nvim split | `Ctrl-h/j/k/l` |
| 离开 tmux，保留运行任务 | `Ctrl-a`，再按 `d` |

对应工具可用时启用这些入口。
[全部快捷键](docs/guide.md#daily-shortcuts) · [Nvim](docs/guide.md#nvim)。

## 私有配置

| 文件 | 内容 |
|---|---|
| `~/.gitconfig.local` | Git 姓名、邮箱和个人覆盖 |
| `~/.zshrc.local` | Shell 设置与 PATH |
| `~/.tmux.local` | tmux 覆盖 |
| `~/.config/nvim/local.lua` | 编辑器覆盖 |
| `~/.config/nvim/envup.json` | 插件与语言选择 |

设置 `XDG_CONFIG_HOME` 时 Nvim 使用该目录。
例如 `{"languages":["c","cpp"]}` 选择 C/C++ 支持；省略选择则保留默认完整语言集。
修改后重启 Nvim 并运行 `envup install nvim`。
个人设置放私有文件；编辑共享软链会修改当前 checkout。
[配置与文件归属](docs/guide.md#configuration-model)。

## 检查与维护

```bash
envup status                   # 当前能力及上次安装结果
envup doctor --module nvim
envup doctor --fix              # 修复托管部分，再检查
envup upgrade --tools reuse     # 更新 checkout 和已登记模块
```

检查 degraded、skipped 和失败原因。导航和剪贴板要在实际项目、终端中验收，
安装成功不能替代功能检查。完整 `doctor --fix` 可能下载缺失的子模块。
Nvim 组件恢复用 `envup install nvim`；`clean nvim` 保留插件和语言工具。

卸载只撤销拥有的接入，保留用户数据、复用工具和备份。
Clean 只清声明的可丢弃缓存，两者都不自动恢复旧配置。
卸载后仍可用 `./envup restore git -n` 预览，确认后运行 `./envup restore git`
从首次备份复制原件。备份保留。用户替换的文件、损坏的备份和无法证明原状的
v0.2 目标会报告冲突并返回 1。恢复不回退软件包、仓库或账号设置。

## 完整参考

详细参考集中维护在英文手册：

- [使用手册](docs/guide.md)：命令、模块、编辑器、配置和排障。
- [环境变量](docs/guide.md#environment-variables)。
- [Host Nvim 与 Docker 编译](docs/guide.md#docker-builds-with-host-side-nvim)。
- [验收与平台边界](docs/guide.md#functional-and-platform-acceptance)。
- [贡献指南](CONTRIBUTING.md)：架构、模块契约、检查和发布。
- [变更记录](CHANGELOG.md)：本 checkout 的变化，未发布工作保留在 `main`。

MIT，见 [LICENSE](LICENSE)。
