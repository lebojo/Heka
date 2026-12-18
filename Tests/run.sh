#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_binary="$(mktemp -t heka-core-tests)"
store_binary="$(mktemp -t heka-store-tests)"
conversation_binary="$(mktemp -t heka-conversation-tests)"
remote_binary="$(mktemp -t heka-remote-tests)"
claude_binary="$(mktemp -t heka-claude-tests)"
swift_flags=(-parse-as-library -swift-version 6 -enable-upcoming-feature NonisolatedNonsendingByDefault
  -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature MemberImportVisibility)
trap 'rm -f "$test_binary" "$store_binary" "$conversation_binary" "$remote_binary" "$claude_binary"' EXIT
xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/Workspace.swift Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/WebAddress.swift Heka/Models/DesignSelection.swift Heka/Models/BrowserFailure.swift Heka/Extensions/PaneContent+Presentation.swift Heka/Models/SidebarAppearance.swift Heka/Models/BridgeProtocol.swift Heka/Models/CoordinationState.swift Heka/Models/CoordinationStore.swift Heka/Models/CoordinationCommand.swift Heka/Models/UI/CoordinationOverview.swift Heka/Models/AutomationCommand.swift Heka/Models/Data/Automation.swift Heka/Models/TerminalKey.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift Heka/Models/FloatingTerminal.swift \
  Heka/Services/GitService.swift Heka/Services/GitRepository.swift Heka/Models/DiscoveredWorktree.swift Heka/Models/RepositoryImport.swift Heka/Models/GitBranch.swift Heka/Models/WorktreeBranch.swift Heka/Models/BranchMergeState.swift Heka/Services/DefaultBranch.swift Heka/Services/AgentCLI.swift Heka/Services/BridgeMailbox.swift Heka/Models/BridgeScope.swift Heka/Models/ContainerRequest.swift Heka/Services/ContainerMailbox.swift Heka/Services/ContainerClient.swift Heka/Services/EnvironmentPathMap.swift Heka/Services/FileSystemWatcher.swift Heka/Services/GitInvoker.swift Heka/Services/EnvironmentRouting.swift Heka/Services/EnvironmentDisk.swift Heka/Services/ContainerEngine.swift Heka/Services/AgentOutputFormat.swift Heka/Services/ToonEncoder.swift \
  "Heka/Extensions/URL+Markdown.swift" "Heka/Extensions/Data+ByteOrderMark.swift" Heka/Models/InspectorModels.swift Heka/Models/RichPreview.swift Heka/Models/ReviewThread.swift Heka/Models/ForgeDate.swift Heka/Models/ReviewPrompt.swift Heka/Extensions/String+MarkdownFence.swift Heka/Models/Data/GitHubReviewThreads.swift Heka/Models/Data/GitLabDiscussion.swift Heka/Services/ReviewService.swift Heka/Models/PreviewSheetKind.swift Heka/Design/Dimension.swift Heka/Models/AgentPrompts.swift Heka/Models/AgentRequest.swift Heka/Models/GitAction.swift Heka/Models/GitChangeFolder.swift Heka/Models/RemoteWebAddress.swift "Heka/Extensions/String+QueryValue.swift" Heka/Models/GitDiff.swift Heka/Models/IntraLineDiff.swift Heka/Services/ReadCommand.swift Heka/Services/CommandRunner.swift Heka/Services/GitConfiguration.swift Heka/Services/GitFilterGuard.swift Heka/Services/GitStatus.swift Heka/Services/GitRootCache.swift Heka/Services/GitBranchProtection.swift Heka/Services/BranchMergeCache.swift Heka/Services/FileEvents.swift Heka/Services/InspectorService.swift \
  Heka/Models/InspectorStore.swift Heka/Models/RemoteBackoff.swift Heka/Models/GitActionQueue.swift Heka/Platforms/macOS/GitActionQueue+Remote.swift Heka/Models/GitActionQueues.swift Heka/Models/ReviewSession.swift Heka/Models/ReviewFixDraft.swift Heka/Models/DiffNote.swift Heka/Models/DiffNotes.swift Heka/Models/FailedCheck.swift Heka/Models/InspectedWorktree.swift Heka/Models/UI/RunningAgent.swift Heka/Models/UI/ReviewReplyPhase.swift Heka/Models/InspectorPreviews.swift Heka/Models/FileOpenRoute.swift Heka/Services/WorkspaceWriter.swift \
  Heka/Models/AgentAccount.swift Heka/Models/AgentAccountStore.swift Heka/Services/AgentAccountCredentials.swift Heka/Models/UsageModels.swift Heka/Models/UsageStore.swift Heka/Services/UsageService.swift Heka/Models/CopilotUsage.swift Heka/Models/OpenCodeUsage.swift \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeProcess.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimeServer.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift \
  Heka/Models/AgentDefinition.swift Heka/Models/AgentCatalog.swift Heka/Models/TerminalAgent.swift Heka/Models/CustomAgentForm.swift \
  Heka/Models/AgentConversation.swift Heka/Models/AgentLaunch.swift Heka/Models/TerminalTheme.swift Heka/Models/Removal.swift Heka/Models/RemovalConfirmations.swift Heka/Models/TerminalAppearance.swift \
  Heka/Models/InstallationStatus.swift Heka/Models/TerminalLink.swift "Heka/Extensions/String+BracketedPaste.swift" Heka/Platforms/macOS/TerminalKeyRoute.swift Heka/Services/AgentSkillInstaller.swift Heka/Services/AgentSkillSet.swift Heka/Services/CommandLineInstaller.swift Heka/Services/AgentUIMigration.swift Heka/Services/LoginShell.swift \
  Heka/Services/AgentProcess.swift Heka/Services/ProcessTable.swift Heka/Services/AgentHomes.swift Heka/Services/ContainerLaunch.swift Heka/Services/ContainerProcessProbe.swift Heka/Services/ContainerProbeScript.swift Heka/Services/ConversationIndex.swift "Heka/Services/ConversationIndex+Environments.swift" Heka/Services/OpenCodeSessions.swift Heka/Services/AgentSessionLocator.swift Heka/Services/SessionDatabase.swift Heka/Services/ConversationTranscripts.swift Heka/Models/AgentStatus.swift Heka/Models/Data/TerminalPrompt.swift Heka/Models/RuntimeRelaunch.swift Heka/Models/ForegroundAgent.swift \
  Heka/Services/ClaudeSubagents.swift Heka/Models/Subagent.swift "Heka/Extensions/String+HomeAbbreviation.swift" \
  Heka/Models/KeyCombination.swift Heka/Models/ShortcutAction.swift Heka/Models/ShortcutStore.swift Heka/Models/Data/SidebarActivity.swift Heka/Models/FuzzyMatcher.swift Heka/Models/JumpTarget.swift Heka/Models/UI/SettingsTab.swift Heka/Models/JumpIndex.swift Heka/Models/HexColor.swift Heka/Models/BorderBeamAppearance.swift Heka/Models/ChatTheme.swift "Heka/Extensions/Optional+Selection.swift" Heka/Models/OnboardingStep.swift Heka/Models/OnboardingLaunch.swift Heka/Models/BundleVersion.swift \
  Heka/Models/ChangeGate.swift Heka/Models/AppUpdateVersion.swift Heka/Models/Data/AppUpdateRelease.swift Heka/Models/AppUpdateCheck.swift Heka/Models/AppUpdateFeed.swift Heka/Models/AppUpdateNotifying.swift Heka/Models/AppUpdates.swift Heka/Models/AgentAttention.swift \
  Heka/Models/RepositoryCloneRequest.swift Heka/Models/RepositoryCloneFailure.swift Heka/Models/RepositoryCloneProgress.swift Heka/Models/RepositoryCloneProgressReader.swift Heka/Services/RepositoryCloneService.swift \
  Heka/Models/Data/WorkItem.swift Heka/Models/Data/WorkItemPayloads.swift Heka/Models/WorkItemBranch.swift Heka/Models/WorkItemError.swift Heka/Models/TaskSettings.swift Heka/Models/WorkItemStore.swift Heka/Services/ForgeWorkItems.swift Heka/Services/WorkItemService.swift Heka/Services/GitHubAPI.swift Heka/Models/GitHubAPIError.swift Heka/Models/Data/GitHubRepositoryPayload.swift Heka/Core/Security/SecretStore.swift Tests/WorkItemTests.swift Tests/GitHubAPITests.swift Tests/TerminalLayoutShape.swift Tests/BrowserTests.swift Tests/RepositoryCloneTests.swift Tests/ShortcutTests.swift Tests/JumpTests.swift Tests/RegressionTests.swift Tests/RefreshTests.swift Tests/InspectorTests.swift Tests/ReviewTests.swift Tests/ReviewFeedbackTests.swift Tests/UsageTests.swift Tests/AccountTests.swift Tests/SettingsTests.swift Tests/AppUpdateTests.swift Tests/AgentAttentionTests.swift Tests/ContainerCLITests.swift Tests/CoordinationTests.swift Tests/CoreTests.swift Tests/AgentCatalogTests.swift Tests/FakeContainerEngine.swift Tests/GitEnvironmentTests.swift Tests/EnvironmentTerminalTests.swift -o "$test_binary"
