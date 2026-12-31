# yesplaymusic-lyric

## 前言

作为重度网易云用户，YesPlayMusic 大概是我能在linux上找到的最好的播放器了，但是歌词显示一直是个痛点。本人平常主力机是Archlinux，桌面环境是kde，有啥需求当然是直接在aur里面找，但找到的桌面歌词软件都有这样那样的bug，实在不尽人意。
正巧某日在贴吧刷到了@LiYulin大佬为kde做的[插件](https://github.com/LiYulin-s/org.kde.plasma.ypm-lyrics)，是用python后端加上qml前端编写的，于是想着能不能把这后端也去了。于是便产生了这个小项目。解析歌词的部分使用了[js-lyrics](https://github.com/frank-deng/js-lyrics)库

现已支持 **KDE Plasma 6** 及 **YesPlayMusic 3.1.0+** 插件系统（兼容 3.1 Flutter 版、3.2+ Go 版以及旧版 Electron HTTP API）。

## 安装

### 1. 安装 KDE Plasma 小组件

```shell
git clone https://github.com/zsiothsu/org.kde.plasma.yesplaymusic-lyrics
cp -r org.kde.plasma.yesplaymusic-lyrics ~/.local/share/plasma/plasmoids/org.kde.plasma.yesplaymusic-lyrics
```

安装完成后在面板或桌面上右键「添加部件」，搜索 `yesplaymusic-lyric` 添加即可。

### 2. 配置 YesPlayMusic 接口模式

小组件支持 **YesPlayMusic 3.1.0+（插件桥接，默认）** 与 **旧版 YesPlayMusic（本地 HTTP API）** 两种模式，可在小组件设置的 `YesPlayMusic API` 中自由切换：

#### 模式 A：YesPlayMusic 3.1.0+（默认，推荐）

仓库中的 `ypm-plugin/` 目录是一个极简的 YesPlayMusic 桥接插件（仅申请 `player: ["state", "lyrics"]` 只读权限，无需网络或进程权限）：

1. 打开 YesPlayMusic（需 **3.1.0** 及以上版本）→ 设置 → 插件 →「安装插件」，选择以下任意一种方式安装：
   - **GitHub URL 一键安装（推荐）**：直接粘贴以下链接之一并确认安装：
     - 子目录链接：`https://github.com/zsiothsu/org.kde.plasma.yesplaymusic-lyrics/tree/master/ypm-plugin`
     - 若仓库已发布带 `.zip` 插件附件的 Release，也可直接填 `zsiothsu/org.kde.plasma.yesplaymusic-lyrics`（支持应用内自动检查更新）。
   - **本地文件夹安装**：点击「从本地文件夹安装…」，选择本仓库下的 `ypm-plugin` 目录；或手动复制 / 软链接到对应版本的插件目录后在插件页点击「重新加载」：
     - **3.2+（Go 版）**：`~/.config/YesPlayMusic-go/plugins/plasma.lyrics-bridge/`
     - **3.1（Flutter 版）**：`~/.local/share/YesPlayMusic/plugins/plasma.lyrics-bridge/`
2. 确保「Plasma Lyrics Bridge」插件处于启用状态。

> 小组件默认自动检测两个版本的桥接数据目录（同时存在时自动选用最新写入的那个）：
> - **3.2+（Go 版）**：`$XDG_CONFIG_HOME/YesPlayMusic-go/plugin-data/plasma.lyrics-bridge/files`（默认 `~/.config/YesPlayMusic-go/...`）
> - **3.1（Flutter 版）**：`$XDG_DATA_HOME/YesPlayMusic/plugin-data/plasma.lyrics-bridge/files`（默认 `~/.local/share/YesPlayMusic/...`）
>
> 如果你使用的是 Flatpak 版或自定义目录，可在小组件设置里的 `Bridge data dir` 手动指定路径。

#### 模式 B：旧版 YesPlayMusic（HTTP API）

如果你仍在使用旧版 Electron YesPlayMusic（开放 `127.0.0.1:27232` / `10754` 端口）：

1. 右键小组件 → 配置 → 将 `YesPlayMusic API` 切换为 `Legacy (HTTP API)` 即可，无需安装桥接插件。
2. 旧版模式下继续支持原文 / 译文 / 罗马音（`romaji`）。

## 效果

**pannel 模式（在右上角）：**

![](img/pannel.jpg)

**桌面模式：**

![](img/desktop.jpg)

桌面模式还没法置顶在所有窗口上，如果有大佬知道怎么实现的话欢迎发起pr！

## 原理

### YesPlayMusic 3.1.0+（插件桥接）

YesPlayMusic 3.x 不再提供旧版的 `127.0.0.1:27232` / `10754` 本地 HTTP 接口，改为通过插件系统暴露只读播放状态和歌词快照：

1. **YesPlayMusic 侧（`ypm-plugin/`）**：监听 `playback` 与 `lyricsChanged` 回调，在切歌、播放/暂停、拖动进度或歌词加载/切换完成时，通过 `host.files.write()` 将快照写入插件数据目录（3.2+ Go 版位于 `$XDG_CONFIG_HOME/YesPlayMusic-go/plugin-data/plasma.lyrics-bridge/files/`，3.1 Flutter 版位于 `$XDG_DATA_HOME/YesPlayMusic/plugin-data/plasma.lyrics-bridge/files/`）下的 `state.json` 和 `lyrics.json`，并在有曲目加载时以 15 秒心跳刷新状态以校准播放进度。
2. **Plasma 小组件侧（`contents/ui/main.qml`）**：
   - 通过 Plasma 6 `Plasma5Support.DataSource` 每 500ms 异步读取 `state.json`（无需额外配置 `QML_XHR_ALLOW_FILE_READ=1`），仅在切歌、歌词仍在加载或歌词版本（`lyricsRevision`）变化时读取 `lyrics.json`。
   - 轮询时顺带检测 `state.json` 中记录的 `pid` 是否存活，退出 YesPlayMusic 后约 0.5 秒内自动清空歌词；在 Flatpak 等独立 PID 命名空间下自动回退为心跳超时检测。
   - 播放中在本地按 `position + (Date.now() - updatedAt)` 估算当前进度，无需高频 I/O 即可按配置的刷新间隔平滑切换歌词。
   - 优先使用 YesPlayMusic 整理好的 `lyrics.lines`（支持 LRC/ELRC/TTML/YRC/QRC 及多音源/本地音乐/独立歌词插件），缺失时自动回退到 [js-lyrics](https://github.com/frank-deng/js-lyrics) 解析原始 LRC。
   - 注：YesPlayMusic 3.x 的歌词快照接口仅提供原文与译文，不再单独提供罗马音字段。

### 旧版 YesPlayMusic（Legacy HTTP API）

旧版 YesPlayMusic 在运行时会开放两个本地 HTTP 接口：`http://127.0.0.1:27232/player` 用来获取播放基本信息与进度，`http://127.0.0.1:10754/lyric?id=` 用来按歌曲 ID 获取原文、译文与罗马音 LRC 歌词，小组件通过 `js-lyrics` 解析并同步显示。
