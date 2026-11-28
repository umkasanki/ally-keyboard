import Foundation

/// The Google Translate page the Translate key opens: the selected text, from
/// whatever language it is in, into the user's own language.
public enum TranslateLink {
    /// The page for `text`, translated into `preferredLanguage` — the first of
    /// the user's preferred languages, as `Locale.preferredLanguages` gives it
    /// ("ru-RU", "en-US", "zh-Hant-TW"). Nil for blank text.
    public static func url(for text: String, preferredLanguage: String) -> URL? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var parts = URLComponents(string: "https://translate.google.com/")!
        // URLComponents encodes each value, "&", "=" and "#" included, so any
        // selection arrives whole.
        parts.queryItems = [
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: target(for: preferredLanguage)),
            URLQueryItem(name: "op", value: "translate"),
            URLQueryItem(name: "text", value: text),
        ]
        // "+" is legal in a query, so URLComponents keeps it; Google would read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// Google's code for a preferred-language identifier: the language alone,
    /// except where Google tells variants apart or names a language its own way.
    public static func target(for preferredLanguage: String) -> String {
        let subtags = preferredLanguage.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        let language = subtags.first?.lowercased() ?? ""
        switch language {
        case "":
            return "en"
        case "zh":
            // Traditional Chinese by script, or by the regions that write it.
            let traditional = subtags.dropFirst().contains { ["hant", "tw", "hk", "mo"].contains($0.lowercased()) }
            return traditional ? "zh-TW" : "zh-CN"
        case "nb", "nn":
            return "no"
        case "fil":
            return "tl"
        default:
            return language
        }
    }
}
