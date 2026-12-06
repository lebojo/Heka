import Foundation
import Observation

@MainActor @Observable final class SessionChat {
    struct PanelPrompt: Identifiable, Equatable {
        let panelID: String
        let itemID: String?
        let action: AgentPanel.Action

        var id: String { [panelID, itemID ?? "", action.id].joined(separator: "\u{1F}") }
    }

    private(set) var isSending = false
    var awaitsAgent = false
    var error: String?
    private(set) var requestedOptions: AgentOptions?
    private(set) var requestedNativeOptions: NativeAgentOptions?
    private(set) var pendingMessages: [PendingChatMessage] = []
    private(set) var answeringApprovals: Set<String> = []
    private(set) var isPerformingPanel = false
    private(set) var panelError: String?
    private(set) var dismissedPanelID: String?
    var panelPrompt: PanelPrompt?
    var panelInput = ""

    @ObservationIgnored private let channel: any SessionChannel
    @ObservationIgnored private var pending = PendingChatMessages()

    init(channel: any SessionChannel) {
        self.channel = channel
    }

    var terminal: UUID { channel.terminalID }

    var sendingPendingIDs: [UUID] {
        pendingMessages.filter { $0.state == .sending }.map(\.id)
    }

    subscript(model reported: AgentOptions) -> AgentModel {
        get { shownOptions(reported).model }
        set { request(shownOptions(reported).switching(to: newValue, efforts: newValue.efforts), with: newValue.command) }
    }

    subscript(effort reported: AgentOptions) -> AgentEffort {
        get { shownOptions(reported).effort }
        set {
            var options = shownOptions(reported)
            options.effort = newValue
            request(options, with: newValue.command)
        }
    }

    subscript(copilotModel reported: AgentOptions) -> CopilotModel {
        get { shownOptions(reported).copilot?.shown ?? .automatic }
        set { request(shownOptions(reported).switching(toCopilot: newValue), with: newValue.command) }
    }

    func shownOptions(_ reported: AgentOptions) -> AgentOptions {
        requestedOptions ?? reported
    }

    func forgetRequestedOptions() {
        requestedOptions = nil
    }

    subscript(nativeModel reported: NativeAgentOptions) -> String {
        get { shownNativeOptions(reported).currentModel?.id ?? "" }
        set {
            let shown = shownNativeOptions(reported)
            let options = shown.selecting(model: newValue)
            requestNative(options, model: newValue, effort: options.effort == shown.effort ? nil : options.effort)
        }
    }

    subscript(nativeEffort reported: NativeAgentOptions) -> String {
        get { shownNativeOptions(reported).shownEffort ?? "" }
        set { requestNative(shownNativeOptions(reported).selecting(effort: newValue), model: nil, effort: newValue) }
    }

    subscript(nativeMode reported: NativeAgentOptions) -> String {
        get { shownNativeOptions(reported).mode ?? "" }
        set {
            guard newValue != shownNativeOptions(reported).mode else { return }
            requestNative(shownNativeOptions(reported).selecting(mode: newValue)) { try await $0.setAgentMode(newValue) }
        }
    }

    func shownNativeOptions(_ reported: NativeAgentOptions) -> NativeAgentOptions {
        requestedNativeOptions ?? reported
    }

    func forgetRequestedNativeOptions() {
        requestedNativeOptions = nil
    }

    func send(_ message: String, showing pendingMessage: PendingChatMessage? = nil) async -> Bool {
        guard !isSending else { return false }
        isSending = true
        defer { isSending = false }
        if let pendingMessage { updatePending { $0.add(pendingMessage) } }
        do {
            try await channel.sendMessage(message)
            awaitsAgent = true
            return true
        } catch {
            if let pendingMessage { updatePending { $0.remove(pendingMessage.id) } }
            self.error = error.localizedDescription
            return false
        }
    }

    func reconcilePending(with messages: [SessionMessage]) {
        updatePending { $0.reconcile(with: messages) }
    }

    func markPendingUnconfirmed(_ ids: [UUID]) {
        updatePending { $0.markUnconfirmed(ids) }
    }

    func control(_ data: Data) {
        Task {
            do { try await channel.sendControl(data) }
            catch { self.error = error.localizedDescription }
        }
    }

    func interrupt() {
        Task {
            do { try await channel.interrupt() }
            catch { self.error = error.localizedDescription }
        }
    }

    func isAnswering(_ approval: AgentApproval) -> Bool {
        answeringApprovals.contains(approval.id)
    }

    func respond(to approval: AgentApproval, with response: AgentApprovalResponse) async -> Bool {
        guard answeringApprovals.insert(approval.id).inserted else { return false }
        defer { answeringApprovals.remove(approval.id) }
        do {
            try await channel.respond(to: approval.id, with: response)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func run(_ command: AgentCommand) async -> Bool {
        do {
            try await channel.runCommand(command)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func presented(_ panel: AgentPanel?) -> AgentPanel? {
        guard let panel, panel.id != dismissedPanelID else { return nil }
        return panel
    }

    func panelClosed() {
        dismissedPanelID = nil
    }

    func trigger(_ action: AgentPanel.Action, item: String?, in panel: String) {
        guard !isPerformingPanel else { return }
        guard action.input == nil, action.confirmation == nil else {
            panelInput = action.input?.initial ?? ""
            panelPrompt = PanelPrompt(panelID: panel, itemID: item, action: action)
            return
        }
        perform(AgentPanelRequest(panelID: panel, itemID: item, actionID: action.id))
    }

    func trigger(primaryOf item: AgentPanel.Item, in panel: String) {
        guard let primary = item.primaryAction else { return }
        trigger(item.actions.first { $0.id == primary } ?? AgentPanel.Action(id: primary, title: item.title), item: item.id, in: panel)
    }

    func confirmPanelPrompt() {
        guard let prompt = panelPrompt else { return }
        panelPrompt = nil
        perform(AgentPanelRequest(panelID: prompt.panelID, itemID: prompt.itemID, actionID: prompt.action.id,
                                  input: prompt.action.input == nil ? nil : panelInput))
    }

    func closePanel(_ id: String) {
        dismissedPanelID = id
        panelPrompt = nil
        panelError = nil
        Task {
            do { try await channel.closePanel(id) } catch { self.error = error.localizedDescription }
        }
    }

    private func perform(_ request: AgentPanelRequest) {
        isPerformingPanel = true
        panelError = nil
        Task {
            defer { isPerformingPanel = false }
            do { try await channel.performPanel(request) } catch { panelError = error.localizedDescription }
        }
    }

    private func updatePending(_ change: (inout PendingChatMessages) -> Void) {
        change(&pending)
        if pendingMessages != pending.items { pendingMessages = pending.items }
    }

    private func requestNative(_ options: NativeAgentOptions, model: String?, effort: String?) {
        requestNative(options) { try await $0.setAgentOptions(model: model, effort: effort) }
    }

    private func requestNative(_ options: NativeAgentOptions, perform: @escaping (any SessionChannel) async throws -> Void) {
        requestedNativeOptions = options
        Task {
            do { try await perform(channel) } catch {
                if requestedNativeOptions == options { requestedNativeOptions = nil }
                self.error = error.localizedDescription
            }
        }
    }

    private func request(_ options: AgentOptions, with command: AgentCommand) {
        requestedOptions = options
        Task {
            if await !run(command), requestedOptions == options { requestedOptions = nil }
        }
    }
}
