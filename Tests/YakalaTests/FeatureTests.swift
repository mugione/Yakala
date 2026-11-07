import AppKit
import ImageIO
import Testing
@testable import Yakala

/// 1.6 özellikleri: kırpma, yakınlaştırma, dosya biçimi ve adı, İngilizce arayüz.
@MainActor
struct FeatureTests {
    @Test func cropMovesShapesWithTheImageAndCanBeUndone() throws {
        let model = EditorModel(capture: solidCapture(width: 100, height: 60)) // 50 × 30 nokta
        model.add(Annotation(shape: .rectangle(CGRect(x: 20, y: 10, width: 10, height: 5)), color: .red, lineWidth: .thin))

        model.crop(to: CGRect(x: 10, y: 5, width: 30, height: 20))

        #expect(model.capture.pointSize == CGSize(width: 30, height: 20))
        #expect(model.annotations.first?.shape == .rectangle(CGRect(x: 10, y: 5, width: 10, height: 5)))

        model.undo()
        #expect(model.capture.pointSize == CGSize(width: 50, height: 30))
        #expect(model.annotations.first?.shape == .rectangle(CGRect(x: 20, y: 10, width: 10, height: 5)))

        model.redo()
        #expect(model.capture.pointSize == CGSize(width: 30, height: 20))
    }

    @Test func cropReturnsToThePreviousTool() {
        let model = EditorModel(capture: solidCapture(width: 100, height: 60))
        model.selectTool(.pen)
        model.selectTool(.crop)
        model.crop(to: CGRect(x: 0, y: 0, width: 20, height: 20))
        #expect(model.tool == .pen)
    }

    @Test func zoomStepsAndLimits() {
        let model = EditorModel(capture: solidCapture(width: 100, height: 60))
        model.displayedZoom = 1
        model.zoomIn()
        #expect(model.zoom == 1.25)
        model.displayedZoom = 0.6
        model.zoomOut()
        #expect(model.zoom == 0.5)
        model.setZoom(100)
        #expect(model.zoom == EditorModel.zoomRange.upperBound)
        model.setZoom(nil)
        #expect(model.zoom == nil)
    }

    @Test func fileNameTemplateFillsTags() throws {
        var components = DateComponents()
        (components.year, components.month, components.day) = (2026, 3, 7)
        (components.hour, components.minute, components.second) = (9, 5, 2)
        let date = try #require(Calendar.current.date(from: components))

        #expect(FileNameTemplate.fileName("Ekran {tarih} saat {saat}", for: date) == "Ekran 2026-03-07 saat 09.05.02")
        #expect(FileNameTemplate.fileName("{yıl}/{ay}/{gün} not", for: date) == "2026-03-07 not")
        #expect(FileNameTemplate.fileName("Shot {date} {time}", for: date) == "Shot 2026-03-07 09.05.02")
        #expect(!FileNameTemplate.fileName("   ", for: date).isEmpty)
    }

    @Test(arguments: ImageFormat.available)
    func encodesEveryFormatWithRetinaResolution(_ format: ImageFormat) throws {
        var capture = solidCapture(width: 100, height: 60)
        capture.hasTransparency = true
        let data = try #require(ImageExporter.encoded(capture, as: format, quality: 0.8))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 100)
        #expect((properties[kCGImagePropertyDPIWidth] as? Double).map { Int($0.rounded()) } == 144)
        #expect(ImageFormat(pathExtension: format.fileExtension) == format)
    }

    /// Koddaki her `L("…")` metninin İngilizce karşılığı olmalı.
    @Test func everyInterfaceStringHasAnEnglishTranslation() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Yakala")
        let pattern = try NSRegularExpression(pattern: #"L\("((?:[^"\\]|\\.)+)""#)
        var missing: [String] = []
        for file in try FileManager.default.contentsOfDirectory(atPath: sources.path)
        where file.hasSuffix(".swift") && file != "English.swift" && file != "Localization.swift" {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[Range(match.range(at: 1), in: text)!]).replacingOccurrences(of: "\\n", with: "\n")
                if English.strings[key] == nil { missing.append("\(file): \(key)") }
            }
        }
        #expect(missing.isEmpty, "\(missing)")
    }

    @Test func languageSwitchChangesStrings() {
        let was = AppLanguage.isEnglish
        defer { AppLanguage.isEnglish = was }
        AppLanguage.isEnglish = true
        #expect(L("Kopyala") == "Copy")
        #expect(L("%d saniye sonra", 5) == "In 5 Seconds")
        AppLanguage.isEnglish = false
        #expect(L("Kopyala") == "Kopyala")
    }
}

/// Düz gri görüntü; 2x ölçek.
private func solidCapture(width: Int, height: Int) -> Capture {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(gray: 0.5, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return Capture(image: context.makeImage()!, scale: 2, date: .now)
}
