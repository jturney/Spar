import Testing

/// Checks a value's dynamic type exactly, naming both types when they differ.
func expectType<Expected>(
    _ value: Any, is expected: Expected.Type, sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(
        type(of: value) == expected,
        "got \(type(of: value)), expected \(expected)", sourceLocation: sourceLocation)
}
