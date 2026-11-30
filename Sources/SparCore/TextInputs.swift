/// What a text field holds, so a browser's password manager and autofill can recognize it.
///
/// The desktop web views ignore it. ``none`` turns autofill off.
public struct TextContentType: Hashable, Sendable {
    /// The value of the `autocomplete` attribute.
    package let autocomplete: String

    private init(_ autocomplete: String) {
        self.autocomplete = autocomplete
    }

    /// The password of an existing account.
    public static let currentPassword = TextContentType("current-password")
    /// A password being chosen, for a new account or a change.
    public static let newPassword = TextContentType("new-password")
    /// A code sent to the user to confirm a sign-in.
    public static let oneTimeCode = TextContentType("one-time-code")
    /// An account name.
    public static let username = TextContentType("username")
    /// Nothing the browser should fill in.
    public static let none = TextContentType("off")
}

/// A single-line field for a secret, such as a password.
///
/// The field is write-only to the page: what the user types reaches the binding, but the
/// runtime never sends a non-empty value to the page, so the secret stays out of the patch
/// stream, the string table and a server's replay log. The only value the runtime sends is the
/// empty one, which clears the field. Text an app puts into the binding does not show in the
/// field, and in development the runtime warns about it once.
///
/// The field draws its prompt as a placeholder and uses it as its accessible name, as
/// ``TextField`` does. It has no button that shows the text.
public struct SecureField: View {
    /// The hint shown while the field is empty.
    package let prompt: String
    /// The value the field writes, and clears.
    package let text: Binding<String>
    /// What the field holds, which a browser's password manager reads.
    package let contentType: TextContentType

    /// Creates a secure field.
    ///
    /// - Parameters:
    ///   - prompt: The hint shown while the field is empty.
    ///   - text: The value the field writes. Setting it to the empty string clears the field.
    ///   - contentType: What the field holds. The default, ``TextContentType/currentPassword``,
    ///     lets a password manager in a browser fill it.
    public init(
        _ prompt: String, text: Binding<String>,
        contentType: TextContentType = .currentPassword
    ) {
        self.prompt = prompt
        self.text = text
        self.contentType = contentType
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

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
