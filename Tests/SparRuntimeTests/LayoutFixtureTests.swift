import Foundation
import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

/// A fixed-size box with no content, so no case depends on font metrics.
@MainActor
private func box(_ width: Double, _ height: Double) -> some View {
    EmptyView().frame(width: width, height: height)
}

/// One layout case: a view, and the rectangle the rules in `docs/layout.md` give each of its
/// layout elements, worked out by hand.
struct LayoutCase: CustomTestStringConvertible, Sendable {
    struct Rect: Sendable {
        let element: String
        let x: Int
        let y: Int
        let width: Int
        let height: Int

        init(_ element: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int) {
            self.element = element
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    let name: String
    let description: String
    let view: @MainActor @Sendable () -> any View
    /// Every element whose first class is a layout class, in document order, relative to the
    /// container's top leading corner.
    let rects: [Rect]

    var testDescription: String { name }

    /// The size of the container the case is rendered in.
    static let container = (width: 400, height: 300)

    /// The first classes of the elements a case measures.
    static let measured: Set<String> = [
        "spar-vstack", "spar-hstack", "spar-spacer", "spar-padding", "spar-frame",
        "spar-measured", "spar-scroll", "spar-scroll-content", "spar-zstack", "spar-layers",
        "spar-layer", "spar-grid", "spar-progress", "spar-slider", "spar-textfield",
        "spar-picker-button", "spar-search", "spar-fixed-size",
    ]

    var json: String {
        let lines = rects.map { rect in
            #"    { "element": "\#(rect.element)", "x": \#(rect.x), "y": \#(rect.y), "#
                + #""width": \#(rect.width), "height": \#(rect.height) }"#
        }
        return """
            {
              "description": "\(description)",
              "container": { "width": \(Self.container.width), "height": \(Self.container.height) },
              "rects": [
            \(lines.joined(separator: ",\n"))
              ]
            }

            """
    }
}

extension LayoutCase {
    static let all: [LayoutCase] = [
        LayoutCase(
            name: "vstack-default-spacing-leading",
            description:
                "A VStack is as large as its content, with the default spacing between children aligned to the leading edge.",
            view: {
                VStack(alignment: .leading) {
                    box(40, 20); box(80, 10); box(60, 30)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 80, 76),
                Rect("spar-frame", 0, 0, 40, 20),
                Rect("spar-frame", 0, 28, 80, 10),
                Rect("spar-frame", 0, 46, 60, 30),
            ]),
        LayoutCase(
            name: "hstack-spacing-bottom",
            description: "An HStack with explicit spacing aligns its children's bottom edges.",
            view: {
                HStack(alignment: .bottom, spacing: 12) {
                    box(30, 40); box(50, 20); box(20, 10)
                }
            },
            rects: [
                Rect("spar-hstack", 0, 0, 124, 40),
                Rect("spar-frame", 0, 0, 30, 40),
                Rect("spar-frame", 42, 20, 50, 20),
                Rect("spar-frame", 104, 30, 20, 10),
            ]),
        LayoutCase(
            name: "spacer-pushes-to-edge",
            description:
                "A Spacer makes its HStack fill a fixed frame, and pushes the last box to the trailing edge.",
            view: {
                HStack {
                    box(40, 20); Spacer(); box(30, 20)
                }.frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 20),
                Rect("spar-hstack", 0, 0, 200, 20),
                Rect("spar-frame", 0, 0, 40, 20),
                Rect("spar-spacer", 48, 10, 114, 0),
                Rect("spar-frame", 170, 0, 30, 20),
            ]),
        LayoutCase(
            name: "flexibility-reaches-outer-stack",
            description:
                "An HStack made flexible by its Spacer makes the VStack around it flexible too, so both fill the frame.",
            view: {
                VStack(alignment: .leading) {
                    HStack {
                        box(40, 20); Spacer(); box(40, 20)
                    }
                    box(100, 30)
                }
                .frame(width: 300)
            },
            rects: [
                Rect("spar-frame", 0, 0, 300, 58),
                Rect("spar-vstack", 0, 0, 300, 58),
                Rect("spar-hstack", 0, 0, 300, 20),
                Rect("spar-frame", 0, 0, 40, 20),
                Rect("spar-spacer", 48, 10, 204, 0),
                Rect("spar-frame", 260, 0, 40, 20),
                Rect("spar-frame", 0, 28, 100, 30),
            ]),
        LayoutCase(
            name: "spacers-share-leftover",
            description:
                "Leftover space is shared equally among Spacers, on top of each one's minimum length.",
            view: {
                HStack(spacing: 0) {
                    box(40, 20)
                    Spacer(minLength: 40)
                    box(20, 20)
                    Spacer()
                    box(20, 20)
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 20),
                Rect("spar-hstack", 0, 0, 200, 20),
                Rect("spar-frame", 0, 0, 40, 20),
                Rect("spar-spacer", 40, 10, 76, 0),
                Rect("spar-frame", 116, 0, 20, 20),
                Rect("spar-spacer", 136, 10, 44, 0),
                Rect("spar-frame", 180, 0, 20, 20),
            ]),
        LayoutCase(
            name: "vertical-spacer-fills-height",
            description:
                "A Spacer in a VStack makes it fill a fixed height; the frame is as wide as the stack.",
            view: {
                VStack {
                    box(40, 20); Spacer(); box(60, 20)
                }.frame(height: 120)
            },
            rects: [
                Rect("spar-frame", 0, 0, 60, 120),
                Rect("spar-vstack", 0, 0, 60, 120),
                Rect("spar-frame", 10, 0, 40, 20),
                Rect("spar-spacer", 30, 28, 0, 64),
                Rect("spar-frame", 0, 100, 60, 20),
            ]),
        LayoutCase(
            name: "padding-edges",
            description:
                "Padding adds the default 16 px on every edge, or a given length on the chosen edges.",
            view: {
                VStack(alignment: .leading, spacing: 0) {
                    box(40, 20).padding()
                    box(40, 20).padding(.horizontal, 10)
                    box(40, 20).padding([.top, .leading], 4)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 72, 96),
                Rect("spar-padding", 0, 0, 72, 52),
                Rect("spar-frame", 16, 16, 40, 20),
                Rect("spar-padding", 0, 52, 60, 20),
                Rect("spar-frame", 10, 52, 40, 20),
                Rect("spar-padding", 0, 72, 44, 24),
                Rect("spar-frame", 4, 76, 40, 20),
            ]),
        LayoutCase(
            name: "frame-alignment",
            description:
                "A fixed frame places its content with its alignment, centered by default.",
            view: {
                VStack(spacing: 0) {
                    box(40, 20).frame(width: 100, height: 60, alignment: .bottomTrailing)
                    box(40, 20).frame(width: 100, height: 60, alignment: .topLeading)
                    box(40, 20).frame(width: 100, height: 60)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 100, 180),
                Rect("spar-frame", 0, 0, 100, 60),
                Rect("spar-frame", 60, 40, 40, 20),
                Rect("spar-frame", 0, 60, 100, 60),
                Rect("spar-frame", 0, 60, 40, 20),
                Rect("spar-frame", 0, 120, 100, 60),
                Rect("spar-frame", 30, 140, 40, 20),
            ]),
        LayoutCase(
            name: "max-width-fills",
            description:
                "A frame with a maximum fills the space offered up to it, and its parent's alignment places it.",
            view: {
                VStack(spacing: 0) {
                    box(40, 20).frame(maxWidth: .infinity)
                    box(40, 20).frame(maxWidth: 200)
                    box(40, 20).frame(maxWidth: 200, alignment: .leading)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 400, 60),
                Rect("spar-frame", 0, 0, 400, 20),
                Rect("spar-frame", 180, 0, 40, 20),
                Rect("spar-frame", 100, 20, 200, 20),
                Rect("spar-frame", 180, 20, 40, 20),
                Rect("spar-frame", 100, 40, 200, 20),
                Rect("spar-frame", 100, 40, 40, 20),
            ]),
        LayoutCase(
            name: "overflow-is-centered",
            description:
                "Content larger than its frame overflows equally on both sides, and doesn't change the frame's size.",
            view: { box(100, 50).frame(width: 60, height: 30).padding(40) },
            rects: [
                Rect("spar-padding", 0, 0, 140, 110),
                Rect("spar-frame", 40, 40, 60, 30),
                Rect("spar-frame", 20, 30, 100, 50),
            ]),
        LayoutCase(
            name: "size-reader-ignores-its-content",
            description:
                "A SizeReader fills the space it's offered, whatever it holds: content larger than that overflows without growing it.",
            view: {
                VStack(alignment: .leading) {
                    box(40, 20)
                    // A SizeReader's element, given content at once as if its size were known.
                    MeasuredBox(onResize: { _ in }, content: box(600, 500))
                }
                .frame(width: 200, height: 100)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 100),
                Rect("spar-vstack", 0, 0, 200, 100),
                Rect("spar-frame", 0, 0, 40, 20),
                Rect("spar-measured", 0, 28, 200, 72),
                Rect("spar-frame", 0, 28, 600, 500),
            ]),
        LayoutCase(
            name: "flexible-children-share-a-row-equally",
            description:
                "Flexible children of a row share it equally, whatever their content, but none is narrower than its fixed content.",
            view: {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        box(40, 20).frame(maxWidth: .infinity)
                        box(120, 20).frame(maxWidth: .infinity)
                    }
                    HStack(spacing: 0) {
                        box(300, 20).frame(maxWidth: .infinity)
                        box(40, 20).frame(maxWidth: .infinity)
                    }
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 400, 40),
                Rect("spar-hstack", 0, 0, 400, 20),
                Rect("spar-frame", 0, 0, 200, 20),
                Rect("spar-frame", 80, 0, 40, 20),
                Rect("spar-frame", 200, 0, 200, 20),
                Rect("spar-frame", 240, 0, 120, 20),
                Rect("spar-hstack", 0, 20, 400, 20),
                Rect("spar-frame", 0, 20, 300, 20),
                Rect("spar-frame", 0, 20, 300, 20),
                Rect("spar-frame", 300, 20, 100, 20),
                Rect("spar-frame", 330, 20, 40, 20),
            ]),
        LayoutCase(
            name: "text-wraps-in-a-flexible-column",
            description:
                "Text in a flexible column beside a fixed one wraps to the space left, rather than widening the column to its one-line width.",
            view: {
                HStack(alignment: .top, spacing: 16) {
                    box(100, 40)
                    Text(
                        "A sentence long enough that on one line it would be far wider than the column beside the fixed one, so it has to wrap."
                    )
                    .frame(height: 60)
                    .frame(maxWidth: .infinity)
                }
            },
            rects: [
                Rect("spar-hstack", 0, 0, 400, 60),
                Rect("spar-frame", 0, 0, 100, 40),
                Rect("spar-frame", 116, 0, 284, 60),
                Rect("spar-frame", 116, 0, 284, 60),
            ]),
        LayoutCase(
            name: "line-limited-text-compresses-in-a-row",
            description:
                "A Text with a line limit is the only child of a row to give up width when the row's children don't fit: it takes what the fixed boxes and the Spacer's minimum leave, and nothing else moves.",
            view: {
                HStack(alignment: .top, spacing: 8) {
                    box(60, 40)
                    Text(
                        "A line of text far wider than the row it is in, which one line of limit must cut rather than let it push the other children out of the row."
                    )
                    .lineLimit(1)
                    Spacer()
                    box(40, 40)
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 40),
                Rect("spar-hstack", 0, 0, 200, 40),
                Rect("spar-frame", 0, 0, 60, 40),
                Rect("spar-spacer", 144, 0, 8, 0),
                Rect("spar-frame", 160, 0, 40, 40),
            ]),
        LayoutCase(
            name: "scroll-view-takes-the-leftover-and-scrolls",
            description:
                "A ScrollView in a bounded column is the one child that gives up height when the column's children don't fit: its basis is its content and it keeps what its fixed siblings leave. Its box is padded by the focus ring's extent (4 px) and pulled back by the same margin, so its place in the column is unchanged; its content keeps its full height and overflows it.",
            view: {
                VStack(alignment: .leading, spacing: 8) {
                    box(100, 40)
                    ScrollView {
                        box(60, 50); box(60, 50); box(60, 50)
                    }
                    box(100, 20)
                }
                .frame(height: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 100, 200),
                Rect("spar-vstack", 0, 0, 100, 200),
                Rect("spar-frame", 0, 0, 100, 40),
                Rect("spar-scroll", -4, 44, 68, 132),
                Rect("spar-scroll-content", 0, 48, 60, 166),
                Rect("spar-frame", 0, 48, 60, 50),
                Rect("spar-frame", 0, 106, 60, 50),
                Rect("spar-frame", 0, 164, 60, 50),
                Rect("spar-frame", 0, 180, 100, 20),
            ]),
        LayoutCase(
            name: "section-adds-space-above-the-next-section",
            description:
                "A Section that follows another has 16 px (--spar-space-4) of margin above it on top of its parent's 8 px gap, so the second starts 24 px below the first; the margin is the one margin a layout rule uses.",
            view: {
                VStack(alignment: .leading) {
                    Section { box(60, 20) }
                    Section { box(60, 20) }
                    box(60, 20)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 60, 92),
                Rect("spar-vstack", 0, 0, 60, 20),
                Rect("spar-frame", 0, 0, 60, 20),
                Rect("spar-vstack", 0, 44, 60, 20),
                Rect("spar-frame", 0, 44, 60, 20),
                Rect("spar-frame", 0, 72, 60, 20),
            ]),
        LayoutCase(
            name: "zstack-places-layers-by-alignment",
            description:
                "A ZStack is as large as its largest child on each axis, and flexible along an axis where a child is. Each child sits in the one cell by the alignment (bottom trailing here); a child flexible across the cell takes its whole width, and its own content is centered in that.",
            view: {
                ZStack(alignment: .bottomTrailing) {
                    box(60, 40)
                    box(20, 20).frame(maxWidth: .infinity)
                }
            },
            rects: [
                Rect("spar-zstack", 0, 0, 400, 40),
                Rect("spar-frame", 340, 0, 60, 40),
                Rect("spar-frame", 0, 20, 400, 20),
                Rect("spar-frame", 190, 20, 20, 20),
            ]),
        LayoutCase(
            name: "overlay-larger-than-its-base-overflows",
            description:
                "An overlay is offered the base's box and never changes it: the wrapper and the layer are exactly the base's size, and an overlay content larger than that overflows equally on every side.",
            view: { box(60, 40).overlay { box(100, 80) } },
            rects: [
                Rect("spar-layers", 0, 0, 60, 40),
                Rect("spar-frame", 0, 0, 60, 40),
                Rect("spar-layer", 0, 0, 60, 40),
                Rect("spar-frame", -20, -20, 100, 80),
            ]),
        LayoutCase(
            name: "background-does-not-change-the-size-of-its-base",
            description:
                "A background fills the base's box, comes before it in the document, and places its content by its alignment (top leading here) without changing the size of the wrapper.",
            view: { box(60, 40).background(alignment: .topLeading) { box(20, 10) } },
            rects: [
                Rect("spar-layers", 0, 0, 60, 40),
                Rect("spar-layer", 0, 0, 60, 40),
                Rect("spar-frame", 0, 0, 20, 10),
                Rect("spar-frame", 0, 0, 60, 40),
            ]),
        LayoutCase(
            name: "grid-columns-are-the-widest-cell",
            description:
                "A column is as wide as its widest cell and a row as tall as its tallest, with 8 px between them; each cell is centered in the space its column and row give it.",
            view: {
                Grid {
                    GridRow {
                        box(40, 20); box(30, 10); box(20, 30)
                    }
                    GridRow {
                        box(60, 10); box(10, 20); box(50, 10)
                    }
                }
            },
            rects: [
                Rect("spar-grid", 0, 0, 156, 58),
                Rect("spar-frame", 10, 5, 40, 20),
                Rect("spar-frame", 68, 10, 30, 10),
                Rect("spar-frame", 121, 0, 20, 30),
                Rect("spar-frame", 0, 43, 60, 10),
                Rect("spar-frame", 78, 38, 10, 20),
                Rect("spar-frame", 106, 43, 50, 10),
            ]),
        LayoutCase(
            name: "grid-flexible-column-takes-the-leftover",
            description:
                "A column with a cell that is flexible along the row takes the width the other columns and the spacing leave, so the grid fills its 300 px frame; the flexible cell fills its column and the fixed cells below it are centered in it.",
            view: {
                Grid {
                    GridRow {
                        box(40, 20)
                        box(20, 20).frame(maxWidth: .infinity)
                    }
                    GridRow {
                        box(60, 20)
                        box(30, 20)
                    }
                }
                .frame(width: 300)
            },
            rects: [
                Rect("spar-frame", 0, 0, 300, 48),
                Rect("spar-grid", 0, 0, 300, 48),
                Rect("spar-frame", 10, 0, 40, 20),
                Rect("spar-frame", 68, 0, 232, 20),
                Rect("spar-frame", 174, 0, 20, 20),
                Rect("spar-frame", 0, 28, 60, 20),
                Rect("spar-frame", 169, 28, 30, 20),
            ]),
        LayoutCase(
            name: "grid-cell-spans-columns-and-divider-spans-the-grid",
            description:
                "A cell with gridCellColumns(2) spans both columns and, being narrower than they are together, does not widen them; a Divider that is not in a row is a row of one cell across every column, one border width tall.",
            view: {
                Grid(alignment: .topLeading) {
                    GridRow {
                        box(40, 20); box(50, 20)
                    }
                    GridRow {
                        box(80, 20).gridCellColumns(2)
                    }
                    Divider()
                    GridRow {
                        box(10, 20); box(10, 20)
                    }
                }
            },
            rects: [
                Rect("spar-grid", 0, 0, 98, 85),
                Rect("spar-frame", 0, 0, 40, 20),
                Rect("spar-frame", 48, 0, 50, 20),
                Rect("spar-frame", 0, 28, 80, 20),
                Rect("spar-frame", 0, 65, 10, 20),
                Rect("spar-frame", 48, 65, 10, 20),
            ]),
        LayoutCase(
            name: "grid-short-row-leaves-its-cells-empty",
            description:
                "A row with fewer cells than the grid has columns leaves the cells after them empty, and the next row starts at the first column on a line of its own.",
            view: {
                Grid(alignment: .topLeading) {
                    GridRow {
                        box(20, 10); box(20, 10); box(20, 10)
                    }
                    GridRow {
                        box(20, 10)
                    }
                    GridRow {
                        box(20, 10); box(20, 10); box(20, 10)
                    }
                }
            },
            rects: [
                Rect("spar-grid", 0, 0, 76, 46),
                Rect("spar-frame", 0, 0, 20, 10),
                Rect("spar-frame", 28, 0, 20, 10),
                Rect("spar-frame", 56, 0, 20, 10),
                Rect("spar-frame", 0, 18, 20, 10),
                Rect("spar-frame", 0, 36, 20, 10),
                Rect("spar-frame", 28, 36, 20, 10),
                Rect("spar-frame", 56, 36, 20, 10),
            ]),
        LayoutCase(
            name: "grid-column-alignments",
            description:
                "columnAlignments places the cells of each column from the first: here the first column's cells sit at its trailing edge and the second's in its middle, while the third, not listed, uses the grid's leading alignment.",
            view: {
                Grid(alignment: .topLeading, columnAlignments: [.trailing, .center]) {
                    GridRow {
                        box(60, 10); box(40, 10); box(20, 10)
                    }
                    GridRow {
                        box(20, 10); box(10, 10); box(10, 10)
                    }
                }
            },
            rects: [
                Rect("spar-grid", 0, 0, 136, 28),
                Rect("spar-frame", 0, 0, 60, 10),
                Rect("spar-frame", 68, 0, 40, 10),
                Rect("spar-frame", 116, 0, 20, 10),
                Rect("spar-frame", 40, 18, 20, 10),
                Rect("spar-frame", 83, 18, 10, 10),
                Rect("spar-frame", 116, 18, 10, 10),
            ]),
        LayoutCase(
            name: "progress-bar-takes-the-width-of-its-grid-cell-frame",
            description:
                "A linear ProgressView in a frame narrower than its natural width is exactly the frame's width, so it doesn't spill into the next column.",
            view: {
                Grid(alignment: .topLeading) {
                    GridRow {
                        ProgressView(value: 0.8, total: 1).frame(width: 140)
                        box(60, 20)
                    }
                }
            },
            rects: [
                Rect("spar-grid", 0, 0, 208, 20),
                Rect("spar-frame", 0, 0, 140, 8),
                Rect("spar-progress", 0, 0, 140, 8),
                Rect("spar-frame", 148, 0, 60, 20),
            ]),
        LayoutCase(
            name: "progress-bar-fills-a-narrower-or-wider-frame",
            description:
                "A ProgressView is exactly the width of a frame that gives it a width, narrower or wider than its natural 200 px.",
            view: {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView(value: 0.5, total: 1).frame(width: 140)
                    ProgressView(value: 0.5, total: 1).frame(width: 300)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 300, 26),
                Rect("spar-frame", 0, 0, 140, 8),
                Rect("spar-progress", 0, 0, 140, 8),
                Rect("spar-frame", 0, 18, 300, 8),
                Rect("spar-progress", 0, 18, 300, 8),
            ]),
        LayoutCase(
            name: "slider-fills-a-narrower-or-wider-frame",
            description:
                "A Slider is exactly the width of a frame that gives it a width, narrower or wider than its natural 200 px.",
            view: {
                VStack(alignment: .leading, spacing: 10) {
                    Slider("Level", value: .constant(0.5), in: 0...1).frame(width: 140)
                    Slider("Level", value: .constant(0.5), in: 0...1).frame(width: 300)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 300, 74),
                Rect("spar-frame", 0, 0, 140, 32),
                Rect("spar-slider", 0, 0, 140, 32),
                Rect("spar-frame", 0, 42, 300, 32),
                Rect("spar-slider", 0, 42, 300, 32),
            ]),
        LayoutCase(
            name: "text-field-fills-a-narrower-or-wider-frame",
            description:
                "A TextField is exactly the width of a frame that gives it a width, narrower or wider than its natural 200 px.",
            view: {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Name", text: .constant("")).frame(width: 140)
                    TextField("Name", text: .constant("")).frame(width: 300)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 300, 74),
                Rect("spar-frame", 0, 0, 140, 32),
                Rect("spar-textfield", 0, 0, 140, 32),
                Rect("spar-frame", 0, 42, 300, 32),
                Rect("spar-textfield", 0, 42, 300, 32),
            ]),
        LayoutCase(
            name: "search-field-fills-a-narrower-or-wider-frame",
            description:
                "A SearchField is exactly the width of a frame that gives it a width, narrower or wider than its natural 200 px.",
            view: {
                VStack(alignment: .leading, spacing: 10) {
                    SearchField("Find", text: .constant("")).frame(width: 140)
                    SearchField("Find", text: .constant("")).frame(width: 300)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 300, 74),
                Rect("spar-frame", 0, 0, 140, 32),
                Rect("spar-search", 0, 0, 140, 32),
                Rect("spar-textfield", 0, 0, 140, 32),
                Rect("spar-frame", 0, 42, 300, 32),
                Rect("spar-search", 0, 42, 300, 32),
                Rect("spar-textfield", 0, 42, 300, 32),
            ]),
        LayoutCase(
            name: "wide-picker-fits-a-narrower-frame",
            description:
                "A Picker too long to size by its options is 200 px wide; a frame narrower than that gives it the frame's width, and a wider one leaves it its own width, since a picker is not flexible.",
            view: {
                VStack(alignment: .leading, spacing: 10) {
                    wideLayoutPicker().frame(width: 140)
                    wideLayoutPicker().frame(width: 300)
                }
            },
            rects: [
                Rect("spar-vstack", 0, 0, 300, 74),
                Rect("spar-frame", 0, 0, 140, 32),
                Rect("spar-picker-button", 0, 0, 140, 32),
                Rect("spar-frame", 0, 42, 300, 32),
                Rect("spar-picker-button", 50, 42, 200, 32),
            ]),
        LayoutCase(
            name: "menu-picker-fits-its-column",
            description:
                "A menu Picker whose widest option is wider than its column is exactly the column's width, not the width of its widest option, which is the width of the field beside it.",
            view: {
                VStack(alignment: .leading, spacing: 10) {
                    longLayoutPicker()
                    TextField("Name", text: .constant(""))
                }.frame(width: 284)
            },
            rects: [
                Rect("spar-frame", 0, 0, 284, 74),
                Rect("spar-vstack", 0, 0, 284, 74),
                Rect("spar-picker-button", 0, 0, 284, 32),
                Rect("spar-textfield", 0, 42, 284, 32),
            ]),
        LayoutCase(
            name: "menu-picker-fills-a-narrower-flexible-frame",
            description:
                "A menu Picker in a frame with an infinite maximum width, in a column narrower than its widest option, is the column's width and sits at the frame's leading edge.",
            view: {
                VStack(alignment: .leading) {
                    longLayoutPicker().frame(maxWidth: .infinity)
                }.frame(width: 150)
            },
            rects: [
                Rect("spar-frame", 0, 0, 150, 32),
                Rect("spar-vstack", 0, 0, 150, 32),
                Rect("spar-frame", 0, 0, 150, 32),
                Rect("spar-picker-button", 0, 0, 150, 32),
            ]),
        LayoutCase(
            name: "menu-picker-compresses-in-a-row",
            description:
                "A menu Picker beside a fixed box in a row narrower than both gives up width, so the row fits: it takes what the box and the spacing leave.",
            view: {
                HStack {
                    box(42, 20)
                    longLayoutPicker()
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 32),
                Rect("spar-hstack", 0, 0, 200, 32),
                Rect("spar-frame", 0, 6, 42, 20),
                Rect("spar-picker-button", 50, 0, 150, 32),
            ]),
        LayoutCase(
            name: "menu-picker-stops-at-its-chrome",
            description:
                "A menu Picker alone in a row narrower than its chrome (border, padding, gap and chevron) stops at the chrome's 46 px, and the row overflows its frame equally on both sides.",
            view: {
                HStack { longLayoutPicker() }.frame(width: 30)
            },
            rects: [
                Rect("spar-frame", 0, 0, 30, 32),
                Rect("spar-hstack", -8, 0, 46, 32),
                Rect("spar-picker-button", -8, 0, 46, 32),
            ]),
        LayoutCase(
            name: "text-compresses-beside-a-spacer-and-a-box",
            description:
                "A Text with no line limit, in a row whose children don't fit, gives up width and wraps: it takes what the box, the Spacer's minimum and the spacing leave, and the box ends at the row's trailing edge.",
            view: {
                HStack(alignment: .top) {
                    Text(rowSentence)
                    Spacer()
                    box(60, 80)
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 80),
                Rect("spar-hstack", 0, 0, 200, 80),
                Rect("spar-spacer", 124, 0, 8, 0),
                Rect("spar-frame", 140, 0, 60, 80),
            ]),
        LayoutCase(
            name: "stack-of-text-compresses-in-a-row",
            description:
                "A VStack holding a Text is compressible too: in a row whose children don't fit it takes what its siblings leave, and the Text in it wraps to that width.",
            view: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading) {
                        box(80, 20)
                        Text(rowSentence).frame(height: 60, alignment: .topLeading)
                    }
                    Spacer()
                    box(60, 20)
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 88),
                Rect("spar-hstack", 0, 0, 200, 88),
                Rect("spar-vstack", 0, 0, 116, 88),
                Rect("spar-frame", 0, 0, 80, 20),
                Rect("spar-frame", 0, 28, 116, 60),
                Rect("spar-spacer", 124, 0, 8, 0),
                Rect("spar-frame", 140, 0, 60, 20),
            ]),
        LayoutCase(
            name: "compression-stops-at-the-narrowest-width",
            description:
                "A compressible VStack gives up width only down to its narrowest width, here its 150 px box; what still doesn't fit overflows the frame equally on both sides.",
            view: {
                HStack {
                    VStack {
                        box(150, 20)
                        Text(rowSentence).frame(height: 40, alignment: .topLeading)
                    }
                    box(100, 20)
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 68),
                Rect("spar-hstack", -29, 0, 258, 68),
                Rect("spar-vstack", -29, 0, 150, 68),
                Rect("spar-frame", -29, 0, 150, 20),
                Rect("spar-frame", -29, 28, 150, 40),
                Rect("spar-frame", 129, 24, 100, 20),
            ]),
        LayoutCase(
            name: "fixed-frame-blocks-compression",
            description:
                "A frame that gives a Text a width keeps it, so the row's children don't give way and overflow the frame equally on both sides.",
            view: {
                HStack {
                    Text(rowSentence).frame(width: 150, height: 40)
                    box(100, 20)
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 40),
                Rect("spar-hstack", -29, 0, 258, 40),
                Rect("spar-frame", -29, 0, 150, 40),
                Rect("spar-frame", 129, 10, 100, 20),
            ]),
        LayoutCase(
            name: "context-menu-and-popover-content-in-a-row",
            description:
                "A context menu's or a popover's anchor takes no box, so its content is laid out as if it were in the row itself: a Text under one compresses as any Text does, and a fixed box under one keeps its size and overflows.",
            view: {
                VStack(alignment: .leading) {
                    HStack(alignment: .top) {
                        Text(rowSentence).contextMenu { Button("Copy") {} }
                        Spacer()
                        box(60, 80)
                    }
                    HStack(alignment: .top) {
                        Text(rowSentence).popover(isPresented: .constant(false)) {
                            Text("Details")
                        }
                        Spacer()
                        box(60, 80)
                    }
                    HStack {
                        box(150, 20).contextMenu { Button("Copy") {} }
                        box(100, 20)
                    }
                }
                .frame(width: 200)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 196),
                Rect("spar-vstack", 0, 0, 200, 196),
                Rect("spar-hstack", 0, 0, 200, 80),
                Rect("spar-spacer", 124, 0, 8, 0),
                Rect("spar-frame", 140, 0, 60, 80),
                Rect("spar-hstack", 0, 88, 200, 80),
                Rect("spar-spacer", 124, 88, 8, 0),
                Rect("spar-frame", 140, 88, 60, 80),
                Rect("spar-hstack", 0, 176, 258, 20),
                Rect("spar-frame", 0, 176, 150, 20),
                Rect("spar-frame", 158, 176, 100, 20),
            ]),
        LayoutCase(
            name: "progress-bar-fits-a-narrow-row",
            description:
                "A linear ProgressView is flexible and has no minimum width, so in a row narrower than 200 px it takes the row's width rather than spilling.",
            view: {
                HStack { ProgressView(value: 0.5, total: 1) }.frame(width: 150)
            },
            rects: [
                Rect("spar-frame", 0, 0, 150, 8),
                Rect("spar-hstack", 0, 0, 150, 8),
                Rect("spar-progress", 0, 0, 150, 8),
            ]),
        LayoutCase(
            name: "progress-bars-share-a-row-beside-fixed-content",
            description:
                "Two linear ProgressViews beside a fixed box share the width the box and spacing leave equally, as any flexible children do.",
            view: {
                HStack(spacing: 8) {
                    box(60, 20)
                    ProgressView(value: 0.2, total: 1)
                    ProgressView(value: 0.8, total: 1)
                }
            },
            rects: [
                Rect("spar-hstack", 0, 0, 400, 20),
                Rect("spar-frame", 0, 0, 60, 20),
                Rect("spar-progress", 68, 6, 162, 8),
                Rect("spar-progress", 238, 6, 162, 8),
            ]),
        LayoutCase(
            name: "fixed-size-keeps-a-row-at-its-ideal-width",
            description:
                "An HStack made flexible by its Spacer fills a frame, but with fixedSize it is as wide as its children and the Spacer's minimum, and the frame centers it.",
            view: {
                HStack {
                    box(60, 20); Spacer(); box(60, 20)
                }
                .fixedSize()
                .frame(width: 300)
            },
            rects: [
                Rect("spar-frame", 0, 0, 300, 20),
                Rect("spar-fixed-size", 78, 0, 144, 20),
                Rect("spar-hstack", 78, 0, 144, 20),
                Rect("spar-frame", 78, 0, 60, 20),
                Rect("spar-spacer", 146, 10, 8, 0),
                Rect("spar-frame", 162, 0, 60, 20),
            ]),
        LayoutCase(
            name: "fixed-size-keeps-a-column-at-its-ideal-height",
            description:
                "A VStack made flexible by its Spacer fills a frame's height, but with fixedSize on the vertical axis it is as tall as its children and the Spacer's minimum, and the frame centers it.",
            view: {
                VStack(alignment: .leading) {
                    box(40, 20); Spacer(); box(40, 20)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 100, height: 100)
            },
            rects: [
                Rect("spar-frame", 0, 0, 100, 100),
                Rect("spar-fixed-size", 30, 18, 40, 64),
                Rect("spar-vstack", 30, 18, 40, 64),
                Rect("spar-frame", 30, 18, 40, 20),
                Rect("spar-spacer", 30, 46, 0, 8),
                Rect("spar-frame", 30, 62, 40, 20),
            ]),
        LayoutCase(
            name: "fixed-size-vertical-leaves-the-row-flexible",
            description:
                "fixedSize on the vertical axis alone leaves the row flexible horizontally, so the HStack still fills the frame's width, while its height is its children's.",
            view: {
                HStack {
                    box(60, 20); Spacer()
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 200, height: 100)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 100),
                Rect("spar-fixed-size", 0, 40, 200, 20),
                Rect("spar-hstack", 0, 40, 200, 20),
                Rect("spar-frame", 0, 40, 60, 20),
                Rect("spar-spacer", 68, 50, 132, 0),
            ]),
        LayoutCase(
            name: "fixed-size-horizontal-leaves-the-column-flexible",
            description:
                "fixedSize on the horizontal axis alone leaves the column flexible vertically, so the VStack still fills the frame's height, while its width is its children's.",
            view: {
                VStack(alignment: .leading) {
                    box(40, 20); Spacer()
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: 200, height: 100)
            },
            rects: [
                Rect("spar-frame", 0, 0, 200, 100),
                Rect("spar-fixed-size", 80, 0, 40, 100),
                Rect("spar-vstack", 80, 0, 40, 100),
                Rect("spar-frame", 80, 0, 40, 20),
                Rect("spar-spacer", 80, 28, 0, 72),
            ]),
        LayoutCase(
            name: "fixed-size-blocks-a-text-field-from-a-narrower-frame",
            description:
                "A TextField is never wider than a frame that gives it a width, but with fixedSize it keeps its ideal 200 px width, which overflows the frame equally on both sides.",
            view: {
                TextField("Name", text: .constant(""))
                    .fixedSize()
                    .frame(width: 100)
            },
            rects: [
                Rect("spar-frame", 0, 0, 100, 32),
                Rect("spar-fixed-size", -50, 0, 200, 32),
                Rect("spar-textfield", -50, 0, 200, 32),
            ]),
    ]
}

