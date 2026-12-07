import UIKit
import SwiftyTesseract

enum OCRError: LocalizedError {
    case missingLanguageData

    var errorDescription: String? {
        switch self {
        case .missingLanguageData: return "ملفات لغة القراءة (العربية/الإنجليزية) غير موجودة داخل التطبيق"
        }
    }
}

/// قراءة النص من الصور بدون إنترنت عبر Tesseract (عربي + إنجليزي).
final class OCRService {
    static let shared = OCRService()

    private let queue = DispatchQueue(label: "booksearch.ocr", qos: .userInitiated)
    private var engine: Tesseract?

    func recognize(_ images: [UIImage], completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            guard Bundle.main.url(forResource: "ara", withExtension: "traineddata", subdirectory: "tessdata") != nil,
                  Bundle.main.url(forResource: "eng", withExtension: "traineddata", subdirectory: "tessdata") != nil else {
                completion(.failure(OCRError.missingLanguageData))
                return
            }
            if self.engine == nil {
                self.engine = Tesseract(languages: [.custom("ara"), .english])
            }
            guard let engine = self.engine else {
                completion(.failure(OCRError.missingLanguageData))
                return
            }

            var parts: [String] = []
            for image in images {
                let prepared = image.preparedForOCR()
                switch engine.performOCR(on: prepared) {
                case .success(let text):
                    parts.append(text)
                case .failure(let error):
                    completion(.failure(error))
                    return
                }
            }
            completion(.success(parts.joined(separator: "\n")))
        }
    }
}

extension UIImage {
    /// يصحّح الاتجاه ويضبط الحجم (قراءة النص تعمل أفضل بين نحو 1600 و2200 بكسل للضلع الأطول).
    func preparedForOCR(maxSide: CGFloat = 2200, minSide: CGFloat = 1600) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return self }
        var scale: CGFloat = 1
        if longest > maxSide {
            scale = maxSide / longest
        } else if longest < 1000 {
            scale = minSide / longest
        }
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: newSize, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: newSize))
            self.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
