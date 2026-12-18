import SparProtocol

/// A node in a ``HeadlessTree``.
public struct HeadlessNode: Hashable, Sendable {
    /// The node's id in the session.
    public let id: NodeID
    /// The element kind (`div`, `span`), or `#text` for a text node, or `#root`.
    public let kind: String
    /// The text of a text node.
    public internal(set) var text: String?
    /// The element's attributes, by name.
    public internal(set) var attributes: [String: PatchValueText] = [:]
    /// The element's inline styles, by property.
    public internal(set) var styles: [String: PatchValueText] = [:]
    /// The element's class list.
    public internal(set) var classes: [String] = []
    /// The events forwarded to Swift, with their handler ids.
    public internal(set) var listeners: [String: HandlerID] = [:]
    /// The value of a text input.
    public internal(set) var inputValue = ""
    /// The number of `input` events reported for this text input: the `seq` of the latest.
    public internal(set) var reportedInputSeq: UInt64 = 0
    /// The child nodes, in order.
    public internal(set) var children: [NodeID] = []
    /// The parent node, or ``NodeID/null`` when detached.
    public internal(set) var parent: NodeID = .null
    /// Whether the element is leaving: `leave` started its exit, and it stays until a `remove`
    /// frees it or an `insert` brings it back.
    public internal(set) var isLeaving = false

    /// Whether this is a text node.
    public var isText: Bool { kind == "#text" }
}

/// A value from `setProp` or `setStyle`, with its string resolved.
public enum PatchValueText: Hashable, Sendable, CustomStringConvertible {
    /// A boolean.
    case bool(Bool)
    /// An integer.
    case int(Int64)
    /// A float.
    case float(Double)
    /// A string.
    case string(String)
    /// Raw bytes, which only calls take.
    case bytes([UInt8])

    /// The value as the DOM would show it.
    public var description: String {
        switch self {
        case .bool(let value): "\(value)"
        case .int(let value): "\(value)"
        case .float(let value): "\(value)"
        case .string(let value): value
        case .bytes(let value): "<\(value.count) bytes>"
        }
    }
}

/// Why a frame could not be applied to a ``HeadlessTree``.
///
/// The cases mirror the renderer's apply errors in `docs/protocol.md`, so a runtime bug that the
/// renderer would reject fails a headless test too.
public enum HeadlessError: Error, Hashable, Sendable {
    /// The frame did not decode.
    case malformed(ProtocolError)
    /// The runtime sent ops that could not be encoded.
    case unencodable(PatchEncodingError)
    /// An event was sent to a node that is `nil`: the lookup that should have found it found
    /// nothing, as `find(text:)` does for text the page doesn't show.
    case noNode
    /// ``HeadlessHost/settle(until:timeout:)`` timed out before its condition held.
    case conditionNotMet(timeout: Duration)
    /// An op named a node that doesn't exist.
    case unknownNode(NodeID, op: Int)
    /// A create used an id used before.
    case duplicateNode(NodeID, op: Int)
    /// An op used a string id that isn't defined.
    case unknownString(StringID, op: Int)
    /// A `defineString` was out of order.
    case stringOutOfOrder(StringID, op: Int)
    /// An op was applied to the wrong kind of node.
    case wrongNodeType(NodeID, op: Int)
    /// An insert or remove broke the tree's rules.
    case invalidInsert(NodeID, op: Int)
    /// A call's arguments were not what its method takes, as `scrollIntoView` with an
    /// alignment other than `start`, `center`, `end` or `nearest`.
    case invalidCallArguments(NodeID, op: Int)
}

