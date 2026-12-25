//
//  PreferencesSection.swift
//  TypeTide
//

import SwiftUI

enum PreferencesSection: String, CaseIterable, Identifiable {
    case general
    case behavior
    case appearance
    case llms
    case usage
    case prompts
    case language
    case shortcuts
    case skipApps
    case diagnostics
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("General")
        case .behavior: return tr("Behavior")
        case .appearance: return tr("Appearance")
        case .llms: return tr("LLMs")
        case .usage: return tr("Usage")
        case .prompts: return tr("Prompts")
        case .language: return tr("Language")
        case .shortcuts: return tr("Shortcuts")
        case .skipApps: return tr("Skip Apps")
        case .diagnostics: return tr("Diagnostics")
        case .about: return tr("About")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .behavior: return "wand.and.stars"
        case .appearance: return "circle.lefthalf.filled"
        case .llms: return "server.rack"
        case .usage: return "chart.bar.fill"
        case .prompts: return "text.quote"
        case .language: return "globe"
        case .shortcuts: return "keyboard.fill"
        case .skipApps: return "nosign"
        case .diagnostics: return "waveform.path.ecg"
        case .about: return "info.circle.fill"
        }
    }

    /// 侧栏彩色徽标的 tint（与各页面分区标题保持一致）
    var tint: Color {
        switch self {
        case .general: return .blue
        case .behavior: return .purple
        case .appearance: return .indigo
        case .llms: return .teal
        case .usage: return .mint
        case .prompts: return .orange
        case .language: return .green
        case .shortcuts: return .pink
        case .skipApps: return .red
        case .diagnostics: return .purple
        case .about: return .gray
        }
    }
}
