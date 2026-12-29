#if DEBUG
import AppKit
import SwiftUI

/// Development only: `--demo short|long|sequence|loading|error|warning|apple|rich|rich-stream|symbols|symbols-rich|notes|icon|prompts|llms|appearance --backdrop white|black|purple|colors|pdf [--dark|--system] [--switch] [--pinned]`
/// shows the real popup over its own backdrop window, for screenshots.
@MainActor
enum PopupDemo {
    private static var backdrop: NSWindow?

    static func runIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard let state = value("--demo") else { return }
        let isDark = arguments.contains("--dark")
        (arguments.contains("--system") ? AppAppearance.system : isDark ? .dark : .light).apply()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard let bar = NSApp.windows.first(where: { $0.className.contains("StatusBar") }), let screen = NSScreen.screens.first else { return }
            print("MENUBAR \(Int(bar.frame.minX)),\(Int(screen.frame.maxY - bar.frame.maxY)),\(Int(bar.frame.width)),\(Int(bar.frame.height))")
            fflush(stdout)
        }
        // To see an open popup change.
        if arguments.contains("--switch") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                (isDark ? AppAppearance.light : .dark).apply()
            }
        }

        if ["prompts", "llms", "appearance"].contains(state) {
            let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 620, height: 760),
                                  styleMask: .titled, backing: .buffered, defer: false)
            window.level = .floating
            // Never the user's own settings.
            let store = UserDefaults(suiteName: "com.hansel.blyp.demo") ?? .standard
            window.contentView = switch state {
            case "llms": NSHostingView(rootView: LLMSettingsView())
            case "appearance": NSHostingView(rootView: AppearanceSettingsView().defaultAppStorage(store))
            default: NSHostingView(rootView: PromptsSettingsView())
            }
            window.orderFrontRegardless()
            backdrop = window
            let top = (NSScreen.screens.first?.frame.maxY ?? 0) - window.frame.maxY
            print("REGION 200,\(Int(top)),620,\(Int(window.frame.height))")
            fflush(stdout)
            return
        }

        // Never the user's own pin.
        AppSettings.pinStore = UserDefaults(suiteName: "com.hansel.blyp.demo") ?? .standard
        AppSettings.popupPin = nil

        let visible = NSScreen.main?.visibleFrame ?? .zero
        let area = NSRect(x: visible.midX - 280, y: visible.midY - 270, width: 560, height: 540)
        let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .floating
        window.contentView = NSHostingView(rootView: Backdrop(kind: value("--backdrop") ?? "white"))
        window.orderFrontRegardless()
        backdrop = window

        let anchor = NSRect(x: area.minX + 70, y: area.maxY - 50, width: 200, height: 20)
        if state == "icon" {
            SelectionIconWindow.shared.show(near: anchor, fallback: .zero) { _ in }
        }
        defer {
            // For screenshots: "x,y,w,h" with a top-left origin.
            let top = (NSScreen.screens.first?.frame.maxY ?? 0) - area.maxY
            print("REGION \(Int(area.minX)),\(Int(top)),\(Int(area.width)),\(Int(area.height))")
            fflush(stdout)
        }
        guard state != "icon" else { return }
        // Leave time to start a recording before the popup grows out of the icon.
        if arguments.contains("--expand") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                present(state, anchor: anchor, from: NSRect(x: anchor.maxX + 6, y: anchor.minY, width: 32, height: 32))
            }
        } else {
            present(state, anchor: anchor, from: nil)
        }
        if arguments.contains("--pinned") { PopupController.shared.togglePin() }
    }

    private static func present(_ state: String, anchor: NSRect, from icon: NSRect?) {
        let model = PopupController.shared.show(
            original: state.hasPrefix("symbols") ? "Let QN be the number of queries and x2 the square of x."
                : "Which storage mode should you use for Date and Product?", target: .vietnamese,
            anchor: anchor, onReplace: {}, dismissOnInteraction: false,
            expandingFrom: icon)
        model.onRetry = {}
        model.onPromptChange = { model.prompt = $0 }
        model.onProfileChange = { model.profile = $0 }
        if state != "apple" { model.profile = .init(id: "demo", name: "Gemini", kind: .openai, baseURL: "https://example.com", model: "m") }
        let sentence = "Mô hình tổng hợp gồm các bảng sau. Bộ lọc phải tải từ bộ nhớ đệm. "
        switch state {
        case "short": model.appendTranslation("Bạn nên dùng chế độ lưu trữ nào cho Date và Product?"); model.finishTranslation()
        case "sequence":
            // 20 texts in a pinned popup, to look for flicker.
            Task { @MainActor in
                for index in 1...20 {
                    let model = PopupController.shared.show(original: "Original \(index). " + sentence, target: .vietnamese, anchor: anchor, onReplace: {})
                    model.onPromptChange = { model.prompt = $0 }
                    model.onRetry = {}
                    try? await Task.sleep(for: .milliseconds(250))
                    model.appendTranslation("Bản dịch \(index). " + String(repeating: sentence, count: index % 6 + 1)); model.finishTranslation()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        case "long": model.appendTranslation(String(repeating: sentence, count: 30)); model.finishTranslation()
        case "warning":
            model.appendTranslation("Dual"); model.finishTranslation()
            model.warning = TranslationError.incompleteMessage
        case "apple":
            model.usesPrompt = false
            model.appendTranslation("Bạn nên dùng chế độ lưu trữ nào cho Date và Product?"); model.finishTranslation()
        case "rich", "rich-stream":
            model.isMarkdown = true
            let sample = """
                ## Chế độ lưu trữ

                Dùng **Dual** cho *Date* và `Product`, xem [tài liệu](https://example.com).

                1. Bước một
                2. Bước hai có dòng dài để kiểm tra phần thụt lề khi chữ phải xuống dòng trong bảng dịch
                    - Mục con
                        - Mục cháu

                > Trích dẫn ngắn

                | Bảng | Chế độ |
                | --- | --- |
                | Sales | DirectQuery |
                | Targets | Import |

                ```
                SELECT 1
                ```
                """
            if state == "rich" { model.appendTranslation(sample); model.finishTranslation() } else {
                Task { @MainActor in
                    for character in sample { model.appendTranslation(String(character)); try? await Task.sleep(for: .milliseconds(1)) }
                    model.finishTranslation()
                }
            }
        case "symbols":
            model.appendTranslation("Gọi $Q_N$ là số truy vấn và $x^2$ là bình phương của $x$. Khi đó $Q_{SQL} \\leq Q_N$, "
                + "còn $x_i^2 \\rightarrow \\alpha$ với mọi $i$. Dòng này không có ký hiệu nào để so khoảng cách giữa các dòng. Giá vẫn là $5 và $10.")
            model.finishTranslation()
        case "notes":
            model.appendTranslation("Chúng tôi mở rộng kỹ thuật đánh chỉ mục" + FootnoteMarks.mark("9") + " của các hệ thống trước đây. Ý tưởng này cũng có trong tìm kiếm web."
                + FootnoteMarks.mark("10") + " Dòng này không có số nào để so khoảng cách giữa các dòng, và GPT4 hay MP3 vẫn như cũ.\n" + FootnoteMarks.mark("11") + "https://example.com/papers")
            model.finishTranslation()
        case "symbols-rich":
            model.isMarkdown = true
            model.appendTranslation("## Số truy vấn $Q_N$\n\n- Gọi **$Q_N$** là số truy vấn\n- và *$x^2$* là bình phương của $x$\n\n"
                + "| Ký hiệu | Nghĩa |\n| --- | --- |\n| $Q_{SQL}$ | Số truy vấn SQL |\n| `$Q_N$` | Code giữ nguyên |")
            model.finishTranslation()
        case "error": model.failTranslation("Can't reach Ollama. Start Ollama and verify 127.0.0.1:11434.")
        default: break
        }
    }

    private struct Backdrop: View {
        let kind: String
        var body: some View {
            switch kind {
            case "black": Color.black
            case "purple": Theme.accent
            case "pdf":
                Text(String(repeating: "The proposed technique reduces the number of queries that each analyst has to write by hand. "
                    + "We compare it with three earlier systems on the same workload. ", count: 14))
                    .font(.custom("Times New Roman", size: 13)).foregroundStyle(.black).multilineTextAlignment(.leading)
                    .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(.white)
            case "pink": Color(red: 0.98, green: 0.89, blue: 0.87)
            case "colors":
                ZStack {
                    LinearGradient(colors: [.red, .yellow, .green, .blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(String(repeating: "Background text 文字 ", count: 120)).font(.title2.bold()).foregroundStyle(.white)
                }
            default: Color.white.overlay(Text(String(repeating: "Background text 文字 ", count: 120)).foregroundStyle(.black))
            }
        }
    }
}
#endif
