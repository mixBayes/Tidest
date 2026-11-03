import CoreGraphics
import Foundation

/// A completed Tidest operation, deliberately separate from the window catalog.
/// No AX reference, window identity, title, path, URL, or screenshot can cross this boundary.
nonisolated struct IntelligentAnalysisLayoutOutcome: Sendable {
    enum Action: String, Sendable { case single, combination, undo }
    enum Source: String, Sendable { case tidest, suggestion }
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
                          normalizedFrame: adjusted ? IntelligentAnalysisLayout.normalized(actual, in: area) : nil,
                          displayGroup: adjusted ? 0 : nil,
                          displayAspectRatio: IntelligentAnalysisLayout.aspectRatio(of: area))
        }
        return Self(action: .single, source: .tidest, status: status,
                    successfulWindowCount: adjusted ? 1 : 0, failedWindowCount: adjusted ? 0 : 1,
                    constrainedWindowCount: result == .constrained ? 1 : 0,
                    windows: entry.map { [$0] } ?? [])
    }

    static func combination(_ outcomes: [LayoutWindowOutcome], action: Action, source: Source,
                            displays: [LayoutDisplay], unavailableApplications: [AnalysisApplication] = [],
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
                          normalizedFrame: display.flatMap { IntelligentAnalysisLayout.normalized(outcome.actual, in: $0.element.layoutArea) },
                          displayGroup: display?.offset,
                          displayAspectRatio: display.flatMap { IntelligentAnalysisLayout.aspectRatio(of: $0.element.layoutArea) })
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

nonisolated enum IntelligentAnalysisLayout {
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

    /// Rebuild only a complete, nonoverlapping partition supported by the existing editor.
    /// Arbitrary overlapping desktop windows are not silently turned into a different layout.
    static func region(for frames: [CGRect]) -> LayoutRegion? {
        guard frames.count > 1, frames.count <= 12, frames.allSatisfy(valid),
              let result = partition(frames, bounds: CGRect(x: 0, y: 0, width: 1, height: 1)),
              result.isValid else { return nil }
        return result
    }

    static func valid(_ frame: CGRect) -> Bool {
        frame.minX.isFinite && frame.minY.isFinite && frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0 && frame.minX >= 0 && frame.minY >= 0 &&
            frame.maxX <= 1 && frame.maxY <= 1
    }

    private static let tolerance: CGFloat = 0.000001

    private static func partition(_ frames: [CGRect], bounds: CGRect) -> LayoutRegion? {
        if frames.count == 1 {
            let frame = frames[0]
            guard abs(frame.minX - bounds.minX) < tolerance, abs(frame.minY - bounds.minY) < tolerance,
                  abs(frame.width - bounds.width) < tolerance, abs(frame.height - bounds.height) < tolerance else { return nil }
            return .leaf(UUID())
        }
        for axis in [LayoutSplitAxis.columns, .rows] {
            let minimum = axis == .columns ? bounds.minX : bounds.minY
            let length = axis == .columns ? bounds.width : bounds.height
            let candidates = Set(frames.map { axis == .columns ? $0.maxX : $0.maxY }).sorted()
            for boundary in candidates where boundary > minimum + tolerance && boundary < minimum + length - tolerance {
                let first = frames.filter { (axis == .columns ? $0.maxX : $0.maxY) <= boundary + tolerance }
                let second = frames.filter { (axis == .columns ? $0.minX : $0.minY) >= boundary - tolerance }
                guard !first.isEmpty, !second.isEmpty, first.count + second.count == frames.count else { continue }
                let ratio = Double((boundary - minimum) / length)
                // The editor rejects very narrow subdivisions; do not generate a draft it cannot represent.
                guard ratio >= 0.1, ratio <= 0.9 else { continue }
                let firstBounds: CGRect
                let secondBounds: CGRect
                if axis == .columns {
                    firstBounds = CGRect(x: bounds.minX, y: bounds.minY, width: boundary - bounds.minX, height: bounds.height)
                    secondBounds = CGRect(x: boundary, y: bounds.minY, width: bounds.maxX - boundary, height: bounds.height)
                } else {
                    firstBounds = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: boundary - bounds.minY)
                    secondBounds = CGRect(x: bounds.minX, y: boundary, width: bounds.width, height: bounds.maxY - boundary)
                }
                if let left = partition(first, bounds: firstBounds), let right = partition(second, bounds: secondBounds) {
                    return .split(UUID(), axis, ratio, left, right)
                }
            }
        }
        return nil
    }
}