"$test_binary"

xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/Workspace.swift Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/SidebarAppearance.swift Heka/Models/WorkspaceStore.swift Heka/Models/CoordinationState.swift Heka/Models/CoordinationStore.swift Heka/Models/CoordinationCommand.swift Heka/Services/CoordinationService.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift Heka/Models/FloatingTerminal.swift Heka/Models/TerminalKey.swift Heka/Models/BrowserFailure.swift Heka/Models/DesignSelection.swift Heka/Services/FileSystemWatcher.swift Heka/Models/BridgeProtocol.swift Heka/Models/AutomationCommand.swift Heka/Models/Data/Automation.swift Heka/Models/BridgeScope.swift Heka/Services/AgentCLI.swift Heka/Services/BridgeMailbox.swift Heka/Services/AgentOutputFormat.swift Heka/Services/ToonEncoder.swift Heka/Models/ContainerRequest.swift Heka/Models/JumpTarget.swift Heka/Models/UI/SettingsTab.swift Heka/Models/ShortcutAction.swift Heka/Models/KeyCombination.swift Heka/Extensions/Array+Moving.swift Heka/Extensions/WorkspaceStore+EnvironmentSwitching.swift Heka/Extensions/WorkspaceStore+Workspaces.swift Heka/Models/WorkspacePaging.swift Heka/Services/EnvironmentRouting.swift Heka/Services/ContainerEngine.swift Heka/Services/EnvironmentPathMap.swift Heka/Services/EnvironmentDisk.swift Heka/Models/SidebarFilter.swift Heka/Models/UI/SidebarProjectContent.swift Heka/Models/Removal.swift Heka/Models/SidebarTerminalBlock.swift Heka/Models/TerminalDragItem.swift Heka/Models/SidebarDropItem.swift Heka/Models/WorkInProgress.swift Heka/Models/AgentStatus.swift Heka/Models/SidebarReveal.swift Heka/Models/DisplayOwnership.swift Heka/Models/WindowSeed.swift Heka/Models/WindowSelection.swift Heka/Models/SidebarPage.swift Heka/Models/WindowState.swift Heka/Extensions/WorkspaceStore+Windows.swift Heka/Models/AgentDefinition.swift Heka/Models/AgentCatalog.swift Heka/Models/TerminalAgent.swift Heka/Models/CustomAgentForm.swift \
  Heka/Models/AgentConversation.swift Heka/Models/Subagent.swift \
  "Heka/Extensions/WorkspaceStore+EnvironmentLifecycle.swift" Heka/Services/GitService.swift Heka/Services/GitRepository.swift Heka/Models/DiscoveredWorktree.swift Heka/Models/RepositoryImport.swift Heka/Models/GitBranch.swift Heka/Models/WorktreeBranch.swift Heka/Services/DefaultBranch.swift Heka/Services/GitBranchProtection.swift Heka/Services/TerminalSessionsDelegate.swift Heka/Services/WorkspaceWriter.swift Heka/Services/GitInvoker.swift \
  Heka/Services/ReadCommand.swift Heka/Services/CommandRunner.swift Heka/Services/GitConfiguration.swift Heka/Services/GitFilterGuard.swift \
  Heka/Models/InspectorModels.swift Heka/Models/RichPreview.swift Heka/Models/ReviewThread.swift Heka/Models/ForgeDate.swift Heka/Models/GitAction.swift Heka/Models/RemoteWebAddress.swift "Heka/Extensions/String+QueryValue.swift" Heka/Models/BranchMergeState.swift Heka/Models/GitDiff.swift Heka/Models/IntraLineDiff.swift \
  Heka/Extensions/PaneContent+Presentation.swift Heka/Models/PaneEditBuffers.swift Heka/Models/WebAddress.swift Tests/TerminalLayoutShape.swift Tests/PaneTests.swift Tests/WindowTests.swift Tests/WorkspaceTests.swift Tests/CoordinationBridgeTests.swift Tests/StoreTests.swift -o "$store_binary"
