import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Represents a PDF or text/code document attached by the user in Matry's popover.
struct AttachedDocument: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let url: URL
    let kind: Kind
    let pageCount: Int?
    let text: String
    let usedOCR: Bool
    let truncated: Bool

    enum Kind: String, Equatable {
        case pdf
        case text
    }

    var detailLabel: String {
        switch kind {
        case .pdf:
            let pages = pageCount ?? 1
            let pLabel = pages == 1 ? "1 page" : "\(pages) pages"
            return usedOCR ? "\(pLabel) · OCR" : pLabel
        case .text:
            let chars = text.count
            if chars >= 1000 {
                return String(format: "%.1f KB text", Double(chars) / 1000.0)
            }
            return "\(chars) chars"
        }
    }

    var promptBlock: String {
        let header = usedOCR ? "\(name) (OCR extracted)" : name
        let note = truncated ? "\n[Note: document truncated to fit model context]" : ""
        return """
        Attached file: \(header)
        ---
        \(text)\(note)
        ---
        """
    }
}

enum AttachmentReader {
    static let maxChars = 14_000
    static let maxOCRPages = 6

    static let allowedContentTypes: [UTType] = [
        .pdf, .plainText, .utf8PlainText, .text, .sourceCode, .json, .xml, .commaSeparatedText,
    ]

    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "yaml", "yml", "xml",
        "html", "htm", "css", "scss", "js", "mjs", "jsx", "ts", "tsx",
        "py", "go", "rs", "rb", "php", "java", "kt", "swift", "sql", "log", "env",
    ]

    enum ReadError: LocalizedError {
        case unsupportedType(String)
        case unreadable(String)
        case emptyDocument(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedType(let ext):
                return "Unsupported file type (.\(ext)). Attach a PDF, text, markdown, CSV, JSON, or code file."
            case .unreadable(let name):
                return "Couldn't read \(name)."
            case .emptyDocument(let name):
                return "No readable text found in \(name)."
            }
        }
    }

    static func read(url: URL) throws -> AttachedDocument {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            return try readPDF(url: url, name: name)
        }
        if textExtensions.contains(ext) {
            return try readTextFile(url: url, name: name)
        }
        throw ReadError.unsupportedType(ext.isEmpty ? "unknown" : ext)
    }

    private static func readPDF(url: URL, name: String) throws -> AttachedDocument {
        guard let doc = PDFDocument(url: url) else {
            throw ReadError.unreadable(name)
        }
        let pageCount = doc.pageCount
        var parts: [String] = []
        for idx in 0..<pageCount {
            if let page = doc.page(at: idx),
               let raw = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                parts.append("[Page \(idx + 1)]\n\(raw)")
            }
        }

        var combined = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var usedOCR = false

        // Scanned / image-only PDF fallback via built-in macOS Vision OCR
        if combined.count < 40 && pageCount > 0 {
            var ocrParts: [String] = []
            let limit = min(pageCount, maxOCRPages)
            for idx in 0..<limit {
                guard let page = doc.page(at: idx) else { continue }
                let img = page.thumbnail(of: NSSize(width: 1400, height: 1800), for: .mediaBox)
                if let text = recognizeText(in: img), !text.isEmpty {
                    ocrParts.append("[Page \(idx + 1)]\n\(text)")
                }
            }
            if !ocrParts.isEmpty {
                combined = ocrParts.joined(separator: "\n\n")
                usedOCR = true
            }
        }

        guard !combined.isEmpty else {
            throw ReadError.emptyDocument(name)
        }

        let truncated = combined.count > maxChars
        let finalText = truncated ? String(combined.prefix(maxChars)) : combined
        return AttachedDocument(
            name: name,
            url: url,
            kind: .pdf,
            pageCount: pageCount,
            text: finalText,
            usedOCR: usedOCR,
            truncated: truncated
        )
    }

    private static func readTextFile(url: URL, name: String) throws -> AttachedDocument {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ReadError.unreadable(name)
        }
        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw ReadError.emptyDocument(name)
        }
        let truncated = cleaned.count > maxChars
        let finalText = truncated ? String(cleaned.prefix(maxChars)) : cleaned
        return AttachedDocument(
            name: name,
            url: url,
            kind: .text,
            pageCount: nil,
            text: finalText,
            usedOCR: false,
            truncated: truncated
        )
    }

    private static func recognizeText(in image: NSImage) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}
