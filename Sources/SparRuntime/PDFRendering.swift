import SparCore

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// What a ``PDFViewer`` shows, and how the runtime tells whether it is the same as before.
///
/// The bytes of a document are sent to the page once, so two contents are equal when they would
/// show the same document: the same bytes (the same storage, or else equal contents) or the same
/// file, which is told by its path, size and modification date, read without opening it.
/// Reading the file waits until the runtime knows it must send it.
struct PDFContent: Equatable {
    enum Source {
        /// A file, as it was when the view was rendered.
        case file(URL, size: String, modified: Double?)
        /// Bytes the app holds.
        case data(Data)
        /// A file that couldn't be examined.
        case unreadable(String)
    }

    var source: Source
    /// Told when the content can't be shown. Not part of what makes two contents equal.
    var onFailure: (@MainActor (PDFViewerError) -> Void)?

    /// The chunk size the bytes are sent in, the same as the files' (`docs/files.md`).
    static let chunkSize = 256 * 1024

    /// The content of a viewer that shows `source`.
    init(_ source: PDFViewer.Source, onFailure: (@MainActor (PDFViewerError) -> Void)?) {
        self.onFailure = onFailure
        switch source {
        case .data(let data):
            self.source = .data(data)
        case .file(let url):
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                self.source = .file(
                    url, size: String(describing: attributes[.size] ?? "unknown"),
                    modified: (attributes[.modificationDate] as? Date)?
                        .timeIntervalSinceReferenceDate)
            } catch {
                self.source = .unreadable(Self.reason(url))
            }
        }
    }

    /// The document's bytes, or why there are none: the file can't be read, or the bytes aren't a
    /// PDF.
    func load() -> Result<Data, PDFViewerError> {
        let data: Data
        switch source {
        case .unreadable(let reason):
            return .failure(.unreadable(reason))
        case .file(let url, _, _):
            do {
                data = try Data(contentsOf: url)
            } catch {
                return .failure(.unreadable(Self.reason(url)))
            }
        case .data(let bytes):
            data = bytes
        }
        guard data.starts(with: Self.signature) else { return .failure(.notAPDF) }
        return .success(data)
    }

    /// Why a file can't be read, in words that are the same each time it's asked: the system's own
    /// description of an error carries addresses that change, which would make every render of a
    /// missing file look like a new failure.
    private static func reason(_ url: URL) -> String {
        let exists = FileManager.default.fileExists(atPath: url.path)
        return "\(url.path): \(exists ? "the file can't be read" : "there is no such file")"
    }

    private static let signature = Array("%PDF-".utf8)

    static func == (lhs: PDFContent, rhs: PDFContent) -> Bool {
        switch (lhs.source, rhs.source) {
        case (.file(let a, let sizeA, let modifiedA), .file(let b, let sizeB, let modifiedB)):
            return a == b && sizeA == sizeB && modifiedA == modifiedB
        case (.data(let a), .data(let b)):
            return sameBytes(a, b)
        case (.unreadable(let a), .unreadable(let b)):
            return a == b
        default:
            return false
        }
    }

    /// Whether two documents are the same bytes: the same storage is, which is what a view that
    /// is rendered again with the data it already held has, and anything else is compared by
    /// content.
    private static func sameBytes(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        let sameStorage = a.withUnsafeBytes { first in
            b.withUnsafeBytes { second in
                first.baseAddress != nil && first.baseAddress == second.baseAddress
            }
        }
        return sameStorage || a == b
    }
}
