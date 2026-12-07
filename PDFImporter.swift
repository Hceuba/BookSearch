import Foundation
import PDFKit

enum ImportError: LocalizedError {
    case cannotOpen
    case locked
    case noText

    var errorDescription: String? {
        switch self {
        case .cannotOpen: return "تعذر فتح الملف"
        case .locked: return "الملف محمي بكلمة مرور"
        case .noText: return "لا يحتوي نصاً قابلاً للقراءة (قد يكون صوراً ممسوحة ضوئياً)"
        }
    }
}

enum PDFImporter {

    /// ينسخ الملف إلى مجلد التطبيق، يستخرج نص كل صفحة، يقطّعه إلى مقاطع، ويحفظ النتيجة.
    static func importPDF(from url: URL,
                          pdfDir: URL,
                          booksDir: URL,
                          progress: (String) -> Void) throws -> BookData {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let fileName = "\(id.uuidString).pdf"
        let dest = pdfDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: url, to: dest)

        func cleanup() { try? FileManager.default.removeItem(at: dest) }

        guard let doc = PDFDocument(url: dest) else {
            cleanup()
            throw ImportError.cannotOpen
        }
        if doc.isLocked {
            cleanup()
            throw ImportError.locked
        }

        var chunks: [Chunk] = []
        var chars = 0
        let total = doc.pageCount

        for i in 0..<total {
            autoreleasepool {
                if let raw = doc.page(at: i)?.string {
                    let text = raw.precomposedStringWithCompatibilityMapping
                    chars += text.count
                    chunks.append(contentsOf: makeChunks(text, page: i + 1, startID: chunks.count))
                }
            }
            if i % 10 == 0 { progress("قراءة الصفحة \(i + 1) من \(total)") }
        }

        if chars < 20 || chunks.isEmpty {
            cleanup()
            throw ImportError.noText
        }

        progress("حفظ الكتاب…")
        let book = Book(id: id,
                        title: url.deletingPathExtension().lastPathComponent,
                        pageCount: total,
                        charCount: chars,
                        chunkCount: chunks.count,
                        addedAt: Date(),
                        pdfFileName: fileName)
        let bd = BookData(book: book, chunks: chunks)
        let json = try JSONEncoder().encode(bd)
        try json.write(to: booksDir.appendingPathComponent("\(id.uuidString).json"), options: .atomic)
        return bd
    }

    /// يقسّم نص الصفحة إلى مقاطع من نحو 110 كلمات مع تداخل 25 كلمة.
    static func makeChunks(_ text: String, page: Int, startID: Int,
                           size: Int = 110, overlap: Int = 25) -> [Chunk] {
        let words = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var result: [Chunk] = []
        let step = max(1, size - overlap)
        var start = 0
        while start < words.count {
            let end = min(words.count, start + size)
            let piece = words[start..<end].joined(separator: " ")
            result.append(Chunk(id: startID + result.count, page: page, text: piece))
            if end == words.count { break }
            start += step
        }
        return result
    }
}