/// An in-memory stand-in for the renderer's DOM, for tests.
///
/// It applies frames with the renderer's rules and rejects anything the renderer would reject.
/// Unlike the renderer it applies ops one at a time, so a rejected frame may be partly applied;
/// tests treat any rejection as a failure.
public struct HeadlessTree: Sendable {
    /// Every node that exists, by id.
    public private(set) var nodes: [NodeID: HeadlessNode] = [
        .root: HeadlessNode(id: .root, kind: "#root")
    ]
    /// The session string table.
    public private(set) var strings = StringTable()
    private var usedIDs: Set<NodeID> = [.null, .root]
    /// The element with keyboard focus, as `call focus` and `call blur` and the user leave it.
    public internal(set) var focused: NodeID?
    /// The page's history entries, as `pushHistory` and `replaceHistory` leave them: the index
    /// Swift gave each, and its location fragment.
    public private(set) var pageHistory: [(index: Int, fragment: String)] = [(0, "")]
    /// The entry the page shows.
    public private(set) var pageHistoryPosition = 0
    /// The page's location fragment.
    public internal(set) var location = ""
    /// The JSON text of each event an extension instance's root sent with `emitEvent`, oldest
    /// first.
    public private(set) var emittedEvents: [String] = []
    /// Each `call scrollIntoView`, oldest first: the element and the alignment it was given
    /// (`nil` when none was).
    public private(set) var scrollRequests: [(node: NodeID, alignment: String?)] = []
    /// The document each PDF viewer holds, whole, as the page would show it: the bytes the
    /// `loadPDF` calls to it brought, once the last chunk arrived.
    public private(set) var pdfDocuments: [NodeID: [UInt8]] = [:]
    /// How many `loadPDF` calls the page has had in all, a chunk each.
    public private(set) var pdfChunkCount = 0
    /// The documents still arriving: the bytes so far and the length they will be.
    private var pdfArriving: [NodeID: (bytes: [UInt8], total: Int)] = [:]
    /// The open modal dialogs, oldest first, each with the element that had the focus before it
    /// opened, which gets it back when the dialog closes.
    public private(set) var openDialogs: [(dialog: NodeID, returnFocus: NodeID?)] = []
    /// The open popovers, oldest first, each with the element that had the focus before it
    /// opened. Unlike a dialog's, a popover's page closes it, on a click outside or Escape.
    public private(set) var openPopovers: [(popover: NodeID, returnFocus: NodeID?)] = []
    /// The element last clicked. As in the renderer, a dialog returns the focus to it when
    /// nothing had the focus, since WebKit doesn't focus a button that is clicked.
    var lastClicked: NodeID?
    /// The drop destinations that refuse the drag in progress, with each one's reason, as
    /// `refuseDrops` leaves them. As on the page, they are cleared when a drag ends, which
    /// ``HeadlessHost/send(_:to:)`` does for a `spar-drop` or `spar-dragend`.
    public internal(set) var dropRefusals: [NodeID: String] = [:]
    /// The elements leaving, in the order `leave` started them, until the test reports them
    /// left with ``HeadlessHost/finishLeaving()``.
    public internal(set) var leaving: [NodeID] = []
    /// The animation each op is applied in, as the latest `animate` set it in the frame: its
    /// scope, or `nil` outside any segment.
    public private(set) var animationScope: NodeID?
    /// The scope of the animated segment each element was last inserted or left in, so tests
    /// can tell which changes animate.
    public private(set) var animatedChanges: [(op: String, node: NodeID, scope: NodeID)] = []

    /// Creates a tree holding only the root.
    public init() {}

    /// The root node.
    public var root: HeadlessNode { nodes[.root] ?? HeadlessNode(id: .root, kind: "#root") }

    /// Decodes and applies a frame.
    public mutating func apply(_ bytes: [UInt8]) throws(HeadlessError) {
        let frame: PatchFrame
        do {
            frame = try PatchFrame(decoding: bytes)
        } catch {
            throw .malformed(error)
        }
        try apply(frame)
    }

    /// Applies a frame's ops in order.
    public mutating func apply(_ frame: PatchFrame) throws(HeadlessError) {
        animationScope = nil
        animatedChanges = []
        for (index, op) in frame.ops.enumerated() {
            try apply(op, at: index)
        }
        animationScope = nil
    }

