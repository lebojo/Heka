import SwiftUI

struct MobileSavedHostsSection: View {
    @Environment(MobileWorkspaceStore.self) private var store

    @State private var error: String?

    @Binding var scannerVisible: Bool

    var body: some View {
        Section {
            ForEach(store.savedHosts) { host in
                Button { select(host) } label: { MobileHostRow(host: host, isSelected: store.selectedHostID == host.id) }
            }
            .onDelete(perform: forget)
            if MobileQRScanner.isSupported {
                Button("Scan QR Code", systemImage: "qrcode.viewfinder") { scannerVisible = true }
            } else {
                Label("This device can’t scan QR codes. Add the Mac manually below.", systemImage: "qrcode")
                    .foregroundStyle(Color.textSecondary)
            }
            if store.status == .connecting {
                HStack { ProgressView(); Text("Connecting to the Mac…") }
            } else if store.selectedHost != nil {
                Text(store.statusText).foregroundStyle(Color.textSecondary)
            }
            if let error { Text(error).foregroundStyle(Color.danger) }
            if store.wantsConnection {
                Button("Disconnect", role: .destructive) { store.disconnect() }
            }
        } header: { Text("Macs") } footer: {
            Text("On the Mac, turn on Settings → Mobile Control, then scan the QR code it shows. Tap a saved Mac to switch to it. Both devices must be on the same network, unless the Mac uses a relay to be reachable from anywhere. The session continues on the Mac when you leave the mobile app.")
        }
    }

    private func select(_ host: SavedHost) {
        do {
            try store.select(host)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func forget(_ offsets: IndexSet) {
        do {
            for host in offsets.map({ store.savedHosts[$0] }) { try store.forget(host) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