"$store_binary"

xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/AgentConversation.swift Heka/Models/AgentAccount.swift Heka/Services/ConversationTranscripts.swift Heka/Services/ConversationIndex.swift Heka/Services/OpenCodeSessions.swift \
  Heka/Services/AgentHomes.swift Heka/Services/EnvironmentPathMap.swift Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift \
  Heka/Services/ReadCommand.swift Heka/Services/CommandRunner.swift Heka/Services/GitConfiguration.swift \
  Tests/ConversationTests.swift -o "$conversation_binary"
"$conversation_binary"


xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/Workspace.swift Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/SidebarAppearance.swift Heka/Models/GitBranch.swift \
  Heka/Models/InspectorModels.swift Heka/Models/RichPreview.swift Heka/Models/ReviewThread.swift Heka/Models/ForgeDate.swift Heka/Models/GitAction.swift Heka/Models/RemoteWebAddress.swift "Heka/Extensions/String+QueryValue.swift" Heka/Models/BranchMergeState.swift Heka/Models/GitDiff.swift Heka/Models/IntraLineDiff.swift Heka/Models/AgentConversation.swift \
  Heka/Models/Data/RemoteProtocol.swift Heka/Models/Data/RemoteCapabilities.swift Heka/Models/Data/RemoteAgentAction.swift Heka/Models/Data/RemoteFixOptions.swift Heka/Models/Data/RemoteActionPolicy.swift Heka/Core/Remote/RemoteActionLedger.swift Heka/Models/Data/TerminalPrompt.swift Heka/Models/Data/RemoteScope.swift Heka/Models/Data/RemoteTerminalSnapshot.swift Heka/Models/Data/TerminalGridSize.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Models/Data/RemoteGridRequests.swift "Heka/Extensions/Collection+TerminalReport.swift" Heka/Models/Removal.swift Heka/Models/WorktreeBranch.swift Heka/Models/AgentLaunch.swift Heka/Models/Data/SidebarActivity.swift Heka/Models/AgentStatus.swift Heka/Models/Subagent.swift Heka/Models/AgentDefinition.swift Heka/Models/AgentCatalog.swift Heka/Models/TerminalAgent.swift Heka/Models/CustomAgentForm.swift \
  Heka/Models/Data/PairingInvitation.swift Heka/Models/Data/SavedHost.swift Heka/Models/Data/RelayServer.swift Heka/Core/Remote/RelayPreamble.swift Heka/Models/Data/LocalAddress.swift Heka/Core/Remote/QRCode.swift \
  Heka/Core/Session/SessionTranscript.swift Heka/Platforms/iOS/MobileObservedValue.swift Heka/Platforms/iOS/MobileActivityValues.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/AgentTurn.swift \
  Tests/RemoteTests.swift -o "$remote_binary"
