# NetPulse

**简体中文** | [English](README_EN.md)

[![Release](https://img.shields.io/github/v/release/RuyimgByCN/NetPulse)](https://github.com/RuyimgByCN/NetPulse/releases)
[![macOS](https://img.shields.io/badge/macOS-13.0%2B-blue)](https://github.com/RuyimgByCN/NetPulse)
[![Memory](https://img.shields.io/badge/Physical%20Footprint-~12%20MB-brightgreen)](https://github.com/RuyimgByCN/NetPulse)

极致低内存、高性能的 macOS 原生菜单栏实时网速与应用流量监控工具。

底层采集与 SQLite 存储使用 **C 语言（`CNetCore`）** 实现，界面使用 **纯 AppKit + CoreGraphics + CoreText** 构建，零 SwiftUI / 第三方依赖，常驻真实内存（Physical Footprint）实测仅 **~12 MB**。

![NetPulse 界面预览](docs/images/preview-zh.png)

## 核心特性

- **常驻菜单栏实时网速**：双行等宽数字直绘（CoreText），支持字节（`KB/s` / `MB/s`）与比特（`Kbps` / `Mbps`）单位切换、紧凑模式、空闲淡显、高流量颜色高亮，状态栏上下行图标（`↑` / `↓`）默认隐藏且支持设置开关。
- **桌面悬浮窗网速**：毛玻璃可拖动悬浮窗实时显示上下行网速并记忆位置，点击弹出应用流量列表；可在设置或右键菜单中独立开启/关闭菜单栏或悬浮窗显示。
- **常开代理 / VPN 精准不翻倍**：
  - 全局网速通过 `sysctl(NET_RT_IFLIST2)` 读取 64 位物理网卡计数器，默认过滤 `lo*`、`utun*`、`feth*`、`awdl*` 等虚拟接口，开启系统代理或 TUN 模式不重复计数。
  - 自动识别代理内核进程（`verge-mihomo`、`clash`、`mihomo`、`surge`、`sing-box`、`zerotier-one` 等）并隔离标记，支持右键应用行一键标记/取消代理。
- **单应用实时速率与流量追踪**：托管 `/usr/bin/nettop`（PTY 行缓冲流式采集），支持按 **总量 / 下行 / 上行** 排序、隐藏系统/代理进程、一键开关应用追踪。
- **24 小时数据用量与历史统计**：SQLite WAL 按小时聚合落盘；主面板展示今日 24H 上传/下载柱状图与总量，独立历史统计窗口支持点击柱状图时段下钻与 CSV 导出。
- **按需出口 IP 与延迟检测**：面板展开隐私信息时按需查询公网出口 IP、地区与延迟（代理模式下同时展示正常直连出口与代理出口），后台零轮询。
- **每日 / 每月流量配额提醒**：达到设定上限的 80% / 100% 时发送原生 macOS 通知。
- **多语言与检查更新**：默认跟随系统语言，支持在偏好设置中实时切换简体中文与英文；偏好设置及 Lite 菜单内置版本号展示与按需检查更新。
- **覆盖更新友好**：新版本启动时自动优雅退出旧实例，防止多开与双图标。

## 版本说明

- **NetPulse（完整版）**：实时网速、悬浮窗、单应用流量追踪、24H / 历史统计与双出口检测。
- **NetPulse Lite（极简精简版）**：仅保留顶部菜单栏实时网速与快捷菜单（物理网卡防翻倍、单位/紧凑/箭头开关、暂停、开机自启、中英文切换），无 `nettop` 进程采集与 SQLite 数据库。

## 下载与安装

### Homebrew（推荐）

```bash
brew tap ruyimgbycn/tap
brew install --cask netpulse        # 完整版
# 或安装极简精简版：
brew install --cask netpulse-lite
```

### 手动下载 DMG

前往 [Releases](https://github.com/RuyimgByCN/NetPulse/releases) 下载对应架构的 DMG 安装包：

- 完整版：`NetPulse-v<版本号>-universal.dmg` / `NetPulse-v<版本号>-arm64.dmg` / `NetPulse-v<版本号>-x86_64.dmg`
- 精简版：`NetPulseLite-v<版本号>-universal.dmg` / `NetPulseLite-v<版本号>-arm64.dmg` / `NetPulseLite-v<版本号>-x86_64.dmg`

将 `.app` 拖入「应用程序」即可使用。由于采用本地 ad-hoc 签名，首次打开若遇到系统提示“无法验证开发者”或“已损坏”，可执行一次：

```bash
xattr -cr /Applications/NetPulse.app
# 若安装的是精简版：
xattr -cr "/Applications/NetPulse Lite.app"
```

## 从源码构建

环境要求：macOS 13.0+，Xcode / Swift 5.10+。

```bash
# 运行 C 核心单元测试
swift test

# 打包完整版 universal / arm64 / x86_64 DMG 到 dist/
./scripts/build_app.sh

# 打包精简版 universal / arm64 / x86_64 DMG 到 dist/
./scripts/build_lite.sh
```
