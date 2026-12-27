import AppKit

extension Engine {
    func disableHistory() {
        guard preferences.flag("history") else { return }
        do {
            let files = try entries("history")
            if !files.isEmpty {
                activate()
                let choice = NSAlert()
                choice.messageText = "关闭截图历史？"
                choice.informativeText =
                    "这台 Mac 上有 \(files.count) 项历史副本。保留的副本下次打开历史时仍按保留期限清理。手动保存的图片与贴图库不受影响。"
                choice.addButton(withTitle: "保留历史并关闭")
                choice.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
                choice.addButton(withTitle: "移到废纸篓并关闭").hasDestructiveAction = true
                switch choice.runModal() {
                case .alertFirstButtonReturn: break
                case .alertThirdButtonReturn:
                    for url in files { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                default: return
                }
            }
            preferences.raw["history"] = false
            event("historyDisabled")
            if gallery?.kind == "history" { gallery?.reload() }
            reportHistoryUsage()
        } catch {
            reportHistoryUsage()
            fail("无法处理历史副本，仍保留原设置。\(error.localizedDescription)")
        }
    }
    func reportHistoryUsage() {
        let files = (try? entries("history")) ?? []
        let bytes = files.reduce(Int64(0)) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        event("historyUsage", "\(files.count) 项，已用 \(size)")
    }
    func chooseOpener() {
        activate()
        let picker = NSOpenPanel()
        picker.title = "选择打开截图的应用"
        picker.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        event("opener", url.path)
    }
    func revealFolder(_ id: String) {
        guard ["saveDir", "audioDir", "videoDir"].contains(id) else { return }
        do {
            let folder = try prefs.output(id, "位置", "tmp").deletingLastPathComponent()
            NSWorkspace.shared.open(folder)
        } catch { fail(error.localizedDescription) }
    }
}

extension Gallery {
    static func rename(_ file: URL, to raw: String) throws -> URL {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 128, !name.contains("/"), !name.contains(":"),
            !name.hasPrefix("."),
            file.lastPathComponent.hasPrefix("shot-"),
            let info = try? file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
            info.isRegularFile == true, info.isSymbolicLink == false
        else { throw ShotError("请输入不含路径的有效名称。") }
        // Keep the timestamp and UUID so a rename never changes retention or overwrites another entry.
        let stem = file.deletingPathExtension().lastPathComponent.components(separatedBy: " — ")[0]
        let dst = file.deletingLastPathComponent().appendingPathComponent(stem + " — " + name)
            .appendingPathExtension(file.pathExtension)
        guard
            file.standardizedFileURL.deletingLastPathComponent()
                == dst.standardizedFileURL.deletingLastPathComponent()
        else { throw ShotError("无法更改名称。") }
        if file != dst { try FileManager.default.moveItem(at: file, to: dst) }
        return dst
    }
    func menu(_ url: URL, for cell: GalleryItem) -> NSMenu {
        let menu = NSMenu()
        let actions: [(Int, String)] = [
            (4, "打开"), (0, "贴图"), (1, "深度编辑"), (2, "复制图像"), (5, "拷贝文件"), (6, "另存为…"), (7, "重命名…"), (8, "共享…"),
            (9, "在访达中显示"), (3, kind == "history" ? "从历史中删除" : "移到废纸篓"), (10, "设置…"),
        ]
        for (i, title) in actions {
            if [2, 9, 10].contains(i) { menu.addItem(.separator()) }
            let item = NSMenuItem(title: title, action: #selector(galleryCommand(_:)), keyEquivalent: "")
            item.tag = i
            item.target = self
            item.representedObject = url
            menu.addItem(item)
        }
        return menu
    }
    @objc func galleryCommand(_ sender: NSMenuItem) {
        guard let file = sender.representedObject as? URL else { return }
        guard (try? engine.entries(kind).contains(file)) == true else {
            engine.tip("这张图片已不存在或无法访问")
            reload()
            return
        }
        switch sender.tag {
        case 4: NSWorkspace.shared.open(file)
        case 5:
            let pb = engine.pasteboard
            pb.clearContents()
            pb.writeObjects([file as NSURL])
        case 7:
            let old = file.deletingPathExtension().lastPathComponent.components(separatedBy: " — ").last ?? ""
            if let name = inputText("重命名", initial: old.hasPrefix("shot-") ? "截图" : old) {
                do {
                    _ = try Self.rename(file, to: name)
                    reload()
                } catch { fail(error.localizedDescription) }
            }
        case 8:
            NSSharingServicePicker(items: [file]).show(
                relativeTo: footer.bounds, of: footer, preferredEdge: .maxY)
        case 9: NSWorkspace.shared.activateFileViewerSelecting([file])
        case 10: event("settings", kind == "history" ? "截图历史" : "贴图")
        default: pick(file, sender.tag)
        }
    }
}
