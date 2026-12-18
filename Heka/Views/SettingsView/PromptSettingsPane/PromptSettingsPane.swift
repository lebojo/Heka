import SwiftUI

struct PromptSettingsPane: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            PromptEditorSection(
                prompt: $settings.prompts.commit,
                title: "Generate Commits",
                footer: "Sent to the default agent by “Generate Commits with AI” in the Git inspector.",
                defaultPrompt: AgentPrompts.defaultCommit
            )
            PromptEditorSection(
                prompt: $settings.prompts.changeRequest,
                title: "Create a Pull Request",
                footer: "Sent to the default agent by “Ask the Agent to Create the PR” (“the MR” on GitLab) in the Git inspector.",
                defaultPrompt: AgentPrompts.defaultChangeRequest
            )
            PromptEditorSection(
                prompt: $settings.prompts.reviewFix,
                title: "Fix Review Comments",
                footer: "Sent with the selected review comments by “Fix with…” in the Checks inspector. The sheet lets you edit it and choose another agent before sending.",
                defaultPrompt: AgentPrompts.defaultReviewFix
            )
            PromptEditorSection(
                prompt: $settings.prompts.startWork,
                title: "Start Work on a Task",
                footer: "Sent with the task’s title, link and description by “Start Work…” on the Tasks page. The sheet lets you edit it and choose another agent before sending.",
                defaultPrompt: AgentPrompts.defaultStartWork
            )
            PromptEditorSection(
                prompt: $settings.prompts.diffNotes,
                title: "Send Diff Notes",
                footer: "Sent with your notes by “Send Notes to Agent…” in the diff of the Git inspector. The sheet lets you edit it and choose where to send it.",
                defaultPrompt: AgentPrompts.defaultDiffNotes
            )
            PromptEditorSection(
                prompt: $settings.prompts.checkFix,
                title: "Fix Failing Checks",
                footer: "Sent with the name, workflow, commit, URL and failing log of each check by “Fix with…” in the Checks inspector. The sheet lets you edit it and choose another agent before sending.",
                defaultPrompt: AgentPrompts.defaultCheckFix
            )
        }
        .formStyle(.grouped)
    }
}
