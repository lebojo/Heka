import Foundation

extension AutomationStore {
    func bot(_ id: UUID) -> Bot? {
        bots.first { $0.id == id }
    }

    @discardableResult func add(_ bot: Bot, projects: [UUID], now: Date = .now) throws -> Bot {
        try requireWritable()
        guard self.bot(bot.id) == nil else { throw WorkspaceError(message: String(localized: "This bot already exists.")) }
        var added = try bot.validated(among: bots, projects: projects)
        added.createdAt = now
        added.progress = BotProgress()
        bots.append(added)
        save()
        return added
    }

    @discardableResult func update(_ bot: Bot, projects: [UUID]) throws -> Bot {
        try requireWritable()
        guard let index = bots.firstIndex(where: { $0.id == bot.id }) else { throw Self.botNotFound }
        let current = bots[index]
        var updated = try bot.validated(among: bots, projects: projects)
        updated.createdAt = current.createdAt
        updated.progress = current.progress
        guard updated != current else { return current }
        bots[index] = updated
        save()
        return updated
    }

    func setBotEnabled(_ id: UUID, _ isEnabled: Bool) throws {
        try requireWritable()
        guard let index = bots.firstIndex(where: { $0.id == id }) else { throw Self.botNotFound }
        guard bots[index].isEnabled != isEnabled else { return }
        bots[index].isEnabled = isEnabled
        save()
    }

    @discardableResult func removeBot(_ id: UUID) throws -> Bot {
        try requireWritable()
        guard let index = bots.firstIndex(where: { $0.id == id }) else { throw Self.botNotFound }
        let removed = bots.remove(at: index)
        runs[id] = nil
        save()
        return removed
    }

    func allowSender(_ sender: String, on kind: BotConnectorKind, in id: UUID) throws {
        try requireWritable()
        guard let index = bots.firstIndex(where: { $0.id == id }) else { throw Self.botNotFound }
        guard !bots[index][kind].allow.users.contains(where: { $0.caseInsensitiveCompare(sender) == .orderedSame }) else { return }
        bots[index][kind].allow.users.append(sender)
        save()
    }

    func updateProgress(ofBot id: UUID, _ change: (inout BotProgress) -> Void) {
        guard canSave, let index = bots.firstIndex(where: { $0.id == id }) else { return }
        var progress = bots[index].progress
        change(&progress)
        guard progress != bots[index].progress else { return }
        bots[index].progress = progress
        save()
    }

    private static var botNotFound: WorkspaceError {
        WorkspaceError(message: String(localized: "Bot not found. It may have been deleted."))
    }
}
