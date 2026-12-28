import AVFoundation
import AppKit
import ApplicationServices
import ScreenCaptureKit
import UniformTypeIdentifiers

struct Preferences {
    var raw: [String: Any] = [:]
    func flag(_ key: String, _ fallback: Bool = false) -> Bool { raw[key] as? Bool ?? fallback }
    func text(_ key: String, _ fallback: String = "") -> String { raw[key] as? String ?? fallback }
    func int(_ key: String, _ fallback: Int = 0) -> Int { (raw[key] as? NSNumber)?.intValue ?? fallback }
    func number(_ key: String, _ fallback: Int = 0) -> CGFloat { CGFloat(int(key, fallback)) }
    var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/io.github.laughmaker.myshot/Images", isDirectory: true)
    func output(_ key: String, _ label: String, _ ext: String) throws -> URL {
        let dir: FileManager.SearchPathDirectory =
            key == "videoDir" ? .moviesDirectory : key == "audioDir" ? .musicDirectory : .desktopDirectory
        let fm = FileManager.default
        let root =
            text(key).isEmpty
            ? try fm.url(for: dir, in: .userDomainMask, appropriateFor: nil, create: true)
            : URL(fileURLWithPath: text(key), isDirectory: true)
        guard (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw ShotError("保存位置不存在，请在偏好设置中重新选择。")
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        let name = "\(label) \(formatter.string(from:Date()))"
        var file = root.appendingPathComponent(name).appendingPathExtension(ext.lowercased())
        var count = 1
        while fm.fileExists(atPath: file.path) {
            count += 1
            file = root.appendingPathComponent("\(name) (\(count))").appendingPathExtension(ext.lowercased())
        }
        return file
    }
}
nonisolated struct ShotError: LocalizedError {
    let explanation: String
    init(_ text: String) { explanation = text }
    var errorDescription: String? { explanation }
}

func event(_ key: String, _ value: String = "", flags: [String: Bool]? = nil) {
    guard !CommandLine.arguments.contains("--self-test") else { return }
    var payload: [String: Any] = ["event": key, "value": value]
    if let flags { payload["flags"] = flags }
    if key == "hello" || key == "permissions" || key == "display" {
        payload["display"] = DisplayOptions.current.flags
    }
    if var data = try? JSONSerialization.data(withJSONObject: payload) {
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
}
func activate() { NSApp.activate(ignoringOtherApps: true) }
func alert(_ title: String, _ detail: String, approve: String? = nil) -> Bool {
    activate()
    let dialog = NSAlert()
    dialog.messageText = title
    dialog.informativeText = detail
    dialog.addButton(withTitle: approve ?? "好")
    if approve != nil { dialog.addButton(withTitle: "取消") }
    dialog.window.level = .popUpMenu
    return dialog.runModal() == .alertFirstButtonReturn
}
func fail(_ text: String) {
    event("message", text)
    _ = alert("MyShot", text)
}
func copyText(_ text: String) {
    let pb = engine.pasteboard
    pb.clearContents()
    pb.setString(text, forType: .string)
}
extension NSPasteboard.PasteboardType {
    static let stitchedImage = Self("io.github.laughmaker.myshot.stitched-image")
}
@discardableResult
func copyImage(_ image: CGImage, file: URL? = nil, includeImage: Bool = true, stitched: Bool = false) -> Bool {
    guard includeImage || file != nil else { return false }
    let item = NSPasteboardItem()
    if includeImage {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]),
              item.setData(png, forType: .png) else { return false }
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
    }
    if let file, !item.setString(file.absoluteString, forType: .fileURL) { return false }
    if stitched { item.setString("1", forType: .stitchedImage) }
    let pb = engine.pasteboard
    pb.clearContents()
    return pb.writeObjects([item])
}
final class ActionButton: NSButton {
    private var invokeAction: (() -> Void)?
    var chosen = false, emphasized = false
    var tracksHighlight = false { didSet { updateTrackingAreas() } }
    private var hovering = false
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
            self.tracking = nil
        }
        guard tracksHighlight else { return }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        if tracksHighlight && isEnabled {
            let down = isHighlighted
            let rect = bounds.insetBy(dx: down ? 1.5 : 0.5, dy: down ? 1.5 : 0.5)
            let r = min(rect.height / 2, rect.width / 2, 16)
            if emphasized {
                fill(rect, NSColor(code: "#0666d5"), r)
            } else if chosen {
                fill(rect, .controlAccentColor.withAlphaComponent(0.2), r)
            }
            if hovering || down { fill(rect, .labelColor.withAlphaComponent(down ? 0.19 : 0.08), r) }
            if chosen {
                stroke(rect.insetBy(dx: 0.5, dy: 0.5), .controlAccentColor.withAlphaComponent(0.72), 1, r)
            }
        }
        super.draw(dirtyRect)
    }
    convenience init(_ text: String, symbol: String? = nil, action: @escaping () -> Void) {
        self.init(frame: .zero)
        title = text
        bezelStyle = .rounded
        target = self
        self.action = #selector(invoke)
        invokeAction = action
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: text) {
            image = img
            imagePosition = text.isEmpty ? .imageOnly : .imageLeading
        }
        sizeToFit()
    }
    @objc private func invoke() { invokeAction?() }
}
final class FloatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { !styleMask.contains(.nonactivatingPanel) }
}
func makeUtilityWindow(_ title: String, size: CGSize) -> NSWindow {
    let w = NSWindow(
        contentRect: CGRect(origin: .zero, size: size),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.title = title
    w.center()
    w.contentMinSize = size
    w.titlebarAppearsTransparent = true
    w.titlebarSeparatorStyle = .none
    let backdrop = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
    backdrop.material = .windowBackground
    backdrop.blendingMode = .behindWindow
    backdrop.state = .followsWindowActiveState
    w.contentView = backdrop
    return w
}
func screenAtCursor() -> NSScreen? {
    NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
}
extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
    func localRect(_ r: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(
            x: r.minX - frame.minX, y: primaryHeight - r.maxY - frame.minY, width: r.width, height: r.height)
    }
}

