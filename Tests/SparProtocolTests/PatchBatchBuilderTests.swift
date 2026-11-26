import SparProtocol
import Testing

@Suite struct PatchBatchBuilderTests {
    @Test func definesEachStringOnceBeforeItsFirstUse() {
        var builder = PatchBatchBuilder()
        builder.create(NodeID(2), kind: "button")
        builder.setProp(NodeID(2), key: "type", value: .string("button"))
        builder.createText(NodeID(3), text: "Count: 0")
        builder.insert(NodeID(3), into: NodeID(2))
        builder.insert(NodeID(2), into: .root)
        builder.listen(NodeID(2), event: "click", handler: HandlerID(1))
        #expect(
            builder.takeFrame().ops == [
                .defineString(StringID(1), "button"),
                .create(NodeID(2), kind: StringID(1)),
                .defineString(StringID(2), "type"),
                .setProp(NodeID(2), key: StringID(2), value: .string(StringID(1))),
                .defineString(StringID(3), "Count: 0"),
                .createText(NodeID(3), text: StringID(3)),
                .insert(parent: NodeID(2), child: NodeID(3), before: .null),
                .insert(parent: .root, child: NodeID(2), before: .null),
                .defineString(StringID(4), "click"),
                .listen(NodeID(2), event: StringID(4), handler: HandlerID(1)),
            ])
    }

    @Test func stringTableCarriesAcrossFrames() {
        var builder = PatchBatchBuilder()
        builder.createText(NodeID(3), text: "Count: 0")
        _ = builder.takeFrame()
        #expect(builder.ops.isEmpty)
        builder.setText(NodeID(3), text: "Count: 1")
        builder.setText(NodeID(3), text: "Count: 0")
        #expect(
            builder.takeFrame().ops == [
                .defineString(StringID(2), "Count: 1"),
                .setText(NodeID(3), text: StringID(2)),
                .setText(NodeID(3), text: StringID(1)),
            ])
    }

    @Test func internsCallArgumentsAfterTheMethod() {
        var builder = PatchBatchBuilder()
        builder.call(NodeID(4), method: "scrollIntoView", args: [.string("center"), .bool(true)])
        #expect(
            builder.takeFrame().ops == [
                .defineString(StringID(1), "scrollIntoView"),
                .defineString(StringID(2), "center"),
                .call(NodeID(4), method: StringID(1), args: [.string(StringID(2)), .bool(true)]),
            ])
    }

    @Test func receiverResolvesEveryStringTheBuilderSent() throws {
        var builder = PatchBatchBuilder()
        builder.create(NodeID(2), kind: "input")
        builder.setStyle(NodeID(2), key: "width", value: .float(120))
        builder.setClass(NodeID(2), classes: "field field--money")
        builder.setInputValue(NodeID(2), value: "12,500", seq: 3)
        builder.unlisten(NodeID(2), event: "input")
        builder.remove(NodeID(2))
        let bytes = try builder.takeFrame().encoded()

        var receiver = StringTable()
        for op in try PatchFrame(decoding: bytes).ops {
            if case .defineString(let id, let string) = op {
                try receiver.define(id, string)
            }
        }
        for string in ["input", "width", "field field--money", "12,500"] {
            #expect(receiver.id(for: string) == builder.strings.id(for: string))
        }
    }
}

@Suite struct AnimationSegmentTests {
    @Test func segmentsThatChangeNothingAreLeftOut() {
        var builder = PatchBatchBuilder()
        builder.animate(NodeID(1), duration: 0.5, bounce: 0)
        builder.animate(.null)
        builder.remove(NodeID(2))
        builder.animate(NodeID(1), duration: 0.5, bounce: 0)
        builder.leave(NodeID(3))
        builder.animate(NodeID(1), duration: 0.5, bounce: 0)
        builder.leave(NodeID(4))
        builder.animate(.null)
        #expect(
            builder.takeFrame().ops == [
                .remove(NodeID(2)),
                .animate(scope: NodeID(1), duration: .float(0.5), bounce: .float(0)),
                .leave(NodeID(3)), .leave(NodeID(4)),
            ])
    }
}
