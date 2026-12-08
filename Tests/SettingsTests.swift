import AppKit
import Foundation

enum SettingsTests {
    static func run() throws {
        var launch = AgentLaunch()
        try CoreTests.require(launch.command(on: .newTerminal).isEmpty && launch.command(on: .newWorktree).isEmpty, "Agents are not launched by default")
        launch.onNewWorktree = true
        try CoreTests.require(launch.command(on: .newWorktree) == ["claude"] && launch.command(on: .newTerminal).isEmpty, "Each trigger is independent")
        launch.skipsPermissions = true
        try CoreTests.require(launch.command(on: .newWorktree) == ["claude", "--dangerously-skip-permissions"], "Claude permission bypass flag")
        launch.agent = .codex
        launch.onNewTerminal = true
        try CoreTests.require(launch.command(on: .newTerminal) == ["codex", "--dangerously-bypass-approvals-and-sandbox"], "Codex permission bypass flag")
        let decodedLaunch = try JSONDecoder().decode(AgentLaunch.self, from: JSONEncoder().encode(launch))
        try CoreTests.require(decodedLaunch == launch, "Agent launch round-trips")
        let partialLaunch = try JSONDecoder().decode(AgentLaunch.self, from: Data(#"{"agent":"unknown","onNewTerminal":true,"future":1}"#.utf8))
        try CoreTests.require(partialLaunch.onNewTerminal && partialLaunch.agent == AgentLaunch().agent && !partialLaunch.onNewWorktree,
                              "An unknown agent or a missing key keeps the other launch settings")
        let prompt = "--resume and commit"
        try CoreTests.require(ConversationAgent.claude.promptCommand(prompt, skippingPermissions: false) == ["claude", "--", prompt]
                                && ConversationAgent.codex.promptCommand(prompt, skippingPermissions: true) == ["codex", "--dangerously-bypass-approvals-and-sandbox", "--", prompt],
                              "A positional prompt follows the end of options")
        try CoreTests.require(ConversationAgent.copilot.promptCommand(prompt, skippingPermissions: false) == ["copilot", "-i", prompt]
                                && ConversationAgent.openCode.promptCommand(prompt, skippingPermissions: false) == ["opencode", "--prompt=" + prompt],
                              "An option prompt stays the option's value")
        print("PASS agent launch settings")

        let suite = "Heka.SettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        try CoreTests.require(WorkspaceDisk.storedWorktreesDirectory(in: defaults).path == home.appendingPathComponent(".heka").path,
                              "Worktrees go to the hidden ~/.heka folder by default")
        defaults.set("", forKey: WorkspaceDisk.worktreesDirectoryKey)
        try CoreTests.require(WorkspaceDisk.storedWorktreesDirectory(in: defaults) == WorkspaceDisk.defaultWorktreesDirectory,
                              "An empty folder falls back to the default")
        defaults.set("~/Worktrees/", forKey: WorkspaceDisk.worktreesDirectoryKey)
        try CoreTests.require(WorkspaceDisk.storedWorktreesDirectory(in: defaults).path == home.appendingPathComponent("Worktrees").path,
                              "A stored folder expands the tilde")
        defaults.set(["~/agentui", "", "relative", "/tmp/worktrees"], forKey: WorkspaceDisk.scannedWorktreesDirectoriesKey)
        try CoreTests.require(WorkspaceDisk.storedScannedWorktreesDirectories(in: defaults).map(\.path) == [home.appendingPathComponent("agentui").path, "/tmp/worktrees"],
                              "Scanned folders keep only absolute paths")
        let legacySuite = "Heka.SettingsTests.Legacy.\(UUID().uuidString)"
        let legacyDefaults = UserDefaults(suiteName: legacySuite)!
        defer { legacyDefaults.removePersistentDomain(forName: legacySuite) }
        let legacyCheckedKey = "settings.legacyWorktreesDirectoryChecked"
        let legacy = FileManager.default.temporaryDirectory.appendingPathComponent("heka-legacy-\(UUID().uuidString)")
        WorkspaceDisk.scanLegacyWorktreesDirectory(legacy, checkedKey: legacyCheckedKey, in: legacyDefaults)
        try CoreTests.require(WorkspaceDisk.storedScannedWorktreesDirectories(in: legacyDefaults).isEmpty, "A missing legacy folder is not scanned")
        legacyDefaults.removeObject(forKey: legacyCheckedKey)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: legacy) }
        WorkspaceDisk.scanLegacyWorktreesDirectory(legacy, checkedKey: legacyCheckedKey, in: legacyDefaults)
        try CoreTests.require(WorkspaceDisk.storedScannedWorktreesDirectories(in: legacyDefaults).map(\.path) == [legacy.standardizedFileURL.path],
                              "Worktrees left in the former ~/agentui folder keep being found")
        legacyDefaults.removeObject(forKey: WorkspaceDisk.scannedWorktreesDirectoriesKey)
        WorkspaceDisk.scanLegacyWorktreesDirectory(legacy, checkedKey: legacyCheckedKey, in: legacyDefaults)
        try CoreTests.require(WorkspaceDisk.storedScannedWorktreesDirectories(in: legacyDefaults).isEmpty, "A removed legacy folder doesn’t come back")
        print("PASS worktree folder settings")