"$remote_binary"


xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/Data/SessionMessage.swift Heka/Models/SessionTranscriptItem.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift Heka/Core/Session/SessionTranscript.swift \
  Heka/Core/Session/ChatMessageLog.swift Heka/Core/Session/ClaudeChatDecoder.swift Heka/Core/Session/CodexChatDecoder.swift \
  Heka/Core/Session/CopilotChatDecoder.swift Heka/Core/Session/ChatJournalReader.swift Heka/Services/FileSystemWatcher.swift \
  Heka/Platforms/macOS/AgentJournalMonitor.swift Heka/Platforms/macOS/OpenCodeChatReader.swift Heka/Services/SessionDatabase.swift Heka/Services/AgentSessionLocator.swift Heka/Services/EnvironmentPathMap.swift Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift Heka/Models/AgentConversation.swift Heka/Models/AgentStatus.swift Heka/Models/Subagent.swift Heka/Models/ChatActivity.swift Heka/Core/Session/SessionCodeTokens.swift Heka/Core/Session/SessionCodeBlockHint.swift Heka/Models/Data/SlashCommand.swift Heka/Core/Session/SlashCommandMatcher.swift Heka/Core/Session/SlashCommandDiscovery.swift "Heka/Extensions/SessionChatSource+AgentOptions.swift" Heka/Core/Session/SessionTaskList.swift Heka/Platforms/macOS/ClaudeSettings.swift Heka/Services/ConversationTranscripts.swift Heka/Core/Session/SessionChannel.swift Heka/Models/SessionChat.swift Heka/Models/PendingChatMessage.swift Heka/Models/ChatDraft.swift Heka/Models/ChatDrafts.swift Heka/Models/ChatPaste.swift Heka/Extensions/ChatDraft+Pastes.swift Heka/Core/Session/ComposerImageStore.swift \
  Heka/Models/ChatQuote.swift "Heka/Extensions/SessionMessage+Quote.swift" "Heka/Extensions/ChatDraft+Prompt.swift" "Heka/Extensions/ChatDrafts+Quotes.swift" \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/AgentTurn.swift Heka/Models/ScrollFollow.swift \
  Tests/AgentChatSupportTests.swift Tests/ChatQuoteTests.swift Tests/ChatJournalTests.swift Tests/ScrollFollowTests.swift -o "$claude_binary"
"$claude_binary"

rich_preview_binary="$(mktemp -t heka-rich-preview-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/RichPreview.swift Heka/Models/FileOpenRoute.swift Heka/Services/RichPreviewService.swift Heka/Models/DroppedPaths.swift Heka/Models/MarkdownImageScope.swift Heka/Services/EnvironmentPathMap.swift \
  Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift \
  Tests/RichPreviewTests.swift -o "$rich_preview_binary"
"$rich_preview_binary" || { rm -f "$rich_preview_binary"; exit 1; }
rm -f "$rich_preview_binary"

environment_binary="$(mktemp -t heka-environment-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift Heka/Services/EnvironmentPathMap.swift \
  Heka/Services/EnvironmentDisk.swift Heka/Services/EnvironmentWriter.swift Heka/Services/EnvironmentSupport.swift Heka/Models/EnvironmentStore.swift Heka/Models/UI/NewEnvironmentKind.swift Heka/Services/SSHShell.swift \
  Heka/Services/ContainerEngine.swift Heka/Services/ContainerCLIEngine.swift Heka/Services/EnvironmentRouting.swift \
  Heka/Models/Workspace.swift Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/AgentConversation.swift \
  Heka/Services/CommandRunner.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/FakeContainerEngine.swift Tests/EnvironmentTests.swift -o "$environment_binary"
"$environment_binary" || { rm -f "$environment_binary"; exit 1; }
rm -f "$environment_binary"

