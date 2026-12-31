# CodexGlassTheme

给 macOS 版 ChatGPT / Codex 桌面端套一层「白龙 · 柔光」壁纸和毛玻璃输入框的小工具，纯 Swift 写成，不改 `ChatGPT.app` 本体。

## 用法

1. 到 [Releases](https://github.com/ALing-lab/CodexGlassTheme/releases) 下载 `CodexGlassTheme-v1.1.0-macos-universal.zip`（macOS 13+，Apple Silicon / Intel 通用），解压拖进「应用程序」。
2. 打开后会直接自动应用主题，用完关窗口就行。点击预览图可以换自己的本地图片（PNG / JPG / WebP / HEIC）。
3. 窗口里的 **后台监听** 开关默认打开，会在系统登录项挂一个无界面监听进程，之后 `Cmd+Q` 重开 ChatGPT 也会自动生效；不需要的话关掉开关，或者直接点 **卸载主题** 一起清掉并恢复原样。

> 首次打开如遇未签名提示，在「系统设置 → 隐私与安全性」点「仍要打开」即可。

## 自己编译

```bash
git clone https://github.com/ALing-lab/CodexGlassTheme.git
cd CodexGlassTheme
./scripts/build.sh
```

## 来源与许可

- 默认壁纸 `Resources/white-dragon.jpg` 来自 [DreamSkin.cc](https://dreamskin.cc/gallery) 上的主题「白龙 · 柔光」（作者 `DaiNaAuToMan`），遵循 **CC BY-NC 4.0**，仅限个人非商业使用，详见 [ASSETS-LICENSE.md](ASSETS-LICENSE.md)。如有版权问题请提 Issue，会及时移除。
- CDP 注入和部分 DOM 适配参考了 [Fei-Away/Codex-Dream-Skin](https://github.com/Fei-Away/Codex-Dream-Skin)。
- 代码采用 [MIT License](LICENSE)。与 OpenAI 无关。