        var appearance = TerminalAppearance()
        try CoreTests.require(appearance.palette == nil && !appearance.isEditable, "The system theme follows macOS and is not editable")
        appearance.setColor(TerminalColor(hex: 0xFF0000), at: \.background)
        try CoreTests.require(appearance.theme == .system, "Editing the system theme is ignored")
        appearance.select(.dracula)
        appearance.setColor(TerminalColor(hex: 0x123456), at: \.ansi[1])
        try CoreTests.require(appearance.theme == .custom, "Editing a preset switches to the custom theme")
        try CoreTests.require(appearance.palette?.ansi[1] == TerminalColor(hex: 0x123456), "The edited color is kept")
        try CoreTests.require(appearance.palette?.background == TerminalPalette.dracula.background, "Other colors come from the edited preset")
        try CoreTests.require(TerminalTheme.allCases.compactMap(\.palette).allSatisfy { $0.ansi.count == 16 }, "Every preset defines 16 ANSI colors")
        let decodedAppearance = try JSONDecoder().decode(TerminalAppearance.self, from: JSONEncoder().encode(appearance))
        try CoreTests.require(decodedAppearance == appearance, "Terminal appearance round-trips")
        let customized = appearance.customPalette
        appearance.select(.nord)
        appearance.select(.custom)
        try CoreTests.require(appearance.palette == customized, "Choosing Custom after a preset keeps the saved custom palette")
        let partialAppearance = try JSONDecoder().decode(TerminalAppearance.self, from: Data(#"{"theme":"unknown","fontSize":16,"customPalette":{"ansi":[]}}"#.utf8))
        try CoreTests.require(partialAppearance.fontSize == 16 && partialAppearance.theme == .system && partialAppearance.customPalette == TerminalAppearance().customPalette,
                              "An unknown theme, a broken palette or a missing key keeps the other appearance settings")
        print("PASS terminal appearance settings")

        func optionKey(_ key: NSEvent.SpecialKey?, _ modifiers: NSEvent.ModifierFlags, meta: Bool = false, kitty: Bool = false,
                       alternate: Bool = false, applicationCursor: Bool = false) -> TerminalKeyRoute? {
            TerminalKeyRoute(key: key, modifiers: modifiers, optionAsMeta: meta,
                             screen: .init(usesKittyKeyboard: kitty, showsAlternateBuffer: alternate, usesApplicationCursor: applicationCursor))
        }
        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        try CoreTests.require(optionKey(.leftArrow, arrow.union(.option)) == .sends([0x1B, 0x62]), "Option-Left jumps a word back like Terminal")
        try CoreTests.require(optionKey(.rightArrow, arrow.union(.option), meta: true) == .sends([0x1B, 0x66]), "Option-Right jumps a word forward like Terminal")
        try CoreTests.require(optionKey(.leftArrow, arrow.union(.option), kitty: true) == .actsAsMeta, "Kitty keyboard apps get the modified arrow")
        try CoreTests.require(optionKey(.leftArrow, arrow.union([.option, .shift])) == .actsAsMeta, "Option-Shift-Left keeps its modifiers")
        try CoreTests.require(optionKey(.carriageReturn, .option) == .actsAsMeta && optionKey(.delete, .option) == .actsAsMeta, "Option with Return or Delete acts as Meta")
        try CoreTests.require(optionKey(nil, [.option, .shift]) == .composesCharacter, "Option-Shift-5 types [ on AZERTY")
        try CoreTests.require(optionKey(nil, .option, meta: true) == .actsAsMeta, "The setting turns Option into Meta for characters")
        try CoreTests.require(optionKey(.leftArrow, arrow.union(.option), alternate: true) == .actsAsMeta, "Full-screen apps get the modified arrow")
        try CoreTests.require(optionKey(.leftArrow, arrow.union(.shift)) == .sends([0x1B, 0x5B, 0x44])
                              && optionKey(.rightArrow, arrow.union(.shift), applicationCursor: true) == .sends([0x1B, 0x4F, 0x43]),
                              "Shift-Left and Shift-Right move the cursor in a shell instead of printing ;2D")
        try CoreTests.require(optionKey(.leftArrow, arrow.union(.shift), kitty: true) == nil && optionKey(.leftArrow, arrow.union(.shift), alternate: true) == nil,
                              "Agents and full-screen apps keep Shift-Arrow selection")
        try CoreTests.require(optionKey(.upArrow, arrow.union(.shift)) == nil && optionKey(nil, [.option, .command]) == nil, "Other keys and Command shortcuts are untouched")
        var stateReads = 0
        func readState() -> TerminalKeyRoute.Screen {
            stateReads += 1
            return TerminalKeyRoute.Screen()
        }
        func readSetting() -> Bool {
            stateReads += 1
            return false
        }
        let plainKeys = [TerminalKeyRoute(key: nil, modifiers: [], optionAsMeta: readSetting(), screen: readState()),
                         TerminalKeyRoute(key: .leftArrow, modifiers: arrow, optionAsMeta: readSetting(), screen: readState()),
                         TerminalKeyRoute(key: nil, modifiers: .command, optionAsMeta: readSetting(), screen: readState()),
                         TerminalKeyRoute(key: .carriageReturn, modifiers: .option, optionAsMeta: readSetting(), screen: readState())]
        try CoreTests.require(plainKeys == [nil, nil, nil, .actsAsMeta] && stateReads == 0,
                              "Keys that are not rerouted never read the terminal state or the Option setting")
        print("PASS terminal option key")

        var confirmations = RemovalConfirmations()
        let id = UUID(), worktree = Removal.worktree(projectID: id, worktreeID: id, name: "feature")
        try CoreTests.require(confirmations.requires(.project(id)) && confirmations.requires(.terminal(id)), "Removals are confirmed by default")
        confirmations.skip(.terminal(id))
        try CoreTests.require(!confirmations.requires(.terminal(id)) && confirmations.requires(.project(id)), "Skipping is per removal kind")
        confirmations.skip(worktree)
        try CoreTests.require(confirmations.requires(worktree), "Worktree deletion always asks for confirmation")
        let decodedConfirmations = try JSONDecoder().decode(RemovalConfirmations.self, from: JSONEncoder().encode(confirmations))
        try CoreTests.require(decodedConfirmations == confirmations, "Removal confirmations round-trip")
        let partialConfirmations = try JSONDecoder().decode(RemovalConfirmations.self, from: Data(#"{"onTerminalClosing":false}"#.utf8))
        try CoreTests.require(!partialConfirmations.onTerminalClosing && partialConfirmations.onProjectRemoval, "A missing confirmation key keeps the others")
        print("PASS removal confirmations")

        try CoreTests.require(HexColor(hex: "#FF8000")?.hex == "#FF8000FF", "A six-digit hex color is opaque")
        try CoreTests.require(HexColor(hex: "3366CC80") == HexColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 128.0 / 255), "An eight-digit hex color keeps its alpha")
        try CoreTests.require(HexColor(hex: "#12345") == nil && HexColor(hex: "#GGGGGG") == nil, "Invalid hex colors are rejected")
        try CoreTests.require(HexColor(red: 1.4, green: -1, blue: 0.5).hex == "#FF0080FF", "Hex components are clamped")
        var beam = BorderBeamAppearance()
        try CoreTests.require(beam.isEnabled && !beam.hasCustomColors, "The border beam is on with default colors")
        try CoreTests.require(beam.color(for: .openCode).hex == "#FFFFFFFF", "OpenCode defaults to white")
        let custom = HexColor(red: 0, green: 0, blue: 1)
        beam.setColor(custom, for: .claude)
        beam.isEnabled = false
        let restored = BorderBeamAppearance(rawValue: beam.rawValue)
        try CoreTests.require(restored == beam && restored?.color(for: .claude) == custom && restored?.isEnabled == false, "Border beam settings round-trip")
        beam.setColor(BorderBeamAppearance.defaultColor(for: .claude), for: .claude)
        try CoreTests.require(!beam.hasCustomColors, "Picking the default color clears the override")
        beam.setColor(custom, for: .codex)
        beam.resetColors()
        try CoreTests.require(beam.color(for: .codex) == BorderBeamAppearance.defaultColor(for: .codex), "Reset restores the default colors")
        try CoreTests.require(beam.colorMode == .perAgent, "The border beam uses one color per agent by default")
        beam.colorMode = .multicolor
        try CoreTests.require(BorderBeamAppearance(rawValue: beam.rawValue)?.colorMode == .multicolor, "The multicolor mode round-trips")
        try CoreTests.require(Set(beam.multicolorPalette).count == ConversationAgent.allCases.count, "The multicolor palette holds a distinct color per agent")
        beam.setColor(custom, for: .copilot)
        try CoreTests.require(beam.multicolorPalette.contains(custom), "Custom agent colors feed the multicolor palette")
        let legacyBeam = BorderBeamAppearance(rawValue: #"{"colors":{},"isEnabled":true}"#)
        try CoreTests.require(legacyBeam?.colorMode == .perAgent && legacyBeam?.isEnabled == true, "Settings saved before the color mode keep one color per agent")
        try CoreTests.require(BorderBeamAppearance(rawValue: "garbage") == nil, "Invalid stored settings fall back to the defaults")
        print("PASS border beam settings")

        try CoreTests.require(OnboardingLaunch.release(of: "0.9.2") == "0.9" && OnboardingLaunch.release(of: "1") == "1.0"
                                && OnboardingLaunch.release(of: "1.2-beta.1") == "1.2" && OnboardingLaunch.release(of: "") == "",
                              "The onboarding release keeps the major and minor version")
        try CoreTests.require(OnboardingLaunch(isCompleted: false, completedRelease: "", currentRelease: "0.9", isWorkspaceEmpty: true) == .present(.welcome),
                              "A first launch with an empty workspace shows the welcome tour")
        try CoreTests.require(OnboardingLaunch(isCompleted: false, completedRelease: "", currentRelease: "0.9", isWorkspaceEmpty: false) == .complete,
                              "A first launch with projects completes the onboarding silently")
        try CoreTests.require(OnboardingLaunch(isCompleted: true, completedRelease: "0.9", currentRelease: "0.10", isWorkspaceEmpty: false) == .present(.setup)
                                && OnboardingLaunch(isCompleted: true, completedRelease: "", currentRelease: "0.10", isWorkspaceEmpty: true) == .present(.setup),
                              "An update lands on the Setup Check")
        try CoreTests.require(OnboardingLaunch(isCompleted: true, completedRelease: "0.10", currentRelease: "0.10", isWorkspaceEmpty: false) == .none
                                && OnboardingLaunch(isCompleted: true, completedRelease: "0.9", currentRelease: "", isWorkspaceEmpty: false) == .none,
                              "The onboarding stays dismissed for the same release")
        print("PASS onboarding replay after updates")

        try CoreTests.require(OnboardingLaunch.updateReminder(pending: [], acknowledged: "") == nil,
                              "Nothing to update shows no reminder")
        try CoreTests.require(OnboardingLaunch.updateReminder(pending: ["skill 9", "command 1.0 (1)"], acknowledged: "")
                                == OnboardingLaunch.updateReminder(pending: ["command 1.0 (1)", "skill 9"], acknowledged: "")
                                && OnboardingLaunch.updateReminder(pending: ["skill 9"], acknowledged: "") == "skill 9",
                              "Outdated components remind the user, whatever their order")
        try CoreTests.require(OnboardingLaunch.updateReminder(pending: ["skill 9"], acknowledged: "skill 9") == nil
                                && OnboardingLaunch.updateReminder(pending: ["skill 10"], acknowledged: "skill 9") == "skill 10",
                              "A skipped update stays dismissed until the app bundles a newer one")
        try CoreTests.require(OnboardingLaunch.updateReminder(pending: ["skill 9"], acknowledged: "command 1.0 (1), skill 9") == nil,
                              "Updating one component doesn't bring back a skipped update of the other")
        try CoreTests.require(OnboardingLaunch.remindsUpdates(isCompleted: true, presented: nil, wasDismissed: false)
                                && OnboardingLaunch.remindsUpdates(isCompleted: true, presented: .setup, wasDismissed: false),
                              "Pending updates open the Setup Check, or are remembered by the one already open")
        try CoreTests.require(!OnboardingLaunch.remindsUpdates(isCompleted: true, presented: nil, wasDismissed: true)
                                && !OnboardingLaunch.remindsUpdates(isCompleted: true, presented: .welcome, wasDismissed: false)
                                && !OnboardingLaunch.remindsUpdates(isCompleted: false, presented: nil, wasDismissed: false),
                              "A Setup Check dismissed while the components were still being checked doesn't open again")
        try CoreTests.require(BundleVersion(marketing: "0.9.2", build: "1") < BundleVersion(marketing: "0.13.1", build: "1")
                                && BundleVersion(marketing: "0.13.1", build: "2") < BundleVersion(marketing: "0.13.1", build: "10")
                                && !(BundleVersion(marketing: "1.0", build: "1") < BundleVersion(marketing: "0.13.1", build: "9")),
                              "Bundle versions compare numerically, then by build")
        print("PASS component update reminders")

        try CoreTests.require(ChatTheme.allCases == [.system, .light, .dark, .oled], "The chat offers System, Light, Dark and OLED")
        try CoreTests.require(ChatTheme.system.prefersDark == nil, "The System chat theme follows the device appearance")
        try CoreTests.require(ChatTheme.light.prefersDark == false && ChatTheme.dark.prefersDark == true, "Light and Dark force their appearance")
        try CoreTests.require(ChatTheme.oled.prefersDark == true && ChatTheme.oled.usesPureBlack, "OLED is dark with a pure black background")
        try CoreTests.require(ChatTheme.allCases.filter(\.usesPureBlack) == [.oled], "Only OLED uses a pure black background")
        try CoreTests.require(ChatTheme(rawValue: ChatTheme.oled.rawValue) == .oled && ChatTheme(rawValue: "sepia") == nil, "Chat themes round-trip through storage")
        print("PASS chat theme")

        try runAgentSkill()
    }

    private static func runAgentSkill() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "heka-skill-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let skill = { (version: Int) in "---\nname: heka\nmetadata:\n  version: \"\(version)\"\n---\nv\(version)\n" }
        let read = { (directory: URL) in try? String(contentsOf: directory.appending(path: "SKILL.md"), encoding: .utf8) }
        for name in AgentSkillInstaller.names {
            let repository = try String(contentsOf: URL(fileURLWithPath: "skills/\(name)/SKILL.md"), encoding: .utf8)
            try CoreTests.require(repository.split(separator: "\n").contains("name: \(name)"), "The repository skill \(name) declares its name")
            try CoreTests.require(AgentSkillInstaller.version(of: repository) > 0, "The repository skill \(name) declares a readable version")
            let description = repository.split(separator: "\n").first { $0.hasPrefix("description: ") }?.dropFirst("description: ".count) ?? ""
            try CoreTests.require(!description.isEmpty && description.count <= 1024, "The repository skill \(name) description fits the 1024-character limit of agent skills")
        }
        try CoreTests.require(AgentSkillInstaller.version(of: "---\r\nmetadata:\r\n  version: 4 # bump\r\n---\r\n") == 4, "Versions tolerate CRLF and comments")
        try CoreTests.require(AgentSkillInstaller.version(of: "no frontmatter") == 0, "A file without frontmatter has no version")

        let installer = AgentSkillInstaller(content: skill(2), home: home)
        try CoreTests.require(installer.status == .notInstalled, "The skill starts uninstalled")
        try installer.install()
        try CoreTests.require(installer.status == .installed, "Installing writes the skill")
        let link = try FileManager.default.destinationOfSymbolicLink(atPath: installer.claudeDirectory.path)
        try CoreTests.require(link == installer.sharedDirectory.path, "Claude skills link to the shared copy")

        try installer.uninstall()
        try AgentSkillInstaller(content: skill(1), home: home).install()
        try CoreTests.require(installer.status == .outdated, "An older installed version is outdated")
        try CoreTests.require(installer.pendingUpdate == "skill 2", "An older installed skill has a pending update")
        try installer.install()
        try CoreTests.require(installer.status == .installed && read(installer.claudeDirectory) == skill(2), "Updating replaces an older version")
        try CoreTests.require(installer.pendingUpdate == nil, "An updated skill has nothing pending")

        try AgentSkillInstaller(content: skill(3), home: home).install()
        try CoreTests.require(installer.status == .installed, "A newer version installed elsewhere is up to date")
        try installer.install()
        try CoreTests.require(read(installer.sharedDirectory) == skill(3), "Installing never downgrades the shared copy")

        try installer.uninstall()
        try FileManager.default.createDirectory(at: installer.claudeDirectory, withIntermediateDirectories: true)
        try Data(skill(3).utf8).write(to: installer.claudeDirectory.appending(path: "SKILL.md"))
        try CoreTests.require(installer.status == .incomplete, "A single current copy is incomplete, not outdated")
        try installer.install()
        try CoreTests.require(installer.status == .installed, "Repairing completes the installation")
        try CoreTests.require(read(installer.claudeDirectory) == skill(3) && read(installer.sharedDirectory) == skill(3), "Repairing keeps the newer Claude copy")

        try installer.uninstall()
        try installer.install()
        try FileManager.default.removeItem(at: installer.claudeDirectory)
        try FileManager.default.createDirectory(at: installer.claudeDirectory, withIntermediateDirectories: true)
        try Data(skill(1).utf8).write(to: installer.claudeDirectory.appending(path: "SKILL.md"))
        try CoreTests.require(installer.status == .incomplete, "A stale Claude copy is incomplete")
        try installer.install()
        try CoreTests.require(installer.status == .installed, "Installing replaces a stale Claude copy")

        try installer.uninstall()
        try FileManager.default.createDirectory(at: installer.claudeDirectory, withIntermediateDirectories: true)
        try Data(skill(1).utf8).write(to: installer.claudeDirectory.appending(path: "SKILL.md"))
        try Data("notes".utf8).write(to: installer.claudeDirectory.appending(path: "notes.md"))
        try installer.install()
        try CoreTests.require(installer.status == .installed && FileManager.default.fileExists(atPath: installer.claudeDirectory.appending(path: "notes.md").path),
                              "Updating a real Claude folder keeps the user's other files")
        try installer.uninstall()
        try CoreTests.require(installer.status == .notInstalled && FileManager.default.fileExists(atPath: installer.claudeDirectory.appending(path: "notes.md").path),
                              "Uninstalling keeps the user's other files")
        try FileManager.default.removeItem(at: installer.claudeDirectory)
        try installer.install()

        let configuration = home.appending(path: "claude-config")
        let configured = AgentSkillInstaller(content: skill(2), home: home.appending(path: "configured"), claudeConfiguration: configuration)
        try CoreTests.require(configured.claudeDirectory.path == configuration.appending(path: "skills/heka").path, "CLAUDE_CONFIG_DIR moves the Claude skills folder")

        let sharedHome = home.appending(path: "shared")
        try FileManager.default.createDirectory(at: sharedHome.appending(path: ".agents/skills"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sharedHome.appending(path: ".claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: sharedHome.appending(path: ".claude/skills").path,
                                                   withDestinationPath: sharedHome.appending(path: ".agents/skills").path)
        let linkedHome = AgentSkillInstaller(content: installer.content, home: sharedHome)
        try linkedHome.install()
        try linkedHome.install()
        try CoreTests.require(linkedHome.status == .installed, "A Claude skills folder linked to the shared one keeps the skill")

        try installer.uninstall()
        try CoreTests.require(installer.status == .notInstalled, "Uninstalling removes both copies")
        try installer.uninstall()

        let orchestration = AgentSkillInstaller(name: "heka-orchestration", content: skill(1), home: home)
        let set = AgentSkillSet(skills: [installer, orchestration])
        try CoreTests.require(orchestration.sharedDirectory.lastPathComponent == "heka-orchestration"
                              && orchestration.claudeDirectory.lastPathComponent == "heka-orchestration", "Each skill has its own folders")
        try CoreTests.require(set.status == .notInstalled && set.pendingUpdate == nil, "The skills start uninstalled")
        try installer.install()
        try CoreTests.require(set.status == .outdated && set.pendingUpdate == "skill heka-orchestration 1",
                              "A bundled skill missing next to an installed one is offered as an update")
        try set.install()
        try CoreTests.require(set.status == .installed && orchestration.status == .installed && set.pendingUpdate == nil, "Installing the set installs every skill")
        try AgentSkillInstaller(content: skill(1), home: home).uninstall()
        try AgentSkillInstaller(content: skill(1), home: home).install()
        try CoreTests.require(set.status == .outdated && set.pendingUpdate == "skill 2", "An outdated main skill keeps its update label")
        try CoreTests.require(AgentSkillSet.status(combining: [.installed, .incomplete]) == .incomplete
                              && AgentSkillSet.status(combining: [.incomplete, .outdated]) == .outdated, "The set reports its most urgent status")
        try set.uninstall()
        try CoreTests.require(set.status == .notInstalled, "Uninstalling the set removes every skill")
        print("PASS agent skill installer")

        let bin = home.appending(path: "bin")
        let app = home.appending(path: "Heka.app/Contents/MacOS/Heka")
        let command = CommandLineInstaller(executable: app, directory: bin)
        try CoreTests.require(command.status == .notInstalled, "The command starts outside PATH")
        try command.install()
        try CoreTests.require(command.status == .installed, "Installing links the command")
        try CoreTests.require((try? FileManager.default.destinationOfSymbolicLink(atPath: command.link.path)) == app.path, "The command links to the app executable")
        let moved = CommandLineInstaller(executable: home.appending(path: "Moved/Heka.app/Contents/MacOS/Heka"), directory: bin)
        try CoreTests.require(moved.status == .outdated, "A link to another Heka copy is outdated")
        try CoreTests.require(moved.pendingUpdate == nil, "A link without readable versions isn't offered as an update")
        let writeVersion = { (executable: URL, version: String, build: String) in
            let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: NSDictionary = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
            try info.write(to: contents.appending(path: "Info.plist"))
        }
        try writeVersion(moved.executable, "0.13.1", "1")
        try CoreTests.require(moved.pendingUpdate == "command 0.13.1 (1)", "A link to a missing Heka copy has a pending update")
        try writeVersion(command.executable, "0.13.0", "4")
        try CoreTests.require(moved.pendingUpdate == "command 0.13.1 (1)", "A link to an older Heka copy has a pending update")
        try writeVersion(command.executable, "0.14.0", "1")
        try CoreTests.require(moved.pendingUpdate == nil, "A link to a newer Heka copy isn't replaced automatically")
        try moved.install()
        try CoreTests.require(moved.status == .installed && command.status == .outdated, "Updating relinks to the running copy")
        try CoreTests.require(moved.pendingUpdate == nil, "A relinked command has nothing pending")
        try moved.uninstall()
        try CoreTests.require(moved.status == .notInstalled, "Uninstalling removes the link")
        try Data("#!/bin/sh\n".utf8).write(to: command.link)
        try CoreTests.require(command.status == .conflict, "A foreign file is a conflict")
        do { try command.install(); throw WorkspaceError(message: "FAIL: foreign command replaced") }
        catch let error as WorkspaceError { try CoreTests.require(error.message.contains("doesn’t belong"), "A foreign command is never replaced") }
        try command.uninstall()
        try CoreTests.require(FileManager.default.fileExists(atPath: command.link.path), "Uninstalling never removes a foreign file")
        try FileManager.default.removeItem(at: command.link)
        try FileManager.default.createSymbolicLink(atPath: command.link.path, withDestinationPath: "/usr/bin/true")
        try CoreTests.require(command.status == .conflict, "A link to another program is a conflict")
        try FileManager.default.removeItem(at: command.link)
        let translocated = CommandLineInstaller(executable: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/Heka.app/Contents/MacOS/Heka"), directory: bin)
        do { try translocated.install(); throw WorkspaceError(message: "FAIL: translocated app linked") }
        catch let error as WorkspaceError { try CoreTests.require(error.message.contains("Applications"), "A translocated app is never linked") }
        try CoreTests.require(translocated.status == .notInstalled, "A refused installation leaves nothing behind")
        print("PASS agent command installer")

        let migrationSuite = "Heka.SettingsTests.Migration.\(UUID().uuidString)"
        let migrationDefaults = UserDefaults(suiteName: migrationSuite)!
        defer { migrationDefaults.removePersistentDomain(forName: migrationSuite) }
        let scannedKey = WorkspaceDisk.scannedWorktreesDirectoriesKey
        migrationDefaults.set("kept", forKey: "existing")
        migrationDefaults.set(["/heka", "/both"], forKey: scannedKey)
        AgentUIMigration.importSettings(from: ["existing": "legacy", "imported": 3, scannedKey: ["/both", "/agentui"], WorkspaceDisk.worktreesDirectoryKey: "~/.agentui/"],
                                        into: migrationDefaults)
        try CoreTests.require(migrationDefaults.string(forKey: "existing") == "kept" && migrationDefaults.integer(forKey: "imported") == 3,
                              "AgentUI settings fill in missing Heka settings only")
        try CoreTests.require(migrationDefaults.stringArray(forKey: scannedKey) == ["/heka", "/both", "/agentui"], "Other worktree folders of both apps are kept")
        try CoreTests.require(migrationDefaults.object(forKey: WorkspaceDisk.worktreesDirectoryKey) == nil, "New worktrees no longer go to the former ~/.agentui folder")
        AgentUIMigration.importSettings(from: [WorkspaceDisk.worktreesDirectoryKey: "~/Worktrees"], into: migrationDefaults)
        try CoreTests.require(migrationDefaults.string(forKey: WorkspaceDisk.worktreesDirectoryKey) == "~/Worktrees", "A worktree folder of the user's own is kept")
        let legacyState = home.appending(path: "Application Support/AgentUI")
        let state = home.appending(path: "Application Support/Heka")
        try CoreTests.require(AgentUIMigration.moveContents(of: legacyState, to: state).isEmpty, "Nothing to move leaves nothing behind")
        try FileManager.default.createDirectory(at: legacyState.appending(path: "Instances"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacyState.appending(path: "workspace.json"))
        try FileManager.default.createDirectory(at: state.appending(path: "Instances"), withIntermediateDirectories: true)
        try CoreTests.require(AgentUIMigration.moveContents(of: legacyState, to: state).isEmpty, "The migration moves everything")
        try CoreTests.require(FileManager.default.fileExists(atPath: state.appending(path: "workspace.json").path),
                              "The AgentUI organization moves into an existing Heka folder")
        try CoreTests.require(FileManager.default.fileExists(atPath: legacyState.appending(path: "Instances").path), "Instance registrations of AgentUI stay behind")
        try Data("[]".utf8).write(to: legacyState.appending(path: "workspace.json"))
        try Data("x".utf8).write(to: legacyState.appending(path: "floating.json"))
        try CoreTests.require(AgentUIMigration.moveContents(of: legacyState, to: state) == ["workspace.json"], "An item Heka already has is reported as left behind")
        try CoreTests.require((try? String(contentsOf: state.appending(path: "workspace.json"), encoding: .utf8)) == "{}", "An existing Heka organization is never replaced")
        try CoreTests.require(FileManager.default.fileExists(atPath: state.appending(path: "floating.json").path), "The other items still move")
        try FileManager.default.removeItem(at: state)
        try Data().write(to: state)
        try CoreTests.require(AgentUIMigration.moveContents(of: legacyState, to: state) == ["workspace.json"], "A failed move is reported as left behind")
        print("PASS AgentUI migration")
    }
}
