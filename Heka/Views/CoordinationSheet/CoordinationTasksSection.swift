import SwiftUI

struct CoordinationTasksSection: View {
    let tasks: [CoordinationTask]

    var body: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text("Tasks").font(Font.sectionTitle)
                ForEach(tasks) { task in
                    CoordinationTaskRow(task: task, dependencies: tasks.filter { task.dependsOn.contains($0.id) }.map(\.title))
                }
            }
        }
    }
}
