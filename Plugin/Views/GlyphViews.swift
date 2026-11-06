import SwiftUI

/// The glyph's outline in the current master, drawn at the master's
/// ascender–descender height so cells compare like the Font view.
struct GlyphOutlineView: View {
    let outline: GlyphOutline?

    var body: some View {
        GeometryReader { geometry in
            if let outline, let path = outline.path {
                let size = geometry.size
                let height = max(outline.ascender - outline.descender, 1)
                let width = max(outline.advance, outline.bounds.maxX - min(outline.bounds.minX, 0), 1)
                let scale = min(size.height / height, (size.width - 4) / width)
                let dx = (size.width - outline.advance * scale) / 2
                let dy = (size.height - height * scale) / 2 + outline.ascender * scale
                Path(path)
                    .applying(CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: dx, ty: dy))
                    .fill(Style.text)
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 18))
                    .foregroundColor(Style.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A glyph cell in the issue detail (72 × 78, or 88 × 96 in the split
/// layout). Opens the glyph in a new Edit tab, in its master if it has one.
struct GlyphCell: View {
    let name: String
    /// The master's name, for `@Bold/a`.
    var master: String?
    let outline: GlyphOutline?
    /// The current glyph's name when this glyph concerns it.
    let relatedTo: String?
    let large: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 2) {
                GlyphOutlineView(outline: outline)
                    .frame(height: large ? 52 : 42)
                Text(name)
                    .font(.system(size: large ? 10 : 9.5, design: .monospaced))
                    .foregroundColor(Style.icon)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 6)
            .padding(.top, large ? 10 : 8)
            .padding(.bottom, 7)
            .frame(width: large ? 88 : 72, height: large ? 96 : 78)
            .background(RoundedRectangle(cornerRadius: large ? 9 : 8).fill(hovering ? Style.rowHover : Style.cell))
            .overlay(
                RoundedRectangle(cornerRadius: large ? 9 : 8)
                    .strokeBorder(relatedTo != nil ? Color.accentColor.opacity(0.55) : Style.border, lineWidth: relatedTo != nil ? 1.5 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if let relatedTo {
                    Text(relatedTo)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .frame(height: 14)
                        .foregroundColor(.accentColor)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Style.accentTint))
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open /\(name)\(master.map { " in \($0)" } ?? "") in a new Edit tab")
        .accessibilityLabel("Open \(name)\(master.map { " in \($0)" } ?? "")")
    }
}

/// Glyph cells in one row. When there are more than fit, the row scrolls
/// sideways (with a trackpad, Shift and the scroll wheel, or the arrows that
/// show at an edge with more beyond it), a page at a time with the arrows.
struct GlyphCarousel<Item: Hashable, Cell: View>: View {
    let items: [Item]
    /// Every cell is this wide.
    let cellWidth: CGFloat
    let spacing: CGFloat
    @ViewBuilder let cell: (Item) -> Cell

    @State private var viewport: CGFloat = 0
    @State private var contentWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var space = UUID()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) {
                    ForEach(Array(items.enumerated()), id: \.element) { index, item in
                        cell(item).id(index)
                    }
                }
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: ContentFrameKey.self, value: geometry.frame(in: .named(space)))
                })
            }
            .coordinateSpace(name: space)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: ViewportWidthKey.self, value: geometry.size.width)
            })
            .onPreferenceChange(ContentFrameKey.self) { frame in
                offset = -frame.minX
                contentWidth = frame.width
            }
            .onPreferenceChange(ViewportWidthKey.self) { viewport = $0 }
            .overlay(alignment: .leading) {
                if offset > 1 {
                    PageArrow(systemImage: "chevron.left", label: "Show earlier glyphs") {
                        page(by: -1, proxy)
                    }
                }
            }
            .overlay(alignment: .trailing) {
                if offset + viewport < contentWidth - 1 {
                    PageArrow(systemImage: "chevron.right", label: "Show more glyphs") {
                        page(by: 1, proxy)
                    }
                }
            }
        }
    }

    /// Scrolls a viewport's width of whole cells: forward, the first cell
    /// cut off at the trailing edge comes to the leading edge; back, the
    /// first wholly shown comes to the trailing edge.
    private func page(by direction: Int, _ proxy: ScrollViewProxy) {
        let stride = cellWidth + spacing
        guard stride > 0, !items.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            if direction > 0 {
                let index = min(Int(((offset + viewport + spacing) / stride).rounded(.down)), items.count - 1)
                proxy.scrollTo(index, anchor: .leading)
            } else {
                let firstShown = Int((offset / stride).rounded(.up))
                proxy.scrollTo(max(firstShown - 1, 0), anchor: .trailing)
            }
        }
    }

    private struct PageArrow: View {
        let systemImage: String
        let label: String
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(hovering ? Style.text : Style.icon)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Style.content))
                    .overlay(Circle().strokeBorder(Style.border))
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .padding(.horizontal, 4)
            .help(label)
            .accessibilityLabel(label)
        }
    }
}

/// The carousel's row of cells, in the scroll view's coordinates.
private struct ContentFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private struct ViewportWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
