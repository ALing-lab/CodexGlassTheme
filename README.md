# CodexGlassTheme

一个极简、零依赖、纯 Swift 编写的 macOS 小工具：**打开即自动为 ChatGPT / Codex 桌面端应用「白龙 · 柔光」壁纸与毛玻璃输入框主题**，界面只有 **「应用主题」** 和 **「卸载主题」** 两个按钮，**无需后台常驻、不占菜单栏、不修改 `ChatGPT.app` 本体**。

> A minimal, zero-dependency, pure-Swift macOS app that automatically applies a GPU-composited wallpaper and frosted-glass composer theme to ChatGPT / Codex Desktop on open — no menu-bar residency, no modification to `ChatGPT.app`.

## 特性

- **打开即自动应用，用完即关**：启动 App 自动检测并连接 ChatGPT / Codex（`com.openai.codex`），一次性注入主题后即可关闭窗口，不占 Dock 或菜单栏。
- **可选「后台监听」开关（登录项）**：
  - 首次打开默认开启，在 **系统设置 → 通用 → 登录项与扩展** 添加轻量无界面监听进程（`CodexGlassTheme --watch`）；此后完全退出（`Cmd+Q`）并重开 ChatGPT 时也会自动重新应用主题。
  - 关闭开关会立即停止并卸载该后台进程；点击 **「卸载主题」** 也会一并卸载后台进程并恢复 ChatGPT 原生外观。
- **极简窗口界面**：仅保留预览图、状态提示、**「后台监听」** 开关以及 **「应用主题」** / **「卸载主题」** 两个按钮；点击预览图即可更换本地自定义背景（支持 PNG / JPG / WebP / HEIC）。
- **丝滑无漂移、无底边白条**：
  - 壁纸使用独立 GPU 合成层（Blob URL `<img>`），高度锁定 100%、右边缘锚定并配左侧柔化渐变，横向缩放零漂移，原生全屏始终铺满。
  - 精准清除 ChatGPT `26.1218` 底部的 `footer` 实底/渐变遮罩与右侧按钮底色。
  - 仅在输入框胶囊上保留真实毛玻璃效果（`blur(16px) saturate(155%)`），消息卡片与侧栏使用高对比柔白底，兼顾可读性与缩放流畅度。
- **安全可逆**：不修改 `/Applications/ChatGPT.app`、`app.asar` 或签名，不申请屏幕录制或辅助功能权限；点击「卸载主题」即可立即恢复原生外观。

## 下载与使用

1. 前往 [Releases](https://github.com/ALing-lab/CodexGlassTheme/releases) 下载最新的 `CodexGlassTheme-v1.1.0-macos-universal.zip`（支持 Apple Silicon 与 Intel，要求 macOS 13+）。
2. 解压后将 `CodexGlassTheme.app` 拖入 `/Applications`（应用程序）。
3. 双击打开即可自动应用主题并开启「后台监听」（如尚未签名触发 Gatekeeper 提示，请在 **系统设置 → 隐私与安全性** 点击「仍要打开」）。
4. 看到 **`✓ 已应用，可直接关闭窗口`** 后即可关掉本应用；后续 `Cmd+Q` 重开 ChatGPT 也会自动保留主题。
5. 需要停用或恢复原生外观时，重新打开并关闭「后台监听」开关或直接点击 **「卸载主题」**（会同步卸载后台监听进程）。

## 从源码构建

需要 macOS 13+ 与 Xcode Command Line Tools：

```bash
git clone https://github.com/ALing-lab/CodexGlassTheme.git
cd CodexGlassTheme
./scripts/build.sh      # 生成 build/CodexGlassTheme.app (Universal)
./scripts/package.sh    # 打包 dist/*.zip 及 .sha256
```

## 工作原理

- 通过 ChatGPT / Codex 桌面端自带的本机回环调试端口（`127.0.0.1:9341`）进行一次性 WebSocket 注入，完成后立即断开。
- 若 ChatGPT 尚未启动或未开启端口 `9341`，会自动拉起或重启 ChatGPT 并注入主题。
- 开启「后台监听」开关后，即使完全退出（`Cmd+Q`）并从原版图标重开 ChatGPT，监听进程也会自动重新启用端口 `9341` 并应用主题；若关闭该开关，则每次重开 ChatGPT 后再双击一下 `CodexGlassTheme.app` 即可。

## 主题来源与致谢

- **默认内置壁纸「白龙 · 柔光」**（`Resources/white-dragon.jpg`）：来源于 [DreamSkin.cc](https://dreamskin.cc/gallery) 社区主题 `白龙 · 柔光`（`white-dragon-v`），原作者 **DaiNaAuToMan**，采用 **CC BY-NC 4.0**（署名-非商业性使用 4.0 国际许可协议），详见 [ASSETS-LICENSE.md](ASSETS-LICENSE.md)。
- **换肤思路致谢**：感谢 [Fei-Away/Codex-Dream-Skin](https://github.com/Fei-Away/Codex-Dream-Skin) 社区在 Codex 桌面端本机回环 CDP 注入与 DOM 适配上的开源贡献。
- **版权与替换说明**：内置壁纸仅作个人非商业使用；点击应用窗口预览图即可随时替换为自有图片。如原作者或权利人对收录有任何异议，请提 Issue 联系，我会立即处理或移除。

## 许可与声明

- **代码**：[MIT License](LICENSE)
- **内置壁纸**：[ASSETS-LICENSE.md](ASSETS-LICENSE.md)（`white-dragon.jpg` 遵循 CC BY-NC 4.0，仅限个人非商业使用）
- 本项目为独立社区开源工具，与 OpenAI 无隶属关系。ChatGPT、Codex 为 OpenAI 商标。
