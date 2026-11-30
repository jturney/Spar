// The elements a toolbar is made of ("Toolbars" in docs/protocol.md): a `role="toolbar"` bar with
// a cluster of items at its leading end, one in the middle and one at its trailing end. The
// renderer only moves the focus among the controls (`toolbars.ts`).

import SparCore
import SparProtocol

/// The bar's three clusters.
enum ToolbarCluster: String {
    case leading
    case center
    case trailing

    /// The cluster an item of a placement belongs to.
    init(_ placement: ToolbarItemPlacement) {
        switch placement {
        case .navigation: self = .leading
        case .principal: self = .center
        default: self = .trailing
        }
    }
}

/// A view of a bar, with the identity it keeps while other items come and go.
struct ToolbarEntry {
    let id: String
    let view: any View
}

/// The items of a bar, by cluster, in declaration order. Trailing is the secondary actions, then
/// the primary and automatic ones in the order they were written.
@MainActor
struct ToolbarContents {
    var leading: [ToolbarEntry] = []
    var center: [ToolbarEntry] = []
    var trailing: [ToolbarEntry] = []
    /// The secondary actions, which sit before the rest of the trailing cluster.
    var secondary: [ToolbarEntry] = []

    /// The name for the bar: the text of the first principal item, if it has any.
    var name: String {
        guard let first = center.first else { return "" }
        return plainText(of: first.view)
    }

    func entries(in cluster: ToolbarCluster) -> [ToolbarEntry] {
        switch cluster {
        case .leading: leading
        case .center: center
        case .trailing: secondary + trailing
        }
    }
}

/// The items a bar's closure describes. Items are read through `if`, `ForEach` and tuples; any
/// other view, composite or modified, is one item with the automatic placement, left whole so it
/// keeps its state.
@MainActor
func toolbarContents(of view: any View) -> ToolbarContents {
    var contents = ToolbarContents()
    collectToolbarItems(view, path: "", into: &contents)
    return contents
}

@MainActor
private func collectToolbarItems(
    _ view: any View, path: String, into contents: inout ToolbarContents
) {
    if let optional = view as? any OptionalViewProtocol {
        if let wrapped = optional.wrappedView {
            collectToolbarItems(wrapped, path: path + "o", into: &contents)
        }
    } else if let tuple = view as? any TupleViewProtocol {
        for (index, child) in tuple.childViews.enumerated() {
            collectToolbarItems(child, path: "\(path)\(index).", into: &contents)
        }
    } else if let conditional = view as? any ConditionalViewProtocol {
        let branch = conditional.activeBranch
        collectToolbarItems(branch.view, path: path + (branch.isTrue ? "t" : "f"), into: &contents)
    } else if let forEach = view as? any ForEachProtocol {
        for item in forEach.identifiedViews {
            collectToolbarItems(item.view, path: "\(path)[\(item.id)]", into: &contents)
        }
    } else if let item = view as? any ToolbarItemProtocol {
        // An item's own views, side by side in its cluster.
        var views: [any View] = []
        flatten(item.itemContent, into: &views)
        let entries = views.enumerated().map { index, view in
            ToolbarEntry(id: "\(path)#\(index)", view: view)
        }
        switch item.itemPlacement {
        case .navigation: contents.leading += entries
        case .principal: contents.center += entries
        case .secondaryAction: contents.secondary += entries
        default: contents.trailing += entries
        }
    } else {
        contents.trailing.append(ToolbarEntry(id: "\(path)#", view: view))
    }
}

/// The views of a tuple, one by one; anything else is itself.
@MainActor
private func flatten(_ view: any View, into views: inout [any View]) {
    if let tuple = view as? any TupleViewProtocol {
        for child in tuple.childViews {
            flatten(child, into: &views)
        }
    } else {
        views.append(view)
    }
}

/// A cluster's views, each with the identity it was read with.
struct ToolbarEntries: View, ForEachProtocol {
    let entries: [ToolbarEntry]

    var body: Never { primitiveBody(of: Self.self) }

    var identifiedViews: [(id: AnyHashable, view: any View)] {
        entries.map { (AnyHashable($0.id), $0.view) }
    }

    var identifiers: [AnyHashable] { entries.map { AnyHashable($0.id) } }

    var replacesItemsFreely: Bool { false }
}

/// A bar's clusters, those that have items.
@MainActor
struct ToolbarClusters: View {
    let contents: ToolbarContents

    var body: some View {
        if !contents.leading.isEmpty {
            ToolbarClusterView(cluster: .leading, entries: contents.entries(in: .leading))
        }
        if !contents.center.isEmpty {
            ToolbarClusterView(cluster: .center, entries: contents.entries(in: .center))
        }
        if !contents.trailing.isEmpty || !contents.secondary.isEmpty {
            ToolbarClusterView(cluster: .trailing, entries: contents.entries(in: .trailing))
        }
    }
}

/// One cluster of a bar.
struct ToolbarClusterView: View {
    let cluster: ToolbarCluster
    let entries: [ToolbarEntry]

    var body: Never { primitiveBody(of: Self.self) }
}

/// The element for a toolbar's primitives, or nil for any other view.
@MainActor
func toolbarRendering(for view: any View, extraClasses: [String]) -> ElementRendering? {
    if let bar = view as? any ToolbarBarProtocol {
        let contents = toolbarContents(of: bar.barItems)
        var attributes: [String: PatchBatchBuilder.Value] = [
            "role": .string("toolbar"), "aria-orientation": .string("horizontal"),
        ]
        if !contents.name.isEmpty {
            attributes["aria-label"] = .string(contents.name)
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-toolbar"] + extraClasses, attributes: attributes),
            // Buttons in a bar are borderless, unless an item says otherwise.
            content: ToolbarClusters(contents: contents).buttonStyle(.borderless),
            layout: .fixed(.horizontal))
    }
    if let cluster = view as? ToolbarClusterView {
        return ElementRendering(
            description: ElementDescription(
                kind: "div",
                classes: [
                    "spar-hstack", "spar-align-center", "spar-toolbar-\(cluster.cluster.rawValue)",
                ] + extraClasses),
            content: ToolbarEntries(entries: cluster.entries),
            layout: .stack(.horizontal))
    }
    return nil
}
