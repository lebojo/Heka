struct ChangeGate<Value: Equatable> {
    private var flushed: Value?

    mutating func isUrgent(_ value: Value) -> Bool {
        guard flushed != value else { return false }
        flushed = value
        return true
    }
}
