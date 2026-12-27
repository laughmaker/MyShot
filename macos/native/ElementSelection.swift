import AppKit
import ApplicationServices

// The user holds Option to request a control outline. Query only its geometry, never its title or value.
enum ElementSelection {
    @concurrent static func frame(at point: CGPoint, pid: pid_t) async -> CGRect? {
        guard !Task.isCancelled, AXIsProcessTrusted() else { return nil }
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.08)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(target, Float(point.x), Float(point.y), &element) == .success,
            let element, !Task.isCancelled
        else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.08)
        func get(_ name: CFString, _ type: AXValueType, _ destination: UnsafeMutableRawPointer) -> Bool {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name, &value) == .success,
                let value, CFGetTypeID(value) == AXValueGetTypeID()
            else { return false }
            return AXValueGetValue(value as! AXValue, type, destination)
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard get(kAXPositionAttribute as CFString, .cgPoint, &origin),
            get(kAXSizeAttribute as CFString, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func clipped(_ rect: CGRect, in window: CGRect, on screen: CGRect, at cursor: CGPoint) -> CGRect? {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
            rect.width >= 2, rect.height >= 2
        else { return nil }
        let available = window.intersection(screen)
        let result = rect.integral.intersection(available)
        guard result.contains(cursor), result.width >= 2, result.height >= 2, result != available else {
            return nil
        }
        return result
    }
}

extension Overlay {
    func resetElement() {
        elementTask?.cancel()
        elementTask = nil
        elementFrame = nil
    }
    func updateElement(_ modifiers: NSEvent.ModifierFlags) {
        resetElement()
        guard modifiers.contains(.option), !modifiers.contains(.shift), !editing, !liveInk,
            mode != "color", !hasSelection, case .none = drag, let candidate = hover,
            let pid = candidate.owningApplication?.processID, pid > 0, pid != getpid(),
            AXIsProcessTrusted()
        else { return }
        let localPoint = cursorPoint
        let globalPoint = localPoint + screen.frame.origin
        let top = NSScreen.screens.first?.frame.height ?? 0
        let position = CGPoint(x: globalPoint.x, y: top - globalPoint.y)
        elementTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
            guard let frame = await ElementSelection.frame(at: position, pid: pid), !Task.isCancelled,
                let self, !hasSelection, case .none = drag, hover?.windowID == candidate.windowID,
                localPoint == cursorPoint
            else { return }
            elementFrame = ElementSelection.clipped(
                screen.localRect(frame), in: screen.localRect(candidate.frame), on: bounds, at: localPoint)
        }
    }
    func selectElement(_ rect: CGRect) {
        resetElement()
        hover = nil
        select(rect)
        afterSelection()
    }
}
