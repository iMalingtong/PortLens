<p align="center"><img src="doc/assets/PortLens.svg" width="112" alt="PortLens logo"></p>

<h1 align="center">PortLens</h1>
<p align="center"><strong>Kill the port.</strong></p>
<p align="center">看清端口，识别项目，一键释放。</p>
<p align="center">Made by <a href="https://github.com/iMalingtong"><strong>蜡笔不小新Rm</strong></a></p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS-222225?logo=apple&logoColor=white" alt="macOS">
  <img src="https://img.shields.io/badge/Swift-Native-222225?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/privacy-Local%20First-222225" alt="Local First">
</p>

<p align="center"><a href="#安装"><strong>macOS 安装说明</strong></a></p>

---

PortLens 是一款面向开发者的轻量级 macOS 原生端口管理工具。

当你同时运行多个 Java、Node.js 或其他本地开发服务，遇到 `Port already in use` 时，不必反复打开终端、查找 PID，再手动结束进程。

PortLens 将端口、进程与开发项目关联起来，让你知道**哪个项目占用了端口，以及停止它会影响什么**。

## 产品截图

PortLens 在 macOS 浅色和深色菜单栏中的图标示意。

![PortLens 菜单栏图标的浅色与深色效果](doc/assets/screenshots/menu-bar-icon.png)

以下画面来自 macOS 上运行的 PortLens，列表展示本地演示服务的真实监听端口。

| 菜单栏 · 浅色 | 菜单栏 · 深色 |
| --- | --- |
| <img src="doc/assets/screenshots/menu-bar-light.png" width="320" alt="PortLens 浅色菜单栏弹窗"> | <img src="doc/assets/screenshots/menu-bar-dark.png" width="320" alt="PortLens 深色菜单栏弹窗"> |

| 管理窗口 · 浅色 | 管理窗口 · 深色 |
| --- | --- |
| <img src="doc/assets/screenshots/manager-light.png" width="440" alt="PortLens 浅色管理窗口"> | <img src="doc/assets/screenshots/manager-dark.png" width="440" alt="PortLens 深色管理窗口"> |

## 功能

- **快速定位端口**：在菜单栏搜索端口、项目名或 PID，按端口或项目浏览监听记录。
- **识别运行项目**：根据可读取的进程信息尝试识别 Java、Spring Boot、Node.js 和 Python 项目，支持自定义别名。
- **查看进程详情**：在管理窗口查看监听地址、关联端口、工作目录和脱敏启动命令。
- **安全停止进程**：查看停止操作会影响的端口，优先尝试正常停止。强制停止需要单独确认。
- **收藏与自定义**：收藏常用端口，设置全局快捷键，可选浅色、深色或跟随 macOS。

## 安装

### 下载应用

正式安装包发布后，在本仓库的 **Releases** 下载 `PortLens-<版本>-arm64.dmg`。目前可按下文从源码构建。

1. 打开下载的 DMG，把 **PortLens** 拖到「应用程序」。
2. 从「应用程序」打开 PortLens，点击菜单栏图标开始使用。

预构建安装包适用于 Apple Silicon Mac，最低部署目标为 macOS 14。安装无需 Xcode、Git 或命令行工具。当前在 macOS 15 上验证，Intel 版和其他系统版本以 Release 的验证记录为准。

### 从源码构建与打包

使用完整的 Xcode 打开 `PortLens.xcodeproj`，选择 `PortLens` scheme 运行。本机使用 Xcode 26.3 验证。也可以在仓库根目录执行：

```bash
xcodebuild -project PortLens.xcodeproj -scheme PortLens -destination 'platform=macOS' -derivedDataPath build test
./scripts/package-macos.sh
```

如果当前工具链指向 Command Line Tools，通过 `DEVELOPER_DIR` 为命令指定完整 Xcode 的 `Contents/Developer` 目录。脚本生成的 DMG 位于 `build/release/`，可作为 GitHub Release 附件上传。

当前本地包使用临时签名，尚未经过 Apple 公证。从网上下载后，首次打开时可能被 Gatekeeper 拦截。

## 项目结构

| 目录 | 内容 |
| --- | --- |
| `PortLens/` | SwiftUI / AppKit 界面、扫描、项目识别和进程管理 |
| `PortLensTests/` | 扫描解析、配置、项目识别和停止流程测试 |
| `scripts/` | macOS 安装包构建脚本 |
| `doc/assets/` | Logo 与产品截图 |

## 安全与隐私

PortLens 在本机扫描监听端口并识别进程，无需账户或云端服务。

- 停止进程可能同时释放该进程占用的其他端口，并中断正在处理的连接。
- 系统权限可能限制进程发现、详情读取与终止操作；未发现监听不等于端口一定可用。
- 项目识别属于基于本地进程信息的推断，可能无法准确识别所有应用。
- 不需要为正常使用关闭系统安全机制，也不应使用工具随意终止关键系统进程。

## Roadmap

- [ ] Docker 容器与端口映射识别
- [ ] Homebrew 服务管理
- [ ] 端口状态变化提醒
- [ ] CLI 集成

以上为候选方向，不代表承诺的发布时间；PortLens 将始终以轻量和实用为优先。

## 参与贡献

欢迎提交 Issue 和 Pull Request。

如果遇到问题，建议一并提供：

- macOS 版本与芯片类型
- PortLens 版本
- 问题描述及复现步骤
- 必要的截图或脱敏日志

请勿提交包含密码、Token、私有项目路径或其他敏感信息的完整启动命令。

## 关于作者

**[蜡笔不小新Rm](https://github.com/iMalingtong)** · 独立开发者

GitHub：[@iMalingtong](https://github.com/iMalingtong)

PortLens 源于日常开发中反复遇到的端口占用问题，希望用一个轻量、好用的原生工具减少不必要的操作，让开发更专注。

> 努力拼出自己的精彩.

## 开源许可

本仓库的源码和随附素材采用 [MIT 许可证](LICENSE)。

---

<p align="center"><strong>Less friction. More coding.</strong></p>
<p align="center">Crafted by <a href="https://github.com/iMalingtong">蜡笔不小新Rm</a></p>
<p align="center">如果 PortLens 对你有帮助，欢迎给项目一个 Star。</p>
