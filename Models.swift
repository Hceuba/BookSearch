import Foundation

struct Chunk: Codable, Identifiable {
    let id: Int
    let page: Int      // 1-based
    let text: String
}

struct Book: Codable, Identifiable {
    let id: UUID
    var title: String
    var pageCount: Int
    var charCount: Int
    var chunkCount: Int
    var addedAt: Date
    var pdfFileName: String
}

struct BookData: Codable {
    var book: Book
    var chunks: [Chunk]
}

struct SearchHit: Identifiable {
    let id = UUID()
    let bookID: UUID
    let bookTitle: String
    let page: Int
    let text: String
    let score: Double
}
