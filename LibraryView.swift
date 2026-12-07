import SwiftUI
import UniformTypeIdentifiers

private enum ImportKind {
    case books
    case model
}

struct LibraryView: View {
    @EnvironmentObject var store: BookStore
    @EnvironmentObject var llm: LLMService
    @State private var showImporter = false
    @State private var importKind: ImportKind = .books

    var body: some View {
        NavigationView {
            List {
                modelSection
                booksSection
            }
            .navigationTitle("المكتبة")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        importKind = .books
                        showImporter = true
                    } label: {
                        Label("إضافة كتب", systemImage: "plus")
                    }
                    .disabled(store.isBusy)
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: importKind == .model ? [UTType.data] : [UTType.pdf],
                          allowsMultipleSelection: importKind == .books) { result in
                guard case .success(let urls) = result else { return }
                if importKind == .model {
                    if let u = urls.first { llm.installModel(from: u) }
                } else {
                    store.importPDFs(urls)
                }
            }
            .alert("تنبيه",
                   isPresented: Binding(get: { store.errorMessage != nil },
                                        set: { if !$0 { store.errorMessage = nil } })) {
                Button("حسناً", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: - النموذج

    private var modelSection: some View {
        Section(header: Text("النموذج اللغوي (لكتابة الإجابات)")) {
            if !LLMService.isEngineAvailable {
                Text("هذه النسخة من التطبيق بدون محرك النموذج. البحث في الكتب يعمل بشكل طبيعي.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else {
                if llm.isModelInstalled {
                    HStack {
                        Text("النموذج مثبّت ✓")
                        Spacer()
                        Text(llm.modelSizeText).foregroundColor(.secondary)
                    }
                } else {
                    Text("حمّل ملف نموذج Qwen2.5 بصيغة GGUF (موصى به: 1.5B بحجم q4_k_m)، ثم اضغط الزر أدناه لاختياره من تطبيق الملفات. يُضاف مرة واحدة فقط.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Button {
                    importKind = .model
                    showImporter = true
                } label: {
                    Label(llm.isModelInstalled ? "استبدال ملف النموذج" : "إضافة ملف النموذج (.gguf)",
                          systemImage: "cpu")
                }
                .disabled(llm.isBusy || llm.isGenerating)

                if llm.isModelInstalled {
                    Button(role: .destructive) {
                        llm.removeModel()
                    } label: {
                        Label("حذف النموذج", systemImage: "trash")
                    }
                    .disabled(llm.isBusy || llm.isGenerating)
                }

                if llm.isBusy {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("جاري نسخ النموذج…").font(.footnote)
                    }
                }
            }
        }
    }

    // MARK: - الكتب

    private var booksSection: some View {
        Section(header: Text("الكتب")) {
            if store.isBusy {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(store.status).font(.footnote)
                }
            }
            if store.isLoaded && store.books.isEmpty && !store.isBusy {
                Text("اضغط + لإضافة كتب بصيغة PDF.\nيجب أن يكون النص في الملف قابلاً للتحديد.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            ForEach(store.books) { book in
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title).font(.headline)
                    Text("\(book.pageCount) صفحة · \(book.chunkCount) مقطع")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 2)
            }
            .onDelete { offsets in
                store.delete(at: offsets)
            }
        }
    }
}
