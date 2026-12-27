import AppKit

struct DeviceFrame {
    let name: String
    let screen: CGRect
    let canvas: CGSize
    let radius: CGFloat
    let full: Bool
    static func find(_ name: String) -> DeviceFrame {
        if let item = all.first(where: { $0.name == name }) { return item }
        if name.contains("Air") { return all[3] }
        if name.contains("iMac") { return all[7] }
        if name.contains("Display") || name.contains("显示器") { return all[14] }
        return all[0]
    }
    func compose(_ image: CGImage, preview: Bool = false) -> CGImage? {
        let base =
            preview
            ? 340 / max(canvas.width, canvas.height)
            : min(CGFloat(image.width) / screen.width, CGFloat(image.height) / screen.height)
        let scale = min(
            base, sqrt(120_000_000 / (canvas.width * canvas.height)), 65534 / max(canvas.width, canvas.height)
        )
        let mac = name.hasPrefix("iMac")
        let laptop = name.hasPrefix("MacBook")
        return raster(canvas, scale: scale) {
            let bounds = CGRect(origin: .zero, size: canvas)
            let metal = NSColor(code: name.contains("深空黑") ? "#505156" : "#c6c8cf")
            if !full {
                let tablet = name.contains("iPad")
                let rim = min(screen.minX, screen.minY)
                let outer = NSBezierPath(roundedRect: bounds, xRadius: radius + rim, yRadius: radius + rim)
                NSGradient(colors: [.gray, .lightGray, .white, metal, .darkGray])?.draw(in: outer, angle: 36)
                fill(
                    bounds.insetBy(dx: rim * 0.22, dy: rim * 0.22), NSColor(code: "#131316"),
                    radius + rim * 0.78)
                if !tablet {
                    for (y, length) in [(0.72, 0.039), (0.60, 0.075), (0.50, 0.075)] {
                        fill(
                            CGRect(
                                x: 0, y: canvas.height * y, width: rim * 0.24, height: canvas.height * length),
                            .gray, 2)
                    }
                }
            } else if laptop {
                let bezel = screen.width * 0.015
                let body = screen.insetBy(dx: -bezel, dy: -bezel)
                fill(body, metal, bezel * 1.5)
                fill(body.insetBy(dx: 2, dy: 2), .black, bezel * 1.45)
                let thickness = canvas.width * (name.contains("Air") ? 0.018 : 0.025)
                let base = CGRect(
                    x: canvas.width * 0.029, y: body.minY - thickness * 0.78, width: canvas.width * 0.942,
                    height: thickness)
                NSGradient(colors: [.darkGray, metal, .lightGray, metal, .gray])?.draw(
                    in: NSBezierPath(roundedRect: base, xRadius: thickness * 0.32, yRadius: thickness * 0.32),
                    angle: 0)
                fill(
                    CGRect(
                        x: base.midX - base.width * 0.096, y: base.maxY - thickness * 0.28,
                        width: base.width * 0.192, height: thickness * 0.28), .darkGray, thickness * 0.12)
            } else {
                let foot = CGRect(
                    x: screen.midX - screen.width * 0.09, y: canvas.height * 0.025,
                    width: screen.width * 0.18, height: screen.minY)
                NSGradient(colors: [.gray, metal, .white, .gray])?.draw(in: foot, angle: -90)
                fill(
                    CGRect(
                        x: screen.midX - screen.width * 0.14, y: foot.minY, width: screen.width * 0.28,
                        height: canvas.height * 0.016), .lightGray, 9)
                let bezel = screen.width * (mac ? 0.025 : 0.018)
                let box = screen.insetBy(dx: -bezel, dy: -bezel)
                if mac { fill(box.offsetBy(dx: 0, dy: -screen.width * 0.085), metal, bezel * 0.66) }
                fill(box, mac ? .white : .black, bezel * 0.65)
            }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: screen, xRadius: radius, yRadius: radius).addClip()
            let fit = min(screen.width / CGFloat(image.width), screen.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
            fill(screen, .black)
            blit(
                image,
                CGRect(
                    x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width,
                    height: size.height))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
