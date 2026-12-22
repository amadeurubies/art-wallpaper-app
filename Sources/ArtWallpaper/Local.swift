import SwiftUI

/// Stands in for `@State`, which the macOS 27 SDK turned into a macro whose plug-in ships only with Xcode.
/// This keeps the app buildable with the free Command Line Tools, on old and new SDKs alike.
@propertyWrapper struct Local<Value>: DynamicProperty {
    private let state: State<Value>
    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }
    var wrappedValue: Value { get { state.wrappedValue } nonmutating set { state.wrappedValue = newValue } }
    var projectedValue: Binding<Value> { state.projectedValue }
}
