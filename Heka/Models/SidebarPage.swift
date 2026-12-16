import SwiftUI

enum SidebarPage: String, CaseIterable, Identifiable, Sendable {
    case projects
    case workInProgress
    #if os(macOS)
    case tasks
    #endif

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .projects: "Projects"
        case .workInProgress: "Work in Progress"
        #if os(macOS)
        case .tasks: "Tasks"
        #endif
        }
    }

    var systemImage: String {
        switch self {
        case .projects: "folder"
        case .workInProgress: "bolt.horizontal"
        #if os(macOS)
        case .tasks: "checklist"
        #endif
        }
    }

    var searchPrompt: LocalizedStringKey {
        switch self {
        case .projects: "Filter projects and terminals"
        case .workInProgress: "Filter terminals"
        #if os(macOS)
        case .tasks: "Filter tasks"
        #endif
        }
    }
}
