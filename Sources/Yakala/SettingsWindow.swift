import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// Ayarlar penceresi. Boyutu içeriğe göre kendiliğinden ayarlanır.
final class SettingsWindowController: NSWindowController {
    init() {
        let hosting = NSHostingController(rootView: SettingsView(settings: .shared))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = L("Yakala Ayarları")
        window.styleMask = [.titled, .closable]
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) kullanılmıyor")
    }

    func present() {
        AppSettings.shared.refreshLaunchAtLogin()
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Tıklanınca bir sonraki tuş bileşimini yeni kısayol olarak kaydeden düğme.
private struct ShortcutRecorder: View {
    let shortcut: Shortcut
    let onRecord: (Shortcut) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            isRecording ? stop() : start()
        } label: {
            Text(isRecording ? L("Yeni kısayola bas…") : shortcut.display)
                .monospaced()
                .frame(minWidth: 130)
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        isRecording = true
        AppSettings.shared.setRecordingShortcut(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if Int(event.keyCode) == kVK_Escape {
                    stop()
                } else if let shortcut = Shortcut(event: event) {
                    onRecord(shortcut)
                    stop()
                } else {
                    NSSound.beep()
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        guard isRecording else { return }
        isRecording = false
        AppSettings.shared.setRecordingShortcut(false)
    }
}

private struct SettingsView: View {
    let settings: AppSettings

    private enum Page: CaseIterable, Identifiable {
        case general, shortcuts, saving, about
        var id: Self { self }

        var title: String {
            switch self {
            case .general: L("Genel")
            case .shortcuts: L("Kısayollar")
            case .saving: L("Kaydetme")
            case .about: L("Hakkında")
            }
        }
    }

    @State private var page = Page.general

    /// Sekmeler kutusuz bir seçiciyle gösterilir; macOS'un TabView'u içeriği gri çerçeveli bir kutuya koyar.
    /// Dil değişince bütün metinler yenilensin diye görünüm dile göre yeniden kurulur.
    var body: some View {
        VStack(spacing: 0) {
            Picker(L("Bölüm"), selection: $page) {
                ForEach(Page.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 12)
            .padding(.bottom, 4)

            switch page {
            case .general: general
            case .shortcuts: shortcuts
            case .saving: saving
            case .about: about
            }
        }
        .id(settings.language)
        .tint(Brand.accent)
        .frame(width: 560, height: 520)
    }

    // MARK: - Genel

    private var general: some View {
        Form {
            Section {
                Toggle(L("Mac açılınca Yakala'yı başlat"), isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if settings.launchAtLoginStatus == .requiresApproval {
                    LabeledContent {
                        Button(L("Giriş Öğelerini Aç")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } label: {
                        Text(L("macOS onayı bekleniyor: Sistem Ayarları › Genel › Giriş Öğeleri bölümünden Yakala'yı aç."))
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = settings.launchAtLoginError {
                    Text(error).foregroundStyle(.red)
                }
                Picker(L("Arayüz dili"), selection: Binding(
                    get: { settings.language },
                    set: { settings.setLanguage($0) }
                )) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                Picker(L("Yakaladıktan sonra"), selection: Binding(
                    get: { settings.afterCapture },
                    set: { settings.setAfterCapture($0) }
                )) {
                    ForEach(AppSettings.AfterCapture.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            } header: {
                Text(L("Yakaladıktan sonra"))
            } footer: {
                footnote(L("""
                    Hızlı mod: kopyala ya da kaydet seçiliyse düzenleyici açılmaz. Son görüntüyü yine de menüden açıp \
                    düzenleyebilirsin.
                    """))
            }

            Section {
                LabeledContent(L("Alan seçmek için"), value: settings.areaShortcut.display)
            } header: {
                Text(L("Menü çubuğu"))
            } footer: {
                footnote(L("""
                    Kısayol, menü çubuğu simgesi görünmese de çalışır. Simge görünmüyorsa menü çubuğu dolu olabilir; ⌘ \
                    tuşunu basılı tutarak başka simgeleri dışarı sürükle ya da Sistem Ayarları › Menü Çubuğu'ndan \
                    gerekmeyenleri kapat. Bu pencereyi Yakala'yı Spotlight'tan yeniden açarak her zaman getirebilirsin.
                    """))
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Kısayollar

    private var shortcuts: some View {
        Form {
            Section {
                LabeledContent(L("Alan seç")) {
                    ShortcutRecorder(shortcut: settings.areaShortcut) { settings.setShortcut($0, for: .area) }
                }
                LabeledContent(L("Pencere seç")) {
                    ShortcutRecorder(shortcut: settings.windowShortcut) { settings.setShortcut($0, for: .window) }
                }
                if let error = settings.shortcutError {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                footnote(L("Değiştirmek için kısayola tıkla ve yeni tuşlara bas; en az bir ⌘, ⌥ ya da ⌃ içermeli (F1–F19 tek başına da olur). Vazgeçmek için Esc."))
            }

            Section {
                LabeledContent(L("Varsayılan kısayollar: ⇧⌘2 ve ⇧⌘1")) {
                    Button(L("Varsayılana Dön")) { settings.resetShortcuts() }
                }
            }

            Section {
                LabeledContent {
                    Button(L("Klavye Kısayollarını Aç"), action: openKeyboardShortcuts)
                } label: {
                    Text(L("macOS kısayollarını Yakala'ya ver"))
                }
            } header: {
                Text(L("⇧⌘4 ya da Print Screen tuşu"))
            } footer: {
                footnote(L("""
                    ⇧⌘3 / ⇧⌘4'ü Yakala'da kullanmak için önce Sistem Ayarları › Klavye › Klavye Kısayolları › \
                    Ekran Görüntüleri bölümünden macOS'un aynı kısayolunun işaretini kaldır, sonra yukarıda kısayola \
                    tıklayıp tuşlara bas. Harici (Windows) klavyelerdeki Print Screen tuşu Mac'te F13 olarak gelir; \
                    kısayola tıklayıp bu tuşa basman yeterli.
                    """))
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Kaydetme

    private var saving: some View {
        Form {
            Section {
                LabeledContent(L("Kayıt klasörü")) {
                    Label(displayPath(settings.saveFolder), systemImage: "folder.fill")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.saveFolder.path)
                }
                LabeledContent {
                    HStack {
                        Button(L("Değiştir…"), action: chooseFolder)
                        Button(L("Finder'da Aç"), action: openFolder)
                    }
                } label: {
                    EmptyView()
                }
                Toggle(L("Her ekran görüntüsünü bu klasöre otomatik kaydet"), isOn: Binding(
                    get: { settings.autoSave },
                    set: { settings.setAutoSave($0) }
                ))
            } footer: {
                footnote(L("""
                    Açıkken düzenleyicideki Kaydet (⌘S) aynı dosyayı çizimlerle günceller. Kapalıyken Kaydet, bu \
                    klasörde açılan kaydetme penceresini gösterir.
                    """))
            }

            Section {
                Picker(L("Biçim"), selection: Binding(
                    get: { settings.imageFormat },
                    set: { settings.setImageFormat($0) }
                )) {
                    ForEach(ImageFormat.available) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if settings.imageFormat.isLossy {
                    LabeledContent(L("Kalite")) {
                        HStack {
                            Slider(value: Binding(get: { settings.imageQuality },
                                                  set: { settings.setImageQuality($0) }),
                                   in: AppSettings.qualityRange)
                            Text(verbatim: AppLanguage.isEnglish ? "\(Int((settings.imageQuality * 100).rounded()))%" : "%\(Int((settings.imageQuality * 100).rounded()))")
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                        }
                        .frame(maxWidth: 260)
                    }
                }
                LabeledContent(L("Dosya adı")) {
                    TextField(L("Dosya adı"), text: Binding(
                        get: { settings.customFileNameTemplate },
                        set: { settings.setFileNameTemplate($0) }
                    ), prompt: Text(FileNameTemplate.defaultTemplate))
                    .labelsHidden()
                    .frame(maxWidth: 300)
                }
            } header: {
                Text(L("Dosya"))
            } footer: {
                footnote(L("Örnek: %@\nEtiketler: {tarih} {saat} {yıl} {ay} {gün}. Panoya her zaman PNG kopyalanır.",
                           "\(ImageExporter.defaultBaseName(for: .now)).\(settings.imageFormat.fileExtension)"))
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Hakkında

    private var about: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            VStack(spacing: 4) {
                Text(verbatim: "Yakala").font(.system(size: 26, weight: .bold, design: .rounded))
                Text(L("Sürüm %@", About.version)).foregroundStyle(.secondary)
            }
            Text(About.summary)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
                .fixedSize(horizontal: false, vertical: true)
            Link(About.creatorTitle, destination: About.creatorURL)
                .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func displayPath(_ url: URL) -> String {
        AppSettings.displayPath(url)
    }

    private func openKeyboardShortcuts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = L("Kayıt Klasörünü Seç")
        panel.prompt = L("Seç")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let folder = settings.saveFolder
        panel.directoryURL = FileManager.default.fileExists(atPath: folder.path)
            ? folder
            : folder.deletingLastPathComponent()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.setSaveFolder(url)
    }

    private func openFolder() {
        do {
            try FileManager.default.createDirectory(at: settings.saveFolder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(settings.saveFolder)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
