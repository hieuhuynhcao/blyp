//
//  AboutView.swift
//  TypeTide
//
//  Created by eevv on 10/10/25.
//


import SwiftUI
import AppKit

struct AboutView: View {
    // 动态获取应用版本信息
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: TypeTideTheme.Spacing.large) {
            Spacer()

            // App Icon
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)

            // App Name and Version
            VStack(spacing: 8) {
                Text("Blyp")
                    .font(.title.weight(.bold))

                Text(appVersion)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Text("Select text to translate, or rewrite your own writing in place, in any app.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            VStack(spacing: 4) {
                Text("Based on TypeTide, © 2026 AtomSprout, MIT License.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Link("TypeTide on GitHub", destination: URL(string: "https://github.com/everettjf/typetide")!)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(TypeTideTheme.accent)
        .navigationTitle("About")
    }
}
