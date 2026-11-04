import CoreGraphics
import Foundation

/// A completed Tidest operation, deliberately separate from the window catalog.
/// No AX reference, window identity, title, path, URL, or screenshot can cross this boundary.
nonisolated struct UsageLayoutOutcome: Sendable {
    enum Action: String, Sendable { case single, combination, undo }
    enum Source: String, Sendable { case tidest }
    enum Status: String, Sendable { case success, partial, failure }
    enum WindowStatus: String, Sendable {
        case placed, restored, constrained, unavailable, notAttempted, displayChanged, permissionDenied
        var isAdjusted: Bool { self == .placed || self == .restored || self == .constrained }

        init(_ status: LayoutWindowOutcome.Status) {
            switch status {
            case .placed: self = .placed
            case .restored: self = .restored
            case .constrained: self = .constrained
            case .unavailable: self = .unavailable
            case .notAttempted: self = .notAttempted
            case .displayChanged: self = .displayChanged
            case .permissionDenied: self = .permissionDenied
            }
        }
    }

    struct Window: Sendable {
        let bundleIdentifier: String
        let name: String
        let status: WindowStatus
        let normalizedFrame: CGRect?
        /// Group numbers identify screens only within this operation, never across sessions.
        let displayGroup: Int?
        let displayAspectRatio: Double?
    }

    let action: Action
    let source: Source
    let status: Status
    /// Constrained windows count as adjusted, while keeping the operation partial.
    let successfulWindowCount: Int
    let failedWindowCount: Int
    let constrainedWindowCount: Int
    let windows: [Window]
    var layoutFrames: [CGRect] = []

    static func single(window: WindowItem, result: WindowLayoutResult, actual: CGRect?, area: CGRect) -> Self {
        let adjusted = result != .unavailable
        let status: Status = result == .exact ? .success : result == .constrained ? .partial : .failure
        let entry = window.applicationBundleIdentifier.flatMap { bundle -> Window? in
            guard !bundle.isEmpty else { return nil }
            return Window(bundleIdentifier: bundle, name: window.applicationName,
                          status: result == .exact ? .placed : result == .constrained ? .constrained : .unavailable,
                          normalizedFrame: adjusted ? UsageLayoutGeometry.normalized(actual, in: area) : nil,
                          displayGroup: adjusted ? 0 : nil,
                          displayAspectRatio: UsageLayoutGeometry.aspectRatio(of: area))
        }
        return Self(action: .single, source: .tidest, status: status,
                    successfulWindowCount: adjusted ? 1 : 0, failedWindowCount: adjusted ? 0 : 1,
                    constrainedWindowCount: result == .constrained ? 1 : 0,
                    windows: entry.map { [$0] } ?? [])
    }

    static func combination(_ outcomes: [LayoutWindowOutcome], action: Action, source: Source,
                            displays: [LayoutDisplay], unavailableApplications: [UsageApplication] = [],
                            layoutFrames: [CGRect] = []) -> Self {
        let adjusted = outcomes.filter { $0.status.isSuccess || $0.status == .constrained }
        let constrained = outcomes.filter { $0.status == .constrained }.count
        let status: Status = adjusted.isEmpty ? .failure
            : adjusted.count == outcomes.count && unavailableApplications.isEmpty && constrained == 0 ? .success : .partial
        let windows = outcomes.compactMap { outcome -> Window? in
            guard let bundle = outcome.choice.window.applicationBundleIdentifier, !bundle.isEmpty else { return nil }
            let changed = outcome.status.isSuccess || outcome.status == .constrained
            let display = changed ? outcome.actual.flatMap { frame in
                displays.enumerated().max { overlap(frame, $0.element.layoutArea) < overlap(frame, $1.element.layoutArea) }
                    .flatMap { overlap(frame, $0.element.layoutArea) > 0 ? $0 : nil }
            } : nil
            return Window(bundleIdentifier: bundle, name: outcome.choice.window.applicationName,
                          status: WindowStatus(outcome.status),
                          normalizedFrame: display.flatMap { UsageLayoutGeometry.normalized(outcome.actual, in: $0.element.layoutArea) },
                          displayGroup: display?.offset,
                          displayAspectRatio: display.flatMap { UsageLayoutGeometry.aspectRatio(of: $0.element.layoutArea) })
        }
        let unavailable = unavailableApplications.map {
            Window(bundleIdentifier: $0.bundleIdentifier, name: $0.name, status: .unavailable,
                   normalizedFrame: nil, displayGroup: nil, displayAspectRatio: nil)
        }
        return Self(action: action, source: source, status: status,
                    successfulWindowCount: adjusted.count,
                    failedWindowCount: outcomes.count + unavailable.count - adjusted.count,
                    constrainedWindowCount: constrained, windows: windows + unavailable, layoutFrames: layoutFrames)
    }

    private static func overlap(_ frame: CGRect, _ area: CGRect) -> CGFloat {
        let intersection = frame.intersection(area)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }
}

nonisolated enum UsageLayoutGeometry {
    static func signature(for frames: [CGRect]) -> String {
        frames.map { frame in
            [frame.minX, frame.minY, frame.width, frame.height].map { String(Double($0)) }.joined(separator: ",")
        }.sorted().joined(separator: ";")
    }

    static func aspectRatio(of area: CGRect) -> Double? {
        guard area.width.isFinite, area.height.isFinite, area.width > 0, area.height > 0 else { return nil }
        return Double(area.width / area.height)
    }

    /// Frames outside the usable screen are not clipped into a fictional layout.
    static func normalized(_ frame: CGRect?, in area: CGRect) -> CGRect? {
        guard let frame, area.minX.isFinite, area.minY.isFinite,
              aspectRatio(of: area) != nil else { return nil }
        let result = CGRect(x: (frame.minX - area.minX) / area.width,
                            y: (frame.minY - area.minY) / area.height,
                            width: frame.width / area.width, height: frame.height / area.height)
        guard valid(result) else { return nil }
        // A two-point AX tolerance can produce a tiny boundary overrun. Keep
        // such frames unavailable rather than changing the observed numbers.
        return result
    }

    static func valid(_ frame: CGRect) -> Bool {
        frame.minX.isFinite && frame.minY.isFinite && frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0 && frame.minX >= 0 && frame.minY >= 0 &&
            frame.maxX <= 1 && frame.maxY <= 1
    }

}
