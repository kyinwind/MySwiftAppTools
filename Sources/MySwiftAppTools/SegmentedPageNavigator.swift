//
//  SegmentedPageNavigator.swift
//  MySwiftAppTools
//
//  A compact minimap-style navigator for long, vertically scrolling content.
//

import SwiftUI

/// A page represented by one segment in ``SegmentedPageNavigator``.
public struct SegmentedPageNavigatorItem<ID: Hashable>: Identifiable {
    public let id: ID
    public let pageNumber: Int

    public init(id: ID, pageNumber: Int) {
        self.id = id
        self.pageNumber = pageNumber
    }
}

struct SegmentedPageNavigatorMetrics: Equatable {
    static let preferredSegmentHeight: CGFloat = 3

    let contentTop: CGFloat
    let rowHeight: CGFloat
    let segmentHeight: CGFloat
    let availableHeight: CGFloat
    private let itemCount: Int
    private let firstCenterOffset: CGFloat

    init(availableHeight: CGFloat, itemCount: Int) {
        self.availableHeight = max(0, availableHeight)
        self.itemCount = max(0, itemCount)

        guard itemCount > 0 else {
            contentTop = 0
            rowHeight = 0
            segmentHeight = 0
            firstCenterOffset = 0
            return
        }

        let count = CGFloat(itemCount)
        contentTop = 0
        rowHeight = self.availableHeight / count
        segmentHeight = min(
            Self.preferredSegmentHeight,
            max(1, rowHeight * 0.6)
        )
        firstCenterOffset = rowHeight / 2
    }

    func centerY(for index: Int) -> CGFloat {
        contentTop + firstCenterOffset + rowHeight * CGFloat(index)
    }

    /// The page index whose row contains `y`, clamped to the valid range.
    ///
    /// Hover is resolved from the pointer position instead of per-row hover
    /// hit testing, so a sparse rail cannot leave the tooltip on a wrong page.
    func index(atY y: CGFloat) -> Int? {
        guard itemCount > 0, rowHeight > 0, y.isFinite else { return nil }

        let raw = ((y - contentTop) / rowHeight).rounded(.down)
        guard raw.isFinite else { return nil }

        let clamped = min(max(raw, 0), CGFloat(itemCount - 1))
        return Int(clamped)
    }

    func tooltipCenterY(for index: Int, tooltipHeight: CGFloat) -> CGFloat {
        let halfHeight = tooltipHeight / 2
        return min(
            max(centerY(for: index), halfHeight),
            max(halfHeight, availableHeight - halfHeight)
        )
    }
}

/// A minimap-style vertical navigator whose short segments represent pages.
///
/// The current page is highlighted. Hovering a segment shows the label supplied
/// by `pageLabel`, and clicking the segment invokes `onSelect` with that page's ID.
public struct SegmentedPageNavigator<ID: Hashable>: View {
    public let items: [SegmentedPageNavigatorItem<ID>]
    public let currentID: ID?
    public let pageLabel: (Int) -> String
    public let onSelect: (ID) -> Void

    @State private var hoveredID: ID?

    private let activeColor: Color
    private let inactiveColor: Color
    private let horizontalPadding: CGFloat
    private let minimumHeight: CGFloat
    private let segmentHalfHitWidth: CGFloat = 11
    private let tooltipWidth: CGFloat
    private let tooltipHeight: CGFloat = 24

    private var segmentX: CGFloat {
        horizontalPadding + segmentHalfHitWidth
    }

    private var segmentHitWidth: CGFloat {
        (horizontalPadding + segmentHalfHitWidth) * 2
    }

    public init(
        items: [SegmentedPageNavigatorItem<ID>],
        currentID: ID?,
        activeColor: Color = .accentColor,
        inactiveColor: Color = .secondary.opacity(0.42),
        horizontalPadding: CGFloat = 8,
        minimumHeight: CGFloat = 120,
        tooltipWidth: CGFloat = 78,
        pageLabel: @escaping (Int) -> String,
        onSelect: @escaping (ID) -> Void
    ) {
        self.items = items
        self.currentID = currentID
        self.activeColor = activeColor
        self.inactiveColor = inactiveColor
        self.horizontalPadding = max(0, horizontalPadding)
        self.minimumHeight = max(0, minimumHeight)
        self.tooltipWidth = max(0, tooltipWidth)
        self.pageLabel = pageLabel
        self.onSelect = onSelect
    }

