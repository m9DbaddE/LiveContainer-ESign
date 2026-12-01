//
//  ESignAppDetailView.swift
//  LiveContainerSwiftUI
//
//  App detail sheet: icon header, action buttons, metadata chips, screenshot
//  strip and description. Mirrors the reference "App Detail" screen.
//

import SwiftUI
import UIKit
import Foundation

struct ESignAppDetailView: View {

    let app: ESignApp
    var onInstall: (ESignApp) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    actionRow
                    metadataChips
                    if app.versions.count > 1 {
                        versionHistory
                    }
                    if !app.screenshotURLs.isEmpty {
                        screenshots
                    }
                    if let description = app.appDescription, !description.isEmpty {
                        descriptionBlock(description)
                    }
                    identifierBlock
                    if let permissions = app.permissions, !permissions.isEmpty {
                        infoBlock(title: "lc.sources.permissions".loc, content: permissions)
                    }
                }
                .padding()
            }
            .navigationTitle("lc.sources.app_detail".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("lc.common.close".loc) { dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ESignRemoteIcon(url: app.iconURL, size: 88, cornerRadius: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(app.name)
                    .font(.title2).bold()
                    .fixedSize(horizontal: false, vertical: true)
                if let developer = app.developer, !developer.isEmpty {
                    Text(developer)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let subtitle = app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if !app.version.isEmpty {
                        ESignBadge(text: app.displayVersion, color: Color.accentColor)
                    }
                    if app.isLocked {
                        ESignBadge(text: "lc.sources.locked".loc, color: .orange)
                    }
                    if app.isPaid {
                        ESignBadge(text: "lc.sources.filter_paid".loc, color: .pink)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var actionRow: some View {
        VStack(spacing: 8) {
            Button {
                onInstall(app)
                dismiss()
            } label: {
                HStack {
                    Image(systemName: app.downloadURL == nil ? "lock.open" : "arrow.down.circle.fill")
                    Text(app.downloadURL == nil ? "lc.sources.unlock".loc : "lc.sources.download".loc)
                        .bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                if let codeURL = app.codeURL {
                    Link(destination: codeURL) {
                        Label("lc.sources.get_code".loc, systemImage: "key")
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 12)
                                .fill(Color(uiColor: UIColor.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                }
                if let payURL = app.payURL {
                    Link(destination: payURL) {
                        Label("lc.sources.filter_paid".loc, systemImage: "creditcard")
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 12)
                                .fill(Color(uiColor: UIColor.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                }
                if let download = app.downloadURL {
                    Link(destination: download) {
                        Label("lc.sources.open_link".loc, systemImage: "safari")
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 12)
                                .fill(Color(uiColor: UIColor.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var metadataChips: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("lc.sources.metadata".loc)
                .font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], alignment: .leading, spacing: 8) {
                if let size = app.sizeText {
                    metadataItem(title: "lc.sources.file_size".loc, value: size)
                }
                if !app.version.isEmpty {
                    metadataItem(title: "lc.sources.version".loc, value: app.version)
                }
                if let date = app.updateDate {
                    metadataItem(title: "lc.sources.update_date".loc, value: Self.dateFormatter.string(from: date))
                }
                if let minOS = app.minOSVersion, !minOS.isEmpty {
                    metadataItem(title: "lc.sources.min_os".loc, value: minOS)
                }
                if let raw = app.rawCategory, !raw.isEmpty {
                    metadataItem(title: "lc.sources.filter_category".loc, value: raw)
                }
                metadataItem(title: "lc.sources.source".loc, value: app.sourceIdentifier)
            }
        }
    }

    private func metadataItem(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
    }

    private var versionHistory: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("lc.sources.version_history".loc)
                .font(.headline)
            ForEach(Array(app.versions.prefix(12))) { version in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(version.displayVersion.isEmpty ? version.version : version.displayVersion)
                            .font(.footnote).bold()
                        HStack(spacing: 6) {
                            if let date = version.releaseDate {
                                Text(Self.dateFormatter.string(from: date))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let size = version.sizeText {
                                Text(size)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                    if let url = version.downloadURL {
                        Link(destination: url) {
                            Image(systemName: "arrow.down.circle")
                                .foregroundStyle(.tint)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(Color(uiColor: UIColor.secondarySystemBackground)))
            }
        }
    }

    private var screenshots: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("lc.sources.screenshots".loc)
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(app.screenshotURLs.enumerated()), id: \.offset) { _, url in
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            default:
                                ZStack {
                                    Color(uiColor: UIColor.tertiarySystemFill)
                                    Image(systemName: "photo").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(width: 150, height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
    }

    private func descriptionBlock(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("lc.sources.description".loc)
                .font(.headline)
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func infoBlock(title: String, content: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(content)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
        }
    }

    private var identifierBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("lc.sources.bundle_id".loc).font(.headline)
            HStack {
                Text(app.bundleIdentifier.isEmpty ? "lc.sources.unknown_app".loc : app.bundleIdentifier)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button {
                    UIPasteboard.general.string = app.bundleIdentifier
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }
static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }
}
