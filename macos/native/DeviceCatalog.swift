import Foundation

extension DeviceFrame {
    // Each preset is a logical viewport. The bezel and stand are drawn by MyShot.
    static let all: [DeviceFrame] = {
        let presets: [(String, CGFloat, CGFloat)] = [
            ("MacBook Pro 14″ · 深空黑", 1512, 982), ("MacBook Pro 16″ · 深空黑", 1728, 1117),
            ("MacBook 12″", 1152, 720), ("MacBook Air 13″", 1470, 956),
            ("MacBook Air 15″", 1710, 1107), ("MacBook Pro 14″", 1512, 982),
            ("MacBook Pro 16″", 1728, 1117), ("iMac 24″", 2240, 1260),
            ("MacBook Air 13″ · 16∶10", 1440, 900), ("MacBook Pro 13″", 1280, 800),
            ("MacBook Pro 15″", 1440, 900), ("iMac 27″", 2560, 1440),
            ("iMac 21.5″", 1920, 1080), ("Pro Display XDR", 3008, 1692),
            ("Studio Display 27″", 2560, 1440), ("显示器 · 超宽", 3440, 1440),
            ("iPhone SE", 375, 667), ("iPhone 13 mini", 375, 812),
            ("iPhone 13", 390, 844), ("iPhone 13 Pro Max", 428, 926),
            ("iPhone 14 Pro", 393, 852), ("iPhone 14 Pro Max", 430, 932),
            ("iPhone 16 Pro", 402, 874), ("iPhone 16 Pro Max", 440, 956),
            ("iPhone 16 Plus", 430, 932), ("iPad mini", 744, 1133),
            ("iPad Air 11″", 820, 1180), ("iPad Pro 11″", 834, 1210),
            ("iPad Pro 13″", 1032, 1376),
        ]
        return presets.map { name, width, height in
            let phone = name.hasPrefix("iPhone"), tablet = name.hasPrefix("iPad")
            let laptop = name.hasPrefix("MacBook"), mobile = phone || tablet
            let rim = (phone ? 0.055 : tablet ? 0.044 : laptop ? 0.13 : 0.057) * width
            let bottom = mobile ? rim : (laptop ? 0.12 : 0.36) * height
            let top = mobile ? rim : height * 0.07
            return DeviceFrame(name: name, screen: CGRect(x: rim, y: bottom, width: width, height: height),
                               canvas: CGSize(width: width + rim * 2, height: bottom + height + top),
                               radius: phone ? (name.hasSuffix("SE") ? 6 : 39) : tablet ? 18 : 0, full: !mobile)
        }
    }()
}
