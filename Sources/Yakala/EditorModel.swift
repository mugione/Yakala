import AppKit
import Observation

/// Düzenleyicinin durumu: şekiller, seçili araç/renk/kalınlık, geri alma geçmişi.
@MainActor
@Observable
final class EditorModel {
    /// Kırpılınca değişir; geri alınca eski görüntü geri gelir.
    private(set) var capture: Capture
    @ObservationIgnored private(set) var renderer: AnnotationRenderer
    /// Dışa aktarmadan önce tuvalin yarım kalan metni kaydetmesi için.
    @ObservationIgnored var beforeExport: (() -> Void)?

    private(set) var annotations: [Annotation] = []
    /// Fareyle çizilmekte olan, henüz eklenmemiş şekil.
    var draft: Annotation?
    private(set) var selectedID: Annotation.ID?
    /// Düzenlenen metin, metin kutusu açıkken tuvalde çizilmez.
    var editingTextID: Annotation.ID?

    private(set) var tool: Tool = .arrow
    /// Kırptıktan sonra önceki araca dönülür.
    @ObservationIgnored private var toolBeforeCrop: Tool = .arrow
    private(set) var color: AnnotationColor = .red
    private(set) var lineWidth: LineWidth = .medium
    /// Damga aracının koyacağı işaret.
    private(set) var stampKind: StampKind = .check
    /// Görüntünün kaydedildiği dosya. Bir kez kaydedildikten sonra Kaydet (⌘S) bu dosyayı günceller.
    private(set) var savedURL: URL?
    /// Güzelleştir açıkken kopyalanan ve kaydedilen görüntü arka plan ve çerçeveyle birlikte olur.
    private(set) var isBeautifyOn = false
    private(set) var beautify = AppSettings.shared.beautify

    /// Görünüm ölçeği: nil pencereye sığdırır, 1 gerçek boyut (bir nokta bir nokta).
    private(set) var zoom: CGFloat?
    /// Tuvalin o an kullandığı ölçek; alt çubukta yüzde olarak gösterilir.
    var displayedZoom: CGFloat = 1

    /// Geri alma adımı: şekiller ve (kırpma da geri alınabilsin diye) görüntü.
    private struct Snapshot {
        let annotations: [Annotation]
        let capture: Capture
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    init(capture: Capture) {
        self.capture = capture
        renderer = AnnotationRenderer(capture: capture)
    }

    /// Numara aracının koyacağı sıradaki numara: mevcut en büyük numaranın bir fazlası.
    var nextCounterNumber: Int {
        let numbers = annotations.compactMap { annotation -> Int? in
            if case let .counter(number, _) = annotation.shape { number } else { nil }
        }
        return (numbers.max() ?? 0) + 1
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var visibleAnnotations: [Annotation] {
        var visible = annotations.filter { $0.id != editingTextID }
        if let draft { visible.append(draft) }
        return visible
    }

    var selectedAnnotation: Annotation? {
        selectedIndex.map { annotations[$0] }
    }

    private var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return annotations.firstIndex { $0.id == selectedID }
    }

    // MARK: - Araç çubuğu

    func selectTool(_ tool: Tool) {
        if tool == .crop, self.tool != .crop { toolBeforeCrop = self.tool }
        self.tool = tool
        if tool != .select { selectedID = nil }
    }

    /// Seçili bir şekil varsa yeni renk ona da uygulanır.
    func setColor(_ color: AnnotationColor) {
        self.color = color
        updateSelected { $0.color = color }
    }

    /// Damga türünü seçer, damga aracına geçer ve rengi işarete uygun renge çevirir (✓ yeşil, ✗ kırmızı…).
    func setStampKind(_ kind: StampKind) {
        stampKind = kind
        selectTool(.stamp)
        setColor(kind.defaultColor)
    }

    func setLineWidth(_ lineWidth: LineWidth) {
        self.lineWidth = lineWidth
        updateSelected { $0.lineWidth = lineWidth }
    }

    // MARK: - Güzelleştir

    func setBeautifyOn(_ on: Bool) {
        isBeautifyOn = on
    }

    /// Ayarlar hem bu görüntüye uygulanır hem de sonraki görüntüler için hatırlanır.
    func updateBeautify(_ change: (inout BeautifySettings) -> Void) {
        change(&beautify)
        AppSettings.shared.setBeautify(beautify)
    }

    // MARK: - Şekiller

    func add(_ annotation: Annotation) {
        recordUndo()
        annotations.append(annotation)
    }

    func select(_ id: Annotation.ID?) {
        selectedID = id
    }

    func deleteSelected() {
        guard let index = selectedIndex else { return }
        recordUndo()
        annotations.remove(at: index)
        selectedID = nil
    }

    /// Fareyle sürüklerken her adımda geri alma kaydı tutulmaz; sadece ilk adımda (`recordingUndo`).
    func moveSelected(by delta: CGSize, recordingUndo: Bool) {
        guard let index = selectedIndex else { return }
        if recordingUndo { recordUndo() }
        annotations[index] = annotations[index].moved(by: delta)
    }

