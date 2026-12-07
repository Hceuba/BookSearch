import Foundation
import Combine

final class BookStore: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var isLoaded = false
    @Published private(set) var isBusy = false
    @Published private(set) var status = ""
    @Published var errorMessage: String?

    private var data: [BookData] = []
    private var index = SearchIndex(books: [])
    private let workQueue = DispatchQueue(label: "booksearch.work", qos: .userInitiated)
    private let searchQueue = DispatchQueue(label: "booksearch.search", qos: .userInitiated)
    private let booksDir = BookStore.makeDir("Books")
    private let pdfDir = BookStore.makeDir("PDFs")

    init() {
        load()
    }

    private static func makeDir(_ name: String) -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BookSearch", isDirectory: true)
        let dir = base.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - تحميل المكتبة المحفوظة

    private func load() {
        let dir = booksDir
        workQueue.async {
            var loaded: [BookData] = []
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "json" {
                if let d = try? Data(contentsOf: f),
                   let bd = try? JSONDecoder().decode(BookData.self, from: d) {
                    loaded.append(bd)
                }
            }
            loaded.sort { $0.book.addedAt < $1.book.addedAt }
            let result = loaded
            let idx = SearchIndex(books: result)
            DispatchQueue.main.async {
                self.data = result
                self.books = result.map { $0.book }
                self.index = idx
                self.isLoaded = true
            }
        }
    }

    // MARK: - استيراد الكتب

    func importPDFs(_ urls: [URL]) {
        guard !urls.isEmpty, !isBusy else { return }
        isBusy = true
        status = "بدء الاستيراد…"
        let pdfDir = self.pdfDir
        let booksDir = self.booksDir

        workQueue.async {
            var added: [BookData] = []
            var errors: [String] = []
            for (n, url) in urls.enumerated() {
                let name = url.deletingPathExtension().lastPathComponent
                do {
                    let bd = try PDFImporter.importPDF(from: url, pdfDir: pdfDir, booksDir: booksDir) { msg in
                        DispatchQueue.main.async {
                            self.status = "(\(n + 1)/\(urls.count)) \(name): \(msg)"
                        }
                    }
                    added.append(bd)
                } catch {
                    errors.append("\(name): \(error.localizedDescription)")
                }
            }
            let addedFinal = added
            let errorsFinal = errors
            DispatchQueue.main.async {
                self.data.append(contentsOf: addedFinal)
                self.books = self.data.map { $0.book }
                self.status = "بناء فهرس البحث…"
                self.rebuildIndex {
                    if !errorsFinal.isEmpty {
                        self.errorMessage = errorsFinal.joined(separator: "\n")
                    }
                }
            }
        }
    }

    // MARK: - حذف

    func delete(at offsets: IndexSet) {
        let removed = offsets.map { books[$0] }
        let ids = Set(removed.map { $0.id })
        data.removeAll { ids.contains($0.book.id) }
        books = data.map { $0.book }
        for b in removed {
            try? FileManager.default.removeItem(at: booksDir.appendingPathComponent("\(b.id.uuidString).json"))
            try? FileManager.default.removeItem(at: pdfDir.appendingPathComponent(b.pdfFileName))
        }
        isBusy = true
        status = "تحديث الفهرس…"
        rebuildIndex(nil)
    }

    /// يجب استدعاؤها من الخيط الرئيسي.
    private func rebuildIndex(_ done: (() -> Void)?) {
        let snapshot = data
        workQueue.async {
            let idx = SearchIndex(books: snapshot)
            DispatchQueue.main.async {
                self.index = idx
                self.isBusy = false
                self.status = ""
                done?()
            }
        }
    }

    // MARK: - بحث

    func search(_ query: String, completion: @escaping ([SearchHit]) -> Void) {
        let idx = index
        searchQueue.async {
            let result = idx.search(query, limit: 12)
            DispatchQueue.main.async { completion(result) }
        }
    }

    func pdfURL(for bookID: UUID) -> URL? {
        guard let b = books.first(where: { $0.id == bookID }) else { return nil }
        return pdfDir.appendingPathComponent(b.pdfFileName)
    }
}
