// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// Why a ``PDFViewer`` has nothing to show.
public enum PDFViewerError: Error, Equatable, Sendable {
    /// The file couldn't be read: it is missing, or the app may not read it. The text says why.
    case unreadable(String)
    /// The bytes don't start with `%PDF-`, so they aren't a PDF.
    case notAPDF
}

/// Shows a PDF with the platform's own viewer, which scrolls its pages itself and gives the user
/// zoom, text selection and find.
///
/// ```swift
/// PDFViewer(url: invoiceFile, page: 3) { error in
///     message = "Can't show the invoice: \(error)"
/// }
/// ```
///
/// The view is flexible on both axes and fills the space it is offered.
///
/// Swift reads the file, so the page never touches the file system: with `url:` the file is the
/// one on the machine Swift runs on, which in server mode is the server. A missing or unreadable
/// file, or bytes that don't start with `%PDF-`, call `onFailure` and send nothing, and the view
/// stays empty. `onFailure` is called once for each file or bytes that fail, not on every
/// render.
///
/// The bytes are sent to the page in chunks, once. They aren't sent again when the view is
/// rendered again with the same bytes, which are compared by identity first and then by
/// content, or with the same file, which is compared by its path, size and modification date,
/// so a file that changes on disk is sent again at the next render. Changing only `page` moves
/// the viewer without sending anything.
///
/// - Note: The whole document stays in the page's memory while it is shown, which is fine for
///   tens of megabytes. In server mode it travels in one frame, which counts against the
///   server's replay window like an image's bytes do.
/// - Note: The page shows the document in a frame from a `blob:` URL, which the server's and the
///   desktop hosts' content security policies allow. It can reach only the bytes Swift sent.
public struct PDFViewer: View {
    /// What the viewer shows.
    package enum Source {
        case file(URL)
        case data(Data)
    }

    package let source: Source
    /// The page to open at, counted from 1, or `nil` for the document's first.
    package let page: Int?
    package let onFailure: (@MainActor (PDFViewerError) -> Void)?

    /// Creates a viewer for a PDF file on the machine Swift runs on.
    ///
    /// - Parameters:
    ///   - url: A file URL.
    ///   - page: The page to open at, counted from 1; `nil` for the first. A number below 1 is
    ///     reported and ignored.
    ///   - onFailure: Called when the file can't be read or isn't a PDF.
    public init(
        url: URL, page: Int? = nil, onFailure: (@MainActor (PDFViewerError) -> Void)? = nil
    ) {
        self.source = .file(url)
        self.page = page
        self.onFailure = onFailure
    }

    /// Creates a viewer for the bytes of a PDF.
    ///
    /// - Parameters:
    ///   - data: The document's bytes.
    ///   - page: The page to open at, counted from 1; `nil` for the first. A number below 1 is
    ///     reported and ignored.
    ///   - onFailure: Called when the bytes aren't a PDF.
    public init(
        data: Data, page: Int? = nil, onFailure: (@MainActor (PDFViewerError) -> Void)? = nil
    ) {
        self.source = .data(data)
        self.page = page
        self.onFailure = onFailure
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}
