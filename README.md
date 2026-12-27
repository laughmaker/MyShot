# MyShot

用 [Native Shell (NSH)](https://github.com/longbridge/nsh) 开发的桌面截图工具。框选区域后，在图上画箭头、写文字或为步骤加说明。拖动已添加的序号，松开鼠标就能接着写。滚动长截图时，旁边会显示已拼接的图像和新增像素。

## macOS

Apple Silicon 构建使用 Swift、AppKit、ScreenCaptureKit 和 Vision。可在菜单栏选择区域截图、贴图、识别文字、录制音视频或打开设置。按 `⌘ ,` 打开设置，`⌘ Q` 退出。区域截图的初始快捷键是 `Control A`，与其他软件冲突时可以改键或停用全局快捷键。

- 选区内按 `8` 加序号并输入说明。按回车确认说明，再按回车复制图片。按空格保存，按 `Esc` 取消。
- 滚动截图时让相邻画面保留部分相同内容。预览更新后再滚动，按 `E` 进入编辑器。
- 编辑器可另存为 `.myshot` 项目。项目保留原图、未裁剪区域、排版和图层。只分享处理结果时请导出图片。
- 首次截图时请授予屏幕录制权限。麦克风、摄像头和辅助功能分别用于声音、画中画和自动滚动等功能，按需启用。MyShot 使用独立应用标识、图库和设置。

## 从源码构建 macOS 版

需要 Apple Silicon Mac、[NSH 0.11.1](https://github.com/longbridge/nsh/releases/tag/v0.11.1)、macos-linker、Swift 6.4 工具链、相应 macOS SDK 和 Python 3.10 或更新版本。先把 `nsh` 加入 PATH。在仓库根目录执行以下命令。

```sh
nsh component add macos-linker
./macos/script/build.sh --check-offscreen
./script/package-macos.sh
```

构建脚本从系统符号生成 Mac 控件素材，并绘制独立的应用图标和设备外框。`--check-offscreen` 运行设置、引擎及包内通信测试。使用 `--check` 还会显示专用窗口，采集这些窗口的画面进行验证。测试使用单独的偏好域、剪贴板和样本目录。镜像输出到 `release/`。

## 数据和第三方组件

截图历史默认关闭。macOS 的本机 OCR 使用 Vision。手动选用云端 OCR、云翻译或网页翻译时，相应服务会收到图片或文字。拼接状态保留在应用内时，长图走本机识别。第三方服务密钥由用户自行配置，保存在系统钥匙串中。请避免将含有敏感信息的内容发给在线服务。

MyShot 是独立项目。NSH 的版权声明和 Apache 2.0 许可见 [第三方许可](third_party/NSH-LICENSE-APACHE.txt)。
