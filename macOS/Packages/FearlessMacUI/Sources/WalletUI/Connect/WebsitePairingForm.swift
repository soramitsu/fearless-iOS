import AppKit
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers
import WebsiteQR

struct WebsitePairingForm: View {
    let app: AppModel
    var pasteboard: NSPasteboard = .general
    @FocusState private var editingLink: Bool
    @State private var link = ""
    @State private var importing = false
    @State private var scanning = false
    @State private var targeted = false
    @State private var scanner = WebsiteQRScanner()
    @State private var work: Task<Void, Never>?
    @State private var error: String?

    private var busy: Bool {
        scanning || work != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 12) {
                linkField
                HStack(spacing: 16) {
                    ForEach(app.websiteServices) { service in
                        Label(service.rawValue, systemImage: service.symbol)
                    }
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                if let error {
                    InlineMessage(error, kind: .error, boxed: true)
                }
            }.padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .card(padding: 0)
        .disabled(busy)
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12).fill(BrandColor.card.opacity(0.96))
                    .overlay { Label("Drop QR image", systemImage: "photo").font(.title2.bold()) }
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(BrandColor.accent, lineWidth: 2) }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, let file = urls.first, file.isFileURL else { return false }
            guard urls.count == 1 else {
                error = "Drop one QR image at a time."
                return false
            }
            readImage(file)
            return true
        } isTargeted: { targeted = $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            do {
                try readImage(result.get())
            } catch let failure as CocoaError where failure.code == .userCancelled {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onDisappear {
            work?.cancel()
            scanner.cancel()
            link = ""
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Connect a website")
                .font(.brandDisplay(27))
                .accessibilityAddTraits(.isHeader)
            Text("Choose Connect Wallet on the website, then scan its QR code or drop the image here.")
                .foregroundStyle(BrandPalette.textSoft)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320, alignment: .leading)
                .padding(.trailing, 86)
            HStack(spacing: 10) {
                Button(action: scan) {
                    Label(scanning ? "Scanning…" : "Scan Screen…", systemImage: "viewfinder")
                }
                .brandProminentButton()
                .help("Choose a window or display with a QR code")
                Button { importing = true } label: {
                    Label("Open QR Image…", systemImage: "photo")
                }
                .help("Read a saved QR image on this Mac")
            }
            .controlSize(.large)
            .environment(\.colorScheme, .dark)
            .padding(.top, 8)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PairingArtwork(showsSakura: app.iroha != nil) }
    }

    private var linkField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(.secondary).accessibilityHidden(true)
                SecureField("Paste a pairing link", text: $link)
                    .textFieldStyle(.plain)
                    .focused($editingLink)
                    .onSubmit { submit(link) }
                    .accessibilityLabel("Pairing link")
                if !link.isEmpty {
                    Button("Clear link", systemImage: "xmark.circle.fill") { link = "" }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 11).frame(height: 34)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if editingLink {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            if work != nil {
                ProgressView().controlSize(.small).accessibilityLabel("Reading connection")
            } else if link.isEmpty {
                Button("Paste Link", systemImage: "doc.on.clipboard") {
                    submit(pasteboard.string(forType: .string) ?? "")
                }
                .help("Read the copied link and request connection details")
            } else {
                Button("Continue", systemImage: "arrow.right") { submit(link) }
                    .brandProminentButton()
            }
        }
        .controlSize(.large)
    }

    private func scan() {
        scanning = true
        error = nil
        scanner.chooseSource { result in
            scanning = false
            guard let result else { return }
            start { try WebsitePairing.selectQR(result.get()) }
        }
    }

    private func readImage(_ file: URL) {
        start {
            let values = try await Task.detached { try WebsiteQRCode.payloads(file: file) }.value
            return try WebsitePairing.selectQR(values)
        }
    }

    private func submit(_ input: String) {
        start { try WebsitePairing.parse(input) }
    }

    private func start(_ read: @escaping @MainActor () async throws -> WebsitePairing) {
        guard !busy else { return }
        error = nil
        link = ""
        editingLink = false
        work = Task {
            defer { work = nil }
            do {
                let pairing = try await read()
                guard !Task.isCancelled else { return }
                try await pairing.open(in: app)
            } catch let failure as CocoaError where failure.code == .fileReadCorruptFile {
                error = "That file couldn’t be read. Choose a QR image or paste the pairing link."
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                }
            }
        }
    }
}

/// The wallet crest in a viewfinder, using the same sunrise and lattice as the portfolio.
private struct PairingArtwork: View {
    let showsSakura: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = min(138, proxy.size.width * 0.22)
            ZStack(alignment: .trailing) {
                BrandPalette.ink
                RadialGradient(
                    colors: [BrandPalette.pinkPressed, BrandPalette.plum, BrandPalette.ink],
                    center: UnitPoint(x: 0.88, y: 0.28),
                    startRadius: 0,
                    endRadius: 310
                )
                AsanohaPattern(cell: 32).opacity(0.085)
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing))
                if showsSakura {
                    SakuraPetals(.artwork)
                        .frame(width: size * 1.55)
                        .mask(LinearGradient(
                            colors: [.clear, .white, .white],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                }
                ZStack {
                    Circle().stroke(BrandPalette.gold.opacity(0.25), lineWidth: 0.6).scaleEffect(1.45)
                    Circle().stroke(.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [1, 5]))
                    Image(systemName: "viewfinder").font(.system(size: size * 0.7, weight: .ultraLight))
                        .foregroundStyle(BrandPalette.sealCore)
                    CrestMark(size: size * 0.46).foregroundStyle(.white)
                        .shadow(color: BrandPalette.ember, radius: 14)
                }
                .frame(width: size, height: size)
                .padding(.trailing, 14)
                .offset(y: proxy.size.width < 480 ? -19 : 0)
            }
        }
        .clipped().accessibilityHidden(true)
    }
}
