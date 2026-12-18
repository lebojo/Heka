import SwiftUI

enum Dimension {
    enum Chat {
        static let readableWidth: CGFloat = 760
        static let sendSize: CGFloat = 22
        static let attachmentSize: CGFloat = 56
        static let quoteCardWidth: CGFloat = 200
        static let quotePopoverWidth: CGFloat = 360
        static let commandPopupMaxHeight: CGFloat = 260
        static let approvalDiffMaxHeight: CGFloat = 240
        static let selectionLayoutNudge: CGFloat = 0.001
        static let reasoningVisibleLines: CGFloat = 5
        static let reasoningMaxHeight: CGFloat = bodyLineHeight * reasoningVisibleLines
        #if os(macOS)
        static let bodyFontSize: CGFloat = 13
        static let bodyLineHeight: CGFloat = 17
        #else
        static let bodyFontSize: CGFloat = 17
        static let bodyLineHeight: CGFloat = 22
        #endif
    }

    enum Dictation {
        static let width: CGFloat = 520
        static let progressWidth: CGFloat = 120
    }

    enum PanelInput {
        static let minWidth: CGFloat = 380
        static let editorMinHeight: CGFloat = 160
    }

    enum Window {
        static let defaultWidth: CGFloat = 1180
        static let defaultHeight: CGFloat = 760
        static let minWidth: CGFloat = 760
        static let minHeight: CGFloat = 480
    }

    enum MarkdownDocument {
        static let defaultWidth: CGFloat = 820
        static let defaultHeight: CGFloat = 700
        static let minWidth: CGFloat = 420
        static let minHeight: CGFloat = 320
    }

    enum Sidebar {
        static let minWidth: CGFloat = 320
        static let idealWidth: CGFloat = 330
        static let maxWidth: CGFloat = 420
    }

    enum Inspector {
        static let minWidth: CGFloat = 260
        static let idealWidth: CGFloat = 310
        static let maxWidth: CGFloat = 440
        static let statusColumnWidth: CGFloat = 22
    }

    enum Detail {
        static let headerHeight: CGFloat = 40
        static let footerHeight: CGFloat = 29
        static let paneTitleHeight: CGFloat = 24
        static let paneMinLength: CGFloat = 160
        static let terminalInsets = EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 8)
    }

    enum Badge {
        static let sidebarMaxWidth: CGFloat = 100
        static let detailMaxWidth: CGFloat = 180
        static let statusDotSize: CGFloat = 6
    }

    enum Sheet {
        static let width: CGFloat = 440
        static let projectListMaxHeight: CGFloat = 180
    }

    enum ReviewFixSheet {
        static let width: CGFloat = 560
        static let promptHeight: CGFloat = 260
    }

    enum TaskSheet {
        static let width: CGFloat = 560
        static let promptHeight: CGFloat = 200
        static let popoverWidth: CGFloat = 420
        static let popoverHeight: CGFloat = 320
    }

    enum CoordinationSheet {
        static let width: CGFloat = 560
        static let height: CGFloat = 520
    }

    enum ImportSheet {
        static let width: CGFloat = 480
        static let listHeight: CGFloat = 300
    }

    enum PreviewSheet {
        static let minWidth: CGFloat = 560
        static let idealWidth: CGFloat = 780
        static let minHeight: CGFloat = 360
        static let idealHeight: CGFloat = 540
        static let markdownWidth: CGFloat = 900
        static let markdownHeight: CGFloat = 640
    }

    enum Onboarding {
        static let width: CGFloat = 560
        static let height: CGFloat = 600
        static let appIconSize: CGFloat = 96
        static let iconWidth: CGFloat = 32
    }

    enum Settings {
        static let width: CGFloat = 760
        static let sidebarWidth: CGFloat = 180
        static let accountMessageWidth: CGFloat = 280
        static let minHeight: CGFloat = 460
        static let idealHeight: CGFloat = 640
        static let themeCardMinWidth: CGFloat = 112
        static let shortcutWidth: CGFloat = 72
        static let themeSampleHeight: CGFloat = 52
        static let swatchSize: CGFloat = 8
        static let pairingCodeSize: CGFloat = 180
        static let promptEditorHeight: CGFloat = 120
    }

    enum DiffSheet {
        static let idealWidth: CGFloat = 1000
        static let idealHeight: CGFloat = 640
        static let markerWidth: CGFloat = 14
        static let reviewMaxHeight: CGFloat = 180
    }

    enum JumpPalette {
        static let width: CGFloat = 560
        static let resultsMaxHeight: CGFloat = 360
        static let topInset: CGFloat = 72
    }

    enum FloatingTerminal {
        static let idealWidth: CGFloat = 900
        static let idealHeight: CGFloat = 560
        static let tabBarHeight: CGFloat = 32
        static let tabMaxWidth: CGFloat = 180
    }

    enum Usage {
        static let percentMinWidth: CGFloat = 30
        static let sheetContentMaxHeight: CGFloat = 560
    }
}
