import SwiftUI
import UniformTypeIdentifiers

struct RepositoryCloneSheet: View {
    @AppStorage("repositoryCloneParent") private var rememberedParent = ""

    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceStore.self) private var store
    @Environment(RepositoryCloner.self) private var cloner

    @State private var source = ""
    @State private var name = ""
    @State private var parent: URL?
    @State private var choosingParent = false

    @FocusState private var focused: Bool

    private var request: RepositoryCloneRequest? {
        guard let parent else { return nil }
        return RepositoryCloneRequest(source: source, parent: parent, name: name)
    }

    private var canSubmit: Bool {
        guard let request, !cloner.isCloning, store.canImport else { return false }
        return RepositoryCloneRequest.isValidSource(request.source) && RepositoryCloneRequest.isValidName(request.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label {
                Text("Clone Git Repository")
            } icon: {
                Image(systemName: "square.and.arrow.down.on.square").foregroundStyle(Color.accentColor)
            }
            .font(Font.sheetTitle)
            Text("Downloads a remote repository to your Mac and adds it as a project.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Repository URL").font(Font.label)
                    TextField("https://github.com/owner/repository.git", text: $source)
                        .textFieldStyle(.roundedBorder).focused($focused)
                        .autocorrectionDisabled()
                        .onSubmit { submit() }
                }
                RepositoryCloneLocation(isChoosing: $choosingParent, parent: parent)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Folder Name").font(Font.label)
                    TextField("repository", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .onSubmit { submit() }
                    if let request, !request.name.isEmpty {
                        Text(request.destination.path.abbreviatingHome)
                            .font(Font.caption).foregroundStyle(Color.textSecondary)
                            .lineLimit(1).truncationMode(.middle)
                            .help(request.destination.path)
                    }
                }
            }
            .disabled(cloner.isCloning)
            if cloner.isCloning {
                RepositoryCloneProgressView(progress: cloner.progress)
            }
            if let error = cloner.error {
                Text(error).font(Font.callout).foregroundStyle(Color.danger).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(cloner.isCloning ? "Stop" : "Cancel") {
                    if cloner.isCloning { cloner.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                Button("Clone") { submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSubmit)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.Sheet.width)
        .interactiveDismissDisabled(cloner.isCloning)
        .fileImporter(isPresented: $choosingParent, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { parent = url }
        }
        .fileDialogDefaultDirectory(parent)
        .fileDialogConfirmationLabel(Text("Choose"))
        .onChange(of: source) { previous, current in
            let previousSuggestion = RepositoryCloneRequest.suggestedName(for: previous)
            if name.trimmingCharacters(in: .whitespacesAndNewlines) == previousSuggestion || name.isEmpty {
                name = RepositoryCloneRequest.suggestedName(for: current)
            }
        }
        .onChange(of: cloner.clonedRepository) { _, cloned in
            guard cloned != nil, let parent else { return }
            if !GitInvoker.isInEnvironment(parent.path) { rememberedParent = parent.path }
            dismiss()
        }
        .onAppear {
            cloner.reset()
            parent = RepositoryCloneRequest.defaultParent(remembered: rememberedParent, environmentHome: store.activeEnvironmentHome)
            focused = true
        }
        .onDisappear { cloner.cancel() }
    }

    private func submit() {
        guard canSubmit, let request else { return }
        cloner.start(request, store: store)
    }
}
