//
//  ESignSourceCardView.swift
//  LiveContainerSwiftUI
//
//  One source card: header, announcement, built-in category filter, price
//  filter and the app banner list. Layout follows the reference source UI.
//

import SwiftUI
import UIKit
import Foundation

struct ESignSourceCardView: View {
    @ObservedObject var store: ESignSourcesStore
    let entry: ESignSourcesStore.Entry

    var onRefresh: () -> Void
    var onEdit: () -> Void
    var onUnlock: () -> Void
    var onRemove: () -> Void
    var onInstall: (ESignApp) -> Void
    var onSelectApp: (ESignApp) -> Void
    var onToggleExpand: () -> Void

    private var apps: [ESignApp] {
        store.sortedApps(for: entry)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let announcement = entry.source?.announcement {
                announcementBlock(announcement)
            }
            if showsCategoryFilter {
                categoryChips
            }
            if showsPriceFilter {
                priceChips
            }
            if entry.isLocked || entry.needsUnlock {
                lockBanner
            }
            if let progress = entry.refreshProgress {
                refreshProgress(progress)
            }
            if let error = entry.error {
                errorBlock(error)
            } else if entry.isExpanded || !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                appList
            } else if entry.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("lc.sources.loading_apps".loc)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onToggleExpand) {
                HStack(spacing: 10) {
                    Image(systemName: entry.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    ESignRemoteIcon(url: entry.iconURL, size: 38, cornerRadius: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayName)
                            .font(.system(.title3).bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(entry.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let source = entry.source {
                                Text("lc.sources.count %@".localizeWithFormat("\(source.apps.count)"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if entry.isLoading {
                ProgressView()
            } else {
                Menu {
                    Button(action: onRefresh) {
                        Label("lc.sources.refresh".loc, systemImage: "arrow.clockwise")
                    }
                    if entry.isLocked || entry.needsUnlock {
                        Button(action: onUnlock) {
                            Label("lc.sources.unlock".loc, systemImage: "lock.open")
                        }
                    }
                    Button(action: onEdit) {
                        Label("lc.sources.edit".loc, systemImage: "pencil")
                    }
                    if let url = entry.url {
                        Button {
                            UIPasteboard.general.string = url.absoluteString
                        } label: {
                            Label("lc.sources.copy_url".loc, systemImage: "doc.on.doc")
                        }
                    }
                    Button(role: .destructive, action: onRemove) {
                        Label("lc.sources.delete".loc, systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .imageScale(.large)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Announcement

    private func announcementBlock(_ announcement: ESignAnnouncement) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "megaphone.fill")
                    .font(.caption)
                Text((announcement.title?.isEmpty == false ? announcement.title! : "lc.sources.announcement".loc))
                    .font(.caption).bold()
                Spacer()
                if let date = announcement.date {
                    Text(Self.dateFormatter.string(from: date))
                        .font(.caption2)
                }
            }
            Text(announcement.content)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color.orange)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
    }

    // MARK: - Filters

    private var showsCategoryFilter: Bool {
        guard let source = entry.source else { return false }
        return source.isESignStyle && !source.apps.isEmpty
    }

    private var showsPriceFilter: Bool {
        guard let source = entry.source, showsCategoryFilter else { return false }
        return source.hasPaidApps || source.apps.contains { $0.isLocked }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ESignCategory.allCases) { category in
                    ESignChip(title: category.titleKey.loc,
                              symbol: category.symbolName,
                              isSelected: entry.categorySelection == category) {
                        store.setCategory(category, for: entry.id)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private var priceChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ESignPriceFilter.allCases) { filter in
                    ESignChip(title: filter.titleKey.loc,
                              symbol: filter == .paid ? "creditcard" : (filter == .free ? "gift" : "line.3.horizontal.decrease"),
                              isSelected: entry.priceSelection == filter) {
                        store.setPriceFilter(filter, for: entry.id)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - Lock banner

    private var lockBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("lc.sources.locked".loc)
                    .font(.subheadline).bold()
                Text("lc.sources.locked_hint".loc)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onUnlock) {
                Text("lc.sources.unlock".loc)
                    .font(.footnote).bold()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.10)))
    }

    // MARK: - Progress / errors

    private func refreshProgress(_ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(entry.unlockState == .unlocking ? "lc.sources.unlocking".loc : "lc.sources.loading_apps".loc)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(value, 0), 1))
        }
    }

    private func errorBlock(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("lc.sources.section.error".loc)
                .font(.subheadline).bold()
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("lc.sources.refresh".loc, action: onRefresh)
                    .font(.footnote)
                if entry.isLocked || entry.needsUnlock {
                    Button("lc.sources.unlock".loc, action: onUnlock)
                        .font(.footnote)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
    }

    // MARK: - App list

    private var appList: some View {
        let items = apps
        return VStack(spacing: 10) {
            if items.isEmpty {
                Text(entry.categorySelection == .all && entry.priceSelection == .all
                     ? "lc.sources.no_apps".loc
                     : "lc.sources.filter_no_results".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let visible = Array(items.prefix(50))
                ForEach(visible) { app in
                    ESignAppRowView(app: app, onInstall: { onInstall(app) })
                        .onTapGesture { onSelectApp(app) }
                }
                if items.count > 50 {
                    Text("lc.sources.showing_count %@ %@".localizeWithFormat("\(visible.count)", "\(items.count)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
}

// MARK: - Chip

struct ESignChip: View {
    let title: String
    let symbol: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol).font(.caption2)
                }
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(isSelected
                                ? Color.accentColor.opacity(0.85)
                                : Color(uiColor: UIColor.tertiarySystemFill))
            )
            .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Remote icon

struct ESignRemoteIcon: View {
    let url: URL?
    var size: CGFloat = 60
    var cornerRadius: CGFloat = 12

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    private var placeholder: some View {
        ZStack {
            Color(uiColor: UIColor.secondarySystemBackground)
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.4))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - App row

struct ESignAppRowView: View {
    let app: ESignApp
    var onInstall: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ESignRemoteIcon(url: app.iconURL, size: 58, cornerRadius: 13)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 16)).bold()
                        .lineLimit(1)
                    if app.isLocked {
                        ESignBadge(text: "lc.sources.locked".loc, color: .orange)
                    }
                    if app.isPaid {
                        ESignBadge(text: "lc.sources.filter_paid".loc, color: .pink)
                    }
                }
                Text(metadataText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if let subtitle = app.subtitle ?? app.developer, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let size = app.sizeText {
                        Text(size)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 6)

            Button(action: onInstall) {
                Text(app.downloadURL == nil ? "lc.sources.unlock".loc : "lc.sources.download".loc)
                    .font(.footnote).bold()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16)
            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    private var metadataText: String {
        var parts: [String] = []
        if !app.version.isEmpty { parts.append(app.displayVersion) }
        if !app.bundleIdentifier.isEmpty { parts.append(app.bundleIdentifier) }
        if parts.isEmpty { parts.append(app.name) }
        return parts.joined(separator: " • ")
    }
}

struct ESignBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color))
    }
}
