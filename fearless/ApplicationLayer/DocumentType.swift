import UniformTypeIdentifiers

enum DocumentType: String {
    case json = "public.json"

    var contentType: UTType {
        switch self {
        case .json: return .json
        }
    }
}