environment_lifecycle_binary="$(mktemp -t heka-environment-lifecycle-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift Heka/Services/EnvironmentPathMap.swift \
  Heka/Services/EnvironmentDisk.swift Heka/Services/EnvironmentWriter.swift Heka/Services/EnvironmentSupport.swift Heka/Models/EnvironmentStore.swift Heka/Models/UI/NewEnvironmentKind.swift \
  Heka/Services/ContainerEngine.swift Heka/Services/ContainerCLIEngine.swift Heka/Services/EnvironmentRouting.swift \
  Heka/Services/EnvironmentMounts.swift Heka/Services/EnvironmentBootstrap.swift Heka/Services/EnvironmentInventory.swift Heka/Services/EnvironmentController.swift \
  Heka/Services/EnvironmentTemplate.swift Heka/Services/SharedVolumeFolders.swift Heka/Extensions/EnvironmentController+SharedVolumes.swift Heka/Extensions/EnvironmentController+SSH.swift Heka/Services/SSHShell.swift Heka/Services/SSHFailure.swift Heka/Services/SSHTransport.swift Heka/Services/SSHProbe.swift Heka/Services/SSHLaunch.swift Heka/Services/SSHHostKeys.swift Heka/Services/SSHTargets.swift Heka/Services/SSHConnections.swift Heka/Extensions/SharedVolume+Summary.swift Heka/Models/UI/EnvironmentOperation.swift Heka/Models/UI/EnvironmentServiceStart.swift Heka/Models/UI/EnvironmentDeletionReport.swift \
  Heka/Models/Workspace.swift Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/AgentConversation.swift \
  Heka/Services/CommandRunner.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/FakeContainerEngine.swift Tests/FakeSSHRunner.swift Tests/EnvironmentLifecycleTests.swift -o "$environment_lifecycle_binary"
"$environment_lifecycle_binary" || { rm -f "$environment_lifecycle_binary"; exit 1; }
rm -f "$environment_lifecycle_binary"

copilot_runtime_binary="$(mktemp -t heka-copilot-runtime-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeFraming.swift Heka/Core/Runtime/RuntimeProcess.swift Heka/Core/Runtime/RuntimeRPC.swift \
  Heka/Core/Runtime/RuntimeLauncher.swift Heka/Core/Runtime/Copilot/CopilotRuntime.swift Heka/Core/Runtime/Copilot/CopilotRuntimeServer.swift Heka/Core/Runtime/Copilot/CopilotRuntimeMapper.swift Heka/Core/Runtime/Copilot/CopilotRuntimeApprovals.swift Heka/Core/Runtime/Copilot/CopilotRuntimeSessionLock.swift Heka/Core/Runtime/Copilot/CopilotRuntimeOptions.swift Heka/Core/Runtime/Copilot/CopilotRuntimePanelKind.swift Heka/Core/Runtime/Copilot/CopilotRuntimePanels.swift Heka/Core/Runtime/Copilot/CopilotRuntimePanelSteps.swift Heka/Core/Runtime/Copilot/CopilotRuntime+Panels.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/CopilotRuntimeTests.swift -o "$copilot_runtime_binary"
"$copilot_runtime_binary" || { rm -f "$copilot_runtime_binary"; exit 1; }
rm -f "$copilot_runtime_binary"

opencode_runtime_binary="$(mktemp -t heka-opencode-runtime-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeProcess.swift \
  Heka/Core/Runtime/OpenCode/OpenCodeRuntime.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimeServer.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimeMapper.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimeApprovals.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimeOptions.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimePanels.swift Heka/Core/Runtime/OpenCode/OpenCodeRuntimePanelActions.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/OpenCodeRuntimeTests.swift Tests/OpenCodeRuntimePanelTests.swift -o "$opencode_runtime_binary"
"$opencode_runtime_binary" || { rm -f "$opencode_runtime_binary"; exit 1; }
rm -f "$opencode_runtime_binary"

claude_runtime_binary="$(mktemp -t heka-claude-runtime-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeFraming.swift Heka/Core/Runtime/RuntimeProcess.swift \
  Heka/Core/Runtime/RuntimeLauncher.swift Heka/Core/Runtime/Claude/ClaudeRuntime.swift Heka/Core/Runtime/Claude/ClaudeRuntimeMapper.swift Heka/Core/Runtime/Claude/ClaudeRuntimeApproval.swift Heka/Core/Runtime/Claude/ClaudeRuntimeHistory.swift Heka/Core/Runtime/Claude/ClaudeRuntimeOptions.swift Heka/Core/Runtime/Claude/ClaudeRuntimePanel.swift Heka/Core/Runtime/Claude/ClaudeRuntimePanels.swift Heka/Core/Runtime/Claude/ClaudeRuntimeReports.swift Heka/Core/Runtime/McpApps/McpAppToolIndex.swift Heka/Core/Runtime/McpApps/McpAppPolicy.swift Heka/Core/Runtime/McpApps/McpAppBridge.swift Heka/Core/Runtime/McpApps/McpAppDocument.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/ClaudeRuntimeTests.swift -o "$claude_runtime_binary"
"$claude_runtime_binary" || { rm -f "$claude_runtime_binary"; exit 1; }
rm -f "$claude_runtime_binary"