/// A sentence wider on one line than the rows the compression cases put it in, whose longest word
/// is far narrower than any width they give it, so it wraps to the width it is left.
private let rowSentence = "A sentence too long for the row it is in"

/// A menu picker whose widest option is far wider than any column the cases use.
@MainActor
private func longLayoutPicker() -> some View {
    Picker(
        "Status", selection: .constant("a"),
        options: ["a", "b"]
    ) {
        PickerOption(
            $0 == "a" ? "Archived: kept for reference elsewhere, with its full history" : "Open")
    }
}

/// A picker with more options than are sized by, so it is the token's width.
@MainActor
private func wideLayoutPicker() -> some View {
    Picker("Number", selection: .constant(1), options: Array(1...60)) {
        PickerOption("\($0)")
    }
}

/// Checks the layout fixtures in `Tests/LayoutFixtures/` against the runtime. The browser tests
/// apply the frames and compare the geometry with the rectangles.
///
/// Run with `SPAR_REGENERATE_FIXTURES=1` to rewrite them after an intended change, then review
/// the diff.
@MainActor
@Suite struct LayoutFixtureTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("LayoutFixtures")

    static let regenerating = ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1"

    private func url(_ name: String, _ ext: String) -> URL {
        Self.directory.appendingPathComponent(name).appendingPathExtension(ext)
    }

    /// The one frame mounting the case's view sends.
    private func frame(of layoutCase: LayoutCase) throws -> PatchFrame {
        var frames: [PatchFrame] = []
        let runtime = Runtime(
            scheduler: ManualFrameScheduler(), sink: { frames.append($0) },
            onWarning: { Issue.record("warning: \($0)") })
        runtime.mount(layoutCase.view())
        try #require(frames.count == 1)
        return try #require(frames.first)
    }

    @Test(arguments: LayoutCase.all)
    func fixtureMatchesTheRuntime(_ layoutCase: LayoutCase) throws {
        let bytes = try frame(of: layoutCase).encoded()
        if Self.regenerating {
            try FileManager.default.createDirectory(
                at: Self.directory, withIntermediateDirectories: true)
            try Data(bytes).write(to: url(layoutCase.name, "bin"))
            try Data(layoutCase.json.utf8).write(to: url(layoutCase.name, "json"))
        }
        let stored = try [UInt8](Data(contentsOf: url(layoutCase.name, "bin")))
        let json = try String(
            decoding: Data(contentsOf: url(layoutCase.name, "json")), as: UTF8.self)
        #expect(stored == bytes, "\(layoutCase.name).bin is stale")
        #expect(json == layoutCase.json, "\(layoutCase.name).json is stale")

        // The rectangles must name the frame's layout elements, in document order.
        var tree = HeadlessTree()
        try tree.apply(PatchFrame(decoding: stored))
        let elements = tree.descendants()
            .compactMap(\.classes.first)
            .filter { LayoutCase.measured.contains($0) }
        #expect(elements == layoutCase.rects.map(\.element))
    }

    @Test func directoryHoldsNoStaleFixtures() throws {
        let expected = Set(LayoutCase.all.flatMap { ["\($0.name).bin", "\($0.name).json"] })
        let present = try Set(
            FileManager.default.contentsOfDirectory(atPath: Self.directory.path)
                .filter { $0.hasSuffix(".bin") || $0.hasSuffix(".json") })
        #expect(present == expected)
    }
}
