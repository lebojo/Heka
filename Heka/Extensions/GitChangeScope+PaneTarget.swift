extension GitChangeScope {
    func paneTarget(for change: GitChange) -> PaneTarget? {
        switch self {
        case .staged: .diff(path: change.path, isStaged: true)
        case .unstaged: .diff(path: change.path, isStaged: false)
        case .branch: nil
        }
    }
}