    // swift-format-ignore: FunctionLength
    private mutating func apply(_ op: PatchOp, at index: Int) throws(HeadlessError) {
        switch op {
        case .defineString(let id, let value):
            do {
                try strings.define(id, value)
            } catch {
                throw .stringOutOfOrder(id, op: index)
            }
        case .create(let node, let kind):
            try create(HeadlessNode(id: node, kind: string(kind, index)), at: index)
        case .createText(let node, let text):
            var textNode = HeadlessNode(id: node, kind: "#text")
            textNode.text = try string(text, index)
            try create(textNode, at: index)
        case .setText(let node, let text):
            var target = try existing(node, index)
            guard target.isText else { throw .wrongNodeType(node, op: index) }
            target.text = try string(text, index)
            nodes[node] = target
        case .setProp(let node, let key, let value):
            var target = try element(node, index)
            target.attributes[try string(key, index)] = try resolve(value, index)
            nodes[node] = target
        case .setStyle(let node, let key, let value):
            var target = try element(node, index)
            target.styles[try string(key, index)] = try resolve(value, index)
            nodes[node] = target
        case .setClass(let node, let classes):
            var target = try element(node, index)
            target.classes = try string(classes, index).split(separator: " ").map(String.init)
            nodes[node] = target
        case .insert(let parent, let child, let before):
            try insert(child, into: parent, before: before, at: index)
            if nodes[child]?.isLeaving == true {
                nodes[child]?.isLeaving = false
                leaving.removeAll { $0 == child }
            }
            if let scope = animationScope {
                animatedChanges.append(("insert", child, scope))
            }
        case .remove(let node):
            let target = try existing(node, index)
            guard node != .root else { throw .invalidInsert(node, op: index) }
            detach(target)
            forget(node)
        case .animate(let scope, _, _):
            if scope != .null {
                _ = try existing(scope, index)
            }
            animationScope = scope == .null ? nil : scope
        case .refuseDrops(let refusals):
            for refusal in refusals {
                _ = try element(refusal.node, index)
                if let reason = refusal.reason {
                    dropRefusals[refusal.node] = try string(reason, index)
                } else {
                    dropRefusals[refusal.node] = nil
                }
            }
        case .leave(let node):
            var target = try element(node, index)
            guard node != .root else { throw .invalidInsert(node, op: index) }
            if !target.isLeaving {
                target.isLeaving = true
                leaving.append(node)
            }
            nodes[node] = target
            if let scope = animationScope {
                animatedChanges.append(("leave", node, scope))
            }
        case .listen(let node, let event, let handler):
            var target = try element(node, index)
            target.listeners[try string(event, index)] = handler
            nodes[node] = target
        case .unlisten(let node, let event):
            var target = try element(node, index)
            target.listeners[try string(event, index)] = nil
            nodes[node] = target
        case .call(let node, let method, let args):
            _ = try element(node, index)
            let name = try string(method, index)
            for arg in args {
                _ = try resolve(arg, index)
            }
            if name == "showModal" || name == "close" {
                guard nodes[node]?.kind == "dialog" else { throw .wrongNodeType(node, op: index) }
                if name == "showModal" {
                    showModal(node)
                } else {
                    close(node)
                }
            } else if name == "scrollIntoView" {
                guard args.count <= 1 else { throw .invalidCallArguments(node, op: index) }
                var alignment: String?
                if case .string(let id)? = args.first {
                    alignment = try string(id, index)
                } else if !args.isEmpty {
                    throw .invalidCallArguments(node, op: index)
                }
                if let alignment, !["start", "center", "end", "nearest"].contains(alignment) {
                    throw .invalidCallArguments(node, op: index)
                }
                scrollRequests.append((node, alignment))
            } else if name == "showPopover" || name == "hidePopover" {
                let popover = nodes[node]?.attributes["popover"]
                guard popover != nil, popover != .bool(false) else {
                    throw .wrongNodeType(node, op: index)
                }
                if name == "showPopover" {
                    showPopover(node)
                } else {
                    hidePopover(node)
                }
            } else if name == "loadPDF" {
                // As the renderer checks: the node is a PDF viewer, the arguments are an offset,
                // the document's length and the bytes, and the chunk lies within the document.
                guard nodes[node]?.attributes["data-spar-pdf"] != nil else {
                    throw .wrongNodeType(node, op: index)
                }
                guard args.count == 3, case .int(let offset) = args[0],
                    case .int(let total) = args[1], case .bytes(let chunk) = args[2]
                else { throw .invalidCallArguments(node, op: index) }
                if total == 0, offset == 0, chunk.isEmpty {
                    // No bytes, at the start of a document of no length, takes the document away.
                    pdfDocuments[node] = nil
                    pdfArriving[node] = nil
                    return
                }
                guard offset >= 0, !chunk.isEmpty, offset + Int64(chunk.count) <= total else {
                    throw .invalidCallArguments(node, op: index)
                }
                pdfChunkCount += 1
                var arriving = pdfArriving[node] ?? ([], Int(total))
                if offset == 0 {
                    arriving = ([], Int(total))
                } else if Int(offset) != arriving.bytes.count {
                    pdfArriving[node] = nil
                    return
                }
                arriving.bytes += chunk
                if arriving.bytes.count >= arriving.total {
                    pdfDocuments[node] = arriving.bytes
                    pdfArriving[node] = nil
                } else {
                    pdfArriving[node] = arriving
                }
            } else if name == "focus" {
                focused = node
            } else if name == "blur", focused == node {
                focused = nil
            } else if name == "pushHistory" || name == "replaceHistory", args.count == 2,
                case .string(let fragmentID) = args[0], case .int(let entry) = args[1]
            {
                let fragment = try string(fragmentID, index)
                if name == "pushHistory" {
                    pageHistory =
                        Array(pageHistory[...pageHistoryPosition]) + [(Int(entry), fragment)]
                    pageHistoryPosition += 1
                } else {
                    pageHistory[pageHistoryPosition] = (Int(entry), fragment)
                }
                location = fragment
            } else if name == "emitEvent", node == .root, args.count == 1,
                case .string(let event) = args[0]
            {
                emittedEvents.append(try string(event, index))
            }
        case .setInputValue(let node, let value, let seq):
            var target = try element(node, index)
            guard target.kind == "input" || target.kind == "textarea" else {
                throw .wrongNodeType(node, op: index)
            }
            let text = try string(value, index)
            // As the renderer does: only Swift's answer to the latest reported edit applies, and
            // only when it changes the value, so a late answer to an earlier edit is dropped.
            if seq >= target.reportedInputSeq, target.inputValue != text {
                target.inputValue = text
            }
            nodes[node] = target
        }
    }