    /// Metin kutusu kapanınca çağrılır. Boş metin, düzenlenen şekli siler.
    /// `background`: yeni metin etiket (arka planlı) olarak mı eklensin.
    func commitText(_ string: String, at origin: CGPoint, editing id: Annotation.ID?, background: Bool = false) {
        defer { editingTextID = nil }
        let isEmpty = string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if let id, let index = annotations.firstIndex(where: { $0.id == id }) {
            var updated = annotations[index]
            updated.shape = .text(string, origin: origin)
            guard isEmpty || updated != annotations[index] else { return }
            recordUndo()
            if isEmpty {
                annotations.remove(at: index)
                selectedID = nil
            } else {
                annotations[index] = updated
            }
        } else if !isEmpty {
            add(Annotation(shape: .text(string, origin: origin), color: color, lineWidth: lineWidth,
                           hasBackground: background))
        }
    }

    // MARK: - Geri al / Yinele

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(next)
    }

    private var snapshot: Snapshot { Snapshot(annotations: annotations, capture: capture) }

    private func restore(_ snapshot: Snapshot) {
        annotations = snapshot.annotations
        if snapshot.capture.image !== capture.image {
            setCapture(snapshot.capture)
        }
        selectedID = nil
    }

    private func recordUndo() {
        undoStack.append(snapshot)
        redoStack.removeAll()
    }

    private func setCapture(_ newCapture: Capture) {
        capture = newCapture
        renderer = AnnotationRenderer(capture: newCapture)
        zoom = nil
    }

    /// Pencere kapanınca bulanık / pikselli önbellek kopyalar bırakılır; görüntü yeniden açılırsa gerektiğinde
    /// yeniden hesaplanır.
    func releaseCaches() {
        renderer = AnnotationRenderer(capture: capture)
    }

    // MARK: - Kırp

    /// Görüntüyü seçilen alana kırpar; şekiller görüntüyle birlikte kayar. Geri alınabilir.
    /// `rect` görüntünün nokta koordinatlarında.
    func crop(to rect: CGRect) {
        let bounds = CGRect(origin: .zero, size: capture.pointSize)
        let target = rect.intersection(bounds)
        guard target.width >= 4, target.height >= 4, target != bounds,
              let cropped = capture.cropped(to: target) else { return }
        recordUndo()
        // Piksele yuvarlanan kırpma alanının gerçek başlangıcı kadar kaydır.
        let origin = CGPoint(x: (target.minX * capture.scale).rounded(.down) / capture.scale,
                             y: (target.minY * capture.scale).rounded(.down) / capture.scale)
        annotations = annotations.map { $0.moved(by: CGSize(width: -origin.x, height: -origin.y)) }
        selectedID = nil
        setCapture(cropped)
        tool = toolBeforeCrop
    }

    // MARK: - Yakınlaştırma

    static let zoomRange: ClosedRange<CGFloat> = 0.1...8
    private static let zoomSteps: [CGFloat] = [0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8]

    func setZoom(_ value: CGFloat?) {
        zoom = value.map { min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, $0)) }
    }

    func zoomIn() {
        setZoom(Self.zoomSteps.first { $0 > displayedZoom + 0.001 } ?? Self.zoomRange.upperBound)
    }

    func zoomOut() {
        setZoom(Self.zoomSteps.last { $0 < displayedZoom - 0.001 } ?? Self.zoomRange.lowerBound)
    }

    private func updateSelected(_ change: (inout Annotation) -> Void) {
        guard let index = selectedIndex else { return }
        var updated = annotations[index]
        change(&updated)
        guard updated != annotations[index] else { return }
        recordUndo()
        annotations[index] = updated
    }

    // MARK: - Dışa aktarma

    /// Şekillerin işlendiği son görüntü.
    func flattened() -> Capture {
        beforeExport?()
        return renderer.renderFlattened(annotations, beautify: isBeautifyOn ? beautify : nil) ?? capture
    }

    func copy() {
        ImageExporter.copyToPasteboard(flattened())
    }

    /// Daha önce kaydedildiyse aynı dosyayı günceller, kaydedilmediyse kaydetme penceresini açar.
    /// Kaydedildiyse true döner; pencerede vazgeçilirse ya da hata olursa false.
    @discardableResult
    func save() -> Bool {
        guard let savedURL else {
            return saveAs()
        }
        do {
            try ImageExporter.write(flattened(), to: savedURL)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    @discardableResult
    func saveAs() -> Bool {
        guard let url = ImageExporter.saveWithPanel(flattened(), startingIn: AppSettings.shared.saveFolder) else {
            return false
        }
        savedURL = url
        return true
    }

    /// Yakalandığı anda, çizimler olmadan kayıt klasörüne yazar (otomatik kayıt).
    func autoSave(to folder: URL) throws {
        let url = ImageExporter.newFileURL(in: folder, for: capture.date)
        try ImageExporter.write(capture, to: url)
        savedURL = url
    }

    func revealInFinder() {
        guard let savedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([savedURL])
    }
}
