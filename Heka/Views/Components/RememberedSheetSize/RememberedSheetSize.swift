import SwiftUI

struct RememberedSheetSize: ViewModifier {
    @Environment(\.sheetSpace) private var space
    @Environment(\.isPaneEmbedded) private var isPaneEmbedded

    @State private var restored = RestoredSheetSize()

    let kind: PreviewSheetKind

    func body(content: Content) -> some View {
        let idealSize = restored.size(of: kind, fitting: space)
        return content
            .frame(minWidth: isPaneEmbedded ? 0 : PreviewSheetKind.minimumSize.width, idealWidth: isPaneEmbedded ? nil : idealSize.width, maxWidth: .infinity,
                   minHeight: isPaneEmbedded ? 0 : PreviewSheetKind.minimumSize.height, idealHeight: isPaneEmbedded ? nil : idealSize.height, maxHeight: .infinity)
            .background {
                if !isPaneEmbedded { SheetResizeObserver(kind: kind) }
            }
    }
}
