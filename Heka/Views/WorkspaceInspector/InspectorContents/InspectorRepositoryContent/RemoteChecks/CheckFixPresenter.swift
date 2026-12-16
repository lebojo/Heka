#if os(macOS)
import SwiftUI

struct CheckFixPresenter: ViewModifier {
    let model: InspectorStore
    let source: any InspectorSource

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { model.review?.checkFix != nil }, set: { if !$0 { model.review?.closeCheckFix() } })) {
            if let review = model.review, let draft = Binding(Bindable(review).checkFix) {
                ReviewFixSheet(draft: draft, source: source, stopPreparing: review.stopFetchingLogs,
                               onSent: review.closeCheckFix, onClose: review.closeCheckFix)
            }
        }
    }
}
#endif
