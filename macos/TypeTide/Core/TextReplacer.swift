//
//  TextReplacer.swift
//  TypeTide
//
//  原地替换：合成粘贴，保留撤销栈；用后还原剪贴板。
//

import AppKit

enum TextReplacer {
#if DEBUG
    /// XCTest seam for exercising the complete popup replacement flow without
    /// requiring a CI runner to hold a macOS Accessibility grant.
    @MainActor static var replacementOverride: ((String, Bool) async -> Void)?
#endif

    /// 用译文替换。selectAll=true 时先 ⌘A 全选（整框改写），否则直接粘到当前选区。
    /// `hasFocus` is asked right before each key press; false stops before anything is pasted.
    @MainActor
    @discardableResult
    static func replace(with text: FormattedText, selectAll: Bool, pasteboard pb: NSPasteboard = .general,
                        press: @MainActor (CGKeyCode) -> Bool = { Keyboard.press($0, command: true) },
                        hasFocus: @MainActor () -> Bool = { true }) async -> Bool {
        let start = ContinuousClock.now
        guard hasFocus() else {
            recordReplacement(outcome: "failure", start: start)
            return false
        }
#if DEBUG
        if let replacementOverride {
            await replacementOverride(text.plain, selectAll)
            recordReplacement(outcome: "success", start: start)
            return true
        }
#endif
        let saved = PasteboardHelper.snapshot(from: pb)

        text.write(to: pb)
        let changeCount = pb.changeCount

        if selectAll {
            guard hasFocus(), press(Keyboard.aKey) else {
                PasteboardHelper.restore(saved, to: pb, ifUnchangedSince: changeCount)
                recordReplacement(outcome: "failure", start: start)
                return false
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        guard hasFocus(), press(Keyboard.vKey) else {
            PasteboardHelper.restore(saved, to: pb, ifUnchangedSince: changeCount)
            recordReplacement(outcome: "failure", start: start)
            return false
        }

        // 等粘贴完成再还原剪贴板，避免还原把待粘贴内容覆盖掉
        try? await Task.sleep(nanoseconds: 150_000_000)
        PasteboardHelper.restore(saved, to: pb, ifUnchangedSince: changeCount)
        recordReplacement(outcome: "success", start: start)
        return true
    }

    private static func recordReplacement(outcome: String, start: ContinuousClock.Instant) {
        let elapsed = start.duration(to: .now)
        let event = DiagnosticEvent(
            name: .replacement,
            outcome: outcome,
            totalMilliseconds: elapsed.milliseconds
        )
        Task { await LocalDiagnostics.shared.record(event) }
    }
}

extension Duration {
    var milliseconds: Int {
        let parts = components
        return Int(parts.seconds * 1_000) + Int(parts.attoseconds / 1_000_000_000_000_000)
    }
}
