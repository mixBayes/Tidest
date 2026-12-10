import AppKit
import Carbon

/// Directions always describe the window selected in the switcher.
nonisolated enum SwitcherPlacement: String, CaseIterable {
    case original, left, right, top, bottom

    init?(keyCode: UInt16) {
        switch Int(keyCode) {
        case kVK_LeftArrow: self = .left
        case kVK_RightArrow: self = .right
        case kVK_UpArrow: self = .top
        case kVK_DownArrow: self = .bottom
        default: return nil
        }
    }

    var titleKey: String {
        switch self {
        case .original: "原位"
        case .left: "左半屏"
        case .right: "右半屏"
        case .top: "上半屏"
        case .bottom: "下半屏"
        }
    }

    func frames(in area: CGRect) -> (source: CGRect, selected: CGRect)? {
        let halves: (QuickLayout, QuickLayout)
        switch self {
        case .original: return nil
        case .left: halves = (.right, .left)
        case .right: halves = (.left, .right)
        case .top: halves = (.bottom, .top)
        case .bottom: halves = (.top, .bottom)
        }
        return (halves.0.frame(in: area), halves.1.frame(in: area))
    }

    static func display(for source: CGRect, in displays: [LayoutDisplay]) -> LayoutDisplay? {
        // AX window bounds start at the top. NSScreen frames start at the bottom.
        func overlap(_ display: LayoutDisplay) -> CGFloat {
            let frame = CGRect(x: display.frame.minX, y: display.primaryTop - display.frame.maxY,
                               width: display.frame.width, height: display.frame.height)
            let intersection = frame.intersection(source)
            return intersection.isNull ? 0 : intersection.width * intersection.height
        }
        guard let best = displays.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return nil }
        return best
    }
}
