/// Builds view content from the statements in a `body` or a content closure.
///
/// Every structure stays in the result's type, so nothing is erased:
///
/// - no statements give ``EmptyView``;
/// - one view gives that view, unchanged;
/// - several views give a ``TupleView`` with one element per view, with no limit on the count;
/// - `if`-`else` and `switch` give a ``ConditionalView``, nested for more than two branches;
/// - `if` without `else` gives an optional view.
@MainActor
@resultBuilder
public enum ViewBuilder {
    /// Builds an empty block.
    public static func buildBlock() -> EmptyView {
        EmptyView()
    }

    /// Passes a single view through unchanged.
    public static func buildBlock<Content: View>(_ content: Content) -> Content {
        content
    }

    /// Combines several views into one ``TupleView``.
    public static func buildBlock<each Content: View>(
        _ content: repeat each Content
    ) -> TupleView<repeat each Content> {
        TupleView(repeat each content)
    }

    /// Builds the first branch of an `if`-`else` or `switch`.
    public static func buildEither<TrueContent: View, FalseContent: View>(
        first: TrueContent
    ) -> ConditionalView<TrueContent, FalseContent> {
        ConditionalView(storage: .trueContent(first))
    }

    /// Builds the second branch of an `if`-`else` or `switch`.
    public static func buildEither<TrueContent: View, FalseContent: View>(
        second: FalseContent
    ) -> ConditionalView<TrueContent, FalseContent> {
        ConditionalView(storage: .falseContent(second))
    }

    /// Builds an `if` without an `else`.
    public static func buildOptional<Content: View>(_ content: Content?) -> Content? {
        content
    }
}
