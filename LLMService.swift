import Foundation
import UIKit
#if canImport(llama)
import llama
#endif

/// يبني الطلب المرسل إلى النموذج (بصيغة ChatML الخاصة بنماذج Qwen2.5).
enum PromptBuilder {
    static let system = """
    You are a careful study assistant. Use the book excerpts provided.
    - If the excerpts contain a method, rule, formula or worked example that applies to the question, follow the same method step by step on the new question and show each step.
    - If the excerpts do not contain what is needed, say so in one sentence, then give your best short answer and mark it as not from the book.
    - Answer in the same language as the question (Arabic or English). Be concise.
    - Mention the page numbers you relied on, like (ص 12) or (p. 12).
    """

    static func build(question: String, hits: [SearchHit]) -> String {
        var user = "Book excerpts:\n\n"
        for (i, h) in hits.enumerated() {
            user += "[\(i + 1)] \(h.bookTitle) — page \(h.page)\n\(String(h.text.prefix(700)))\n\n"
        }
        user += "Question:\n\(String(question.prefix(1200)))"
        return "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"
    }
}

/// نموذج لغوي صغير يعمل على الجهاز (llama.cpp) ويكتب الإجابة اعتماداً على مقاطع الكتب.
final class LLMService: ObservableObject {
    static let shared = LLMService()

    @Published private(set) var isModelInstalled = false
    @Published private(set) var isBusy = false          // أثناء نسخ ملف النموذج
    @Published private(set) var isGenerating = false
    @Published private(set) var phase = ""
    @Published private(set) var answer = ""
    @Published private(set) var modelSizeText = ""
    @Published var errorMessage: String?

    static var isEngineAvailable: Bool {
        #if canImport(llama)
        return true
        #else
        return false
        #endif
    }

    private let queue = DispatchQueue(label: "booksearch.llm", qos: .userInitiated)
    private let flagLock = NSLock()
    private var cancelFlag = false
    private let modelDir: URL

    var modelURL: URL { modelDir.appendingPathComponent("model.gguf") }

    #if canImport(llama)
    private var model: OpaquePointer?
    private var backendReady = false
    #endif

