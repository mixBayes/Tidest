import SwiftUI

/// The five targets are siblings of the ordinary card button. Only the targets
/// consume clicks; the rest of the preview remains a normal window switch.
struct SwitcherPlacementView: View {
    @ObservedObject var model: SwitcherController
    let target: WindowItem

    var body: some View {
        if let source = model.sourceWindow, model.canChoosePlacement {
            GeometryReader { geo in
                let unit = min(48, geo.size.width / 3.3, geo.size.height / 3.3)
                ZStack {
                    if let pair = model.placement.frames(in: CGRect(origin: .zero, size: geo.size)) {
                        half(source, frame: pair.source, selected: false)
                        half(target, frame: pair.selected, selected: true)
                    }
                    ForEach(SwitcherPlacement.allCases, id: \.self) { choice in
                        let (x, y, icon) = position(choice)
                        Button { model.choosePlacement(choice) } label: {
                            SwitcherDirectionKey(symbol: icon, selected: model.placement == choice, size: max(1, unit - 2))
                        }
                        .buttonStyle(.plain)
                        .onContinuousHover { phase in
                            if case .active = phase { model.hoverPlacement(choice) }
                        }
                        .accessibilityLabel(model.settings.text(choice.titleKey))
                        .accessibilityAddTraits(model.placement == choice ? [.isSelected] : [])
                        .accessibilityIdentifier("switchPlacement-\(choice.rawValue)")
                        .help(model.settings.text(choice.titleKey))
                        .position(x: geo.size.width / 2 + x * unit, y: geo.size.height / 2 + y * unit)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func half(_ window: WindowItem, frame: CGRect, selected: Bool) -> some View {
        let horizontal = model.placement == .left || model.placement == .right
        let align: Alignment = horizontal ? (frame.minX == 0 ? .topLeading : .bottomTrailing)
                                          : (frame.minY == 0 ? .topLeading : .bottomTrailing)
        return RoundedRectangle(cornerRadius: 5)
            .fill(selected ? Color.accentColor.opacity(0.44) : .black.opacity(0.38))
            .overlay(alignment: align) {
                HStack(spacing: 3) {
                    if let icon = window.icon { Image(nsImage: icon).resizable().frame(width: 14, height: 14) }
                    Text(window.title).font(.caption2.weight(.semibold)).lineLimit(1)
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.86), radius: 1.5).padding(5)
            }
            .frame(width: max(0, frame.width - 1), height: max(0, frame.height - 1))
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func position(_ choice: SwitcherPlacement) -> (CGFloat, CGFloat, String) {
        switch choice {
        case .original: (0, 0, "macwindow")
        case .left: (-1, 0, "arrow.left")
        case .right: (1, 0, "arrow.right")
        case .top: (0, -1, "arrow.up")
        case .bottom: (0, 1, "arrow.down")
        }
    }
}

struct SwitcherDirectionKey: View {
    let symbol: String
    let selected: Bool
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.2)
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.65), radius: 1)
            .frame(width: size, height: size)
            .background(selected ? Color.accentColor.opacity(0.74) : .black.opacity(0.52), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(selected ? 0.96 : 0.48), lineWidth: selected ? 2 : 1) }
            .contentShape(Rectangle())
    }
}