mcp_app_binary="$(mktemp -t heka-mcp-app-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeFraming.swift Heka/Core/Runtime/RuntimeProcess.swift \
  Heka/Core/Runtime/RuntimeLauncher.swift Heka/Core/Runtime/Claude/ClaudeRuntime.swift Heka/Core/Runtime/Claude/ClaudeRuntimeMapper.swift Heka/Core/Runtime/Claude/ClaudeRuntimeApproval.swift Heka/Core/Runtime/Claude/ClaudeRuntimeHistory.swift Heka/Core/Runtime/Claude/ClaudeRuntimeOptions.swift Heka/Core/Runtime/Claude/ClaudeRuntimePanel.swift Heka/Core/Runtime/Claude/ClaudeRuntimePanels.swift Heka/Core/Runtime/Claude/ClaudeRuntimeReports.swift Heka/Core/Runtime/McpApps/McpAppToolIndex.swift Heka/Core/Runtime/McpApps/McpAppPolicy.swift Heka/Core/Runtime/McpApps/McpAppBridge.swift Heka/Core/Runtime/McpApps/McpAppDocument.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Heka/Models/SessionTranscriptItem.swift Tests/McpAppTests.swift -o "$mcp_app_binary"
"$mcp_app_binary" || { rm -f "$mcp_app_binary"; exit 1; }
rm -f "$mcp_app_binary"

environment_runtime_binary="$(mktemp -t heka-environment-runtime-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeFraming.swift Heka/Core/Runtime/RuntimeProcess.swift Heka/Core/Runtime/RuntimeRPC.swift Heka/Core/Runtime/RuntimeLauncher.swift \
  Heka/Core/Runtime/Claude/ClaudeRuntime.swift Heka/Core/Runtime/Claude/ClaudeRuntimeMapper.swift Heka/Core/Runtime/Claude/ClaudeRuntimeApproval.swift Heka/Core/Runtime/Claude/ClaudeRuntimeHistory.swift Heka/Core/Runtime/Claude/ClaudeRuntimeOptions.swift Heka/Core/Runtime/Claude/ClaudeRuntimePanel.swift Heka/Core/Runtime/Claude/ClaudeRuntimePanels.swift Heka/Core/Runtime/Claude/ClaudeRuntimeReports.swift Heka/Core/Runtime/McpApps/McpAppToolIndex.swift Heka/Core/Runtime/McpApps/McpAppPolicy.swift Heka/Core/Runtime/McpApps/McpAppBridge.swift Heka/Core/Runtime/McpApps/McpAppDocument.swift \
  Heka/Core/Runtime/Copilot/CopilotRuntime.swift Heka/Core/Runtime/Copilot/CopilotRuntimeServer.swift Heka/Core/Runtime/Copilot/CopilotRuntimeServers.swift Heka/Core/Runtime/Copilot/CopilotRuntimeMapper.swift Heka/Core/Runtime/Copilot/CopilotRuntimeApprovals.swift Heka/Core/Runtime/Copilot/CopilotRuntimeSessionLock.swift Heka/Core/Runtime/Copilot/CopilotRuntimeOptions.swift Heka/Core/Runtime/Copilot/CopilotRuntimePanelKind.swift Heka/Core/Runtime/Copilot/CopilotRuntimePanels.swift Heka/Core/Runtime/Copilot/CopilotRuntimePanelSteps.swift Heka/Core/Runtime/Copilot/CopilotRuntime+Panels.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Models/AgentAccount.swift Heka/Services/ContainerRuntimeLauncher.swift Heka/Services/ContainerLaunch.swift Heka/Services/ContainerEngine.swift Heka/Services/EnvironmentRouting.swift Heka/Services/EnvironmentPathMap.swift Heka/Services/EnvironmentDisk.swift Heka/Services/AgentHomes.swift "Heka/Services/ConversationIndex+Environments.swift" Heka/Services/ConversationTranscripts.swift Heka/Services/ConversationIndex.swift Heka/Services/OpenCodeSessions.swift Heka/Services/ContainerProcessProbe.swift Heka/Services/ProcessTable.swift Heka/Services/ContainerProbeScript.swift Heka/Services/AgentProcess.swift Heka/Models/AgentDefinition.swift Heka/Models/AgentCatalog.swift Heka/Models/TerminalAgent.swift Heka/Models/CustomAgentForm.swift Heka/Services/AgentSessionLocator.swift Heka/Services/SessionDatabase.swift Heka/Models/AgentStatus.swift Heka/Models/Subagent.swift Heka/Services/ClaudeSubagents.swift "Heka/Extensions/String+HomeAbbreviation.swift" \
  Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift Heka/Models/Workspace.swift Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/AgentConversation.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/FakeContainerEngine.swift Tests/EnvironmentRuntimeTests.swift -o "$environment_runtime_binary"
"$environment_runtime_binary" || { rm -f "$environment_runtime_binary"; exit 1; }
rm -f "$environment_runtime_binary"

