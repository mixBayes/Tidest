import AppKit

/// A single shelf item keeps the grid and the exact reopen target for each cell.
nonisolated struct SavedPinnedCombination: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    let root: LayoutRegion
    var windows: [UUID: SavedPinnedWindow]
    let displayID: UInt32
    let width: Double
    let height: Double
    // Separate from `windows`, whose identities may change when a member is reopened.
    var originalWindows: [UUID: SavedCombinationWindowOrigin]? = nil

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            root.isValid && Set(root.leafIDs) == Set(windows.keys) &&
            Set(windows.values.map(\.id)).count == windows.count &&
            width.isFinite && height.isFinite && width > 0 && height > 0
    }

    func requests(using choices: [UUID: LayoutWindowChoice], on display: LayoutDisplay) -> [(LayoutWindowChoice, CGRect)] {
        root.placements(in: display.layoutArea, scale: display.scale).compactMap { placement in
            guard let choice = choices[placement.region.id] else { return nil }
            return (choice, placement.frame)
        }
    }

    func restorationRequests(using choices: [LayoutWindowChoice], on displays: [LayoutDisplay]) -> [(LayoutWindowChoice, CGRect)] {
        root.leafIDs.compactMap { leaf in
            guard let original = originalWindows?[leaf],
                  let choice = choices.first(where: { original.matches($0) }),
                  let display = displays.first(where: { $0.id == original.displayID }) else { return nil }
            return (choice, original.frame(on: display))
        }
    }
}

/// A position belongs to the exact live window present at pin time, never its replacement.
nonisolated struct SavedCombinationWindowOrigin: Codable, Equatable, Sendable {
    let processID: Int32
    let processLaunchDate: Date
    let captureID: UInt32
    let displayID: UInt32
    // Relative to the full display's top-left corner, so rearranging displays
    // or changing the primary display does not move the window to another screen.
    let relativeFrame: CGRect

    init?(choice: LayoutWindowChoice, frame: CGRect, displays: [LayoutDisplay]) {
        guard let launchDate = choice.processLaunchDate, let captureID = choice.window.captureID,
              frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite,
              frame.width > 1, frame.height > 1,
              let display = displays.max(by: { Self.overlap(frame, $0) < Self.overlap(frame, $1) }),
              Self.overlap(frame, display) > 0 else { return nil }
        processID = choice.window.processID
        processLaunchDate = launchDate
        self.captureID = captureID
        displayID = display.id
        relativeFrame = frame.offsetBy(dx: -display.frame.minX, dy: -(display.primaryTop - display.frame.maxY))
    }

    func matches(_ choice: LayoutWindowChoice) -> Bool {
        processID == choice.window.processID && processLaunchDate == choice.processLaunchDate &&
            captureID == choice.window.captureID
    }

    func frame(on display: LayoutDisplay) -> CGRect {
        relativeFrame.offsetBy(dx: display.frame.minX, dy: display.primaryTop - display.frame.maxY)
    }

    private static func overlap(_ frame: CGRect, _ display: LayoutDisplay) -> CGFloat {
        let bounds = CGRect(x: display.frame.minX, y: display.primaryTop - display.frame.maxY,
                            width: display.frame.width, height: display.frame.height)
        let intersection = frame.intersection(bounds)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }
}

nonisolated enum SavedPinnedItem: Codable, Equatable, Sendable {
    case window(SavedPinnedWindow)
    case combination(SavedPinnedCombination)
}

@MainActor
struct LayoutCombinationSnapshot {
    let root: LayoutRegion
    let windows: [UUID: WindowItem]
    let display: LayoutDisplay
}