    /// Adds a page history entry after the current one that Swift didn't make, as the browser
    /// does when the address bar's fragment changes.
    mutating func addForeignPageEntry(fragment: String) {
        pageHistory = Array(pageHistory[...pageHistoryPosition]) + [(-1, fragment)]
        pageHistoryPosition += 1
        location = fragment
    }

    /// Moves through the page's history as the browser's buttons do, and returns the index Swift
    /// gave the entry now shown, or `nil` when there's no entry that way.
    mutating func movePageHistory(by delta: Int) -> Int? {
        let target = pageHistoryPosition + delta
        guard pageHistory.indices.contains(target) else { return nil }
        pageHistoryPosition = target
        location = pageHistory[target].fragment
        return pageHistory[target].index
    }

    /// Records a user edit of a text input, as the DOM and the renderer would before
    /// forwarding `input`, and returns the edit's `seq`.
    mutating func recordInput(_ value: String, of node: NodeID) -> UInt64 {
        guard var target = nodes[node] else { return 0 }
        target.inputValue = value
        target.reportedInputSeq += 1
        nodes[node] = target
        return target.reportedInputSeq
    }

    private mutating func create(_ node: HeadlessNode, at index: Int) throws(HeadlessError) {
        guard !usedIDs.contains(node.id) else { throw .duplicateNode(node.id, op: index) }
        usedIDs.insert(node.id)
        nodes[node.id] = node
    }

    private mutating func insert(
        _ child: NodeID, into parent: NodeID, before: NodeID, at index: Int
    ) throws(HeadlessError) {
        let parentNode = try existing(parent, index)
        let childNode = try existing(child, index)
        guard !parentNode.isText else { throw .wrongNodeType(parent, op: index) }
        guard child != .root else { throw .invalidInsert(child, op: index) }
        if before != .null {
            let beforeNode = try existing(before, index)
            guard before != child, beforeNode.parent == parent else {
                throw .invalidInsert(before, op: index)
            }
        }
        var ancestor = parent
        while ancestor != .null {
            guard ancestor != child else { throw .invalidInsert(child, op: index) }
            ancestor = nodes[ancestor]?.parent ?? .null
        }
        detach(childNode)
        var siblings = nodes[parent]?.children ?? []
        let position =
            before == .null ? siblings.count : siblings.firstIndex(of: before) ?? siblings.count
        siblings.insert(child, at: position)
        nodes[parent]?.children = siblings
        nodes[child]?.parent = parent
    }

