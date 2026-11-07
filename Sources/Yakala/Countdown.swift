import AppKit
import SwiftUI

/// Zamanlayıcılı yakalamada ekranın ortasında görünen geri sayım. Tıklamaları engellemez, odak çalmaz;
/// böylece kullanıcı sayarken menü açabilir ya da fareyle bir öğenin üzerine gelebilir.
@MainActor
enum Countdown {
    /// Sayım bitince döner; sayaç ekrandan kalkmış olur (yakalanan görüntüye girmez).
    static func run(seconds: Int) async {
        let state = CountdownState(remaining: seconds)
        let content = NSHostingView(rootView: CountdownView(state: state))
        let size = NSSize(width: 168, height: 168)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none // ekran görüntüsüne girmesin
        panel.contentView = content
        if let frame = NSScreen.underMouse?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }
        panel.orderFrontRegardless()

        for remaining in stride(from: seconds, to: 0, by: -1) {
            state.remaining = remaining
            try? await Task.sleep(for: .seconds(1))
        }
        panel.orderOut(nil)
        panel.close()
        // Pencere sunucusunun sayacı ekrandan silmesi için kısa bir bekleme.
        try? await Task.sleep(for: .milliseconds(120))
    }
}

@MainActor
@Observable
private final class CountdownState {
    var remaining: Int
    init(remaining: Int) { self.remaining = remaining }
}

private struct CountdownView: View {
    let state: CountdownState

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.55))
            Circle()
                .strokeBorder(Brand.gradient, lineWidth: 5)
            Text(verbatim: "\(state.remaining)")
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: state.remaining)
        }
        .frame(width: 140, height: 140)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
