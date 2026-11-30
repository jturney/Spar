import SparHeadless
import SparProtocol
import Testing

/// The headless tree rejects what the renderer rejects, so runtime bugs fail tests.
@Suite struct HeadlessTreeTests {
    func applying(_ ops: [PatchOp]) throws(HeadlessError) -> HeadlessTree {
        var tree = HeadlessTree()
        try tree.apply(PatchFrame(ops: [.defineString(StringID(1), "div")] + ops))
        return tree
    }

    @Test func buildsAndRemovesSubtrees() throws {
        var tree = try applying([
            .create(NodeID(2), kind: StringID(1)),
            .create(NodeID(3), kind: StringID(1)),
            .insert(parent: NodeID(2), child: NodeID(3), before: .null),
            .insert(parent: .root, child: NodeID(2), before: .null),
        ])
        #expect(tree.markup == "<div><div></div></div>")
        try tree.apply(PatchFrame(ops: [.remove(NodeID(2))]))
        #expect(tree.markup == "")
        #expect(tree.nodes[NodeID(3)] == nil, "descendants are forgotten")
    }

    @Test func scrollIntoViewTakesAnOptionalAlignment() throws {
        let tree = try applying([
            .create(NodeID(2), kind: StringID(1)),
            .insert(parent: .root, child: NodeID(2), before: .null),
            .defineString(StringID(2), "scrollIntoView"),
            .defineString(StringID(3), "center"),
            .call(NodeID(2), method: StringID(2), args: []),
            .call(NodeID(2), method: StringID(2), args: [.string(StringID(3))]),
        ])
        #expect(tree.scrollRequests.map(\.alignment) == [nil, "center"])
    }

    @Test(arguments: [
        [PatchValue.string(StringID(3))],
        [.bool(true)],
        [.string(StringID(4)), .string(StringID(4))],
    ])
    func scrollIntoViewRejectsOtherArguments(args: [PatchValue]) {
        #expect(throws: HeadlessError.invalidCallArguments(NodeID(2), op: 6)) {
            try applying([
                .create(NodeID(2), kind: StringID(1)),
                .insert(parent: .root, child: NodeID(2), before: .null),
                .defineString(StringID(2), "scrollIntoView"),
                .defineString(StringID(3), "middle"),
                .defineString(StringID(4), "start"),
                .call(NodeID(2), method: StringID(2), args: args),
            ])
        }
    }

    @Test(arguments: [
        (
            [PatchOp.insert(parent: .root, child: NodeID(9), before: .null)],
            HeadlessError.unknownNode(NodeID(9), op: 1)
        ),
        ([.create(NodeID(1), kind: StringID(1))], .duplicateNode(NodeID(1), op: 1)),
        ([.create(NodeID(2), kind: StringID(7))], .unknownString(StringID(7), op: 1)),
        ([.defineString(StringID(5), "x")], .stringOutOfOrder(StringID(5), op: 1)),
        ([.remove(.root)], .invalidInsert(.root, op: 1)),
        (
            [
                .create(NodeID(2), kind: StringID(1)),
                .insert(parent: .root, child: NodeID(2), before: .null),
                .insert(parent: NodeID(2), child: .root, before: .null),
            ],
            .invalidInsert(.root, op: 3)
        ),
        (
            [
                .defineString(StringID(2), "hi"), .createText(NodeID(2), text: StringID(2)),
                .setProp(NodeID(2), key: StringID(1), value: .null),
            ],
            .wrongNodeType(NodeID(2), op: 3)
        ),
        (
            [
                .create(NodeID(2), kind: StringID(1)), .create(NodeID(3), kind: StringID(1)),
                .insert(parent: NodeID(2), child: NodeID(3), before: .null),
                .insert(parent: NodeID(3), child: NodeID(2), before: .null),
            ],
            .invalidInsert(NodeID(2), op: 4)
        ),
    ])
    func rejects(ops: [PatchOp], error: HeadlessError) {
        #expect(throws: error) { try applying(ops) }
    }

    @Test func removedIDsAreNeverValidAgain() throws {
        var tree = try applying([.create(NodeID(2), kind: StringID(1)), .remove(NodeID(2))])
        #expect(throws: HeadlessError.duplicateNode(NodeID(2), op: 0)) {
            try tree.apply(PatchFrame(ops: [.create(NodeID(2), kind: StringID(1))]))
        }
    }
}