    public var body: some View {
        GeometryReader { geometry in
            let metrics = SegmentedPageNavigatorMetrics(
                availableHeight: geometry.size.height,
                itemCount: items.count
            )

            ZStack(alignment: .topLeading) {
                // Rows are positioned by layout, never by `.offset`/`.position`.
                // Transform-based placement leaves every button's layout frame at
                // the origin, which can make hover regions overlap on the first
                // row and let the last-drawn page win.
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        segmentButton(item, metrics: metrics)
                    }
                }
                .frame(width: segmentHitWidth, alignment: .topLeading)

                // One transparent interaction layer owns the whole rail, so
                // hover and clicks are resolved from the pointer's vertical
                // position instead of per-row hit testing. Buttons below keep
                // accessibility and keyboard activation.
                interactionLayer(metrics: metrics)
                    .zIndex(2)

                if let hoveredIndex,
                   items.indices.contains(hoveredIndex) {
                    Text(pageLabel(items[hoveredIndex].pageNumber))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: max(tooltipWidth - 16, 1), alignment: .center)
                        .padding(.horizontal, 8)
                        .frame(width: tooltipWidth, height: tooltipHeight)
                        .background(.regularMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(.primary.opacity(0.12), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                        .position(
                            x: segmentX + 12 + tooltipWidth / 2,
                            y: metrics.tooltipCenterY(
                                for: hoveredIndex,
                                tooltipHeight: tooltipHeight
                            )
                        )
                        .allowsHitTesting(false)
                        .zIndex(1)
                        .transition(.opacity)
                }
            }
            .frame(
                width: segmentHitWidth,
                height: metrics.availableHeight,
                alignment: .topLeading
            )
            .animation(.easeOut(duration: 0.12), value: hoveredID)
        }
        // Only the rail participates in the parent's layout. The tooltip may
        // overflow to the trailing side, so hosts can reserve a symmetric rail
        // without also reserving the transient tooltip width.
        .frame(width: segmentHitWidth)
        .frame(minHeight: minimumHeight)
        .accessibilityElement(children: .contain)
    }

    private var hoveredIndex: Int? {
        guard let hoveredID else { return nil }
        return items.firstIndex(where: { $0.id == hoveredID })
    }

    private func interactionLayer(
        metrics: SegmentedPageNavigatorMetrics
    ) -> some View {
        Color.clear
            .frame(width: segmentHitWidth, height: metrics.availableHeight)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    let id = metrics.index(atY: location.y).map { items[$0].id }
                    if hoveredID != id {
                        hoveredID = id
                    }
                case .ended:
                    hoveredID = nil
                }
            }
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let index = metrics.index(atY: value.location.y) else {
                            return
                        }
                        onSelect(items[index].id)
                    }
            )
            // The layer is a pointer-only target; the buttons underneath stay
            // in the accessibility tree for VoiceOver and keyboard use.
            .accessibilityHidden(true)
    }

    private func segmentButton(
        _ item: SegmentedPageNavigatorItem<ID>,
        metrics: SegmentedPageNavigatorMetrics
    ) -> some View {
        let isCurrent = item.id == currentID
        let isHovered = item.id == hoveredID
        let label = pageLabel(item.pageNumber)

        return Button {
            onSelect(item.id)
        } label: {
            ZStack {
                // A transparent filler makes the label—and therefore the
                // button—own the entire row rather than just the short line.
                Color.clear

                Capsule()
                    .fill(segmentColor(isCurrent: isCurrent, isHovered: isHovered))
                    .frame(
                        width: isCurrent || isHovered ? 12 : 7,
                        height: metrics.segmentHeight
                    )
            }
            .frame(width: segmentHitWidth, height: metrics.rowHeight)
            // Keep the hit shape inside the label so the button itself owns the
            // full row (used by accessibility and keyboard activation). Pointer
            // clicks and hover are handled by the interaction layer above.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
    }

    private func segmentColor(isCurrent: Bool, isHovered: Bool) -> Color {
        if isCurrent {
            return activeColor
        }
        if isHovered {
            return Color.primary.opacity(0.72)
        }
        return inactiveColor
    }
}

#if DEBUG
#Preview("Segmented page navigator") {
    SegmentedPageNavigator(
        items: (1...71).map {
            SegmentedPageNavigatorItem(id: $0, pageNumber: $0)
        },
        currentID: 50,
        pageLabel: { "Page \($0)" },
        onSelect: { _ in }
    )
    .frame(height: 520)
    .padding()
}
#endif
