/// Shows the first of its views that fits the space it's offered, so a row can change its layout
/// as its width shrinks.
///
/// ```swift
/// ViewThatFits(in: .horizontal) {
///     HStack { Text(city); Sparkline(readings); Text(temperature) }
///     HStack { Text(city); Text(temperature) }
///     VStack(alignment: .leading) { Text(city); Text(temperature) }
/// }
/// ```
///
/// A view fits when its ideal size, on each axis in `axes`, is no more than the space offered on
/// that axis; an axis with no bound, such as the height in a vertical ``ScrollView``, always fits.
/// The ideal size is the view's size as if it had all the room it wants: a `Text` is on one line.
/// The first view that fits is shown, or the last if none does.
///
/// The page chooses, not the app: every view is built and sent, the page measures them and shows
/// one, and checks again when the space or any view's content changes, so a change of choice is
/// never a frame late and costs no round trip. The views that aren't shown are hidden: they take
/// no space, are not read by assistive technology and cannot take the focus. Their state is kept,
/// and they are mounted as long as the container is, so `onAppear` and `task` run for every view,
/// not only the one shown.
///
/// On each axis in `axes` the container takes all the space it's offered, as a flexible view
/// does, since that is what it measures; on any other axis it is the size of the view shown.
public struct ViewThatFits<Content: View>: View {
    package let axes: Axis.Set
    package let content: Content

    /// Creates a view that shows the first of its views that fits.
    ///
    /// - Parameters:
    ///   - axes: The axes along which a view must fit. An empty set is reported as a warning and
    ///     treated as both.
    ///   - content: The views to choose from, in order of preference.
    public init(
        in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> Content
    ) {
        self.axes = axes
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A ``ViewThatFits`` of any content type.
@MainActor
package protocol ViewThatFitsProtocol {
    var fitAxes: Axis.Set { get }
    var fitContent: any View { get }
}

extension ViewThatFits: ViewThatFitsProtocol {
    package var fitAxes: Axis.Set { axes }
    package var fitContent: any View { content }
}
