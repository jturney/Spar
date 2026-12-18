import SparCore
import SparHeadless
import Testing

/// Nested content whose flexibility depends on what is inside it, so resolving one level
/// dirties the next one up while the loop runs.
private struct Nested: View {
    var flexible: Bool

    var body: some View {
        VStack {
            HStack {
                VStack {
                    Text("a")
                    if flexible { Text("b").frame(maxWidth: .infinity) }
                }
                Text("c")
            }
            VStack {
                HStack {
                    Text("d").frame(maxHeight: .infinity)
                    Text("e")
                }
                Text("f")
            }
            .padding()
        }
    }
}

/// Many rows, each a few elements deep, all flexible.
private struct Rows: View {
    var count: Int

    var body: some View {
        VStack {
            ForEach(0..<count, id: \.self) { index in
                HStack {
                    Text("\(index)")
                    VStack { Text("x").frame(maxWidth: .infinity) }
                }
            }
        }
    }
}

@MainActor
@Suite struct LayoutOrderTests {
    // Captured from the loop that rescanned the whole dirty set on every pass.
    private static let expectedMounted: [String] = [
        #"listen 1 "popstate""#,
        #"create 2 "div""#,
        #"create 3 "div""#,
        #"create 4 "div""#,
        #"create 5 "span""#,
        #"createText 6 "a""#,
        #"insert 6 into 5 before 0"#,
        #"setClass 5 "spar-text spar-compress-h""#,
        #"insert 5 into 4 before 0"#,
        #"setClass 4 "spar-vstack spar-align-center spar-compress-h""#,
        #"insert 4 into 3 before 0"#,
        #"create 7 "span""#,
        #"createText 8 "c""#,
        #"insert 8 into 7 before 0"#,
        #"setClass 7 "spar-text spar-compress-h""#,
        #"insert 7 into 3 before 0"#,
        #"setClass 3 "spar-hstack spar-align-center spar-compress-h""#,
        #"insert 3 into 2 before 0"#,
        #"create 9 "div""#,
        #"setStyle 9 "padding-block-end"="var(--spar-space-4)""#,
        #"setStyle 9 "padding-block-start"="var(--spar-space-4)""#,
        #"setStyle 9 "padding-inline-end"="var(--spar-space-4)""#,
        #"setStyle 9 "padding-inline-start"="var(--spar-space-4)""#,
        #"create 10 "div""#,
        #"create 11 "div""#,
        #"create 12 "div""#,
        #"create 13 "span""#,
        #"createText 14 "d""#,
        #"insert 14 into 13 before 0"#,
        #"setClass 13 "spar-text spar-compress-h""#,
        #"insert 13 into 12 before 0"#,
        #"setClass 12 "spar-frame spar-frame-center spar-fill-v spar-compress-h""#,
        #"insert 12 into 11 before 0"#,
        #"create 15 "span""#,
        #"createText 16 "e""#,
        #"insert 16 into 15 before 0"#,
        #"setClass 15 "spar-text spar-compress-h""#,
        #"insert 15 into 11 before 0"#,
        #"setClass 11 "spar-hstack spar-align-center spar-fill-v spar-compress-h""#,
        #"insert 11 into 10 before 0"#,
        #"create 17 "span""#,
        #"createText 18 "f""#,
        #"insert 18 into 17 before 0"#,
        #"setClass 17 "spar-text spar-compress-h""#,
        #"insert 17 into 10 before 0"#,
        #"setClass 10 "spar-vstack spar-align-center spar-fill-v spar-compress-h""#,
        #"insert 10 into 9 before 0"#,
        #"setClass 9 "spar-padding spar-fill-v spar-compress-h""#,
        #"insert 9 into 2 before 0"#,
        #"setClass 2 "spar-vstack spar-align-center spar-fill-v spar-compress-h""#,
        #"insert 2 into 1 before 0"#,
    ]

    private static let expectedGrown: [String] = [
        #"create 19 "div""#,
        #"create 20 "span""#,
        #"createText 21 "b""#,
        #"insert 21 into 20 before 0"#,
        #"setClass 20 "spar-text spar-compress-h""#,
        #"insert 20 into 19 before 0"#,
        #"setClass 19 "spar-frame spar-frame-center spar-fill-h spar-compress-h""#,
        #"insert 19 into 4 before 0"#,
        #"setClass 4 "spar-vstack spar-align-center spar-fill-h spar-compress-h""#,
        #"setClass 3 "spar-hstack spar-align-center spar-fill-h spar-compress-h""#,
        #"setClass 2 "spar-vstack spar-align-center spar-fill-h spar-fill-v spar-compress-h""#,
    ]

    private static let expectedShrunk: [String] = [
        #"remove 19"#,
        #"setClass 4 "spar-vstack spar-align-center spar-compress-h""#,
        #"setClass 3 "spar-hstack spar-align-center spar-compress-h""#,
        #"setClass 2 "spar-vstack spar-align-center spar-fill-v spar-compress-h""#,
    ]

    @Test func parentsDirtiedWhileResolvingAreHandledInOrder() throws {
        let host = HeadlessHost()
        try host.mount(Nested(flexible: false))
        let mounted = host.lastOps
        try host.update(Nested(flexible: true))
        let grown = host.lastOps
        try host.update(Nested(flexible: false))
        let shrunk = host.lastOps
        #expect(mounted == Self.expectedMounted)
        #expect(grown == Self.expectedGrown)
        #expect(shrunk == Self.expectedShrunk)
    }

    @Test func mountingManyElementsOrdersLayoutInLinearithmicSteps() throws {
        let host = HeadlessHost()
        try host.mount(Rows(count: 2000))
        let elements = host.findAll { _ in true }.count
        let steps = host.layoutOrderSteps
        #expect(elements > 5000)
        // The old rescanning loop took over 36 million steps for this tree (2,500 times the
        // elements); a heap takes about ten per element.
        #expect(steps < elements * 40)
    }
}
