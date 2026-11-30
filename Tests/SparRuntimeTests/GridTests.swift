import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// A grid whose second row has a third cell while `shown`.
private struct ThirdCell: View {
    var shown: Bool

    var body: some View {
        Grid {
            GridRow {
                Text("a")
                Text("b")
            }
            GridRow {
                Text("c")
                Text("d")
                if shown { Text("e") }
            }
        }
    }
}

@MainActor
@Suite struct GridTests {
    private func grid(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.findAll { $0.classes.contains("spar-grid") }.first)
    }

    private func children(of node: HeadlessNode, in host: HeadlessHost) -> [HeadlessNode] {
        node.children.compactMap { host.tree.nodes[$0] }
    }

    // MARK: Structure

    @Test func aGridHoldsRowsThatHoldCells() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a")
                    Text("b")
                }
                GridRow {
                    Text("c")
                    Text("d")
                }
            })
        let grid = try grid(host)
        #expect(grid.classes.starts(with: ["spar-grid", "spar-grid-align-center"]))
        let rows = children(of: grid, in: host)
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.classes.first == "spar-grid-row" })
        let cells = rows.map { children(of: $0, in: host).map { host.text(of: $0) } }
        #expect(cells == [["a", "b"], ["c", "d"]])
        #expect(host.warnings.isEmpty)
    }

    @Test func aGridUsesItsAlignmentAndSpacing() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow { Text("a") }
            })
        let grid = try grid(host)
        #expect(grid.classes.contains("spar-grid-align-top-leading"))
        #expect(grid.styles["column-gap"]?.description == "12px")
        #expect(grid.styles["row-gap"]?.description == "4px")
    }

    @Test func aGridWithoutSpacingSendsNoGap() throws {
        let host = HeadlessHost()
        try host.mount(Grid { GridRow { Text("a") } })
        let grid = try grid(host)
        #expect(grid.styles["column-gap"] == nil)
        #expect(grid.styles["row-gap"] == nil)
    }

    @Test func aBadSpacingIsAWarningAndIgnored() throws {
        let host = HeadlessHost()
        try host.mount(Grid(horizontalSpacing: -1) { GridRow { Text("a") } })
        #expect(try grid(host).styles["column-gap"] == nil)
        #expect(host.warnings.count == 1)
    }

    // MARK: Tracks

    @Test func columnsOfFixedCellsAreAuto() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a")
                    Text("b")
                    Text("c")
                }
                GridRow {
                    Text("d")
                    Text("e")
                    Text("f")
                }
            })
        let grid = try grid(host)
        #expect(grid.styles["grid-template-columns"]?.description == "auto auto auto")
        #expect(grid.styles["grid-template-rows"]?.description == "auto auto")
        #expect(!grid.classes.contains("spar-fill-h"))
        #expect(!grid.classes.contains("spar-fill-v"))
    }

    @Test func aColumnWithAFlexibleCellIsOneFr() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("Name")
                    Text("wide").frame(maxWidth: .infinity)
                    Text("Unit")
                }
                GridRow {
                    Text("a")
                    Text("b")
                    Text("c")
                }
            })
        let grid = try grid(host)
        #expect(grid.styles["grid-template-columns"]?.description == "auto 1fr auto")
        #expect(grid.classes.contains("spar-fill-h"))
        #expect(!grid.classes.contains("spar-fill-v"))
    }

    @Test func aRowWithAVerticallyFlexibleCellIsOneFr() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow { Text("a") }
                GridRow { Text("tall").frame(maxHeight: .infinity) }
            })
        let grid = try grid(host)
        #expect(grid.styles["grid-template-rows"]?.description == "auto 1fr")
        #expect(grid.classes.contains("spar-fill-v"))
        #expect(!grid.classes.contains("spar-fill-h"))
    }

    @Test func theColumnCountIsTheGreatestSumOfSpans() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a")
                    Text("b")
                }
                GridRow {
                    Text("wide").gridCellColumns(2)
                }
                GridRow {
                    Text("c")
                    Text("d").gridCellColumns(2)
                }
            })
        let grid = try grid(host)
        #expect(grid.styles["grid-template-columns"]?.description == "auto auto auto")
        #expect(host.find(text: "wide")?.styles["grid-column-end"]?.description == "span 2")
        #expect(host.find(text: "d")?.styles["grid-column-end"]?.description == "span 2")
        #expect(host.find(text: "a")?.styles["grid-column-end"] == nil)
        #expect(host.warnings.isEmpty)
    }

    @Test func aFlexibleCellThatSpansMakesItsLastColumnFlexible() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a")
                    Text("b")
                }
                GridRow {
                    Text("wide").frame(maxWidth: .infinity).gridCellColumns(2)
                }
            })
        #expect(try grid(host).styles["grid-template-columns"]?.description == "auto 1fr")
    }

    @Test func aFlexibleSpanKeepsAnExistingFlexibleColumn() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a").frame(maxWidth: .infinity)
                    Text("b")
                }
                GridRow {
                    Text("wide").frame(maxWidth: .infinity).gridCellColumns(2)
                }
            })
        #expect(try grid(host).styles["grid-template-columns"]?.description == "1fr auto")
    }

    @Test func aViewOutsideARowIsOneCellAcrossEveryColumn() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a")
                    Text("b")
                }
                Divider()
                GridRow {
                    Text("c")
                    Text("d")
                }
            })
        let grid = try grid(host)
        #expect(grid.styles["grid-template-columns"]?.description == "auto auto")
        #expect(grid.styles["grid-template-rows"]?.description == "auto auto auto")
        let parts = children(of: grid, in: host)
        #expect(parts[1].classes.first == "spar-divider")
        // A divider is not flexible along the row, so it adds no flexible column.
        #expect(!grid.classes.contains("spar-fill-h"))
    }

    @Test func aGridWithNoRowsHasOneColumn() throws {
        let host = HeadlessHost()
        try host.mount(Grid { Text("only") })
        #expect(try grid(host).styles["grid-template-columns"]?.description == "auto")
    }

    @Test func aGridIsFlexibleInsideItsParentStack() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Grid {
                    GridRow { Text("a").frame(maxWidth: .infinity) }
                }
            })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes.contains("spar-fill-h"))
    }

    // MARK: Changes

    @Test func aRowThatGainsACellSendsOneChangedStyle() throws {
        let host = HeadlessHost()
        try host.mount(ThirdCell(shown: false))
        try host.update(ThirdCell(shown: true))
        let styles = host.lastOps.filter { $0.hasPrefix("setStyle") }
        #expect(styles.count == 1)
        #expect(styles.first?.contains("grid-template-columns") == true)
        #expect(styles.first?.contains("auto auto auto") == true)
    }

    @Test func aCellThatBecomesFlexibleChangesOneColumn() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow {
                    Text("a")
                    Text("b")
                }
            })
        try host.update(
            Grid {
                GridRow {
                    Text("a")
                    Text("b").frame(maxWidth: .infinity)
                }
            })
        #expect(try grid(host).styles["grid-template-columns"]?.description == "auto 1fr")
        #expect(try grid(host).classes.contains("spar-fill-h"))
    }

    @Test func aRowThatLosesItsOnlyFlexibleCellIsNotFlexibleAgain() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow { Text("a").frame(maxWidth: .infinity) }
            })
        #expect(try grid(host).classes.contains("spar-fill-h"))
        try host.update(Grid { GridRow { Text("a") } })
        #expect(!(try grid(host).classes.contains("spar-fill-h")))
        #expect(try grid(host).styles["grid-template-columns"]?.description == "auto")
    }

    // MARK: Column alignments

    @Test func aColumnAlignmentIsAClassOnItsCells() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid(alignment: .leading, columnAlignments: [.trailing, .center]) {
                GridRow {
                    Text("a")
                    Text("b")
                    Text("c")
                }
                GridRow {
                    Text("d")
                    Text("e")
                    Text("f")
                }
            })
        let expected = [
            "a": "spar-grid-col-trailing", "b": "spar-grid-col-center",
            "d": "spar-grid-col-trailing",
            "e": "spar-grid-col-center",
        ]
        for (text, name) in expected {
            #expect(host.find(text: text)?.classes.contains(name) == true, "\(text)")
        }
        // A column not listed, or listed with the grid's own alignment, has no class of its own.
        for text in ["c", "f"] {
            let classes = try #require(host.find(text: text)).classes
            #expect(classes.allSatisfy { !$0.hasPrefix("spar-grid-col-") }, "\(text)")
        }
    }

    @Test func aSpanningCellIsPlacedByTheGridNotByAColumn() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid(alignment: .leading, columnAlignments: [.trailing]) {
                GridRow {
                    Text("a")
                    Text("b")
                }
                GridRow { Text("wide").gridCellColumns(2) }
            })
        #expect(
            host.find(text: "wide")?.classes.allSatisfy { !$0.hasPrefix("spar-grid-col-") } == true)
    }

    @Test func aCellAddedLaterIsPlacedToo() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid(alignment: .leading, columnAlignments: [.trailing]) {
                GridRow { Text("a") }
            })
        try host.update(
            Grid(alignment: .leading, columnAlignments: [.trailing]) {
                GridRow { Text("a") }
                GridRow { Text("b") }
            })
        #expect(host.find(text: "b")?.classes.contains("spar-grid-col-trailing") == true)
    }

    @Test func changingTheColumnAlignmentsSendsSetClassOnTheCellsOnly() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid(alignment: .leading, columnAlignments: [.trailing]) {
                GridRow { Text("a") }
            })
        try host.update(
            Grid(alignment: .leading, columnAlignments: [.center]) {
                GridRow { Text("a") }
            })
        #expect(host.find(text: "a")?.classes.contains("spar-grid-col-center") == true)
        #expect(host.lastOps.allSatisfy { $0.hasPrefix("setClass") })
    }

    // MARK: Modifier

    @Test func aCellSpanBelowOneWarnsAndIsIgnored() throws {
        let host = HeadlessHost()
        try host.mount(
            Grid {
                GridRow { Text("a").gridCellColumns(0) }
            })
        #expect(host.find(text: "a")?.styles["grid-column-end"] == nil)
        #expect(host.warnings.count == 1)
    }

    @Test func theSpanStyleIsCheckedBeforeItIsSent() {
        #expect(isAllowedModifierStyle(name: "grid-column-end", value: .string("span 3")))
        #expect(!isAllowedModifierStyle(name: "grid-column-end", value: .string("span 0")))
        #expect(!isAllowedModifierStyle(name: "grid-column-end", value: .string("span x")))
        #expect(!isAllowedModifierStyle(name: "grid-column-end", value: .string("2")))
        #expect(!isAllowedModifierStyle(name: "grid-column-end", value: .string("span 2 3")))
        #expect(!isAllowedModifierStyle(name: "grid-column-end", value: .string("var(--spar-x)")))
        #expect(!isAllowedModifierStyle(name: "grid-column", value: .string("span 2")))
    }
}
