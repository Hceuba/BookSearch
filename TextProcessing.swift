import Foundation

/// تطبيع النص العربي والإنجليزي وتقطيعه إلى كلمات للبحث.
enum TextProcessing {

    private static func sc(_ v: UInt32) -> Unicode.Scalar {
        return Unicode.Scalar(v)!
    }

    /// يوحّد أشكال الحروف: يحذف التشكيل والتطويل، يوحّد الألف والياء والتاء المربوطة،
    /// يحوّل الأرقام العربية إلى لاتينية، ويحوّل أشكال العرض (Presentation Forms) إلى حروف عادية.
    static func normalize(_ input: String) -> String {
        let nfkc = input.precomposedStringWithCompatibilityMapping
        var scalars = String.UnicodeScalarView()
        for u in nfkc.unicodeScalars {
            let v = u.value
            switch v {
            case 0x064B...0x065F, 0x0670, 0x0640, 0x06D6...0x06ED:
                continue
            case 0x0622, 0x0623, 0x0625, 0x0671:
                scalars.append(sc(0x0627))            // ا
            case 0x0649, 0x06CC:
                scalars.append(sc(0x064A))            // ي
            case 0x0629:
                scalars.append(sc(0x0647))            // ه
            case 0x06A9:
                scalars.append(sc(0x0643))            // ك
            case 0x0660...0x0669:
                scalars.append(sc(0x30 + (v - 0x0660)))
            case 0x06F0...0x06F9:
                scalars.append(sc(0x30 + (v - 0x06F0)))
            default:
                scalars.append(u)
            }
        }
        return String(scalars).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    private static let stopRaw: [String] = [
        // عربي
        "في", "من", "إلى", "الى", "على", "عن", "ما", "ماذا", "هل", "كيف", "لماذا", "متى", "أين", "اين",
        "هذا", "هذه", "ذلك", "تلك", "الذي", "التي", "الذين", "هو", "هي", "هم", "نحن", "أنا", "انا", "أنت", "انت",
        "كان", "كانت", "يكون", "أن", "إن", "ان", "أو", "او", "ثم", "لا", "لم", "لن", "قد", "كل", "بعض",
        "مع", "بين", "عند", "حتى", "إذا", "اذا", "لكن", "أيضا", "ايضا", "كما", "هناك", "هنا", "اشرح", "عرف",
        "وضح", "اذكر", "ماهو", "ماهي", "بما", "فيما", "عما", "لما",
        // English
        "the", "a", "an", "of", "and", "or", "to", "in", "on", "at", "for", "by", "with", "is", "are", "was",
        "were", "be", "been", "it", "its", "this", "that", "these", "those", "what", "which", "who", "whom",
        "how", "why", "when", "where", "do", "does", "did", "can", "could", "should", "would", "will",
        "as", "from", "about", "into", "than", "then", "there", "their", "they", "them", "he", "she", "his", "her",
        "explain", "define", "describe", "give", "tell"
    ]

    static let stopWords: Set<String> = Set(stopRaw.map { normalize($0) })

    static func isArabicWord(_ w: String) -> Bool {
        return w.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }
    }

    /// هل أغلب النص عربي؟ (لضبط اتجاه عرض الفقرة)
    static func isArabic(_ text: String) -> Bool {
        var ar = 0
        var la = 0
        for u in text.unicodeScalars.prefix(300) {
            if u.value >= 0x0600 && u.value <= 0x06FF {
                ar += 1
            } else if (u.value >= 0x41 && u.value <= 0x5A) || (u.value >= 0x61 && u.value <= 0x7A) {
                la += 1
            }
        }
        return ar > la
    }

    private static let arPrefixes = ["وال", "بال", "كال", "فال", "لل", "ال", "و"]
    private static let arSuffixes = ["ها", "ان", "ات", "ون", "ين", "يه", "ه", "ي"]

    /// جذعنة عربية خفيفة (إزالة بعض السوابق واللواحق الشائعة).
    static func stemArabic(_ w: String) -> String {
        var s = w
        for p in arPrefixes where s.hasPrefix(p) && s.count - p.count >= (p == "و" ? 3 : 2) {
            s = String(s.dropFirst(p.count))
            break
        }
        for x in arSuffixes where s.hasSuffix(x) && s.count - x.count >= 3 {
            s = String(s.dropLast(x.count))
            break
        }
        return s
    }

    /// جذعنة إنجليزية خفيفة.
    static func stemEnglish(_ w: String) -> String {
        if w.count > 4 && w.hasSuffix("ies") {
            return String(w.dropLast(3)) + "y"
        }
        for s in ["ing", "ed", "es", "ly", "s"] where w.count - s.count >= 3 && w.hasSuffix(s) {
            return String(w.dropLast(s.count))
        }
        return w
    }

    static func tokens(_ text: String) -> [String] {
        let norm = normalize(text)
        var out: [String] = []
        for raw in norm.components(separatedBy: CharacterSet.alphanumerics.inverted) {
            if raw.count < 2 || stopWords.contains(raw) { continue }
            out.append(isArabicWord(raw) ? stemArabic(raw) : stemEnglish(raw))
        }
        return out
    }
}
