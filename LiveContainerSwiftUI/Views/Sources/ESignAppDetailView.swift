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
    /// Reference `__showsAllVersions`.
    @State private var showsAllVersions = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    actionRow
                    metadataChips
                    if let download = app.downloadURL {
                        downloadLinkBlock(download)
                    }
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
                        infoBlock(title: "lc.sources.permissions".loc, content: permissions,
                                  symbol: "checkmark.shield")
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
            ESignRemoteIcon(url: app.iconURL, fallbackName: app.name, identity: app.bundleIdentifier, size: 88, cornerRadius: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(app.name)
                    .font(.title2.bold())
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
                        Image(systemName: "lock.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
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
                        .font(.body.bold())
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

    /// Reference shows the resolved download URL as its own metadata row with a copy
    /// action (`sources.download_url` + `app_detail.copy_download_link`).
    private func downloadLinkBlock(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("lc.sources.download_url".loc)
                .font(.headline)
            HStack(spacing: 8) {
                Text(url.absoluteString)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button {
                    UIPasteboard.general.string = url.absoluteString
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(Color(uiColor: UIColor.secondarySystemBackground)))
        }
    }

    private var versionHistory: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("lc.sources.version_history".loc)
                    .font(.headline)
                Spacer()
                if app.versions.count > Self.collapsedVersionCount {
                    Button(showsAllVersions ? "lc.sources.collapse".loc : "lc.sources.expand".loc) {
                        withAnimation(.easeInOut(duration: 0.15)) { showsAllVersions.toggle() }
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
            }
            ForEach(visibleVersions) { version in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(version.displayVersion.isEmpty ? version.version : version.displayVersion)
                            .font(.footnote.bold())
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
                        ESignScreenshotView(url: url)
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

    private func infoBlock(title: String, content: String, symbol: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(title).font(.headline)
            }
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
    private static let collapsedVersionCount = 3

    private var visibleVersions: [ESignAppVersion] {
        showsAllVersions ? app.versions : Array(app.versions.prefix(Self.collapsedVersionCount))
    }

    static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }
}

// MARK: - Screenshot

/// One screenshot with an explicit failure state and retry, mirroring the reference
/// `SourceScreenshotView{url, index, transitionPolicy, _reduceMotion, __state,
/// __retryToken}`: a failed load shows `sources.screenshot_retry` instead of a dead
/// placeholder.
struct ESignScreenshotView: View {
    let url: URL
    var height: CGFloat = 280
    var width: CGFloat = 150

    @State private var retryToken = 0

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure:
                ZStack {
                    Color(uiColor: UIColor.tertiarySystemFill)
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Button("lc.sources.screenshot_retry".loc) {
                            retryToken += 1
                        }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                    }
                }
            default:
                // Placeholder block instead of a spinner, matching the source list
                // skeletons.
                ZStack {
                    Color(uiColor: UIColor.tertiarySystemFill)
                    Image(systemName: "photo")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
            }
        }
        .id("\(url.absoluteString)#\(retryToken)")
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
