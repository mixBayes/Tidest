import AppKit
import SwiftUI

/// Draw the chosen grid, never a screenshot of the desktop behind the editor.
@MainActor
struct LayoutSavePreview: View {
    let root: LayoutRegion
    var icons: [UUID: NSImage] = [:]
    var thumbnails: [UUID: NSImage] = [:]

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ForEach(root.leaves, id: \.region.id) { leaf in
                    let width = max(0, leaf.frame.width * geometry.size.width - 3)
                    let height = max(0, leaf.frame.height * geometry.size.height - 3)
                    RoundedRectangle(cornerRadius: min(10, min(width, height) * 0.08))
                        .fill(Color(red: 0.12, green: 0.16, blue: 0.23).opacity(0.96))
                        .overlay {
                            RoundedRectangle(cornerRadius: min(10, min(width, height) * 0.08))
                                .strokeBorder(Color(red: 0.0, green: 0.96, blue: 0.63).opacity(0.88), lineWidth: 1)
                        }
                        .overlay {
                            if let thumbnail = thumbnails[leaf.region.id] {
                                Image(nsImage: thumbnail).resizable().scaledToFit()
                                    .frame(width: width, height: height)
                                    .clipShape(RoundedRectangle(cornerRadius: min(10, min(width, height) * 0.08)))
                            } else if let icon = icons[leaf.region.id] {
                                Image(nsImage: icon).resizable().scaledToFit()
                                    .frame(width: min(42, width * 0.3), height: min(42, height * 0.3))
                            }
                        }
                        .frame(width: width, height: height)
                        .offset(x: leaf.frame.minX * geometry.size.width + 1.5,
                                y: leaf.frame.minY * geometry.size.height + 1.5)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func image(root: LayoutRegion, windows: [UUID: WindowItem] = [:],
                      thumbnails: [UUID: NSImage] = [:], size: CGSize) -> NSImage? {
        let renderer = ImageRenderer(content: LayoutSavePreview(root: root,
            icons: windows.compactMapValues(\.icon), thumbnails: thumbnails)
            .frame(width: size.width, height: size.height))
        return renderer.nsImage
    }
}