    private mutating func detach(_ node: HeadlessNode) {
        guard node.parent != .null else { return }
        nodes[node.parent]?.children.removeAll { $0 == node.id }
        nodes[node.id]?.parent = .null
    }

    /// Opens a dialog as `showModal` does: the focus moves to its `autofocus` element, or else
    /// its first control.
    private mutating func showModal(_ dialog: NodeID) {
        guard !openDialogs.contains(where: { $0.dialog == dialog }) else { return }
        openDialogs.append((dialog, focused ?? lastClicked))
        let controls = descendants(of: dialog).filter {
            ["button", "input", "textarea"].contains(nodes[$0]?.kind)
        }
        focused =
            controls.first { nodes[$0]?.attributes["autofocus"] == .bool(true) } ?? controls.first
            ?? dialog
    }

    /// Closes a dialog as `close` does, returning the focus to where it was before it opened.
    private mutating func close(_ dialog: NodeID) {
        guard let position = openDialogs.firstIndex(where: { $0.dialog == dialog }) else { return }
        let returnFocus = openDialogs.remove(at: position).returnFocus
        focused = returnFocus.flatMap { nodes[$0] == nil ? nil : $0 }
    }

    /// Opens a popover as `showPopover` does: the focus moves to its first control, or else to
    /// the popover. A popover that is already open stays as it is.
    private mutating func showPopover(_ popover: NodeID) {
        guard !openPopovers.contains(where: { $0.popover == popover }) else { return }
        openPopovers.append((popover, focused ?? lastClicked))
        let controls = descendants(of: popover).filter {
            ["button", "input", "textarea"].contains(nodes[$0]?.kind)
        }
        focused = controls.first ?? popover
    }

    /// Closes a popover as `hidePopover` does, returning the focus to where it was before it
    /// opened unless it had gone elsewhere. A popover that is closed stays closed.
    mutating func hidePopover(_ popover: NodeID) {
        guard let position = openPopovers.firstIndex(where: { $0.popover == popover }) else {
            return
        }
        let returnFocus = openPopovers.remove(at: position).returnFocus
        let inside = [popover] + descendants(of: popover)
        let lost = focused.map { inside.contains($0) } ?? true
        if lost {
            focused = returnFocus.flatMap { nodes[$0] == nil ? nil : $0 }
        }
    }

    /// A node's descendants, in document order.
    private func descendants(of id: NodeID) -> [NodeID] {
        (nodes[id]?.children ?? []).flatMap { [$0] + descendants(of: $0) }
    }

    private mutating func forget(_ id: NodeID) {
        guard let node = nodes.removeValue(forKey: id) else { return }
        leaving.removeAll { $0 == id }
        dropRefusals[id] = nil
        pdfDocuments[id] = nil
        pdfArriving[id] = nil
        if focused == id {
            focused = nil
        }
        openDialogs.removeAll { $0.dialog == id }
        openPopovers.removeAll { $0.popover == id }
        for child in node.children {
            forget(child)
        }
    }

    private func existing(_ id: NodeID, _ index: Int) throws(HeadlessError) -> HeadlessNode {
        guard let node = nodes[id] else { throw .unknownNode(id, op: index) }
        return node
    }

    private func element(_ id: NodeID, _ index: Int) throws(HeadlessError) -> HeadlessNode {
        let node = try existing(id, index)
        guard !node.isText else { throw .wrongNodeType(id, op: index) }
        return node
    }

    private func string(_ id: StringID, _ index: Int) throws(HeadlessError) -> String {
        guard let value = strings.string(for: id) else { throw .unknownString(id, op: index) }
        return value
    }

    private func resolve(_ value: PatchValue, _ index: Int) throws(HeadlessError) -> PatchValueText?
    {
        switch value {
        case .null: nil
        case .bool(let flag): .bool(flag)
        case .int(let integer): .int(integer)
        case .float(let float): .float(float)
        case .string(let id): .string(try string(id, index))
        case .bytes(let bytes): .bytes(bytes)
        }
    }

