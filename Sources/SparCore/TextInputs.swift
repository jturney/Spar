/// A multiline field for editing text.
///
/// The field is as tall as its text between a smallest and a largest number of lines, then it
/// scrolls. The default is three to eight lines. Enter starts a new line and Tab moves the
/// focus on.
public struct TextEditor: View {
    /// The hint shown while the field is empty.
    package let prompt: String
    /// The value the field reads and writes.
    package let text: Binding<String>
    /// The fewest and most lines as the app asked for them.
    private var requested: (lowest: Int, highest: Int) = (3, 8)

    /// Creates a text editor.
    ///
    /// - Parameters:
    ///   - prompt: The hint shown while the field is empty, and the field's accessible name.
    ///   - text: The value the field reads and writes.
    public init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        self.text = text
    }

    /// Sets the fewest and most lines the editor shows.
    ///
    /// A fewest below one counts as one, with a warning.
    public func lineLimit(_ lines: ClosedRange<Int>) -> TextEditor {
        var copy = self
        copy.requested = (lines.lowerBound, lines.upperBound)
        return copy
    }

    /// Sets the most lines the editor shows, and one as the fewest.
    ///
    /// A most below one counts as one, with a warning.
    public func lineLimit(_ maximum: Int) -> TextEditor {
        var copy = self
        copy.requested = (1, maximum)
        return copy
    }

    /// The lines the editor shows, never fewer than one, and what to say if the app asked for
    /// less.
    package var resolvedLines: (lowest: Int, highest: Int, warning: String?) {
        let lowest = Swift.max(requested.lowest, 1)
        let highest = Swift.max(requested.highest, lowest)
        guard requested.lowest < 1 || requested.highest < 1 else {
            return (lowest, highest, nil)
        }
        return (
            lowest, highest,
            "TextEditor \"\(prompt)\" has a line limit below one; counting it as one"
        )
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}
