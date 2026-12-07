import SwiftUI
import VisionKit

enum PickerKind: Int, Identifiable {
    case scanner
    case library
    var id: Int { rawValue }
}

struct SearchView: View {
    @EnvironmentObject var store: BookStore
    @EnvironmentObject var llm: LLMService

    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var searched = false
    @State private var isSearching = false
    @State private var isReading = false
    @State private var message: String?
    @State private var picker: PickerKind?
    @State private var passageCount = 2

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                inputArea
                Divider()
                content
            }
            .navigationTitle("اسأل كتبي")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(item: $picker) { kind in
            sheetContent(kind)
        }
        .alert("تنبيه",
               isPresented: Binding(get: { llm.errorMessage != nil },
                                    set: { if !$0 { llm.errorMessage = nil } })) {
            Button("حسناً", role: .cancel) {}
        } message: {
            Text(llm.errorMessage ?? "")
        }
    }

    // MARK: - الإدخال

    private var inputArea: some View {
        VStack(spacing: 10) {
            TextEditor(text: $query)
                .frame(height: 90)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.4)))
                .overlay(
                    Group {
                        if query.isEmpty {
                            Text("اكتب سؤالك، أو صوّره بالكاميرا")
                                .foregroundColor(.gray)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 12)
                                .allowsHitTesting(false)
                        }
                    },
                    alignment: .topLeading
                )

            HStack(spacing: 8) {
                Button(action: runSearch) {
                    Label("بحث", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isReading)

                if VNDocumentCameraViewController.isSupported {
                    Button { picker = .scanner } label: {
                        Image(systemName: "camera")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isReading)
                }

                Button { picker = .library } label: {
                    Image(systemName: "photo")
                }
                .buttonStyle(.bordered)
                .disabled(isReading)

                Button {
                    llm.stop()
                    llm.clearAnswer()
                    query = ""
                    hits = []
                    searched = false
                    message = nil
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
    }

    // MARK: - المحتوى

    @ViewBuilder
    private var content: some View {
        if !store.isLoaded {
            VStack {
                ProgressView("جاري تحميل المكتبة…").padding()
                Spacer()
            }
        } else if store.books.isEmpty {
            VStack {
                Text("لا توجد كتب بعد.\nأضف ملفات PDF من تبويب «المكتبة» أولاً.")
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .padding(32)
                Spacer()
            }
        } else if isReading || isSearching {
            VStack {
                ProgressView(isReading ? "جاري قراءة النص من الصورة…" : "جاري البحث…").padding()
                Spacer()
            }
        } else if let m = message {
            VStack {
                Text(m)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .padding(24)
                Spacer()
            }
        } else if searched && hits.isEmpty {
            VStack {
                Text("لا توجد نتائج مطابقة. جرّب كلمات مختلفة أو أقل.")
                    .foregroundColor(.secondary)
                    .padding(24)
                Spacer()
            }
        } else if hits.isEmpty {
            VStack {
                Spacer()
            }
        } else {
            List {
                Section {
                    answerPanel
                }
                Section(header: Text("المصادر من كتبك")) {
                    ForEach(hits) { hit in
                        if let url = store.pdfURL(for: hit.bookID) {
                            NavigationLink(
                                destination: PDFPageView(url: url, page: hit.page)
                                    .navigationTitle("\(hit.bookTitle) — صفحة \(hit.page)")
                                    .navigationBarTitleDisplayMode(.inline)
                            ) {
                                HitRow(hit: hit)
                            }
                        } else {
                            HitRow(hit: hit)
                        }
                    }
                }
            }
            .listStyle(InsetGroupedListStyle())
        }
    }

    // MARK: - لوحة الإجابة بالنموذج

    private var answerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stepper("عدد المقاطع المستخدمة: \(passageCount)", value: $passageCount, in: 1...4)
                .font(.footnote)

            HStack(spacing: 8) {
                Button(action: askModel) {
                    Label(llm.isGenerating ? "جاري الكتابة…" : "اكتب إجابة من الكتب",
                          systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(llm.isGenerating)

                if llm.isGenerating {
                    Button("إيقاف", role: .destructive) { llm.stop() }
                        .buttonStyle(.bordered)
                }
            }

            if llm.isGenerating {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(llm.phase).font(.footnote).foregroundColor(.secondary)
                }
            }

            if !llm.answer.isEmpty {
                Text(llm.answer)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection,
                                 TextProcessing.isArabic(llm.answer) ? .rightToLeft : .leftToRight)
                Text("هذه إجابة من نموذج صغير يعمل على جهازك وقد تحتوي أخطاء. راجع المصادر أدناه وتحقق من الحسابات.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func sheetContent(_ kind: PickerKind) -> some View {
        switch kind {
        case .scanner:
            DocumentScannerView { images in
                picker = nil
                handle(images: images)
            }
        case .library:
            ImagePicker { image in
                picker = nil
                if let image = image { handle(images: [image]) }
            }
        }
    }

    // MARK: - الإجراءات

    private func askModel() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        llm.ask(question: q, hits: Array(hits.prefix(passageCount)))
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
        llm.clearAnswer()
        message = nil
        searched = true
        isSearching = true
        store.search(q) { result in
            hits = result
            isSearching = false
        }
    }

    private func handle(images: [UIImage]) {
        guard !images.isEmpty else { return }
        message = nil
        isReading = true
        OCRService.shared.recognize(images) { result in
            DispatchQueue.main.async {
                isReading = false
                switch result {
                case .success(let text):
                    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleaned.isEmpty {
                        message = "لم أتمكن من قراءة نص من الصورة. جرّب صورة أوضح وأقرب."
                    } else {
                        query = cleaned
                        runSearch()
                    }
                case .failure(let error):
                    message = "فشلت قراءة الصورة: \(error.localizedDescription)"
                }
            }
        }
    }
}

struct HitRow: View {
    let hit: SearchHit

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(hit.bookTitle).font(.subheadline.bold())
                Spacer()
                Text("صفحة \(hit.page)").font(.caption).foregroundColor(.secondary)
            }
            Text(hit.text)
                .font(.body)
                .lineLimit(7)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection,
                             TextProcessing.isArabic(hit.text) ? .rightToLeft : .leftToRight)
        }
        .padding(.vertical, 4)
    }
}
