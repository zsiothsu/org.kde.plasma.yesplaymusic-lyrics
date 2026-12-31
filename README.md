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

在面板或桌面上右键「添加部件」，搜索 `yesplaymusic-lyric` 添加。

### 2. 安装 YesPlayMusic 桥接插件（3.1.0+，默认）

打开 YesPlayMusic → **设置 → 插件 → 安装插件**，任选一种方式并确保插件已启用：

- **方式一（推荐）**：点击**从本地文件夹安装…**，选择上一步克隆的项目目录（或其中的 `ypm-plugin` 目录）。
- **方式二**：粘贴 `https://github.com/zsiothsu/org.kde.plasma.yesplaymusic-lyrics/tree/master/ypm-plugin` 一键安装。

> 默认自动检测 3.2+ Go 版（`~/.config/YesPlayMusic-go/...`）和 3.1 Flutter 版（`~/.local/share/YesPlayMusic/...`）数据目录；Flatpak 或自定义路径可在小组件设置中填写 `Bridge data dir`。  

> 若仍使用旧版 Electron YesPlayMusic（HTTP API），无需安装插件，在小组件设置中将 `YesPlayMusic API` 切换为 `Legacy (HTTP API)` 即可。

## 效果

**pannel 模式（在右上角）：**

![](img/pannel.jpg)

**桌面模式：**

![](img/desktop.jpg)

桌面模式还没法置顶在所有窗口上，如果有大佬知道怎么实现的话欢迎发起pr！

## 原理

### YesPlayMusic 3.1.0+

YesPlayMusic 3.x 通过插件系统暴露只读播放状态和歌词快照：

1. **YesPlayMusic 侧（`ypm-plugin/`）**：监听 `playback` 与 `lyricsChanged` 回调，在切歌、播放/暂停、拖动进度或歌词加载/切换完成时，通过 `host.files.write()` 将快照写入插件数据目录（3.2+ Go 版位于 `$XDG_CONFIG_HOME/YesPlayMusic-go/plugin-data/plasma.lyrics-bridge/files/`，3.1 Flutter 版位于 `$XDG_DATA_HOME/YesPlayMusic/plugin-data/plasma.lyrics-bridge/files/`）下的 `state.json` 和 `lyrics.json`，并在有曲目加载时以 15 秒心跳刷新状态以校准播放进度。
2. **Plasma 小组件侧（`contents/ui/main.qml`）**：
   - 通过 Plasma 6 `Plasma5Support.DataSource` 每 500ms 异步读取 `state.json`（无需额外配置 `QML_XHR_ALLOW_FILE_READ=1`），仅在切歌、歌词仍在加载或歌词版本（`lyricsRevision`）变化时读取 `lyrics.json`。
   - 轮询时顺带检测 `state.json` 中记录的 `pid` 是否存活，退出 YesPlayMusic 后约 0.5 秒内自动清空歌词；在 Flatpak 等独立 PID 命名空间下自动回退为心跳超时检测。
   - 播放中在本地按 `position + (Date.now() - updatedAt)` 估算当前进度，无需高频 I/O 即可按配置的刷新间隔平滑切换歌词。
   - 优先使用 YesPlayMusic 整理好的 `lyrics.lines`（支持 LRC/ELRC/TTML/YRC/QRC 及多音源/本地音乐/独立歌词插件），缺失时自动回退到 [js-lyrics](https://github.com/frank-deng/js-lyrics) 解析原始 LRC。
   - 注：YesPlayMusic 3.x 的歌词快照接口仅提供原文与译文，不再单独提供罗马音字段。

### YesPlayMusic v0.4.11 及以下

旧版 YesPlayMusic 在运行时会开放两个本地 HTTP 接口：

1. `/* http://127.0.0.1:27232/player */`: 用来获取播放基本信息与进度
```json
{
    "currentTrack": {
    "name": "broKen NIGHT",
    "id": 476081900,
    "pst": 0,
    "t": 0,
    "ar": [{
        "id": 16152,
        "name": "Aimer",
        "tns": [],
        "alias": []
    }],
    "alia": ["PS Vitaゲーム「Fate/hollow ataraxia」OPテーマ"],
    "pop": 40,
    "progress":61.662793
}
```

2. `/* http://127.0.0.1:10754/lyric?id=476081900 */`: 用来按歌曲 ID 获取原文、译文与罗马音 LRC 歌词，小组件通过 `js-lyrics` 解析并同步显示。
```json
{
     "sgc": false,
     "sfy": false,
     "qfy": false,
     "transUser": {
         "id": 2090794,
         "status": 99,
         "demand": 1,
         "userid": 59957287,
         "nickname": "虎纹鲨鱼子",
         "uptime": 1493869287084
     },
     "lyricUser": {
         "id": 2090785,
         "status": 99,
         "demand": 0,
         "userid": 59957287,
         "nickname": "虎纹鲨鱼子",
         "uptime": 1493869287084
     },
     "lrc": {
         "version": 16,
         "lyric": "[00:19.83]流れる星(ひかり)を\n[00:18.62]\n[00:26.19]ただ 重ねる指を\n"
     },
     "klyric": {
         "version": 0,
         "lyric": ""
     },
     "tlyric": {
         "version": 7,
         "lyric": "[by:虎纹鲨鱼子]\n[00:11.13]\n[00:19.83]向着流星祈愿\n[00:26.19]看，只要双手合十\n"
     },
     "romalrc": {
         "version": 4,
         "lyric": "[by:虎纹鲨鱼子]\n[00:11.13]\n[00:19.83]na ga re ru ho shi wo\n[00:26.19]ta da ka sa ne ru yu bi wo\n"
     },
     "code": 200
 }
```
