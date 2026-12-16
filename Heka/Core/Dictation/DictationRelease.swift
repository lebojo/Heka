import Foundation

extension KeyCombination {
    func isReleased(keyUp characters: String?) -> Bool {
        guard case .character(let character) = key else { return false }
        return characters?.lowercased() == String(character)
    }

    func isReleased(whileHolding held: Modifiers) -> Bool {
        !modifiers.isSubset(of: held)
    }
}