codex_runtime_binary="$(mktemp -t heka-codex-runtime-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeFraming.swift Heka/Core/Runtime/RuntimeProcess.swift Heka/Core/Runtime/RuntimeRPC.swift \
  Heka/Core/Runtime/Codex/CodexRuntime.swift Heka/Core/Runtime/Codex/CodexRuntimeServer.swift Heka/Core/Runtime/Codex/CodexRuntimeMapper.swift Heka/Core/Runtime/Codex/CodexRuntimeWebSocket.swift Heka/Core/Runtime/Codex/CodexRuntimeOptions.swift Heka/Core/Runtime/Codex/CodexRuntimePanels.swift Heka/Core/Runtime/Codex/CodexRuntimePanelPlan.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/CodexRuntimeTests.swift -o "$codex_runtime_binary"
"$codex_runtime_binary" || { rm -f "$codex_runtime_binary"; exit 1; }
rm -f "$codex_runtime_binary"

runtime_integration_binary="$(mktemp -t heka-runtime-integration-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift Heka/Core/Runtime/AgentRuntimeTranscript.swift Heka/Core/Runtime/AgentRuntimeSession.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/AgentTurn.swift Heka/Models/AgentStatus.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Core/Session/ChatMessageLog.swift Heka/Models/AgentConversation.swift Heka/Models/AgentLaunch.swift Heka/Models/AgentDefinition.swift Heka/Models/AgentCatalog.swift Heka/Models/TerminalAgent.swift Heka/Models/CustomAgentForm.swift "Heka/Extensions/SessionChatSource+Agent.swift" Heka/Extensions/AgentPanel+Search.swift \
  Heka/Core/Session/SessionTranscript.swift Heka/Core/Session/SessionChannel.swift Heka/Models/SessionChat.swift Heka/Models/PendingChatMessage.swift Heka/Models/TerminalKey.swift Heka/Models/Data/SlashCommand.swift \
  Tests/RuntimeIntegrationTests.swift -o "$runtime_integration_binary"
"$runtime_integration_binary" || { rm -f "$runtime_integration_binary"; exit 1; }
rm -f "$runtime_integration_binary"

automation_binary="$(mktemp -t heka-automation-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/Workspace.swift Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/SidebarAppearance.swift Heka/Models/AgentConversation.swift Heka/Models/TerminalAgent.swift Heka/Models/AgentDefinition.swift Heka/Models/AgentCatalog.swift \
  Heka/Models/Data/Automation.swift Heka/Models/AutomationSchedule.swift Heka/Models/AutomationValidation.swift Heka/Models/AutomationLaunching.swift Heka/Models/AutomationEvents.swift Heka/Models/AutomationCommand.swift Heka/Models/AutomationStore.swift Heka/Models/AutomationRunLimit.swift Heka/Services/AutomationDisk.swift Heka/Platforms/macOS/AutomationEngine.swift Heka/Models/AgentAttention.swift Heka/Models/AgentStatus.swift \
  Heka/Models/Data/AgentApproval.swift \
  Tests/AutomationTests.swift -o "$automation_binary"
"$automation_binary" || { rm -f "$automation_binary"; exit 1; }
rm -f "$automation_binary"

editor_binary="$(mktemp -t heka-editor-tests)"
xcrun swiftc -O "${swift_flags[@]}" \
  Heka/Core/Editor/TextFileFormat.swift Heka/Core/Editor/TextEdit.swift Heka/Core/Editor/LineIndex.swift Heka/Core/Editor/EditorLanguage.swift Heka/Core/Editor/SyntaxHighlighter.swift Heka/Models/TextFileSaveFailure.swift Heka/Models/EditorTrail.swift \
  Heka/Core/Session/SessionCodeTokens.swift \
  Tests/EditorTests.swift -o "$editor_binary"
"$editor_binary" || { rm -f "$editor_binary"; exit 1; }
rm -f "$editor_binary"

language_server_binary="$(mktemp -t heka-language-server-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Editor/TextFileFormat.swift Heka/Core/Editor/LineIndex.swift Heka/Core/Editor/EditorLanguage.swift Heka/Core/Editor/LSPPosition.swift Heka/Core/Editor/LanguageServerTable.swift Heka/Core/Editor/LanguageServerLifecycle.swift Heka/Core/Editor/LanguageServerPermissions.swift \
  Heka/Platforms/macOS/CodeEditor/LSP/LSPMessages.swift Heka/Platforms/macOS/CodeEditor/LSP/LanguageServerConnection.swift Heka/Platforms/macOS/CodeEditor/LSP/LanguageServerClient.swift Heka/Platforms/macOS/CodeEditor/LSP/LanguageServerRegistry.swift Heka/Platforms/macOS/CodeEditor/LSP/LanguageServers.swift \
  Heka/Core/Runtime/AgentRuntime.swift Heka/Core/Runtime/RuntimeSlashInvocation.swift Heka/Core/Runtime/RuntimeJSON.swift Heka/Core/Runtime/RuntimeFraming.swift Heka/Core/Runtime/RuntimeProcess.swift Heka/Core/Runtime/RuntimeRPC.swift \
  Heka/Models/Data/AgentApproval.swift Heka/Models/Data/AgentPanel.swift Heka/Models/Data/NativeAgentOptions.swift Heka/Models/Data/SessionMessage.swift Heka/Models/Data/AgentOptions.swift Heka/Models/Data/CopilotModel.swift \
  Heka/Services/CommandRunner.swift Heka/Services/LoginShell.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Tests/LanguageServerTests.swift -o "$language_server_binary"
