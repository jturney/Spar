import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct TextModifierTests {
    @Test func aLineLimitIsAClassAndAStyleOnTheText() throws {
        let host = HeadlessHost()
        try host.mount(Text("Long").lineLimit(3))
        let element = try #require(host.find(text: "Long"))
        #expect(element.classes.contains("spar-line-limited"))
        #expect(!element.classes.contains("spar-line-limit-one"))
        #expect(element.styles["--spar-line-limit"]?.description == "3")
        #expect(host.warnings.isEmpty)
    }

    @Test func aLimitOfOneIsMarkedForTheOneLineRule() throws {
        let host = HeadlessHost()
        try host.mount(Text("Long").lineLimit(1))
        let element = try #require(host.find(text: "Long"))
        #expect(element.classes.contains("spar-line-limited"))
        #expect(element.classes.contains("spar-line-limit-one"))
        #expect(element.styles["--spar-line-limit"]?.description == "1")
    }

    @Test func aLimitOnAStackIsOnTheStackAndInheritedByTheText() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("One")
                Text("Two")
            }.lineLimit(2))
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes.contains("spar-line-limited"))
        #expect(stack.styles["--spar-line-limit"]?.description == "2")
        #expect(host.find(text: "One")?.styles["--spar-line-limit"] == nil)
        #expect(host.find(text: "Two")?.classes.contains("spar-line-limited") == false)
    }

    @Test func noLimitUndoesALimitFurtherOut() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Cut")
                Text("Whole").lineLimit(nil)
            }.lineLimit(1))
        let whole = try #require(host.find(text: "Whole"))
        #expect(whole.classes.contains("spar-line-unlimited"))
        #expect(whole.styles["--spar-line-limit"] == nil)
    }

    @Test func aLimitThatIsNotPositiveIsIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Zero").lineLimit(0)
                Text("Negative").lineLimit(-2)
            })
        for text in ["Zero", "Negative"] {
            let element = try #require(host.find(text: text))
            #expect(!element.classes.contains("spar-line-limited"))
            #expect(element.styles["--spar-line-limit"] == nil)
        }
        #expect(host.warnings.count == 2)
        #expect(host.warnings.allSatisfy { $0.contains("lineLimit") })
    }

    @Test func changingTheLimitSendsOnlySetStyle() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").lineLimit(2))
        try host.update(Text("a").lineLimit(3))
        #expect(host.lastOps == ["setStyle 2 \"--spar-line-limit\"=\"3\""])
    }

    @Test func multilineTextAlignmentIsAClass() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("L").multilineTextAlignment(.leading)
                Text("C").multilineTextAlignment(.center)
                Text("T").multilineTextAlignment(.trailing)
            })
        #expect(host.find(text: "L")?.classes.contains("spar-text-align-leading") == true)
        #expect(host.find(text: "C")?.classes.contains("spar-text-align-center") == true)
        #expect(host.find(text: "T")?.classes.contains("spar-text-align-trailing") == true)
    }

    @Test func multilineTextAlignmentOnAStackIsInheritedByTheText() throws {
        let host = HeadlessHost()
        try host.mount(VStack { Text("In") }.multilineTextAlignment(.center))
        #expect(host.find(kind: "div")?.classes.contains("spar-text-align-center") == true)
        #expect(host.find(text: "In")?.classes.contains("spar-text-align-center") == false)
    }
}
