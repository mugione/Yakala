import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Kaydedilen dosyanın biçimi. Panoya her zaman PNG (ve TIFF) konur.
enum ImageFormat: String, CaseIterable, Identifiable, Codable {
    case png, jpeg, heic

    var id: Self { self }

    var title: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPG"
        case .heic: "HEIC"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    /// Kalite ayarı yalnızca kayıplı biçimlerde anlamlı.
    var isLossy: Bool { self != .png }

    /// Bu Mac'te yazılabilen biçimler (HEIC kodlayıcısı her sistemde olmayabilir).
    static var available: [ImageFormat] {
        let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        return allCases.filter { writable.contains($0.utType.identifier) }
    }

    init?(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        default: return nil
        }
    }
}

/// Dosya adı şablonu: {tarih} {saat} {yıl} {ay} {gün} (İngilizce karşılıkları {date} {time} {year} {month} {day}).
enum FileNameTemplate {
    static var defaultTemplate: String { L("Ekran Görüntüsü {tarih} saat {saat}") }

    /// Şablondaki etiketler ve tarih biçimleri.
    static let tokens: [(names: [String], format: String)] = [
        (["{tarih}", "{date}"], "yyyy-MM-dd"),
        (["{saat}", "{time}"], "HH.mm.ss"),
        (["{yıl}", "{yil}", "{year}"], "yyyy"),
        (["{ay}", "{month}"], "MM"),
        (["{gün}", "{gun}", "{day}"], "dd"),
    ]

    /// Şablonu tarihle doldurur. Dosya adında kullanılamayan / ve : karakterleri - olur; boş kalırsa varsayılan kullanılır.
    static func fileName(_ template: String, for date: Date) -> String {
        var name = template
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for token in tokens {
            formatter.dateFormat = token.format
            let value = formatter.string(from: date)
            for tokenName in token.names {
                name = name.replacingOccurrences(of: tokenName, with: value, options: .caseInsensitive)
            }
        }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() } // gizli dosya olmasın
        if name.isEmpty, template != defaultTemplate {
            return fileName(defaultTemplate, for: date)
        }
        return name.isEmpty ? "Yakala" : name
    }
}

/// Panoya kopyalama ve diske kaydetme.
@MainActor
enum ImageExporter {
    static func copyToPasteboard(_ capture: Capture) {
        let item = NSPasteboardItem()
        // PNG çoğu uygulama (tarayıcı, Slack, Figma) için, TIFF eski AppKit uygulamaları için.
        if let png = encoded(capture, as: .png) {
            item.setData(png, forType: .png)
        }
        let rep = NSBitmapImageRep(cgImage: capture.image)
        // Nokta boyutunu ayarlamak Retina görüntülerin yapıştırıldığında iki kat büyük görünmesini engeller.
        rep.size = capture.pointSize
        if let tiff = rep.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    /// Görüntüyü dosyanın uzantısındaki biçimde (yoksa ayarlardaki biçimde) yazar.
    /// Klasör yoksa oluşturur, aynı adlı dosyanın üzerine yazar.
    static func write(_ capture: Capture, to url: URL) throws {
        let settings = AppSettings.shared
        let format = ImageFormat(pathExtension: url.pathExtension) ?? settings.imageFormat
        guard let data = encoded(capture, as: format, quality: settings.imageQuality) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let folder = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            // Sandbox'ta kaydetme penceresiyle yalnızca dosyanın kendisine izin verilir; atomik yazma
            // aynı klasöre geçici dosya açamayabilir. O durumda doğrudan dosyanın üzerine yazılır.
            try data.write(to: url)
        }
    }

    /// Görüntüyü istenen biçimde kodlar. Çözünürlük bilgisi (Retina'da 144 dpi) eklenir; böylece
    /// görüntü başka uygulamalarda ekrandaki boyutunda açılır. JPG saydamlık taşımadığı için beyaz zemine konur.
    static func encoded(_ capture: Capture, as format: ImageFormat, quality: Double = 0.9) -> Data? {
        var image = capture.image
        if format == .jpeg, capture.hasTransparency, let flat = flattenedOnWhite(image) {
            image = flat
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil)
        else { return nil }
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * capture.scale,
            kCGImagePropertyDPIHeight: 72 * capture.scale,
        ]
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.1, quality))
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func flattenedOnWhite(_ image: CGImage) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// Klasörde henüz olmayan bir dosya adı. Aynı saniyede iki görüntü alınırsa sonuna (2), (3)… eklenir.
    static func newFileURL(in folder: URL, for date: Date) -> URL {
        let baseName = defaultBaseName(for: date)
        let ext = AppSettings.shared.imageFormat.fileExtension
        var url = folder.appendingPathComponent(baseName).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(baseName) (\(number))").appendingPathExtension(ext)
            number += 1
        }
        return url
    }

    /// Kaydetme penceresini açar. Kaydedilen dosyanın adresini döner, vazgeçilirse nil.
    @discardableResult
    static func saveWithPanel(_ capture: Capture, startingIn folder: URL? = nil) -> URL? {
        let format = AppSettings.shared.imageFormat
        let panel = NSSavePanel()
        panel.title = L("Ekran Görüntüsünü Kaydet")
        panel.allowedContentTypes = [format.utType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(defaultBaseName(for: capture.date)).\(format.fileExtension)"
        if let folder, FileManager.default.fileExists(atPath: folder.path) {
            panel.directoryURL = folder
        }

        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        do {
            try write(capture, to: url)
            return url
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    static func defaultBaseName(for date: Date) -> String {
        FileNameTemplate.fileName(AppSettings.shared.fileNameTemplate, for: date)
    }
}
