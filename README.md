# Hermes Agent for fnOS

[![tests](https://github.com/heriec/hermes-agent-fnos/actions/workflows/tests.yml/badge.svg)](https://github.com/heriec/hermes-agent-fnos/actions/workflows/tests.yml)
[![release](https://img.shields.io/github/v/release/heriec/hermes-agent-fnos)](https://github.com/heriec/hermes-agent-fnos/releases/latest)

在飞牛 fnOS 上一键安装 [Hermes Agent](https://github.com/NousResearch/hermes-agent)，用官方 Web UI 管理，支持在网页里直接更新上游版本。

本仓库只做 fnOS 的安装壳：启停、数据落盘、网页更新、依赖托管。Agent 本体全部来自上游，不做修改。

> [!IMPORTANT]
> **网页更新完成后网关会被停掉，需要到 fnOS 应用中心手动点一次「启动」。**
> 上游 `hermes update` 收尾会把旧网关进程停掉、等系统服务管理器把它拉起；本包由 fnOS 应用中心启动（不是 systemd 服务），没有东西负责再拉起。更新本身是成功的（`$PKGHOME/data/logs/hermes-update.log` 里会有 `Update complete!`），网页上弹的「更新失败 / 后端更新失败」是因为前端等到超时没等到网关回来。
> 手动启动：应用中心 → Hermes Agent → 启动；或命令行 `appcenter-cli start hermes-agent`。更新后的代码要等这次启动才生效。

## 安装

1. 拿包：打 `v*` tag 时 CI 会构建并挂到 [Releases](https://github.com/heriec/hermes-agent-fnos/releases)；也可以本地 `./build.sh` 自己打。国内下载可用加速前缀：

```
https://gh-proxy.com/https://github.com/heriec/hermes-agent-fnos/releases/download/v<版本>/hermes-agent-<版本>.fpk
```

2. 打开 fnOS「应用中心 → 手动安装」，选择该 fpk。
3. 安装向导里设置 Web 界面的用户名和密码（不是飞牛账号，密码只存 scrypt 哈希）。
4. 安装完成后从桌面图标或 `http://<NAS 地址>:9219` 打开，登录后配置模型与消息渠道。

要求：fnOS 0.9.0 及以上、x86_64；安装过程需要联网（PM 拉 Python 依赖与 node/ffmpeg 等工具链，视版本数百 MB 到 1 GB+）。

## 更新

Web 界面 → 设置 → 检查更新 → 更新 Hermes。流程是 `git fetch` 切到上游 stable → PM 同步依赖 → 停掉旧网关 → 后台重建前端资源，不需要重装应用包。**更新完要去应用中心点一次启动**（见文首提示）。

「检查更新」比较的是 stable 通道（最新 release）：main 上的未发版提交不会提示有更新。

- 国内网络：包内 git 已配 `gh-proxy.com` 加速前缀，拉取上游不需要代理。不想要可删掉 `$PKGHOME/src/.git/config` 里对应的 `insteadOf`。
- gh-proxy 偶发限流（403/429）会导致更新报错，此时上游会回滚到原版本、源码树不受损，过几分钟再点一次即可。
- 网页更新过的源码不会被打包内旧版本覆盖；反过来，装更新的包时会以包内源码为准。

## 目录

```
$PKGHOME = /vol1/@apphome/hermes-agent
$PKGVAR  = /vol1/@appdata/hermes-agent
```

| 路径 | 内容 |
|---|---|
| `$PKGHOME/data/` | 用户数据：`config.yaml`、`.env`、会话、技能、记忆 |
| `$PKGHOME/src/` | 内核源码，带 `.git`，网页更新在这里进行 |
| `$PKGHOME/python/` | 包内 CPython 3.14（只在装包时用来启动 PM，不参与运行） |
| `$PKGHOME/data/tools/` | PM 装的 CPython 3.14 与 node/ffmpeg 等工具（运行服务用的就是这份 python） |
| `$PKGHOME/data/installs/` | PM 管理的依赖环境（带租约，正在用的不会被回收） |
| `$PKGHOME/data/logs/` | 网页动作日志：`hermes-update.log`、`gateway-restart.log` 等 |
| `$PKGHOME/bin/hermes` | 启动入口 |
| `$PKGVAR/` | 日志与 pid：`info.log`、`gateway.log`、`rebuild-dist.log` |

卸载或重装不会删除 `$PKGHOME/data/`，配置、会话与记忆都保留。卸载会清掉程序部分（`src/`、`python/`、`bin/`，约 1 GB），重装时重新铺源码；`data/installs`、`data/tools` 属于数据目录，会保留复用，不必重新下载依赖。

应用中心的入口只有管理员可见（`app/ui/config` 的 `allUsers: false`），普通 NAS 账号看不到图标；网页仍可用 `http://<NAS 地址>:9219` 直接访问。

## 依赖管理

依赖由 Hermes 自带的 `hermes pm` 统一管理，每次安装/升级各执行一次：

```bash
hermes pm install --without agent-browser --without cua-driver
```

默认不装浏览器（Chromium，约 400 MB）和计算机操作驱动（cua-driver，约 70 MB）；需要时补装：

```bash
hermes pm install agent-browser  # 浏览器工具
hermes pm install cua-driver   # 计算机操作
```

`ffmpeg` 是 PM 必装项，用于语音消息转写。

## 常用命令

```bash
su hermes-agent -s /bin/bash
export HOME=/vol1/@apphome/hermes-agent/data HERMES_HOME=/vol1/@apphome/hermes-agent/data
H=/vol1/@apphome/hermes-agent

$H/bin/hermes --version        # 版本
$H/bin/hermes update --check   # 查更新
$H/bin/hermes gateway status   # 网关状态
$H/bin/hermes pm doctor        # 依赖体检
```

服务由 fnOS 应用中心管理，也可用 `appcenter-cli stop|start hermes-agent` 重启。

前端重建失败后的退避时间（写进 `.env` 或服务环境即可）：`HERMES_REBUILD_RETRY`，默认 `600` 秒（`cmd/main start` 重建 dist 失败后这段时间内不再重试）。

## 故障排查

**Web 界面打不开**：看 `$PKGVAR/gateway.log`（搜 `Webapp`）和 `$PKGVAR/info.log`，确认 9219 在监听；界面由网关自带 Webapp 提供，渲染器在 `$PKGHOME/src/apps/desktop/dist-webapp`。

**改了网页端口**：允许改（`webapp.port`），网关会跟着新端口走；但应用中心图标的入口是打包时写死的 9219，改了之后请用 `http://<NAS 地址>:<新端口>` 直接访问。

**网页是登录页但没有密码**：Web 登录是 fail-closed——`.env` 里没有 `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH` 时网关不会把网页敞开，而是压根不监听 9219。重装应用（向导里重设密码）或在 `$PKGVAR/info.log` 里找安装期生成的随机密码。

**忘记 Web 密码**：密码只存哈希，改不回来，只能重设。先删掉 `$PKGHOME/data/.env` 里 `HERMES_DASHBOARD_BASIC_AUTH_USERNAME`、`HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH`、`HERMES_DASHBOARD_BASIC_AUTH_SECRET` 三行（环境变量优先于 config.yaml，不删掉会盖住新密码），然后用管理员账号执行 `$H/bin/hermes webapp password` 重设，最后重启应用。

**日志出现 `install state is not writable by this user`**：有人用 root 跑过 `hermes pm`，属主被改。重装应用即可（安装流程会重新 chown）。

**网页更新失败**：确认 `$PKGHOME/src/.git` 存在且工作树干净（`git -C $PKGHOME/src status --porcelain`），再看 `$PKGHOME/data/logs/hermes-update.log`。日志里已有 `Update complete!` 但网页弹「后端更新失败」，说明更新成功了只是网关没回来——去应用中心手动启动即可。

**网页显示无法连接更新服务器**：先看 `$PKGHOME/src/install-stamp.json` 的 `updateMechanism` 是不是 `self`。写成 `app-installer` 时上游会认为"由安装器托管、禁止自更新"，界面只报连接失败，不是网络问题。

**依赖损坏**：`$H/bin/hermes pm repair`，然后重启应用。

## 测试

```bash
bash tests/run.sh
```

覆盖安装/升级的关键判断：源码三分支（首次铺、同版本跳过、包内 commit 未知时重铺、用户网页更新后保留）、包标识、安装戳与前端标记、Web 登录凭据语义、进程 pid 复用保护、钩子在解包目录（payload）里执行。不联网，几十秒跑完；CI 在每次 push / PR 跑一遍。

## 从源码构建

CI 在 GitHub Actions 里完成（`.github/workflows/build-fpk.yml`），打 `v*` tag 即出包。

本地构建：

```bash
./build.sh --tag <上游 tag>               # 克隆并构建前端（需要 node + 网络）
./build.sh --from <已有源码目录> --no-web   # 用现成产物（默认先复制源码，不改原目录）
./build.sh --from <目录> --in-place        # 直接在给定目录上动手（CI 用，一次性构建机才用）
```

版本号、git 加速前缀读 `build.env`（命令行参数优先）；内核版本与 commit 只来自 `--tag`/`--commit` 或源码的 `.git`。

## 仓库结构

```
manifest              应用元数据（安装时由 build.sh 写入版本、端口、checksum）
cmd/                  fnOS 生命周期入口：main 启停，install/upgrade/uninstall 回调
app/scripts/          setup-core 安装流程、rebuild-dist 前端重建
app/ui/               桌面图标与入口配置
wizard/install        安装向导（Web 登录账号密码）
tests/                安装/升级判断与进程处理的回归测试（CI 跑）
build.sh / build.env  fpk 打包
```

## 许可

[MIT](LICENSE) —— 仅覆盖本仓库的安装壳（`manifest`、`cmd/`、`app/`、`wizard/`、`build.sh`）。

Hermes Agent 本体及其源码、依赖遵循上游授权，见 [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent)；包内附带的上游内容不属于本仓库许可证范围。