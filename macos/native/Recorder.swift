import AVFoundation
import AVKit
import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

// Session start/stop must be ordered and must not block the main thread.
nonisolated final class CameraLifecycle: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.laughmaker.myshot.camera", qos: .userInitiated)
    private let session: AVCaptureSession
    init(_ capture: AVCaptureSession) { session = capture }
    func start() { queue.async { self.session.startRunning() } }
    func stop() { queue.async { self.session.stopRunning() } }
}
final class Recorder {
    enum Phase { case idle, preparing, live, paused, finishing }
    var phase = Phase.idle { didSet { if kind == "audio" { audioWindow?.update(phase) } } }
    var active: Bool { phase != .idle }
    var hud: FloatPanel?, audioWindow: AudioWindow?, cameraPanel: FloatPanel?, inkPanel: FloatPanel?,
        movieWindow: NSWindow?
    var selectedInput: SelectedInput?
    var modifierGuide: ModifierGuide?
    var inkRefresh: Task<Void, Never>?, clickGuide: ClickGuide?
    static func pixelSize(rect: CGRect, scale: CGFloat) -> CGSize {
        let factor = min(scale, 4096 / max(1, rect.width), 2304 / max(1, rect.height))
        return CGSize(
            width: max(4, Int(rect.width * factor) / 2 * 2), height: max(4, Int(rect.height * factor) / 2 * 2)
        )
    }
    var applicationSound: SCStream?
    var singleWindow = false
    var capture: SCStream?, writer: MediaWriter?, microphone: AVAudioRecorder?, camera: CameraLifecycle?
    var clock: Timer?, started = 0.0, accumulated = 0.0, serial = 0, quitting = false
    var elapsed: Double { accumulated + (phase == .live ? max(0, CACurrentMediaTime() - started) : 0) }
    var screen: NSScreen?, area = CGRect.zero, kind = "", options = Preferences()
    let drafts = RecordingDrafts()
    var spaceCheckedAt = 0, warnedLowSpace = false
    var folder: URL?, destination: URL?, base: URL?, micFile: URL?
    let label = NSTextField(labelWithString: "")
    var pauseButton: ActionButton?, inkButton: ActionButton?
    func audioPanel() {
        if audioWindow == nil { audioWindow = AudioWindow(owner: self) }
        audioWindow?.show()
    }
    func start(
        screen: NSScreen, rect: CGRect, kind: String, mic: Bool? = nil, system: Bool? = nil,
        inputID: String? = nil,
        settings: Preferences? = nil, window: SCWindow? = nil
    ) {
        guard !active else {
            engine.tip("已有录制任务")
            return
        }
        self.screen = screen
        self.area = rect
        self.kind = kind
        options = settings ?? prefs
        singleWindow = window != nil
        serial += 1
        let id = serial
        phase = .preparing
        accumulated = 0
        let audio = kind == "audio"
        let gif = kind == "gif"
        let pcm =
            audio
            && (["AIFF", "WAV"].contains(options.text("audioFormat")) || options.flag("audioMono")
                || options.int("audioVolume", 100) != 100)
        let withMic = mic ?? (!gif && options.flag("mic"))
        let withSystem = system ?? (!gif && options.flag("systemAudio"))
        let cameraOn = !singleWindow && kind == "record" && options.flag("camera")
        if !audio {
            audioWindow?.panel.orderOut(nil)
            controls()
        }
        event("recording", "preparing")
        Task { [self] in
            do {
                if withMic {
                    guard await AVCaptureDevice.requestAccess(for: .audio) else {
                        throw ShotError("请允许 MyShot 使用麦克风，或取消勾选麦克风。")
                    }
                    guard serial == id else { return }
                }
                if withMic && (audio || settings != nil) {
                    UserDefaults.standard.set(inputID, forKey: audio ? "audioMicID" : "videoMicID")
                }
                if cameraOn {
                    guard await AVCaptureDevice.requestAccess(for: .video) else {
                        throw ShotError("请允许 MyShot 使用摄像头，或关闭画中画。")
                    }
                }
                guard serial == id else { return }
                if !audio || withSystem {
                    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                        throw ShotError("录制屏幕或系统声音需要屏幕录制权限。")
                    }
                }
                let ext = audio ? options.text("audioFormat", "M4A") : gif ? "gif" : "mp4"
                let output = try options.output(audio ? "audioDir" : "videoDir", audio ? "录音" : "录屏", ext)
                destination = output
                let dir = try drafts.begin()
                spaceCheckedAt = 0
                warnedLowSpace = false
                folder = dir
                if withMic {
                    let url = dir.appendingPathComponent(
                        pcm ? (inputID == nil ? "microphone.caf" : "microphone.mov") : "microphone.m4a")
                    micFile = url
                    if let inputID {
                        selectedInput = try SelectedInput(id: inputID, url: url)
                    } else {
                        let rec = try AVAudioRecorder(
                            url: url, settings: pcm ? MediaTool.pcm() : MediaTool.aac)
                        guard rec.prepareToRecord() else { throw ShotError("麦克风初始化失败。") }
                        microphone = rec
                    }
                }
                if cameraOn { try openCamera(screen, rect) }
                if !audio || withSystem {
                    try await Task.sleep(for: .milliseconds(180))
                    guard serial == id else { return }
                    let content = try await SCShareableContent.excludingDesktopWindows(
                        false, onScreenWindowsOnly: true)
                    guard serial == id else { return }
                    guard let display = content.displays.first(where: { $0.displayID == screen.displayID })
                    else {
                        throw ShotError("找不到要录制的显示器。")
                    }
                    let exclude = content.windows.filter {
                        $0.windowID == CGWindowID(self.hud?.windowNumber ?? 0)
                    }
                    let filter: SCContentFilter
                    var soundFilter: SCContentFilter?
                    var pixelsRect = rect
                    if let window {
                        guard
                            let live = content.windows.first(where: {
                                $0.windowID == window.windowID
                                    && $0.owningApplication?.processID == window.owningApplication?.processID
                            }), let app = live.owningApplication
                        else { throw ShotError("所选窗口已关闭。请重新选择窗口。") }
                        filter = SCContentFilter(desktopIndependentWindow: live)
                        pixelsRect = live.frame
                        if withSystem {
                            soundFilter = SCContentFilter(
                                display: display, including: [app], exceptingWindows: [])
                        }
                    } else {
                        filter = SCContentFilter(display: display, excludingWindows: exclude)
                    }
                    let config = SCStreamConfiguration()
                    let fps = max(1, min(60, options.int(gif ? "gifFPS" : "fps", gif ? 10 : 30)))
                    let scale =
                        gif
                        ? screen.backingScaleFactor * options.number("gifScale", 100) / 100
                        : options.text("quality") == "标清" ? 1 : screen.backingScaleFactor
                    let pixels = Self.pixelSize(rect: pixelsRect, scale: scale)
                    let width = Int(pixels.width)
                    let height = Int(pixels.height)
                    config.width = width
                    config.height = height
                    config.queueDepth = 5
                    config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(audio ? 1 : fps))
                    config.showsCursor = !audio && options.flag(gif ? "gifCursor" : "recordCursor", true)
                    config.pixelFormat = kCVPixelFormatType_32BGRA
                    config.capturesAudio = withSystem && window == nil
                    config.excludesCurrentProcessAudio = true
                    config.sampleRate = 48000
                    config.channelCount = 2
                    if !audio {
                        if window != nil {
                            config.ignoreShadowsSingleWindow = true
                        } else {
                            config.sourceRect = CGRect(
                                x: rect.minX, y: screen.frame.height - rect.maxY, width: rect.width,
                                height: rect.height
                            )
                        }
                        if #available(macOS 15.0, *) {
                            config.showMouseClicks =
                                window != nil && options.flag(gif ? "gifClicks" : "clicks", true)
                        }
                    }
                    let url = dir.appendingPathComponent(
                        audio ? (pcm ? "system.mov" : "system.m4a") : "screen.mp4")
                    base = url
                    let feed = try MediaWriter(
                        url: url, size: audio ? nil : CGSize(width: width, height: height), audio: withSystem,
                        fps: fps, high: options.text("quality") == "超清")
                    writer = feed
                    feed.onFailure = { [weak self] detail in
                        Task { @MainActor in
                            guard let self, self.serial == id, self.phase == .live || self.phase == .paused
                            else {
                                return
                            }
                            self.stop()
                            engine.tip("录制已中断，\(detail)")
                        }
                    }
                    let stream = SCStream(filter: filter, configuration: config, delegate: feed)
                    if !audio {
                        try stream.addStreamOutput(feed, type: .screen, sampleHandlerQueue: feed.queue)
                    }
                    if let soundFilter {
                        let sound = SCStreamConfiguration()
                        sound.capturesAudio = true
                        sound.excludesCurrentProcessAudio = true
                        sound.sampleRate = 48000
                        sound.channelCount = 2
                        sound.width = 4
                        sound.height = 4
                        sound.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                        let input = SCStream(filter: soundFilter, configuration: sound, delegate: feed)
                        try input.addStreamOutput(feed, type: .audio, sampleHandlerQueue: feed.queue)
                        applicationSound = input
                    } else if withSystem {
                        try stream.addStreamOutput(feed, type: .audio, sampleHandlerQueue: feed.queue)
                    }
                    capture = stream
                }
                let delay = audio ? 0 : max(0, options.int(gif ? "gifDelay" : "recordDelay", 3))
                for n in (0..<delay).reversed() {
                    guard serial == id else { return }
                    label.stringValue = "\(n+1) 秒后开始"
                    try await Task.sleep(for: .seconds(1))
                }
                guard serial == id else { return }
                if let input = selectedInput {
                    try await input.start()
                    guard serial == id else {
                        await input.stop()
                        return
                    }
                }
                if let input = applicationSound {
                    try await input.startCapture()
                    guard serial == id else {
                        try? await input.stopCapture()
                        return
                    }
                }
                if let stream = capture {
                    try await stream.startCapture()
                    if serial != id {
                        try? await stream.stopCapture()
                        return
                    }
                }
                if let microphone, !microphone.record() { throw ShotError("麦克风启动失败。") }
                if !singleWindow && kind == "record" && options.flag("modifiers") && rect.width > 178
                    && rect.height > 72
                {
                    modifierGuide = ModifierGuide(
                        in: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), options: options)
                }
                if !audio && !singleWindow && options.flag(gif ? "gifClicks" : "clicks", true) {
                    clickGuide = ClickGuide(
                        in: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), options: options,
                        hud: hud)
                    clickGuide?.start()
                }
                phase = .live
                started = CACurrentMediaTime()
                event("recording", kind)
                pauseButton?.isEnabled = true
                inkButton?.isEnabled = !singleWindow
                if singleWindow { inkButton?.toolTip = "独立窗口录制不包含屏幕浮层" }
                tick()
                let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.tick() }
                }
                RunLoop.main.add(t, forMode: .common)
                clock = t
            } catch {
                if serial == id {
                    if let input = applicationSound {
                        try? await input.stopCapture()
                        guard serial == id else { return }
                        applicationSound = nil
                    }
                    if let stream = capture { try? await stream.stopCapture() }
                    guard serial == id else { return }
                    reset()
                    fail(error.localizedDescription)
                }
            }
        }
    }
    func controls() {
        guard let screen else { return }
        let audio = kind == "audio"
        let p = floatingControls(
            CGSize(width: audio ? 270 : 350, height: 48), on: screen, near: audio ? nil : area)
        hud = p
        label.frame = CGRect(x: 14, y: 13, width: 110, height: 21)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.stringValue = "准备中…"
        label.textColor = .systemRed
        p.contentView?.controls.addSubview(label)
        let pause = ActionButton("暂停") { [weak self] in self?.pauseOrResume() }
        pauseButton = pause
        pause.isEnabled = false
        pause.frame = CGRect(x: 120, y: 9, width: 68, height: 30)
        p.contentView?.controls.addSubview(pause)
        if !audio {
            let ink = ActionButton("标注") { [weak self] in self?.toggleInk() }
            inkButton = ink
            ink.isEnabled = false
            ink.frame = CGRect(x: 190, y: 9, width: 74, height: 30)
            p.contentView?.controls.addSubview(ink)
        }
        let stop = ActionButton("停止", symbol: "stop.fill") { [weak self] in self?.stop() }
        stop.frame = CGRect(x: audio ? 188 : 266, y: 9, width: 76, height: 30)
        stop.contentTintColor = .systemRed
        p.contentView?.controls.addSubview(stop)
        p.orderFrontRegardless()
    }
    func tick() {
        guard phase == .live || phase == .paused else { return }
        let t = Int(elapsed)
        if phase == .live && t - spaceCheckedAt >= 10 && !warnedLowSpace {
            spaceCheckedAt = t
            if let remaining = drafts.remaining(seconds: elapsed, files: [base, micFile].compactMap({ $0 })),
                remaining < 120
            {
                warnedLowSpace = true
                engine.tip("按当前速度估算，磁盘不足以再录两分钟，请尽快结束录制")
            }
        }
        label.stringValue =
            (phase == .paused ? "Ⅱ  " : "●  ")
            + String(format: "%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
        if kind == "audio" {
            audioWindow?.timer.stringValue = String(format: "%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
        }
        let maxSeconds = kind == "gif" ? 60 : kind == "audio" ? 0 : options.int("maxTime") * 60
        if maxSeconds > 0 && t >= maxSeconds { stop() }
    }
    func pauseOrResume() {
        if phase == .live {
            accumulated = elapsed
            phase = .paused
            writer?.pause(true)
            selectedInput?.writer.pause(true)
            microphone?.pause()
            pauseButton?.title = "继续"
            event("recording", "paused")
        } else if phase == .paused {
            started = CACurrentMediaTime()
            phase = .live
            writer?.pause(false)
            selectedInput?.writer.pause(false)
            microphone?.record()
            pauseButton?.title = "暂停"
            event("recording", kind)
        } else if !active {
            engine.tip("当前没有正在录制的内容")
        }
        tick()
    }
    // Stop both writers even if either one reports zero samples or an encoder error.
    // A good microphone track can rescue an audio recording, but cannot stand in for video.
    func finishTracks(duration: Double, microphoneWriter: MediaWriter?) async throws
        -> (sources: [URL], missing: [String])
    {
        let needsVideo = kind != "audio"
        let tracks: [(url: URL?, sink: MediaWriter?, name: String, type: AVMediaType)] = [
            (base, writer, needsVideo ? "录屏画面" : "系统声音", needsVideo ? .video : .audio),
            (micFile, microphoneWriter, "麦克风声音", .audio),
        ]
        var sources = [URL](), missing = [String](), errors = [String]()
        var hasVideo = false
        for track in tracks where track.url != nil || track.sink != nil {
            do {
                try await track.sink?.finish(duration: duration)
                guard let url = track.url else { throw ShotError("录制文件路径丢失。") }
                let asset = AVURLAsset(url: url)
                guard let stream = try await asset.loadTracks(withMediaType: track.type).first,
                      try await stream.load(.timeRange).duration.seconds > 0
                else { throw ShotError("未收到有效样本。") }
                if track.type == .video {
                    hasVideo = true
                    if track.sink?.sound != nil {
                        let audio = try? await asset.loadTracks(withMediaType: .audio).first
                        let seconds = try? await audio?.load(.timeRange).duration.seconds
                        if (seconds ?? 0) <= 0 { missing.append("系统声音") }
                    }
                }
                sources.append(url)
            } catch {
                missing.append(track.name)
                errors.append("\(track.name)无法写入。\(error.localizedDescription)")
            }
        }
        guard !sources.isEmpty, !needsVideo || hasVideo else {
            throw ShotError(errors.isEmpty ? "没有可导出的录制内容。" : errors.joined(separator: "\n"))
        }
        return (sources, missing)
    }
    func stop(quit: Bool = false) {
        quitting = quitting || quit
        if phase == .finishing { return }
        if phase == .idle || phase == .preparing {
            serial += 1
            reset()
            return
        }
        let duration = elapsed
        phase = .finishing
        clock?.invalidate()
        microphone?.stop()
        label.stringValue = "正在导出…"
        hud?.contentView?.controls.subviews.compactMap { $0 as? NSButton }.forEach { $0.isEnabled = false }
        closeExtras()
        event("recording", "finishing")
        Task {
            do {
                if let input = applicationSound {
                    try? await input.stopCapture()
                    applicationSound = nil
                }
                if let stream = capture { try? await stream.stopCapture() }
                let input = selectedInput
                await input?.stop()
                selectedInput = nil
                let (sources, missing) = try await finishTracks(duration: duration, microphoneWriter: input?.writer)
                guard let folder, let destination, let first = sources.first else { throw ShotError("文件路径丢失。") }
                let local = folder.appendingPathComponent("output." + destination.pathExtension)
                if kind == "gif" {
                    do {
                        try await MediaTool.gif(first, to: local, fps: max(1, options.int("gifFPS", 10)))
                    } catch {
                        let leaving = quitting
                        reset(preserve: true)
                        if !leaving,
                            alert(
                                "GIF 转换失败，已保留 MP4 原视频", "\(error.localizedDescription)\n\(first.path)",
                                approve: "在访达中查看")
                        {
                            NSWorkspace.shared.activateFileViewerSelecting([first])
                        }
                        return
                    }
                } else if kind == "audio"
                    && (["wav", "aiff"].contains(destination.pathExtension) || options.flag("audioMono")
                        || options.int("audioVolume", 100) != 100)
                {
                    try await MediaTool.exportPCM(
                        sources, to: local, mono: options.flag("audioMono"),
                        volume: options.int("audioVolume", 100))
                } else {
                    var mixed = first
                    if sources.count > 1 {
                        mixed = folder.appendingPathComponent(kind == "audio" ? "mixed.m4a" : "mixed.mp4")
                        try await MediaTool.mix(sources, into: mixed, video: kind != "audio")
                    }
                    try FileManager.default.copyItem(at: mixed, to: local)
                }
                var finalURL = destination
                if !quitting && options.flag(kind == "audio" ? "askAudio" : "askVideo") {
                    activate()
                    let save = NSSavePanel()
                    save.nameFieldStringValue = destination.lastPathComponent
                    save.directoryURL = destination.deletingLastPathComponent()
                    save.canCreateDirectories = true
                    if let format = UTType(filenameExtension: destination.pathExtension) {
                        save.allowedContentTypes = [format]
                    }
                    if save.runModal() == .OK, let target = save.url {
                        finalURL = target
                    } else {
                        reset(preserve: true)
                        engine.tip("录制草稿已保留")
                        NSWorkspace.shared.activateFileViewerSelecting([local])
                        return
                    }
                }
                if finalURL != destination && FileManager.default.fileExists(atPath: finalURL.path) {
                    _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: local)
                } else {
                    try FileManager.default.copyItem(at: local, to: finalURL)
                }
                let action = kind == "audio" ? options.text("afterAudio") : options.text("afterRecord")
                let video = kind == "record"
                reset(
                    preserve: finalURL.deletingLastPathComponent().resolvingSymlinksInPath()
                        == folder.resolvingSymlinksInPath())
                if missing.isEmpty {
                    engine.tip("已保存 \(finalURL.lastPathComponent)")
                } else {
                    engine.tip("已保存 \(finalURL.lastPathComponent)，缺少\(missing.joined(separator: "、"))")
                }
                switch action {
                case "自动播放": NSWorkspace.shared.open(finalURL)
                case "打开路径": NSWorkspace.shared.activateFileViewerSelecting([finalURL])
                case "打开编辑器": if video { editor(finalURL) } else { NSWorkspace.shared.open(finalURL) }
                default: break
                }
            } catch {
                let dir = folder
                reset(preserve: true)
                fail("未能完成录制。\(error.localizedDescription)\n原始片段保留在 \(dir?.path ?? "临时目录")。")
            }
        }
    }
    func closeExtras() {
        modifierGuide?.close()
        modifierGuide = nil
        cameraPanel?.orderOut(nil)
        cameraPanel = nil
        camera?.stop()
        camera = nil
        endInk()
        clickGuide?.close()
        clickGuide = nil
    }
    func reset(preserve: Bool = false) {
        if let input = selectedInput {
            Task { await input.stop() }
            selectedInput = nil
        }
        clock?.invalidate()
        clock = nil
        microphone?.stop()
        microphone = nil
        closeExtras()
        if let sound = applicationSound { Task { try? await sound.stopCapture() } }
        applicationSound = nil
        singleWindow = false
        capture = nil
        writer = nil
        hud?.orderOut(nil)
        hud = nil
        label.removeFromSuperview()
        pauseButton = nil
        inkButton = nil
        if let dir = folder, !preserve { drafts.discardCompleted(dir) }
        folder = nil
        micFile = nil
        base = nil
        destination = nil
        phase = .idle
        event("recording", "")
        if quitting {
            event("finished")
            quitting = false
        }
    }
    func openCamera(_ screen: NSScreen, _ rect: CGRect) throws {
        let session = AVCaptureSession()
        let id = options.text("cameraID")
        let selected = id.isEmpty ? AVCaptureDevice.default(for: .video) : AVCaptureDevice(uniqueID: id)
        guard let device = selected, device.hasMediaType(.video) else { throw ShotError("未检测到所选摄像头。") }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw ShotError("摄像头不可用。") }
        session.addInput(input)
        camera = CameraLifecycle(session)
        let shape = options.text("cameraShape")
        let size = options.text("cameraSize")
        let diameter: CGFloat = size == "特大" ? 440 : size == "小" ? 150 : size == "大" ? 320 : 222
        let aspect: CGFloat = shape == "竖向 5∶7" ? 7.0 / 5.0 : ["圆形", "方形"].contains(shape) ? 1 : 9.0 / 16.0
        let w = min(diameter, rect.width * 0.45, rect.height * 0.72 / aspect)
        let h = w * aspect
        let r = CGRect(
            x: screen.frame.minX + rect.maxX - w - 14, y: screen.frame.minY + rect.minY + 14, width: w,
            height: h
        ).bounded(rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
        let p = FloatPanel(
            contentRect: r, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = CGRect(origin: .zero, size: r.size)
        layer.cornerRadius = shape == "圆形" ? w / 2 : ["矩形", "方形"].contains(shape) ? 0 : 14
        layer.masksToBounds = true
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = options.flag("cameraMirror", true)
        }
        p.contentView?.wantsLayer = true
        p.contentView?.layer?.addSublayer(layer)
        p.orderFrontRegardless()
        cameraPanel = p
        camera?.start()
    }
    func editor(_ url: URL) {
        let w = makeUtilityWindow("剪辑录屏", size: CGSize(width: 780, height: 520))
        movieWindow = w
        let view = AVPlayerView(frame: CGRect(x: 0, y: 56, width: 780, height: 464))
        let player = AVPlayer(url: url)
        view.player = player
        view.autoresizingMask = [.width, .height]
        w.contentView?.addSubview(view)
        let button = ActionButton("裁剪并另存…") { [weak view] in
            guard let view, view.canBeginTrimming else { return }
            view.beginTrimming { result in
                guard result == .okButton else { return }
                Task { @MainActor in
                    guard let item = player.currentItem else { return }
                    let save = NSSavePanel()
                    save.allowedContentTypes = [.mpeg4Movie]
                    save.nameFieldStringValue = "剪辑.mp4"
                    guard save.runModal() == .OK, let dst = save.url else { return }
                    let start =
                        item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : CMTime.zero
                    let end =
                        item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
                    do {
                        try await MediaTool.export(
                            item.asset, to: dst, video: true, range: CMTimeRange(start: start, end: end))
                        engine.tip("已另存剪辑")
                    } catch { fail(error.localizedDescription) }
                }
            }
        }
        button.frame = CGRect(x: 616, y: 12, width: 150, height: 32)
        button.autoresizingMask = [.minXMargin]
        button.useGlassBezel()
        w.contentView?.addSubview(button)
        activate()
        w.makeKeyAndOrderFront(nil)
    }
}
