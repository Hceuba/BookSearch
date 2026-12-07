import Foundation

/// فهرس بحث BM25 في الذاكرة، يُبنى مرة واحدة ولا يتغير بعدها.
struct SearchIndex {
    private struct Posting {
        let doc: Int
        let tf: Int
    }

    private struct DocRef {
        let book: Int
        let chunk: Int
        let length: Int
    }

    private let books: [BookData]
    private var docs: [DocRef] = []
    private var postings: [String: [Posting]] = [:]
    private var avgLength: Double = 1

    init(books: [BookData]) {
        self.books = books
        var total = 0
        for (bi, b) in books.enumerated() {
            for (ci, c) in b.chunks.enumerated() {
                let toks = TextProcessing.tokens(c.text)
                var tf: [String: Int] = [:]
                for t in toks { tf[t, default: 0] += 1 }
                let di = docs.count
                docs.append(DocRef(book: bi, chunk: ci, length: toks.count))
                total += toks.count
                for (t, n) in tf {
                    postings[t, default: []].append(Posting(doc: di, tf: n))
                }
            }
        }
        avgLength = docs.isEmpty ? 1 : max(1, Double(total) / Double(docs.count))
    }

    func search(_ query: String, limit: Int = 10) -> [SearchHit] {
        let qTokens = TextProcessing.tokens(query)
        guard !qTokens.isEmpty, !docs.isEmpty else { return [] }

        let n = Double(docs.count)
        let k1 = 1.5
        let b = 0.75
        var scores: [Int: Double] = [:]

        for term in Set(qTokens) {
            guard let plist = postings[term] else { continue }
            let df = Double(plist.count)
            let idf = log(1 + (n - df + 0.5) / (df + 0.5))
            for p in plist {
                let tf = Double(p.tf)
                let len = Double(docs[p.doc].length)
                let s = idf * (tf * (k1 + 1)) / (tf + k1 * (1 - b + b * len / avgLength))
                scores[p.doc, default: 0] += s
            }
        }

        let ranked = scores.sorted { a, c in
            if a.value != c.value { return a.value > c.value }
            return a.key < c.key
        }

        var hits: [SearchHit] = []
        var seenPages = Set<String>()
        for (di, score) in ranked {
            let ref = docs[di]
            let bd = books[ref.book]
            let chunk = bd.chunks[ref.chunk]
            let key = "\(ref.book)-\(chunk.page)"
            if seenPages.contains(key) { continue }   // نتيجة واحدة لكل صفحة
            seenPages.insert(key)
            hits.append(SearchHit(bookID: bd.book.id,
                                  bookTitle: bd.book.title,
                                  page: chunk.page,
                                  text: chunk.text,
                                  score: score))
            if hits.count >= limit { break }
        }
        return hits
    }
}
