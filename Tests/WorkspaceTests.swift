import Foundation

enum WorkspaceTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw NSError(domain: "WorkspaceTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "FAIL: " + message]) }
    }

    static func models() throws {
        let work = HekaWorkspace(name: "Work", symbol: .briefcase, tint: .blue, environmentID: HekaEnvironment.mainID)
        let container = HekaEnvironment(containerNamed: "Box")
        try require(!work.isDefault && HekaWorkspace.main.isDefault && HekaWorkspace(defaultFor: container).id == container.id
                    && HekaWorkspace(defaultFor: container).name == "Box", "Each environment has a default workspace sharing its ID")
        try require(HekaWorkspace(name: "Plain", environmentID: HekaEnvironment.mainID).displaySymbol(in: .main) == .briefcase
                    && HekaWorkspace.main.displaySymbol(in: .main) == .laptop && HekaWorkspace(defaultFor: container).displaySymbol(in: container) == .cube,
                    "A workspace falls back to its environment's symbol")

        let configuration = EnvironmentConfiguration(environments: [container], workspaces: [work])
        let decoded = try JSONDecoder().decode(EnvironmentConfiguration.self, from: JSONEncoder().encode(configuration))
        try require(decoded == configuration && decoded.workspaces.map(\.id) == [HekaEnvironment.mainID, work.id, container.id],
                    "Workspaces survive a save and a load, each environment keeping its default one")

        let legacy = #"{"version":1,"environments":[{"id":"\#(UUID().uuidString)","name":"Old","kind":{"type":"host"}}]}"#
        try require((try? JSONDecoder().decode(EnvironmentConfiguration.self, from: Data(legacy.utf8)))?.environments.first?.kind == .host,
                    "A file written before the local kind still loads")
        let unknown = #"{"version":1,"environments":[{"id":"\#(UUID().uuidString)","name":"Far","kind":{"type":"ssh"}}]}"#
        try require((try? JSONDecoder().decode(EnvironmentConfiguration.self, from: Data(unknown.utf8))) == nil,
                    "A kind this version does not know fails to load, so the file is preserved read-only like any unknown value")

        let localID = UUID(), boxID = UUID(), laterID = UUID()
        let v1 = """
        {"version":1,"environments":[
        {"id":"\(localID.uuidString)","name":"Perso","symbol":"briefcase","tint":"green","kind":{"type":"local"}},
        {"id":"\(boxID.uuidString)","name":"Box","kind":{"type":"container","container":{"containerName":"heka-env-box"}}},
        {"id":"\(laterID.uuidString)","name":"École","symbol":"not-a-symbol","kind":{"type":"local"}}]}
        """
        let migrated = try JSONDecoder().decode(EnvironmentConfiguration.self, from: Data(v1.utf8))
        try require(migrated.environments.map(\.id) == [boxID] && migrated.workspaces.map(\.id) == [HekaEnvironment.mainID, localID, boxID, laterID],
                    "Local workspaces become workspaces, in their order, and every environment gets a default one")
        try require(migrated.workspaces.map(\.environmentID) == [HekaEnvironment.mainID, HekaEnvironment.mainID, boxID, HekaEnvironment.mainID]
                    && migrated.workspaces[1].name == "Perso" && migrated.workspaces[1].symbol == .briefcase && migrated.workspaces[1].tint == .green
                    && migrated.workspaces[3].symbol == nil && migrated.workspaces[2].name == "Box" && migrated.workspaces[0].name == HekaWorkspace.main.name,
                    "A migrated workspace keeps its name and appearance on This Mac, the default ones are named after their environment")
        let again = try JSONDecoder().decode(EnvironmentConfiguration.self, from: JSONEncoder().encode(migrated))
        try require(again == migrated, "A migrated file loads again unchanged")

        let summary = EnvironmentSummary(workspace: work, in: .main, state: .running, activeAgents: 1)
        let summaryData = try JSONEncoder().encode(summary)
        let roundTripped = try JSONDecoder().decode(EnvironmentSummary.self, from: summaryData)
        try require(roundTripped.isLocal && !EnvironmentSummary(workspace: .main, in: .main, state: .running).isLocal
                    && !EnvironmentSummary(workspace: HekaWorkspace(defaultFor: container), in: container, state: .running).isLocal,
                    "The summary flags the extra workspaces of This Mac like a local workspace before")
        var object = try JSONSerialization.jsonObject(with: summaryData) as? [String: Any] ?? [:]
        object["isLocal"] = nil
        let oldSummary = try JSONDecoder().decode(EnvironmentSummary.self, from: JSONSerialization.data(withJSONObject: object))
        try require(!oldSummary.isLocal, "A summary from an older Mac decodes without the flag")

        let url = URL(fileURLWithPath: "/tmp/workspace-model")
        let project = Project(url: url, environmentID: nil, workspaceID: work.id)
        let encoded = try JSONEncoder().encode(project)
        let reloaded = try JSONDecoder().decode(Project.self, from: encoded)
        try require(reloaded.workspaceID == work.id && reloaded.workspace == work.id && reloaded.environment == HekaEnvironment.mainID,
                    "A project of a local workspace keeps This Mac as its environment")
        var stripped = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
        stripped["workspaceID"] = nil
        let older = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: stripped))
        try require(older.workspace == HekaEnvironment.mainID, "A project saved by an older Heka falls back to This Mac")
        try require(Project(url: url, workspaceID: HekaEnvironment.mainID).workspaceID == nil
                    && Project(url: url, environmentID: container.id, workspaceID: container.id).workspaceID == nil, "A redundant workspace id is dropped")
        let context = TerminalContext(project: reloaded, worktree: reloaded.worktrees[0], terminal: reloaded.worktrees[0].terminals.first ?? TerminalRecord(name: "T"))
        try require(context.environmentID == HekaEnvironment.mainID && context.workspaceID == work.id, "A terminal context knows its workspace and routes as This Mac")

        let state = Workspace(folders: [ProjectFolder(name: "F", workspaceID: work.id), ProjectFolder(name: "G")], projects: [reloaded, Project(url: url)])
        try require(state.projects(in: work.id).count == 1 && state.projects(in: HekaEnvironment.mainID).count == 1
                    && state.folders(in: work.id).map(\.name) == ["F"] && state.folders.destinations(in: work.id).map(\.title) == ["F"],
                    "Projects and folders are listed by workspace")
        print("PASS workspace models")
    }

    static func paging() throws {
        let width: CGFloat = 300
        func target(_ offset: CGFloat, _ velocity: CGFloat, index: Int = 1, count: Int = 3) -> Int {
            WorkspacePaging.target(index: index, count: count, offset: offset, velocity: velocity, width: width)
        }
        try require(target(0, 0) == 1 && target(0, 900) == 1, "Without travel, nothing changes")
        try require(target(-120, 0) == 2 && target(120, 0) == 0, "Past 30% of the width the swipe commits in its direction")
        try require(target(-60, 0) == 1 && target(60, 0) == 1, "A short, slow swipe springs back")
        try require(target(-40, -700) == 2 && target(40, 700) == 0, "A flick commits even over a short distance")
        try require(target(-40, 700) == 1 && target(-200, 700) == 1, "A swipe released against its direction springs back")
        try require(target(-200, -10) == 2 && target(-200, 100) == 2, "A slow release past the threshold commits")
        try require(target(-200, 0, index: 2) == 2 && target(200, 0, index: 0) == 0, "The ends never commit past the last workspace")
        try require(target(-200, 0, index: 0, count: 1) == 0, "A single workspace never changes")
        try require(WorkspacePaging.target(index: 1, count: 3, offset: -200, velocity: 0, width: 0) == 1, "An unmeasured sidebar never commits")

        var vertical = WorkspacePaging.Swipe()
        try require(vertical.add(dx: 1, dy: 1) == 0 && vertical.axis == .undecided, "A tiny movement leaves the axis open")
        try require(vertical.add(dx: 1, dy: 8) == 0 && vertical.axis == .vertical, "A vertical gesture locks to vertical")
        try require(vertical.add(dx: 50, dy: 1) == 0 && vertical.axis == .vertical, "A locked vertical gesture never turns horizontal")
        var horizontal = WorkspacePaging.Swipe()
        try require(horizontal.add(dx: 2, dy: 0) == 0, "Nothing moves before the lock")
        try require(horizontal.add(dx: 6, dy: 1) == 8 && horizontal.axis == .horizontal, "A horizontal lock carries the travel so far")
        try require(horizontal.add(dx: -3, dy: 20) == -3 && horizontal.travel == 5, "A locked horizontal gesture ignores vertical drift")

        try require(WorkspacePaging.displayed(120, width: width, canGoBack: true, canGoForward: false) == 120
                    && WorkspacePaging.displayed(-9000, width: width, canGoBack: false, canGoForward: true) == -width,
                    "Between workspaces the content follows the fingers up to one width")
        let resisted = WorkspacePaging.displayed(120, width: width, canGoBack: false, canGoForward: true)
        try require(resisted > 0 && resisted < 120 && WorkspacePaging.displayed(240, width: width, canGoBack: false, canGoForward: true) > resisted
                    && WorkspacePaging.displayed(9000, width: width, canGoBack: false, canGoForward: true) < width
                    && WorkspacePaging.displayed(-120, width: width, canGoBack: true, canGoForward: false) < 0,
                    "At an end the content rubber-bands and never leaves the sidebar")
        try require(WorkspacePaging.neighbour(of: 1, offset: 5, count: 3) == 0 && WorkspacePaging.neighbour(of: 1, offset: -5, count: 3) == 2
                    && WorkspacePaging.neighbour(of: 0, offset: 5, count: 3) == nil && WorkspacePaging.neighbour(of: 2, offset: -5, count: 3) == nil
                    && WorkspacePaging.neighbour(of: 1, offset: 0, count: 3) == nil, "Only an existing neighbour is revealed")

        let benchmark = ContinuousClock.now
        var sum: CGFloat = 0
        for step in 0..<200_000 {
            let offset = CGFloat(step % 600) - 300
            sum += WorkspacePaging.displayed(offset, width: width, canGoBack: true, canGoForward: step % 2 == 0)
            sum += CGFloat(WorkspacePaging.target(index: 1, count: 3, offset: offset, velocity: offset * 3, width: width))
        }
        let elapsed = benchmark.duration(to: .now)
        try require(sum.isFinite && elapsed < .milliseconds(500), "Paging maths stays far below a frame: \(elapsed)")
        print("PASS workspace paging (200k decisions in \(elapsed))")
    }

    @MainActor static func store(root: URL) async throws {
        let fm = FileManager.default
        let support = root.appendingPathComponent("workspace-support")
        let mainFolder = support.appendingPathComponent("main-app"), workFolder = support.appendingPathComponent("work-app")
        for folder in [mainFolder, workFolder] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let work = HekaWorkspace(name: "Work", environmentID: HekaEnvironment.mainID)
        let box = HekaEnvironment(containerNamed: "Box")
        let store = WorkspaceStore(fileURL: root.appendingPathComponent("workspaces.json"), applicationDirectory: support,
                                   routing: EnvironmentRouting(applicationDirectory: support))
        store.executionEnvironment = { $0 == work.id ? HekaEnvironment.mainID : $0 }

        let main = try store.addProject(mainFolder)
        try require(main.workspaceID == nil && main.environmentID == nil, "A project added on This Mac has no workspace")
        store.switchEnvironment(to: work.id)
        try require(store.activeExecutionID == HekaEnvironment.mainID && store.stampedEnvironmentID == nil && store.activeEnvironmentHome == nil,
                    "A local workspace executes on This Mac")
        try require(store.visibleProjects.isEmpty, "A new workspace starts empty")
        let project = try store.addProject(workFolder)
        try require(project.workspaceID == work.id && project.environmentID == nil && store.visibleProjects.map(\.id) == [project.id],
                    "A project added in a workspace belongs to it and stays on This Mac")
        let folderID = store.addFolder("Clients")
        try require(store.folders.first { $0.id == folderID }?.workspaceID == work.id && store.visibleFolders.map(\.id) == [folderID],
                    "A folder added in a workspace belongs to it")
        let stray = try? store.addProject(mainFolder)
        try require(stray == nil, "A project of another workspace is not adopted silently")
        do { _ = try store.addProject(mainFolder) } catch {
            try require(error.localizedDescription.contains("already in the workspace"), "The refusal names the workspace: \(error.localizedDescription)")
        }

        store.switchEnvironment(to: HekaEnvironment.mainID)
        try require(store.visibleProjects.map(\.id) == [main.id], "Switching back shows only This Mac")
        try require(store.movableWorkspaces(for: main.id, among: [.main, work, HekaWorkspace(defaultFor: box)]).map(\.id) == [work.id],
                    "A project can move to the other workspaces on This Mac, never to a container")
        try store.moveProject(main.id, toWorkspace: work)
        try require(store.visibleProjects.isEmpty && store.projects(inWorkspace: work.id).count == 2, "A moved project leaves the current workspace")
        try require(store.projects.first { $0.id == main.id }?.folderID == nil, "A moved project leaves its folder")
        try store.moveProject(main.id, toWorkspace: .main)
        try require(store.visibleProjects.map(\.id) == [main.id], "A project moves back to This Mac")
        store.dissolveWorkspace(work.id)
        try require(store.projects.filter { $0.workspaceID != nil }.isEmpty && store.folders.allSatisfy { $0.workspaceID == nil },
                    "Deleting a workspace moves its projects and folders back to This Mac")
        try require(store.visibleProjects.count == 2, "The dissolved workspace's projects show on This Mac")

        let clients = ProjectFolder(name: "Clients", symbol: .briefcase, tint: .green)
        let accounting = ProjectFolder(name: "Accounting", parentID: clients.id)
        let imported = ProjectFolder(name: "Imported", sourcePath: "/tmp/imported", parentID: clients.id)
        let other = ProjectFolder(name: "Other")
        let inClients = Project(url: root.appendingPathComponent("conv-a"), folderID: clients.id, terminals: [TerminalRecord(name: "A1")])
        let inAccounting = Project(url: root.appendingPathComponent("conv-b"), folderID: accounting.id)
        let inImported = Project(url: root.appendingPathComponent("conv-c"), folderID: imported.id)
        let elsewhere = Project(url: root.appendingPathComponent("conv-d"), folderID: other.id)
        let convertFile = root.appendingPathComponent("workspaces-convert.json")
        let selected = inClients.worktrees[0].terminals[0].id
        try WorkspaceDisk.save(Workspace(folders: [clients, accounting, imported, other], projects: [inClients, inAccounting, inImported, elsewhere], selection: selected), to: convertFile)
        let converting = WorkspaceStore(fileURL: convertFile, applicationDirectory: support, routing: EnvironmentRouting(applicationDirectory: support))
        let converted = HekaWorkspace(name: "Clients", symbol: clients.symbol, tint: clients.tint, environmentID: clients.environment)
        let originalFolders = converting.folders, originalProjects = converting.projects
        let conversion = converting.convertFolder(clients, into: converted)
        try require(conversion != nil && !converting.folders.contains { $0.id == clients.id }, "The converted folder disappears from the tree")
        try require(converting.folders.filter { $0.workspaceID == converted.id }.map(\.id) == [accounting.id, imported.id]
                    && converting.folders.allSatisfy { $0.parentID != clients.id } && converting.folders.first { $0.id == other.id }?.workspaceID == nil,
                    "Its subfolders become folders of the workspace, the children at its root")
        try require(converting.projects.first { $0.id == inClients.id }?.folderID == nil && converting.projects.first { $0.id == inAccounting.id }?.folderID == accounting.id
                    && converting.projects.filter { $0.workspaceID == converted.id }.count == 3 && converting.projects.first { $0.id == elsewhere.id }?.workspaceID == nil,
                    "Its projects follow, keeping their place, and nothing else moves")
        try require(converting.environmentViews[converted.id]?.selection == selected, "The selected terminal stays selected in the new workspace")
        converting.revertFolderConversion(conversion!)
        try require(converting.folders == originalFolders && converting.projects == originalProjects && converting.environmentViews[converted.id] == nil,
                    "Undoing restores the folder, its subfolders and every project exactly")

        let personal = HekaWorkspace(name: "Personal", environmentID: HekaEnvironment.mainID)
        let school = HekaWorkspace(name: "School", environmentID: HekaEnvironment.mainID)
        converting.executionEnvironment = { [personal.id, school.id].contains($0) ? HekaEnvironment.mainID : $0 }
        let schoolFolder = converting.addFolder("School", in: personal.id)
        let schoolConversion = converting.convertFolder(converting.folders.first { $0.id == schoolFolder }!, into: school)
        let addedLater = converting.addFolder("Added later", in: school.id)
        converting.revertFolderConversion(schoolConversion!)
        try require(converting.folders.filter { [schoolFolder, addedLater].contains($0.id) }.allSatisfy { $0.workspaceID == personal.id },
                    "Undoing sends what was added since the conversion to the workspace the folder came from")

        converting.selection = elsewhere.id
        converting.rename(inClients.id, to: "Renamed")
        converting.repairStaleSelections()
        try require(converting.selection == elsewhere.id, "A selected project stays selected when another project changes")
        try converting.moveProject(elsewhere.id, toWorkspace: personal)
        try require(converting.selection == selected, "A selected project that leaves the workspace gives way to the first terminal")

        let dropBox = HekaEnvironment(containerNamed: "Drop")
        let dropWork = HekaWorkspace(name: "Work", environmentID: HekaEnvironment.mainID)
        let boxDefault = HekaWorkspace(defaultFor: dropBox), night = HekaWorkspace(name: "Night", environmentID: dropBox.id)
        let onMac = Project(url: root.appendingPathComponent("drop-mac"))
        let inBox = Project(url: root.appendingPathComponent("drop-box"), environmentID: dropBox.id)
        let dropFile = root.appendingPathComponent("workspaces-drop.json")
        try WorkspaceDisk.save(Workspace(projects: [onMac, inBox]), to: dropFile)
        let dropping = WorkspaceStore(fileURL: dropFile, applicationDirectory: support, routing: EnvironmentRouting(applicationDirectory: support))
        try require(dropping.canMoveProject(onMac.id, to: dropWork) && !dropping.canMoveProject(onMac.id, to: .main)
                    && !dropping.canMoveProject(onMac.id, to: boxDefault) && !dropping.canMoveProject(onMac.id, to: night)
                    && dropping.canMoveProject(inBox.id, to: night) && !dropping.canMoveProject(inBox.id, to: dropWork)
                    && !dropping.canMoveProject(UUID(), to: dropWork) && !dropping.canMoveProject(nil, to: dropWork),
                    "Only the other workspaces of the project's own environment accept it")
        try require(!dropping.canMoveDraggedProject(to: dropWork), "Nothing is dragged yet")
        try require(dropping.beginDraggingProject(onMac.id) == onMac.id.uuidString && dropping.canMoveDraggedProject(to: dropWork)
                    && !dropping.canMoveDraggedProject(to: night), "A dragged project highlights only the workspaces that accept it")
        try require(!dropping.dropProject([.sidebarItem(onMac.id.uuidString)], onto: night) && dropping.draggedProject == nil
                    && dropping.projects.first { $0.id == onMac.id }?.workspaceID == nil, "A drop on another environment is refused and changes nothing")
        try require(!dropping.dropProject([.folder(URL(fileURLWithPath: "/tmp"))], onto: dropWork) && !dropping.dropProject([], onto: dropWork)
                    && !dropping.dropProject([.sidebarItem("nonsense")], onto: dropWork), "Only a project can be dropped on a workspace")
        try require(dropping.dropProject([.sidebarItem(onMac.id.uuidString)], onto: dropWork)
                    && dropping.projects.first { $0.id == onMac.id }?.workspaceID == dropWork.id, "A project dropped on a workspace of its environment moves there")
        try require(dropping.dropProject([.sidebarItem(inBox.id.uuidString)], onto: night) && dropping.projects.first { $0.id == inBox.id }?.workspaceID == night.id
                    && dropping.projects.first { $0.id == inBox.id }?.environmentID == dropBox.id, "A container project moves between workspaces of its environment")
        try require(dropping.dropProject([.sidebarItem(inBox.id.uuidString)], onto: boxDefault)
                    && dropping.projects.first { $0.id == inBox.id }?.workspaceID == nil, "Moving back to the main workspace clears the workspace id")

        var boxed = Project(url: root.appendingPathComponent("boxed"), environmentID: box.id)
        boxed.worktrees[0].terminals = [TerminalRecord(name: "T")]
        let lost = Project(url: root.appendingPathComponent("lost"), workspaceID: UUID())
        let seeded = root.appendingPathComponent("workspaces-seeded.json")
        try WorkspaceDisk.save(Workspace(projects: [boxed, lost]), to: seeded)
        let second = WorkspaceStore(fileURL: seeded, applicationDirectory: support, routing: EnvironmentRouting(applicationDirectory: support))
        do { try second.moveProject(boxed.id, toWorkspace: work); throw NSError(domain: "WorkspaceTests", code: 2) }
        catch let error as WorkspaceError { try require(error.message.contains("own environment"), "A container project can't leave its environment: \(error.message)") }
        try require(second.projects.first { $0.id == lost.id }?.workspaceID != nil, "A project of a missing workspace is kept until told what exists")
        second.releaseUnknownWorkspaces(known: [work.id])
        try require(second.projects.first { $0.id == lost.id }?.workspaceID == nil, "A project pointing at a missing workspace returns to This Mac")

        let mainProject = Project(url: root.appendingPathComponent("slide-main"), terminals: [TerminalRecord(name: "M1"), TerminalRecord(name: "M2")])
        let workProject = Project(url: root.appendingPathComponent("slide-work"), terminals: [TerminalRecord(name: "W1")], workspaceID: work.id)
        let slideFile = root.appendingPathComponent("workspaces-slide.json")
        try WorkspaceDisk.save(Workspace(projects: [mainProject, workProject], selection: mainProject.worktrees[0].terminals[0].id), to: slideFile)
        let slid = WorkspaceStore(fileURL: slideFile, applicationDirectory: support, routing: EnvironmentRouting(applicationDirectory: support))
        slid.executionEnvironment = { $0 == work.id ? HekaEnvironment.mainID : $0 }
        let winA = slid.makeWindow(for: WindowSeed()), winB = slid.makeWindow(for: WindowSeed()), empty = slid.makeWindow(for: WindowSeed())
        for window in [winA, winB, empty] { slid.register(window, for: WindowSeed()) }
        winA.selection.id = mainProject.worktrees[0].terminals[0].id
        winB.selection.id = mainProject.worktrees[0].terminals[1].id
        empty.selection.id = nil
        let layouts = slid.projects.flatMap(\.worktrees).map(\.layouts)
        slid.switchEnvironment(to: work.id)
        let target = workProject.worktrees[0].terminals[0].id
        try require(winA.selection.id == target && winB.selection.id == target && empty.selection.id == nil,
                    "A switch moves every window out of the old workspace to the new one's winA terminal and leaves an empty window empty")
        try require(winA.selectedContext?.workspaceID == work.id && winB.selectedContext?.workspaceID == work.id, "No window stays on a terminal of another workspace")
        winB.selection.id = mainProject.worktrees[0].terminals[1].id
        slid.switchEnvironment(to: work.id)
        try require(winB.selection.id == mainProject.worktrees[0].terminals[1].id, "Committing the same switch again, as each window's pager does, changes nothing")
        winB.selection.id = target
        try require(slid.projects.flatMap(\.worktrees).map(\.layouts) == layouts, "A switch never rebuilds a layout, so unsaved pane edits are never discarded")
        slid.switchEnvironment(to: HekaEnvironment.mainID)
        try require(winA.selectedContext?.workspaceID == HekaEnvironment.mainID && winB.selectedContext?.workspaceID == HekaEnvironment.mainID, "Switching back moves the windows back")

        var many: [Project] = []
        var ids: [UUID] = []
        for workspace in 0..<5 {
            let id = UUID()
            ids.append(id)
            for index in 0..<20 { many.append(Project(url: URL(fileURLWithPath: "/tmp/bench-\(workspace)-\(index)"), workspaceID: id)) }
        }
        let started = ContinuousClock.now
        var total = 0
        for round in 0..<200 { total += Workspace(projects: many).projects(in: ids[round % 5]).count }
        let elapsed = started.duration(to: .now)
        try require(total == 4000 && elapsed < .milliseconds(200), "Filtering 100 projects by workspace stays cheap: \(elapsed)")
        try floatingTabs()
        print("PASS workspaces in the store (200 filters of 100 projects in \(elapsed))")
    }

    @MainActor private static func floatingTabs() throws {
        let suite = "heka-floating-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no test defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = UUID()
        let local = HekaWorkspace(name: "Local", environmentID: HekaEnvironment.mainID)
        let boxed = HekaWorkspace(name: "Boxed", environmentID: container)
        let key = "floatingTerminal.state"
        for (name, path) in [(key, "/main"), ("\(key).\(local.id)", "/local"), ("\(key).\(container)", "/container"), ("\(key).\(boxed.id)", "/boxed")] {
            var saved = FloatingTerminal()
            saved.addTab(path: path)
            defaults.set(try JSONEncoder().encode(saved), forKey: name)
        }
        let panes = FloatingTerminalStore.savedPaneIDs(in: defaults)
        let floating = FloatingTerminalStore(sessions: TerminalSessions(), defaults: defaults)
        floating.activate(environmentID: container, home: "/home")
        for _ in 0..<2 { floating.adoptTabs(of: [.main, local, boxed]) }
        try require(floating.state.panes.map(\.path) == ["/container", "/boxed"], "The active environment takes the tabs of its workspaces once")
        floating.activate(environmentID: HekaEnvironment.mainID, home: "/home")
        try require(floating.state.panes.map(\.path) == ["/main", "/local"], "A hidden environment takes the tabs of its workspaces too")
        try require(panes.count == 4 && FloatingTerminalStore.savedPaneIDs(in: defaults) == panes
                        && defaults.data(forKey: "\(key).\(local.id)") == nil && defaults.data(forKey: "\(key).\(boxed.id)") == nil,
                    "No pane is lost and no workspace keeps its own tabs")
    }
}
