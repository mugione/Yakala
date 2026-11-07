import Foundation

/// Arayüz dili. Türkçe metinler kodun içindedir; İngilizce karşılıkları `English.strings` sözlüğündedir.
/// "Sistem" seçiliyken macOS'un dil tercihi izlenir (Sistem Ayarları › Genel › Dil ve Bölge › Uygulamalar
/// bölümünden Yakala için ayrıca dil seçilebilir).
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, turkish, english

    var id: Self { self }

    var title: String {
        switch self {
        case .system: L("Sistem")
        case .turkish: "Türkçe"
        case .english: "English"
        }
    }

    static let defaultsKey = "appLanguage"

    /// Şu an İngilizce mi gösteriliyor. Açılışta ayardan okunur; ayar değişince güncellenir.
    nonisolated(unsafe) static var isEnglish = resolvesToEnglish(stored)

    static var stored: AppLanguage {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    static func resolvesToEnglish(_ language: AppLanguage) -> Bool {
        switch language {
        case .turkish: false
        case .english: true
        case .system: !(Locale.preferredLanguages.first ?? "tr").lowercased().hasPrefix("tr")
        }
    }

    /// Tarih ve sayıların biçimi de dile uyar.
    static var locale: Locale { Locale(identifier: isEnglish ? "en_US" : "tr_TR") }
}

/// Türkçe metnin seçili dildeki karşılığı.
func L(_ turkish: String) -> String {
    AppLanguage.isEnglish ? (English.strings[turkish] ?? turkish) : turkish
}

/// Biçimli metin: `L("%@ kaydedilemedi", ad)`.
func L(_ turkish: String, _ arguments: CVarArg...) -> String {
    String(format: L(turkish), arguments: arguments)
}