    // MARK: Reading the tree

    /// The text of a node and all its descendants, concatenated.
    public func textContent(of id: NodeID) -> String {
        guard let node = nodes[id] else { return "" }
        return node.text ?? node.children.map { textContent(of: $0) }.joined()
    }

    /// Every node below `root`, in document order.
    public func descendants(of id: NodeID = .root) -> [HeadlessNode] {
        guard let node = nodes[id] else { return [] }
        return node.children.flatMap { child in
            (nodes[child].map { [$0] } ?? []) + descendants(of: child)
        }
    }

    /// The tree below the root as markup, for exact comparisons in tests.
    ///
    /// Elements show their classes first, then attributes and inline styles sorted by name.
    /// Listeners and input values are not shown.
    public var markup: String {
        root.children.map { markup(of: $0) }.joined()
    }

    /// One node and its subtree as markup.
    public func markup(of id: NodeID) -> String {
        guard let node = nodes[id] else { return "" }
        if node.isText {
            return escape(node.text ?? "")
        }
        var result = "<\(node.kind)"
        if !node.classes.isEmpty {
            result += " class=\"\(escape(node.classes.joined(separator: " ")))\""
        }
        for name in node.attributes.keys.sorted() {
            result += " \(name)=\"\(escape(node.attributes[name]?.description ?? ""))\""
        }
        if !node.styles.isEmpty {
            let styles = node.styles.keys.sorted().map {
                "\($0):\(node.styles[$0]?.description ?? "")"
            }
            result += " style=\"\(escape(styles.joined(separator: ";")))\""
        }
        result += ">"
        result += node.children.map { markup(of: $0) }.joined()
        return result + "</\(node.kind)>"
    }

    private func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.append(character)
            }
        }
        return result
    }

    /// Describes a frame's ops with strings resolved, leaving out `defineString`, for asserting
    /// exactly which ops an update sent.
    public func describe(_ frame: PatchFrame) -> [String] {
        func text(_ id: StringID) -> String { strings.string(for: id).map { "\"\($0)\"" } ?? "?" }
        func value(_ value: PatchValue) -> String {
            switch value {
            case .null: "null"
            case .bool(let flag): "\(flag)"
            case .int(let integer): "\(integer)"
            case .float(let float): "\(float)"
            case .string(let id): text(id)
            case .bytes(let bytes): "<\(bytes.count) bytes>"
            }
        }
        return frame.ops.compactMap { op in
            switch op {
            case .defineString: nil
            case .create(let node, let kind): "create \(node.rawValue) \(text(kind))"
            case .createText(let node, let content): "createText \(node.rawValue) \(text(content))"
            case .setText(let node, let content): "setText \(node.rawValue) \(text(content))"
            case .setProp(let node, let key, let v):
                "setProp \(node.rawValue) \(text(key))=\(value(v))"
            case .setStyle(let node, let key, let v):
                "setStyle \(node.rawValue) \(text(key))=\(value(v))"
            case .setClass(let node, let classes): "setClass \(node.rawValue) \(text(classes))"
            case .insert(let parent, let child, let before):
                "insert \(child.rawValue) into \(parent.rawValue) before \(before.rawValue)"
            case .remove(let node): "remove \(node.rawValue)"
            case .listen(let node, let event, _): "listen \(node.rawValue) \(text(event))"
            case .unlisten(let node, let event): "unlisten \(node.rawValue) \(text(event))"
            case .call(let node, let method, _): "call \(node.rawValue) \(text(method))"
            case .setInputValue(let node, let v, let seq):
                "setInputValue \(node.rawValue) \(text(v)) seq \(seq)"
            case .animate(let scope, let duration, let bounce):
                scope == .null
                    ? "animate end"
                    : duration == .null && bounce == .null
                        ? "animate \(scope.rawValue)"
                        : "animate \(scope.rawValue) \(value(duration)) \(value(bounce))"
            case .leave(let node): "leave \(node.rawValue)"
            case .refuseDrops(let refusals):
                "refuseDrops "
                    + refusals.map { refusal in
                        "\(refusal.node.rawValue)=\(refusal.reason.map(text) ?? "accept")"
                    }.joined(separator: " ")
            }
        }
    }
}