"$language_server_binary" || { rm -f "$language_server_binary"; exit 1; }
rm -f "$language_server_binary"

vim_binary="$(mktemp -t heka-vim-tests)"
xcrun swiftc -O "${swift_flags[@]}" \
  Heka/Core/Editor/LineIndex.swift Heka/Core/Editor/Vim/VimTypes.swift Heka/Core/Editor/Vim/VimText.swift Heka/Core/Editor/Vim/VimEngine.swift \
  Tests/VimTests.swift -o "$vim_binary"
"$vim_binary" || { rm -f "$vim_binary"; exit 1; }
rm -f "$vim_binary"

scrollback_binary="$(mktemp -t heka-scrollback-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Services/TerminalScrollback.swift Heka/Services/TerminalScrollbackStore.swift Heka/Models/ScrollbackRestoration.swift \
  Tests/ScrollbackTests.swift -o "$scrollback_binary"
"$scrollback_binary" || { rm -f "$scrollback_binary"; exit 1; }
rm -f "$scrollback_binary"

swiftterm_build="${HEKA_SWIFTTERM_BUILD:-/tmp/heka-agents-dd-mac/Build/Products/Debug}"
if [[ -f "$swiftterm_build/SwiftTerm.o" ]]; then
  capture_binary="$(mktemp -t heka-scrollback-capture-tests)"
  xcrun swiftc "${swift_flags[@]}" -I "$swiftterm_build" \
    Heka/Platforms/macOS/SharedProcessTerminalView.swift Heka/Platforms/macOS/ActivityTerminalView.swift Heka/Platforms/macOS/TerminalScrollbackCapture.swift \
    Heka/Services/TerminalScrollback.swift Heka/Services/TerminalScrollbackStore.swift Heka/Core/Session/TerminalContentSource.swift \
    "Heka/Extensions/TerminalView+Appearance.swift" "Heka/Extensions/TerminalColor+Color.swift" "Heka/Extensions/String+BracketedPaste.swift" "Heka/Extensions/Collection+TerminalReport.swift" \
    Heka/Models/TerminalAppearance.swift Heka/Models/TerminalTheme.swift Heka/Models/TerminalLink.swift Heka/Models/Data/TerminalGridSize.swift \
    Tests/ScrollbackCaptureTests.swift "$swiftterm_build/SwiftTerm.o" -o "$capture_binary"
  "$capture_binary" || { rm -f "$capture_binary"; exit 1; }
  rm -f "$capture_binary"
else
  echo "SKIP scrollback capture benchmark: no SwiftTerm.o in $swiftterm_build (build the macOS app first, or set HEKA_SWIFTTERM_BUILD)"
fi

dictation_binary="$(mktemp -t heka-dictation-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Core/Dictation/DictationFailure.swift Heka/Core/Dictation/DictationStartRetry.swift Heka/Core/Dictation/DictationState.swift Heka/Core/Dictation/DictationRecognizer.swift Heka/Core/Dictation/DictationSettings.swift \
  Heka/Core/Dictation/DictationTranscript.swift Heka/Core/Dictation/DictationInsertion.swift Heka/Core/Dictation/DictationRelease.swift \
  Heka/Models/DictationController.swift Heka/Models/KeyCombination.swift \
  Tests/DictationTests.swift -o "$dictation_binary"
"$dictation_binary" || { rm -f "$dictation_binary"; exit 1; }
rm -f "$dictation_binary"

ssh_binary="$(mktemp -t heka-ssh-tests)"
xcrun swiftc "${swift_flags[@]}" \
  Heka/Models/HekaEnvironment.swift "Heka/Extensions/Dictionary+UUIDKeys.swift" Heka/Models/SidebarAppearance.swift Heka/Extensions/EnvironmentSummary+Presentation.swift \
  Heka/Services/SSHShell.swift Heka/Services/SSHFailure.swift Heka/Services/SSHTransport.swift Heka/Services/SSHProbe.swift Heka/Services/SSHLaunch.swift Heka/Services/SSHHostKeys.swift Heka/Services/SSHTargets.swift Heka/Services/SSHConnections.swift \
  Heka/Services/CommandRunner.swift Heka/Services/ReadCommand.swift Heka/Services/GitConfiguration.swift \
  Heka/Models/Workspace.swift Heka/Services/WorkspaceDisk.swift Heka/Models/TerminalLayout.swift Heka/Models/AgentConversation.swift \
  Tests/FakeSSHRunner.swift Tests/SSHTests.swift -o "$ssh_binary"
"$ssh_binary" || { rm -f "$ssh_binary"; exit 1; }
rm -f "$ssh_binary"
