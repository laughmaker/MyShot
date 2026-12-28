# MyShot

用 [Native Shell (NSH)](https://github.com/longbridge/nsh) 开发的桌面截图工具。框选区域后，在图上画箭头、写文字或为步骤加说明。拖动已添加的序号，松开鼠标就能接着写。滚动长截图时，旁边会显示已拼接的图像和新增像素。

## 下载与安装

从 [GitHub Releases](https://github.com/laughmaker/MyShot/releases/latest) 下载对应的安装包和 `SHA256SUMS.txt`。请先比对 SHA-256，再打开安装包。

| 系统 | 安装包 | 安装方法 |
| --- | --- | --- |
| macOS · Apple Silicon | [DMG](https://github.com/laughmaker/MyShot/releases/download/v0.4.3/MyShot-0.4.3-macOS-arm64.dmg) | 将 MyShot 拖入「应用程序」。最低声明为 macOS 14，测试机器运行 macOS 27。 |
| Windows · x64 | [Setup.exe](https://github.com/laughmaker/MyShot/releases/download/v0.4.3/MyShot-0.4.3-Windows-x64-Setup.exe) | 按向导为当前用户安装，在开始菜单打开 MyShot。已包含 Python 和图片处理依赖。 |
| Linux · amd64 | [DEB](https://github.com/laughmaker/MyShot/releases/download/v0.4.3/MyShot-0.4.3-Linux-amd64.deb) | 在 Ubuntu 24.04 的下载目录运行 `sudo apt install ./MyShot-0.4.3-Linux-amd64.deb`，再从应用菜单启动。 |

macOS 应用采用 ad hoc 签名，未经 Apple 公证。Windows 安装包未经 Authenticode 签名。系统可能提示开发者无法验证或阻止启动。仅在确认来源和校验值后安装，无需关闭系统安全防护。

![Mac 版步骤标注效果，使用本地生成的示例内容](examples/steps.png)

## macOS

Apple Silicon 构建使用 Swift、AppKit、ScreenCaptureKit 和 Vision。可在菜单栏选择区域截图、贴图、识别文字、录制音视频或打开设置。按 `⌘ ,` 打开设置，`⌘ Q` 退出。区域截图的初始快捷键是 `Control A`，与其他软件冲突时可以改键或停用全局快捷键。

- 选区内按 `8` 加序号并输入说明。按回车确认说明，再按回车复制图片。按空格保存，按 `Esc` 取消。
- 复制或保存截图成功时，会播放一段[上扬的双音提示](macos/assets/CaptureSuccess.wav)。同时保存和复制只响一次。取消、输出失败或历史副本写入失败时保持安静。可在「设置 → 截图 → 偏好设置」关闭「截图时播放音效」。
- 框选正文后按 `S` 纵向长截图或 `H` 横向长截图。手动滚动时让相邻画面保留重叠，按 `E` 进入编辑器。
- 点击选区中央的「自动滚轮」后，指针会留在原位。移出选区暂停，移回原窗口并停稳后继续。若从工具栏启动，先把指针移入选区。点「停止滚轮」可随时停止。
- 编辑器可另存为 `.myshot` 项目。项目保留原图、未裁剪区域、排版和图层。只分享处理结果时请导出图片。
- 首次截图时请授予「屏幕与系统音频录制」权限。自动滚轮需要「辅助功能」，录音和画中画按需启用麦克风、摄像头。升级后如果「MyShot 设置 → 通用」显示未授权，请在「系统设置 → 隐私与安全性」中重新允许 MyShot，然后退出并重新打开应用。

[查看用合成画面制作的长图预览](examples/scroll-preview.png)

## Windows 与 Linux

打开启动面板，选择「区域截图」「全屏截图」或「打开图片」。按需启用 `Ctrl Shift A` 全局快捷键。延时可以选择立即、3 秒或 5 秒。启动面板默认保持可见，可开启「截图时隐藏本窗口」。

![Ubuntu 24.04 启动面板](examples/linux.png)

- **标注**支持矩形、椭圆、箭头、画笔、马赛克、文字和序号。按 `8` 后点选位置，输入说明后按回车。重新拖动同一个序号可以继续输入。用 `Ctrl Z`、`Ctrl Y` 撤销或重做。回车复制，`Ctrl S` 保存 PNG 或 JPEG。
- **滚动长截图**支持手动向下拼接。框选正文，避开固定栏，向下滚动后按「继续截取」。预览会显示尺寸和累计增量。相邻画面应有足够重叠，拼接完成后请检查接缝。
- **置顶贴图**可以拖动。双击或右击贴图关闭并回到编辑器。**录制 GIF** 在选区确认后再由用户启动，最长 10 秒，画面最多 1000 × 800 像素。
- **本机识字**可选用 Tesseract，支持已安装的简体中文、繁体中文和英文语言包。Windows 版从 `Program Files` 下的 `Tesseract-OCR` 目录加载程序。Ubuntu 可用 `sudo apt install tesseract-ocr tesseract-ocr-chi-sim` 安装。

Windows 当前截取主显示器。Linux 优先使用 X11。Wayland 通过桌面门户逐次申请截图，需桌面提供对应服务和 XWayland，可能在系统图片目录留下门户创建的文件。Wayland 下不提供连续 GIF 录制。全局快捷键的可用性受桌面环境和键位占用情况影响。

本版的音视频录制、云服务与翻译、可编辑项目、自动滚动和横向长截图仅在 macOS 提供。Windows 和 Linux 的标注编辑器使用 Tk 和 Pillow，交互和工具范围与 Mac 版有差异。

## 从源码构建 macOS 版

需要 Apple Silicon Mac、[NSH 0.11.1](https://github.com/longbridge/nsh/releases/tag/v0.11.1)、macos-linker、Swift 6.4 工具链、相应 macOS SDK 和 Python 3.10 或更新版本。先把 `nsh` 加入 PATH。在仓库根目录执行以下命令。

```sh
nsh component add macos-linker
./macos/script/build.sh --check-offscreen
./script/package-macos.sh
```

三端共用[铅笔应用图标](desktop/AppIcon.png)。Mac 构建时会复制这份原图，并从系统符号生成控件素材。[菜单栏图标](macos/assets/tray.svg)使用单色矢量图，随菜单栏文字变色。`--check-offscreen` 运行设置、引擎及包内通信测试。使用 `--check` 还会显示专用窗口，采集这些窗口的画面进行验证。测试使用单独的偏好域、剪贴板和样本目录。镜像输出到 `release/`。

## 从源码构建 Windows 和 Linux 版

在目标操作系统上使用干净的工作树，安装对应架构的 NSH 0.11.1。依赖版本、安装命令和测试步骤见 [桌面构建工作流](.github/workflows/desktop.yml)。工作流仅有仓库读取权限，下载的 NSH 工具会先核对 SHA-256。

- Windows 使用 Python 3.12、Pillow 13.0.0、PyInstaller 6.22.3 和 Inno Setup 6。运行 `python script/package-desktop.py`。
- Ubuntu 24.04 使用发行版的 Python、Tk、Pillow、GTK 4 和 WebKitGTK 6。运行 `/usr/bin/python3 script/package-desktop.py`。

安装包在 `release/` 目录。`desktop/selftest.py` 以合成图验证标注、撤销、重复帧、稀疏文字的长图拼接和文件读回。安装测试会在 GitHub 的临时虚拟机运行。Linux 的端到端测试使用独立 Xvfb 显示器及其剪贴板。

## 数据和第三方组件

截图历史默认关闭。macOS 的本机 OCR 使用 Vision。手动选用云端 OCR、云翻译或网页翻译时，相应服务会收到图片或文字。拼接状态保留在应用内时，长图走本机识别。第三方服务密钥由用户自行配置，保存在系统钥匙串中。请避免将含有敏感信息的内容发给在线服务。

MyShot 是独立项目。NSH 的版权声明和 Apache 2.0 许可见 [第三方许可](third_party/NSH-LICENSE-APACHE.txt)。