    private init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BookSearch/Model", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        modelDir = base
        refreshModelState()
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: nil
        ) { [weak self] _ in
            self?.queue.async { self?.freeModelOnQueue() }
        }
    }

    // MARK: - حالة النموذج

    private func refreshModelState() {
        let path = modelURL.path
        let exists = FileManager.default.fileExists(atPath: path)
        var text = ""
        if exists,
           let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attrs[.size] as? NSNumber {
            text = ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
        }
        isModelInstalled = exists
        modelSizeText = text
    }

    private func freeModelOnQueue() {
        #if canImport(llama)
        if let m = model {
            llama_model_free(m)
            model = nil
        }
        #endif
    }

    /// ينسخ ملف GGUF الذي اختاره المستخدم إلى مجلد التطبيق.
    func installModel(from url: URL) {
        guard !isBusy, !isGenerating else { return }
        isBusy = true
        let dest = modelURL
        queue.async {
            self.freeModelOnQueue()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            var failure: String?
            let tmp = dest.deletingLastPathComponent().appendingPathComponent("incoming.gguf")
            do {
                try? FileManager.default.removeItem(at: tmp)
                try FileManager.default.copyItem(at: url, to: tmp)

                let handle = try FileHandle(forReadingFrom: tmp)
                let magic = handle.readData(ofLength: 4)
                handle.closeFile()
                if magic != Data("GGUF".utf8) {
                    try? FileManager.default.removeItem(at: tmp)
                    failure = "الملف ليس نموذجاً بصيغة GGUF."
                } else {
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    var target = dest
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try? target.setResourceValues(values)
                }
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                failure = "تعذر نسخ النموذج: \(error.localizedDescription)"
            }

            DispatchQueue.main.async {
                self.isBusy = false
                self.refreshModelState()
                if let f = failure { self.errorMessage = f }
            }
        }
    }

    func removeModel() {
        guard !isGenerating, !isBusy else { return }
        let dest = modelURL
        queue.async {
            self.freeModelOnQueue()
            try? FileManager.default.removeItem(at: dest)
            DispatchQueue.main.async { self.refreshModelState() }
        }
    }

    // MARK: - توليد الإجابة

    func ask(question: String, hits: [SearchHit]) {
        guard !isGenerating else { return }
        guard Self.isEngineAvailable else {
            errorMessage = "هذه النسخة من التطبيق لا تحتوي محرك النموذج، والبحث في الكتب يعمل بشكل طبيعي."
            return
        }
        guard isModelInstalled else {
            errorMessage = "أضف ملف النموذج أولاً من تبويب «المكتبة»."
            return
        }
        guard !hits.isEmpty else { return }

        answer = ""
        isGenerating = true
        phase = "تحميل النموذج…"
        setCancel(false)

        let prompt = PromptBuilder.build(question: question, hits: hits)
        let path = modelURL.path
        queue.async {
            #if canImport(llama)
            self.generate(prompt: prompt, path: path)
            #else
            _ = prompt
            _ = path
            self.finish(error: "محرك النموذج غير متوفر في هذه النسخة.")
            #endif
        }
    }

    func stop() { setCancel(true) }

    func clearAnswer() {
        if !isGenerating { answer = "" }
    }

    private func setCancel(_ value: Bool) {
        flagLock.lock()
        cancelFlag = value
        flagLock.unlock()
    }

    private func isCancelled() -> Bool {
        flagLock.lock()
        defer { flagLock.unlock() }
        return cancelFlag
    }

    private func finish(error: String?) {
        DispatchQueue.main.async {
            self.isGenerating = false
            self.phase = ""
            if let e = error { self.errorMessage = e }
        }
    }

    private func post(phase text: String) {
        DispatchQueue.main.async { self.phase = text }
    }

    private func append(_ text: String) {
        DispatchQueue.main.async { self.answer += text }
    }

    // MARK: - llama.cpp

    #if canImport(llama)

    private func generate(prompt: String, path: String) {
        if !backendReady {
            llama_backend_init()
            backendReady = true
        }
        if model == nil {
            var mp = llama_model_default_params()
            mp.n_gpu_layers = 0
            mp.use_mmap = true
            model = llama_model_load_from_file(path, mp)
        }
        guard let loaded = model else {
            finish(error: "تعذر تحميل النموذج. تأكد أنه ملف GGUF من عائلة Qwen2.5، أو جرّب النموذج الأصغر.")
            return
        }
        guard let vocab = llama_model_get_vocab(loaded) else {
            finish(error: "تعذر قراءة قاموس النموذج.")
            return
        }

        let nCtx: UInt32 = 2048
        var cp = llama_context_default_params()
        cp.n_ctx = nCtx
        cp.n_batch = 512
        cp.n_threads = 2
        cp.n_threads_batch = 2
        guard let ctx = llama_init_from_model(loaded, cp) else {
            finish(error: "لا تتوفر ذاكرة كافية لتشغيل النموذج. جرّب النموذج الأصغر (0.5B).")
            return
        }
        defer { llama_free(ctx) }

        var tokens = tokenize(vocab: vocab, text: prompt)
        if tokens.isEmpty {
            finish(error: "تعذر تجهيز السؤال للنموذج.")
            return
        }
        let maxNew = min(400, Int(nCtx) - tokens.count - 8)
        if maxNew < 64 {
            finish(error: "المقاطع طويلة جداً على ذاكرة النموذج. قلّل عدد المقاطع.")
            return
        }

        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(20))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.2))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(1234))
        defer { llama_sampler_free(chain) }

        // 1) قراءة الطلب (قد تستغرق نصف دقيقة أو أكثر على الأجهزة القديمة)
        post(phase: "قراءة المقاطع…")
        let nBatch = 512
        var offset = 0
        while offset < tokens.count {
            if isCancelled() { finish(error: nil); return }
            let n = min(nBatch, tokens.count - offset)
            let rc: Int32 = tokens.withUnsafeMutableBufferPointer { (bp: inout UnsafeMutableBufferPointer<llama_token>) -> Int32 in
                let batch = llama_batch_get_one(bp.baseAddress! + offset, Int32(n))
                return llama_decode(ctx, batch)
            }
            if rc != 0 {
                finish(error: "فشل تشغيل النموذج (رمز \(rc)).")
                return
            }
            offset += n
        }

        // 2) كتابة الإجابة كلمة بكلمة
        post(phase: "كتابة الإجابة…")
        var pending: [UInt8] = []
        var produced = 0
        while produced < maxNew {
            if isCancelled() { break }
            var tok = llama_sampler_sample(chain, ctx, -1)
            if llama_vocab_is_eog(vocab, tok) { break }

            pending.append(contentsOf: pieceBytes(vocab: vocab, token: tok))
            if let s = String(bytes: pending, encoding: .utf8) {
                pending.removeAll()
                append(s)
            } else if pending.count >= 8 {
                append(String(decoding: pending, as: UTF8.self))
                pending.removeAll()
            }

            let rc: Int32 = withUnsafeMutablePointer(to: &tok) { (p: UnsafeMutablePointer<llama_token>) -> Int32 in
                return llama_decode(ctx, llama_batch_get_one(p, 1))
            }
            if rc != 0 { break }
            produced += 1
        }
        if !pending.isEmpty {
            append(String(decoding: pending, as: UTF8.self))
        }
        finish(error: nil)
    }

    private func tokenize(vocab: OpaquePointer, text: String) -> [llama_token] {
        let utf8Count = text.utf8.count
        var capacity = utf8Count + 16
        var buf = [llama_token](repeating: 0, count: capacity)
        var n = llama_tokenize(vocab, text, Int32(utf8Count), &buf, Int32(capacity), false, true)
        if n < 0 {
            capacity = Int(-n)
            buf = [llama_token](repeating: 0, count: capacity)
            n = llama_tokenize(vocab, text, Int32(utf8Count), &buf, Int32(capacity), false, true)
        }
        if n <= 0 { return [] }
        return Array(buf[0..<Int(n)])
    }

    private func pieceBytes(vocab: OpaquePointer, token: llama_token) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        if n < 0 {
            buf = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        }
        if n <= 0 { return [] }
        return buf[0..<Int(n)].map { UInt8(bitPattern: $0) }
    }

    #endif
}
