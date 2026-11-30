import SwiftUI
import UniformTypeIdentifiers
import WebsiteQR

struct WebsitePairingForm: View {
    var title = "Connect a website"
    let instructions: String
    let placeholder: String
    let selectQR: ([String]) throws -> String
    let connect: (String) async -> Void
    let reportError: (String) -> Void
    @State private var link = ""
    @State private var importing = false
    @State private var scanning = false
    @State private var scanner = WebsiteQRScanner()
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            Text(instructions).foregroundStyle(.secondary)
            HStack {
                Button {
                    scanning = true
                    scanner.chooseWindow { result in
                        scanning = false
                        guard let result else { return }
                        do { pair(try selectQR(result.get())) }
                        catch { reportError(error.localizedDescription) }
                    }
                } label: { Label("Scan a Window…", systemImage: "viewfinder") }.disabled(scanning)
                Button { importing = true } label: { Label("Open QR Image…", systemImage: "photo") }
            }
            HStack {
                SecureField(placeholder, text: $link).textFieldStyle(.roundedBorder).onSubmit { pair(link) }
                Button("Connect") { pair(link) }.disabled(link.isEmpty)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            work?.cancel()
            work = Task {
                do {
                    let file = try result.get()
                    let values = try await Task.detached { try WebsiteQRCode.payloads(file: file) }.value
                    guard !Task.isCancelled else { return }
                    await connect(try selectQR(values))
                } catch let error as CocoaError where error.code == .userCancelled { }
                catch { if !Task.isCancelled { reportError(error.localizedDescription) } }
            }
        }
        .onDisappear {
            work?.cancel()
            scanner.cancel()
            link = ""
        }
    }

    private func pair(_ uri: String) {
        guard !uri.isEmpty else { return }
        link = ""
        work?.cancel()
        work = Task { await connect(uri) }
    }
}
