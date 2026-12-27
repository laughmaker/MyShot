import AVFoundation
import AppKit

// Choosing an input is local to this recording session. The system default is left alone.
nonisolated final class SelectedInput: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate,
    @unchecked Sendable
{
    let session = AVCaptureSession()
    let writer: MediaWriter
    let control = DispatchQueue(label: "io.github.laughmaker.myshot.selectedInput", qos: .userInitiated)
    init(id: String, url: URL) throws {
        guard let mic = AVCaptureDevice(uniqueID: id), mic.hasMediaType(.audio) else {
            throw ShotError("所选麦克风已断开。")
        }
        let input = try AVCaptureDeviceInput(device: mic)
        let output = AVCaptureAudioDataOutput()
        writer = try MediaWriter(url: url, size: nil, audio: true)
        super.init()
        guard session.canAddInput(input) else { throw ShotError("无法连接所选麦克风。") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw ShotError("无法接收麦克风音频。") }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: writer.queue)
    }
    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if let track = writer.sound { writer.append(sampleBuffer, to: track) }
    }
    func start() async throws {
        let started = await withCheckedContinuation { c in
            control.async {
                self.session.startRunning()
                c.resume(returning: self.session.isRunning)
            }
        }
        if !started { throw ShotError("麦克风启动失败。") }
    }
    func stop() async {
        await withCheckedContinuation { c in
            control.async {
                self.session.stopRunning()
                c.resume()
            }
        }
    }
}

final class AudioWindow: NSObject, NSWindowDelegate {
    let panel = makeUtilityWindow("录音", size: CGSize(width: 396, height: 246))
    let timer = NSTextField(labelWithString: "00:00:00")
    let system = NSButton(checkboxWithTitle: "录制系统声音", target: nil, action: nil)
    let device = NSPopUpButton(frame: NSRect(x: 134, y: 112, width: 243, height: 26), pullsDown: false)
    private var buttons = [ActionButton]()
    weak var owner: Recorder?
    init(owner: Recorder) {
        self.owner = owner
        super.init()
        panel.delegate = self
        panel.styleMask.remove(.resizable)
        guard let root = panel.contentView else { return }
        timer.frame = CGRect(x: 40, y: 170, width: 316, height: 44)
        timer.alignment = .center
        timer.font = .monospacedDigitSystemFont(ofSize: 36, weight: .medium)
        root.addSubview(timer)
        let icon = NSImageView(frame: CGRect(x: 18, y: 115, width: 20, height: 20))
        icon.contentTintColor = .secondaryLabelColor
        icon.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "麦克风")
        root.addSubview(icon)
        let label = NSTextField(labelWithString: "麦克风")
        label.frame = CGRect(x: 43, y: 115, width: 84, height: 20)
        root.addSubview(label)
        device.setAccessibilityLabel("麦克风来源")
        root.addSubview(device)
        system.frame = CGRect(x: 43, y: 79, width: 333, height: 24)
        root.addSubview(system)
        let transport = root.capsule(CGRect(x: 100, y: 9, width: 196, height: 56))
        let positions = [(14, 10, 36), (74, 4, 48), (146, 10, 36)]
        for (i, rect) in positions.enumerated() {
            let name = ["暂停", "开始录音", "停止"][i]
            let symbol = ["pause.circle.fill", "record.circle.fill", "stop.circle.fill"][i]
            let b = ActionButton("", symbol: symbol) { [weak self] in self?.perform(i) }
            b.image = b.image?.withSymbolConfiguration(.init(pointSize: i == 1 ? 41 : 28, weight: .regular))
            b.frame = CGRect(x: rect.0, y: rect.1, width: rect.2, height: rect.2)
            b.tool(name)
            b.toolTip = name
            b.setAccessibilityLabel(name)
            b.contentTintColor = i == 1 ? .systemRed : .labelColor
            if i == 1 { b.keyEquivalent = "\r" }
            buttons.append(b)
            transport.content.addSubview(b)
        }
    }
    func show() {
        device.loadDevices(.audio, enabled: prefs.flag("audioMic", true), preference: "audioMicID")
        system.state = prefs.flag("audioSystem") ? .on : .off
        update(.idle)
        activate()
        panel.makeKeyAndOrderFront(nil)
    }
    func update(_ phase: Recorder.Phase) {
        let idle = phase == .idle
        let paused = phase == .paused
        buttons[0].isEnabled = phase == .live || paused
        buttons[0].image = NSImage(
            systemSymbolName: paused ? "play.circle.fill" : "pause.circle.fill",
            accessibilityDescription: paused ? "继续" : "暂停")?.withSymbolConfiguration(
                .init(pointSize: 28, weight: .regular))
        buttons[0].toolTip = paused ? "继续" : "暂停"
        buttons[0].setAccessibilityLabel(buttons[0].toolTip ?? "")
        buttons[1].isEnabled = idle
        buttons[2].isEnabled = !idle && phase != .finishing
        device.isEnabled = idle
        system.isEnabled = idle
        timer.textColor = phase == .live ? .systemRed : phase == .paused ? .systemOrange : .labelColor
        if idle { timer.stringValue = "00:00:00" }
        if phase == .finishing { timer.stringValue = "正在导出…" }
    }
    func perform(_ id: Int) {
        guard let owner else { return }
        if id == 0 {
            owner.pauseOrResume()
            return
        }
        if id == 2 {
            owner.stop()
            return
        }
        let mic = device.indexOfSelectedItem > 0
        guard mic || system.state == .on else {
            engine.tip("请至少选择一个录音来源")
            return
        }
        guard let screen = panel.screen ?? screenAtCursor() else { return }
        owner.start(
            screen: screen, rect: .zero, kind: "audio", mic: mic, system: system.state == .on,
            inputID: device.selectedItem?.representedObject as? String)
    }
    func windowWillClose(_ notification: Notification) {
        if let owner, owner.active && owner.kind == "audio" { owner.stop() }
    }
}
