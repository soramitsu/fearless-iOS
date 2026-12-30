import DesignSystem
import SwiftUI

/// The issuer-controlled name and symbol can be shared; the entire ID identifies the token.
struct SoraAssetIDText: View {
    let id: String

    var body: some View {
        Text(verbatim: id)
            .font(.caption2.monospaced())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(id)
            .contextMenu {
                Button("Copy asset ID") { Clipboard.shared.copy(id) }
            }
    }
}
