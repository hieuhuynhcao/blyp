//
//  AboutView.swift
//  TypeTide
//
//  Created by eevv on 10/10/25.
//


import SwiftUI
import AppKit

struct AboutView: View {
    @State private var showsLicense = false

    // 动态获取应用版本信息
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return tr("Version %@ (%@)", "\(version)", "\(build)")
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.large) {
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

            Text(tr("Select text to translate, or rewrite your own writing in place, in any app."))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            VStack(spacing: 4) {
                Text(tr("Based on TypeTide, © 2026 AtomSprout, MIT License."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Link(tr("TypeTide on GitHub"), destination: URL(string: "https://github.com/everettjf/typetide")!)
                Button(tr("View License")) { showsLicense = true }
                    .padding(.top, 8)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Theme.accent)
        .navigationTitle(tr("About"))
        .sheet(isPresented: $showsLicense) { LicenseView() }
    }
}

struct LicenseView: View {
    @Environment(\.dismiss) private var dismiss

    /// The repository's LICENSE file, copied into the app.
    static var text: String {
        Bundle.main.url(forResource: "LICENSE", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text(tr("License")).font(.headline)
            ScrollView {
                Text(verbatim: Self.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.large)
        .frame(width: 520, height: 420)
    }
}