@main
final class Engine: NSObject, NSApplicationDelegate {
    static let shared = Engine()
    var preferences = Preferences()
    // Both the build tree and the app bundle put worker/ and assets/ side by side.
    static let captureSound: AVAudioPlayer? = {
        guard let executable = Bundle.main.executableURL else { return nil }
        let root = executable.deletingLastPathComponent().deletingLastPathComponent()
        return try? AVAudioPlayer(contentsOf: root.appendingPathComponent("assets/CaptureSuccess.wav"))
    }()
    var playCaptureSound: () -> Void = {
        guard let player = Engine.captureSound, !player.isPlaying else { return }
        player.currentTime = 0
        player.play()
    }
    var privateBoard: NSPasteboard?
    var pasteboard: NSPasteboard { privateBoard ?? .general }
    var selectionStore = UserDefaults.standard
    private var requestedDock: Bool?
    var overlays: [Overlay] = []
    var capturing = false
    var previous: (CGDirectDisplayID, CGRect)?
    var previousRecording: (CGDirectDisplayID, CGRect)?
    var selectedWindows: [SCWindow] = []
    var pinWindows: [PinPanel] = []
    var gallery: Gallery?
    var textPanel: TextPanel?
    var ocrRegion: ReadingRegion?
    var recorder = Recorder()
    private var previewGuide: ClickGuide?
    var scroller: LongShot?
    var toast: NSPanel?
    var token = 0
    var pinSource: PinPanel?
    lazy var shellChooser = ShellWindow()
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = shared
        if CommandLine.arguments.contains("--self-test") {
            Task { await SelfCheck.run() }
            app.run()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            while let line = readLine() { DispatchQueue.main.async { Engine.shared.handle(line) } }
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        }
        app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let bar = NSMenu()
        let edit = NSMenu(title: "编辑")
        let item = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        item.submenu = edit
        bar.addItem(item)
        for (name, sel, key) in [
            ("全选", "selectAll:", "a"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("剪切", "cut:", "x"),
            ("撤销", "undo:", "z"),
        ] { edit.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key) }
        NSApp.mainMenu = bar
        if !CommandLine.arguments.contains("--self-test") {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(displayChanged),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            event("hello", flags: access())
        }
    }
    @objc private func displayChanged() { event("display") }
    func access() -> [String: Bool] {
        [
            "screen": CGPreflightScreenCaptureAccess(),
            "mic": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            "camera": AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "access": AXIsProcessTrusted(),
        ]
    }
    func permit(_ key: String) async {
        switch key {
        case "mic": _ = await AVCaptureDevice.requestAccess(for: .audio)
        case "camera": _ = await AVCaptureDevice.requestAccess(for: .video)
        case "screen": _ = CGRequestScreenCaptureAccess()
        case "access": _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        default: break
        }
        event("permissions", flags: access())
        if access()[key] != true { event("message", "请在系统设置的「隐私与安全性」中授权，然后重新打开应用。") }
    }
    func handle(_ line: String) {
        guard let data = line.data(using: .utf8),
            let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let command = message["cmd"] as? String
        else { return }
        let path = message["path"] as? String ?? ""
        if let raw = message["options"] as? [String: Any] { preferences.raw = raw }
        #if MYSHOT_HOST_TEST
        // Only the disposable menu test helper is compiled with this flag. Acknowledge dispatch
        // without accessing a desktop, a clipboard, a user library, permissions or recording devices.
        if command != "config" && command != "check" {
            let channel = "io.github.laughmaker.myshot.test.command.\(getppid())"
            if command == "area" {
                SelfCheck.showHostFixture(channel)
            } else {
                DistributedNotificationCenter.default().postNotificationName(
                    .init(channel), object: command, userInfo: nil, deliverImmediately: true)
            }
            return
        }
        #endif
        switch command {
        case "config":
            textPanel?.syncOptions()
            let visible = preferences.flag("showDock", true)
            if requestedDock != visible {
                requestedDock = visible
                DistributedNotificationCenter.default().postNotificationName(
                    .init("io.github.laughmaker.myshot.dock.\(getppid())"), object: visible ? "show" : "hide",
                    userInfo: nil, deliverImmediately: true)
            }
            return
        case "example":
            let frame = CGRect(x: 0, y: 0, width: 760, height: 416)
            if let image = raster(
                frame.size, scale: 2,
                paint: {
                    NSGradient(starting: NSColor(code: "#67d0fa"), ending: NSColor(code: "#445ae0"))?.draw(
                        in: frame, angle: -55)
                    fill(frame.insetBy(dx: 48, dy: 50), NSColor.white.withAlphaComponent(0.94), 16)
                    printAt("MyShot", CGPoint(x: 94, y: 262), 38, NSColor(code: "#20202a"), bold: true)
                    printAt("在这张图片上试试标注。", CGPoint(x: 94, y: 214), 20, .darkGray)
                    printAt(
                        "1   矩形      4   箭头      7   文字      8   步骤", CGPoint(x: 94, y: 153), 16, .darkGray)
                    printAt("O   识别文字        T   贴图        Esc   退出", CGPoint(x: 94, y: 111), 16, .darkGray)
                    for (i, code) in ["#007aff", "#34c759", "#ff3b30"].enumerated() {
                        fill(
                            CGRect(x: 517 + CGFloat(i) * 44, y: 265, width: 32, height: 32),
                            NSColor(code: code), 16
                        )
                    }
                })
            {
                edit(image)
            }
        case "reset":
            if alert("恢复默认设置？", "将重置界面选项和快捷键，保留登录项、已存文件和系统权限。", approve: "恢复默认设置") {
                for key in [
                    "shotRect", "shotScreen", "recordRect", "recordScreen", "audioMicID", "videoMicID",
                ] { UserDefaults.standard.removeObject(forKey: key) }
                previous = nil
                previousRecording = nil
                ocrRegion = nil
                event("reset")
            }
        case "previewClick":
            guard !recorder.active, let screen = screenAtCursor() else { return }
            previewGuide?.close()
            let sample = ClickGuide(in: screen.frame, options: preferences, hud: nil)
            previewGuide = sample
            sample.show(NSEvent.mouseLocation)
            sample.start(preview: true)
        case "check": event("permissions", flags: access())
        case "permission": Task { await permit(path) }
        case "service", "removeService":
            Service(rawValue: path)?.configure(remove: command == "removeService")
        case "resetRegion":
            ocrRegion = nil
            tip("下次识别时请重新框选")
        case "drafts":
            do { NSWorkspace.shared.open(try recorder.drafts.prepare()) } catch {
                fail("无法打开录制恢复文件夹。\(error.localizedDescription)")
            }
        case "opener": chooseOpener()
        case "folder": revealFolder(path)
        case "historyUsage": reportHistoryUsage()
        case "disableHistory": disableHistory()
        case "file": openFile(URL(fileURLWithPath: path), asPin: !prefs.flag("openInEditor"))
        case "project":
            activate()
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [EditProject.type]
            panel.canChooseDirectories = false
            if panel.runModal() == .OK, let file = panel.url { loadProject(file) }
        case "edit":
            activate()
            let open = NSOpenPanel()
            open.allowedContentTypes = [.image]
            open.canChooseDirectories = false
            if open.runModal() == .OK, let file = open.url { openFile(file) }
        case "paste": pastePin()
        case "library", "history": openGallery(command)
        case "historyFolder":
            do { NSWorkspace.shared.open(try libraryDirectory("history")) } catch {
                fail(error.localizedDescription)
            }
        case "clearHistory": clearHistory()
        case "hide": togglePins()
        case "pause": recorder.pauseOrResume()
        case "ink": recorder.toggleInk()
        case "finish": recorder.stop(quit: true)
        case let id where ["record", "audio", "gif"].contains(id) && recorder.active: recorder.stop()
        case "audio": recorder.audioPanel()
        case "shell": shellChooser.show()
        case "area", "quick", "preset", "last", "under", "full", "delay", "color", "ocr", "translate",
            "record",
            "gif":
            request(command)
        default: break
        }
    }
    func tip(_ text: String) {
        if privateBoard != nil { return }
        event("message", text)
        toast?.orderOut(nil)
        guard let screen = screenAtCursor() else { return }
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.sizeToFit()
        let w = min(label.frame.width + 38, screen.visibleFrame.width - 24)
        let frame = NSRect(
            x: screen.visibleFrame.midX - w / 2, y: screen.visibleFrame.minY + 72, width: w, height: 40)
        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.hidesOnDeactivate = false
        let v = GlassSurface(
            frame: CGRect(origin: .zero, size: frame.size), radius: 20, interactive: false, floating: true)
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = CGRect(x: 19, y: 11, width: w - 38, height: 18)
        v.content.addSubview(label)
        panel.contentView = v
        panel.orderFrontRegardless()
        toast = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) { [weak panel] in panel?.orderOut(nil) }
    }
    func openFile(_ url: URL, asPin: Bool = false) {
        if ["myshot", "ishotnsh"].contains(url.pathExtension.lowercased()) {
            loadProject(url)
            return
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 32768,
                ] as CFDictionary)
        else {
            fail("无法打开这张图片。请选择 PNG、JPG、HEIC、TIFF 或 WebP 文件。")
            return
        }
        if asPin { newPin(image, stitched: url.isStitchedArchive) }
        else { edit(image, stitched: url.isStitchedArchive) }
    }
    func closeOverlays() {
        token += 1
        capturing = false
        for overlay in overlays { overlay.dismiss() }
        overlays = []
        selectedWindows = []
        pinSource = nil
    }
    func edit(_ image: CGImage, source: PinPanel? = nil, stitched: Bool = false) {
        guard let screen = screenAtCursor() else { return }
        closeOverlays()
        pinSource = source
        let isStitched = stitched || source?.stitched == true
        let view = Overlay(screen: screen, source: image, mode: isStitched ? "stitched" : "edit", windows: [])
        overlays = [view]
        view.present(active: true)
    }
    func remember(_ rect: CGRect, screen: NSScreen, recording: Bool = false, store: UserDefaults? = nil)
    {
        let store = store ?? selectionStore
        if recording {
            previousRecording = (screen.displayID, rect)
        } else {
            previous = (screen.displayID, rect)
        }
        let prefix = recording ? "record" : "shot"
        store.set(Int(screen.displayID), forKey: prefix + "Screen")
        store.set(NSStringFromRect(rect), forKey: prefix + "Rect")
    }
    func loadSelection(recording: Bool, store: UserDefaults? = nil) -> (CGDirectDisplayID, CGRect)? {
        let store = store ?? selectionStore
        let prefix = recording ? "record" : "shot"
        guard let input = store.string(forKey: prefix + "Rect"),
            let id = CGDirectDisplayID(exactly: store.integer(forKey: prefix + "Screen"))
        else { return nil }
        let rect = NSRectFromString(input)
        return rect.isEmpty ? nil : (id, rect)
    }
    func request(_ mode: String, screen: NSScreen? = nil, shell: String? = nil, delaySeconds: Int? = nil) {
        if scroller != nil {
            tip("请先完成当前长截图")
            return
        }
        if !overlays.isEmpty || capturing {
            closeOverlays()
            return
        }
        guard let picked = screen ?? screenAtCursor() else { return }
        let fixed = mode == "ocr" && (textPanel?.fixed ?? prefs.flag("fixedOCR")) ? ocrRegion : nil
        if mode == "ocr" || mode == "translate" { textPanel?.panel.orderOut(nil) }
        capturing = true
        token += 1
        let session = token
        if previous == nil { previous = loadSelection(recording: false) }
        if previousRecording == nil && prefs.flag("remember") {
            previousRecording = loadSelection(recording: true)
        }
        Task {
            defer { if session == token { capturing = false } }
            guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                event("settings", "通用")
                event("message", "请允许 MyShot 录制屏幕，随后重新打开应用。")
                return
            }
            do {
                let delay = delaySeconds ?? (mode == "delay" ? preferences.int("delay", 3) : 0)
                for n in (0..<max(0, delay)).reversed() {
                    guard session == token else { return }
                    tip("\(n+1) 秒后截图")
                    try await Task.sleep(for: .seconds(1))
                }
                guard session == token else { return }
                // Ignore our transient notification even if WindowServer still has the last frame.
                // Keep visible user windows, including the separate NSH settings host, in the shot.
                let toastID = toast?.windowNumber
                toast?.orderOut(nil)
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                guard session == token else { return }
                let excluded = content.windows.filter {
                    Int($0.windowID) == toastID && $0.owningApplication?.processID == getpid()
                }
                let screens = NSScreen.screens
                let fixedScreen = fixed.flatMap { region in screens.first { region.matches($0) } }
                let restoreMovie = ["record", "gif"].contains(mode) && prefs.flag("remember")
                let savedID = restoreMovie ? previousRecording?.0 : mode == "last" ? previous?.0 : nil
                let target = fixedScreen ?? screens.first { $0.displayID == savedID } ?? picked
                let all =
                    fixedScreen == nil
                    && ["area", "quick", "color", "ocr", "translate", "record", "gif", "preset"].contains(
                        mode)
                let candidates = content.windows.filter {
                    $0.windowLayer == 0 && $0.isOnScreen && $0.frame.width > 12 && $0.frame.height > 12
                        && $0.owningApplication?.processID != getpid()
                }
                var fresh: [Overlay] = []
                for screen in screens where all || target == screen {
                    guard let display = content.displays.first(where: { $0.displayID == screen.displayID })
                    else {
                        continue
                    }
                    let shot = try await ScreenGrab.frame(
                        display: display, cursor: preferences.flag("cursor"), exclude: excluded)
                    guard session == token else { return }
                    let view = Overlay(screen: screen, source: shot, mode: mode, windows: candidates)
                    fresh.append(view)
                }
                guard session == token, let first = fresh.first(where: { $0.screen == target }) ?? fresh.first
                else {
                    if session == token { throw ShotError("未找到可用显示器。") }
                    return
                }
                overlays = fresh
                routeCapture(first, fixed: fixedScreen == nil ? nil : fixed, shell: shell)
            } catch {
                guard token == session else { return }
                closeOverlays()
                fail("无法截取屏幕。\(error.localizedDescription) 请检查屏幕录制权限。")
            }
        }
    }
    func routeCapture(_ first: Overlay, fixed: ReadingRegion? = nil, shell: String? = nil) {
        if let fixed, fixed.matches(first.screen), first.mode == "ocr" {
            first.select(fixed.rect)
            first.finish("ocr")
            return
        }
        switch first.mode {
        case "full", "delay", "shell":
            first.shellModel = shell
            first.select(first.bounds)
            first.finish(first.mode == "shell" ? "shell" : "direct")
        case "last":
            guard let rect = first.savedSelection else {
                closeOverlays()
                tip("上次选区不可用，请重新框选截图区域")
                return
            }
            first.select(rect)
            first.finish("direct")
        case "under":
            if let picked = first.windowAt(first.mouse) {
                selectWindows([picked], using: first, quick: true)
            } else {
                closeOverlays()
                tip("光标下未找到窗口")
            }
        default: for view in overlays { view.present(active: view === first) }
        }
    }
    func selectWindows(_ windows: [SCWindow], using view: Overlay, quick: Bool) {
        guard !windows.isEmpty else { return }
        let union = windows.reduce(CGRect.null) { $0.union(view.screen.localRect($1.frame)) }.intersection(
            view.bounds)
        guard union.width > 1 && union.height > 1 else { return }
        view.select(union)
        view.selectedWindow = windows.count == 1 ? windows[0] : nil
        selectedWindows = []
        let session = token
        view.windowCapture = Task {
            do {
                var layers: [(CGImage, CGRect)] = []
                for window in windows.reversed() {
                    try Task.checkCancellation()
                    let config = SCStreamConfiguration()
                    let scale = view.screen.backingScaleFactor
                    config.width = max(1, Int(window.frame.width * scale))
                    config.height = max(1, Int(window.frame.height * scale))
                    config.ignoreShadowsSingleWindow = true
                    config.showsCursor = false
                    // SCStreamConfiguration.backgroundColor is unretained (assign). The default
                    // is already clear. A temporary NSColor.cgColor can expire before the copy.
                    let snap = try await SCScreenshotManager.captureImage(
                        contentFilter: SCContentFilter(desktopIndependentWindow: window),
                        configuration: config)
                    guard !Task.isCancelled, session == token else { return }
                    layers.append((snap, view.screen.localRect(window.frame)))
                }
                view.windowLayer = raster(view.bounds.size, scale: view.screen.backingScaleFactor) {
                    for (image, rect) in layers { draw(image, in: rect) }
                }
                guard view.windowLayer != nil else { throw ShotError("无法合成所选窗口") }
            } catch {
                guard !Task.isCancelled, session == token else { return }
                // Do not copy, save or recognize unrelated desktop pixels after a failed window read.
                if quick || view.panel == nil {
                    closeOverlays()
                } else {
                    view.select(.zero)
                    view.hover = nil
                    view.hideBars()
                }
                tip("未能读取所选窗口，请重新截图或拖动框选。")
                return
            }
            guard !Task.isCancelled, session == token else { return }
            let action = view.pendingWindowAction
            view.pendingWindowAction = nil
            view.windowCapture = nil
            view.needsDisplay = true
            view.afterSelection(quick: quick)
            if session == token { action?(view) }
        }
    }
}

enum ScreenGrab {
    static func frame(display: SCDisplay, cursor: Bool = false, exclude: [SCWindow] = []) async throws
        -> CGImage
    {
        let config = SCStreamConfiguration()
        let scale = NSScreen.screens.first { $0.displayID == display.displayID }?.backingScaleFactor ?? 1
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = cursor
        config.captureResolution = .best
        return try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingWindows: exclude), configuration: config
        )
    }
}
