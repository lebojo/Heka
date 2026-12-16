import SwiftUI

@MainActor enum PlatformClipboard {
    static func copy(_ text: String) { UIPasteboard.general.string = text }
}

@MainActor enum PlatformSettings {
    static var notificationsURL: URL? { URL(string: UIApplication.openNotificationSettingsURLString) }
}

extension Color {
    static let systemTertiaryLabel = Color(uiColor: .tertiaryLabel)
    static let systemSurface = Color(uiColor: .systemBackground)
    static let systemControl = Color(uiColor: .secondarySystemBackground)
    static let systemFill = Color(uiColor: .quaternaryLabel)
}

extension View {
    func compactMenuStyle() -> some View { menuStyle(.button).buttonStyle(.borderless).fixedSize() }

    func commandInputTraits() -> some View { textInputAutocapitalization(.never) }

    func submitsChatMessage(perform submit: @escaping () -> Void) -> some View { self }

    func pastesImages(isEnabled: Bool, isFocused: Bool, add: @escaping ([URL]) -> Void, addFiles: @escaping ([URL]) -> Void) -> some View { self }

    func paneDragSource(_ target: PaneTarget?) -> some View { self }

    func acceptsDictation(terminal: UUID, text: Binding<String>, selection: Binding<TextSelection?>,
                          isFocused: FocusState<Bool>.Binding) -> some View { self }

    func previewSheetFrame(_ kind: PreviewSheetKind) -> some View {
        frame(idealWidth: kind.defaultSize.width, idealHeight: kind.defaultSize.height)
    }
}
