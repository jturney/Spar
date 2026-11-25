import Observation

/// An `@Observable` model that hands out bindings to its properties.
///
/// ```swift
/// struct ProfileEditor: View {
///     @Bindable var profile: Profile
///
///     var body: some View {
///         TextField("Name", text: $profile.name)
///     }
/// }
/// ```
///
/// Use `Bindable(model).property` for a one-off binding without the property wrapper. Reads
/// through a binding are tracked like any read of the model, so only the views that read the
/// property update when it changes.
@propertyWrapper
@dynamicMemberLookup
public struct Bindable<Value: AnyObject & Observable> {
    /// The model.
    public var wrappedValue: Value

    /// Wraps a model.
    public init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    /// Wraps a model, for a one-off binding: `Bindable(model).name`.
    public init(_ wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    /// The wrapper itself, so `$model.property` gives a binding.
    public var projectedValue: Bindable<Value> { self }

    /// A binding to one of the model's properties.
    @MainActor
    public subscript<Subject>(
        dynamicMember keyPath: ReferenceWritableKeyPath<Value, Subject>
    ) -> Binding<Subject> {
        let model = wrappedValue
        return Binding(
            get: { model[keyPath: keyPath] },
            set: { model[keyPath: keyPath] = $0 })
    }
}
