//
//  ESignSourceCardView.swift
//  LiveContainerSwiftUI
//
//  One source card: header, announcement, built-in category filter, price filter
//  and the paginated app banner list (rows are only materialised as the user
//  scrolls).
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
    var onLoadMore: () -> Void
    /// Reference `SourceRow.isSelecting / isSelected / onToggleSelection`.
    var isSelecting: Bool = false
    var isSelected: Bool = false
    var onToggleSelection: () -> Void = {}

    @State private var announcementExpanded = false
    @State private var showsAllNews = false
    @State private var didRequestInitialUnlock = false
    /// Search scoped to this source's list.
    @State private var appSearchText = ""
    /// Reference `_sourceNewsCarouselHeight`: the carousel keeps a fixed, scalable
    /// height so expanding the news block never shifts the rows below it.
    @ScaledMetric(relativeTo: .caption2) private var newsCarouselHeight: CGFloat = 96

    private var apps: [ESignApp] {
        store.sortedApps(for: entry)
    }

    /// Per-source search on top of the sorted list (reference `SourceAppsSheet`
    /// carries its own search field).
    private var filteredApps: [ESignApp] {
        let query = appSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return apps }
        return apps.filter { $0.matches(query: query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            metadataChips
            if let announcement = entry.source?.announcement {
                announcementBlock(announcement)
            }
            if let news = entry.source?.news, !news.isEmpty {
                newsBlock(news)
            }
            if let format = entry.source?.format, !format.isBrowsable {
                webSourceNotice(format)
            }
            if isBrowsable, showsCategoryFilter {
                categoryChips
            }
            if isBrowsable, showsPriceFilter {
                priceChips
            }
            if let progress = entry.refreshProgress,
               entry.unlockState == .unlocking || entry.unlockState == .restoring {
                refreshProgress(progress)
            }
            if let error = entry.error {
                errorBlock(error)
            } else if isBrowsable, entry.isExpanded || isSearching {
                if entry.source == nil {
                    // Nothing to show yet: a skeleton keeps the card shape stable.
                    ESignSourceSkeleton()
                } else {
                    appList
                }
            } else if isBrowsable, entry.isLoading, entry.source == nil {
                ESignSourceSkeleton()
            }
        }
        .onChange(of: entry.isExpanded) { expanded in
            // Reference: `opensUnlockWhenReady` + `__hasPresentedInitialUnlock` -
            // opening a source that still needs an unlock asks for it once.
            guard expanded, entry.needsUnlock, !didRequestInitialUnlock else { return }
            didRequestInitialUnlock = true
            onUnlock()
        }
    }

    private var isSearching: Bool {
        !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Web catalogs / external installer sources have no app list of their own.
    private var isBrowsable: Bool {
        entry.source?.format.isBrowsable ?? true
    }

    private func webSourceNotice(_ format: ESignSourceFormat) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: format.symbolName).font(.caption)
            VStack(alignment: .leading, spacing: 3) {
                if let badgeKey = format.badgeKey {
                    Text(badgeKey.loc).font(.caption.bold())
                }
                Text("lc.sources.external_installer_source".loc)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let url = entry.url {
                Button {
                    UIApplication.shared.open(url)
                } label: {
                    Text("lc.sources.open_link".loc).font(.caption2.bold())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Color.secondary)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.10)))
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: isSelecting ? onToggleSelection : onToggleExpand) {
                HStack(spacing: 10) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.footnote)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .frame(width: 12)
                    } else {
                        Image(systemName: entry.isExpanded ? "chevron.down" : "chevron.right")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                    }
                    ESignRemoteIcon(url: entry.iconURL, fallbackName: entry.displayName, identity: entry.stored.url, size: 38, cornerRadius: 9)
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
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSelecting
                                ? (isSelected ? "lc.sources.selected_count %@".localizeWithFormat("1")
                                              : entry.displayName)
                                : entry.displayName)

            Spacer()

            // Reference `SourceAppsSheet` closes with a Done action; the inline card
            // exposes the same affordance while expanded.
            if entry.isExpanded, !isSelecting {
                Button(action: onToggleExpand) {
                    Text("lc.common.done".loc)
                        .font(.footnote.bold())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }

            // Reference `SourceRow` expresses the locked state as a trailing action
            // with `lock.circle.fill` instead of a full width banner.
            if entry.isLocked || entry.needsUnlock {
                Button(action: onUnlock) {
                    Image(systemName: "lock.circle.fill")
                        .imageScale(.large)
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("lc.sources.unlock".loc)
            }

            // The overflow menu (refresh / unlock / sort / edit / export / delete) must
            // stay reachable while the catalog is loading: a 20k entry source spends a
            // long time in this state, and swapping the menu for a spinner left the
            // user with no way to sort or refresh. The loading state itself is shown by
            // the skeleton rows below, not by a spinner here.
            Menu {
                    Button(action: onRefresh) {
                        Label("lc.sources.refresh".loc, systemImage: "arrow.clockwise")
                    }
                    if entry.isLocked || entry.needsUnlock {
                        Button(action: onUnlock) {
                            Label("lc.sources.unlock".loc, systemImage: "lock.open")
                        }
                    }
                    Menu {
                        ForEach(ESignSortMode.allCases) { mode in
                            Button {
                                store.setSortMode(mode, for: entry.id)
                            } label: {
                                if entry.sortMode == mode {
                                    Label(mode.titleKey.loc, systemImage: "checkmark")
                                } else {
                                    Text(mode.titleKey.loc)
                                }
                            }
                        }
                        Divider()
                        Button {
                            store.setSortAscending(!entry.sortAscending, for: entry.id)
                        } label: {
                            Label("lc.sources.sort_ascending".loc,
                                  systemImage: entry.sortAscending ? "arrow.up" : "arrow.down")
                        }
                    } label: {
                        Label("lc.sources.sort".loc, systemImage: "arrow.up.arrow.down")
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
                        Button {
                            UIPasteboard.general.string = store.exportSourceText(ids: [entry.id])
                        } label: {
                            Label("lc.sources.export".loc, systemImage: "square.and.arrow.up")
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

    // MARK: - Metadata chips

    /// Mirrors `SourceMetadataChips{appCount, totalSize, refreshedAt}`. The reference
    /// always renders the three chips (`SourceMetadataFullChip`); a fact that is not
    /// known yet shows a placeholder so the row does not reflow once it arrives.
    private var metadataChips: some View {
        let appCount = entry.source?.apps.count ?? 0
        let totalSize = store.totalSize(for: entry)
        return HStack(spacing: 6) {
            metadataChip(icon: "square.stack.3d.up.fill",
                         text: appCount > 0
                            ? "lc.sources.count %@".localizeWithFormat("\(appCount)")
                            : Self.placeholder)
            metadataChip(icon: "internaldrive.fill",
                         text: totalSize > 0
                            ? Self.sizeFormatter.string(fromByteCount: totalSize)
                            : Self.placeholder)
            metadataChip(icon: "clock.fill",
                         text: entry.lastUpdated.map { Self.dateFormatter.string(from: $0) }
                            ?? Self.placeholder)
            Spacer(minLength: 0)
        }
    }

    private static let placeholder = "—"

    private func metadataChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2)
            Text(text).font(.caption2).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    // MARK: - Announcement

    /// Reference `SourceAnnouncementBlock.collapsedLineLimit`: the collapsed line
    /// count is a parameter so callers can tune it.
    private func announcementBlock(_ announcement: ESignAnnouncement,
                                   collapsedLineLimit: Int = 4) -> some View {
        let isLong = Self.isLongAnnouncement(announcement.content, lineLimit: collapsedLineLimit)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "megaphone.fill")
                    .font(.caption)
                Text(announcement.title?.isEmpty == false ? announcement.title! : "lc.sources.announcement".loc)
                    .font(.caption.bold())
                Spacer()
                if let date = announcement.date {
                    Text(Self.dateFormatter.string(from: date))
                        .font(.caption2)
                }
            }
            Text(announcement.content)
                .font(.caption)
                .lineLimit(announcementExpanded ? nil : collapsedLineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isLong {
                HStack(spacing: 4) {
                    Text(announcementExpanded ? "lc.sources.collapse".loc : "lc.sources.expand".loc)
                    Image(systemName: announcementExpanded ? "chevron.up" : "chevron.down")
                }
                .font(.caption2.bold())
            }
        }
        .foregroundStyle(Color.orange)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            guard isLong else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                announcementExpanded.toggle()
            }
        }
    }

    /// Rough "is longer than four lines" check - a few newlines or a lot of text.
    /// Estimates the rendered line count instead of comparing raw character counts:
    /// each paragraph wraps at roughly `charactersPerLine` full width characters, and
    /// every paragraph costs at least one line. The reference measures the two heights
    /// with preference keys (`__fullTextHeight` / `__collapsedTextHeight`); this is the
    /// same decision without a second layout pass per card.
    static func isLongAnnouncement(_ content: String, lineLimit: Int = 4) -> Bool {
        let charactersPerLine = 22
        var lines = 0
        for paragraph in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let count = paragraph.count
            lines += max(1, Int((Double(count) / Double(charactersPerLine)).rounded(.up)))
            if lines > lineLimit { return true }
        }
        return false
    }

    // MARK: - News (structured `news` array)

    /// The reference keeps `news` as a first class list (`__showsAllNews`), separate
    /// from the flat `message` announcement. The first entry renders inline and the
    /// rest sit behind the disclosure row.
    private func newsBlock(_ news: [ESignNews]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard news.count > 1 else { return }
                withAnimation(.easeInOut(duration: 0.15)) { showsAllNews.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "newspaper.fill").font(.caption2)
                    Text(news.count > 1 ? "lc.sources.news".loc + " (\(news.count))" : "lc.sources.news".loc)
                        .font(.caption.bold())
                    Spacer(minLength: 0)
                    if news.count > 1 {
                        Image(systemName: showsAllNews ? "chevron.up" : "chevron.down").font(.caption2)
                    }
                }
                .foregroundStyle(Color.orange)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            newsRow(news[0])
            if showsAllNews {
                // Reference `_sourceNewsCarouselHeight` + `__showsAllNews`: the extra
                // entries are a horizontal carousel, not a stacked list.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(news.dropFirst())) { item in
                            newsRow(item)
                                .frame(width: 280)
                        }
                    }
                }
                .frame(height: newsCarouselHeight)
            }
        }
    }

    private func newsRow(_ item: ESignNews) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if item.imageURL != nil {
                ESignRemoteIcon(url: item.imageURL, fallbackName: item.title ?? "", identity: item.id, size: 34, cornerRadius: 8)
            }
            VStack(alignment: .leading, spacing: 3) {
                if let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty, title != item.caption {
                    Text(title).font(.caption.bold())
                }
                if let caption = item.caption?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !caption.isEmpty {
                    Text(caption)
                        .font(.caption2)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let date = item.date {
                    Text(Self.dateFormatter.string(from: date))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let url = item.url {
                Link(destination: url) {
                    Image(systemName: "chevron.right").font(.caption2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.08)))
    }

    // MARK: - Filters

    private var showsCategoryFilter: Bool {
        guard let source = entry.source else { return false }
        return !source.apps.isEmpty
    }

    private var showsPriceFilter: Bool {
        guard let source = entry.source, showsCategoryFilter else { return false }
        return source.hasPaidApps || source.hasLockedApps
    }

    /// Reference `SourceSegmentedControl`: equal segments with a sliding indicator,
    /// not a horizontal run of pills.
    private var categoryChips: some View {
        let categories: [ESignCategory] = [.all]
            + (entry.source?.categoriesInUse.filter { $0 != .all } ?? [])
        return ESignSegmentedControl(
            items: categories,
            title: { $0.titleKey.loc },
            selection: Binding(
                get: { entry.categorySelection },
                set: { store.setCategory($0, for: entry.id) }
            )
        )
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

    /// The source level lock state is a trailing action in the header now
    /// (reference `SourceRow` + `lock.circle.fill`); no banner is rendered.

    // MARK: - Progress / errors

    private var progressLabel: String {
        switch entry.unlockState {
        case .unlocking: return "lc.sources.unlocking".loc
        case .restoring: return "lc.sources.restoring_unlock".loc
        default: return "lc.sources.loading_apps".loc
        }
    }

    private func refreshProgress(_ value: Double) -> some View {
        // Only unlock operations keep this strip: they need a label ("unlocking…").
        // A plain catalog load shows the skeleton rows instead of a second spinner.
        VStack(alignment: .leading, spacing: 4) {
            Text(progressLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
            ProgressView(value: min(max(value, 0), 1))
        }
    }

    private func errorBlock(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("lc.sources.section.error".loc)
                .font(.subheadline.bold())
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

    // MARK: - App list (dynamic pagination)

    private var appList: some View {
        let items = filteredApps
        let visibleCount = min(entry.visibleCount, items.count)
        return LazyVStack(spacing: 10) {
            // Reference `SourceAppsSheet` is a page with its own search; the inline
            // card keeps that affordance at the top of the list. Sorting sits next to
            // it so it is reachable without opening the overflow menu.
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("lc.sources.search_sources".loc, text: $appSearchText)
                        .font(.caption)
                        .textFieldStyle(.plain)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    if !appSearchText.isEmpty {
                        Button {
                            appSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(Color(uiColor: UIColor.secondarySystemBackground)))

                Menu {
                    ForEach(ESignSortMode.allCases) { mode in
                        Button {
                            store.setSortMode(mode, for: entry.id)
                        } label: {
                            if entry.sortMode == mode {
                                Label(mode.titleKey.loc, systemImage: "checkmark")
                            } else {
                                Text(mode.titleKey.loc)
                            }
                        }
                    }
                    Divider()
                    Button {
                        store.setSortAscending(!entry.sortAscending, for: entry.id)
                    } label: {
                        Label("lc.sources.sort_ascending".loc,
                              systemImage: entry.sortAscending ? "arrow.up" : "arrow.down")
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 31)
                        .background(RoundedRectangle(cornerRadius: 10)
                            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
                }
                .accessibilityLabel("lc.sources.sort".loc)
            }
            if items.isEmpty {
                Text(entry.categorySelection == .all && entry.priceSelection == .all
                     ? "lc.sources.no_apps".loc
                     : "lc.sources.filter_no_results".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(items.prefix(visibleCount)) { app in
                    ESignAppRowView(
                        app: app,
                        onInstall: { onInstall(app) },
                        onDetail: { onSelectApp(app) },
                        onPause: { ESignDownloadManager.shared.pause(app.id) },
                        onResume: { ESignDownloadManager.shared.resume(app.id) },
                        onCancel: { ESignDownloadManager.shared.cancel(app.id) },
                        isInstalled: !app.bundleIdentifier.isEmpty
                            && store.installedBundleIDs.contains(app.bundleIdentifier)
                    )
                        .onTapGesture { onSelectApp(app) }
                }
                Text("lc.sources.showing_count %@ %@".localizeWithFormat("\(visibleCount)", "\(items.count)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if visibleCount < items.count {
                    // Visible button as a fallback, plus automatic loading when the
                    // row scrolls into view. The id makes SwiftUI recreate it after
                    // every page so onAppear fires again for the next page.
                    Button(action: onLoadMore) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle")
                            Text("lc.sources.load_more".loc)
                            Text("(+\(min(ESignSourcesStore.pageSize, items.count - visibleCount)))")
                                .font(.caption2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12)
                            .fill(Color(uiColor: UIColor.tertiarySystemFill)))
                    }
                    .buttonStyle(.plain)
                    .id("load-more-\(visibleCount)-\(items.count)")
                    .onAppear {
                        // Defer one turn of the run loop: mutating the store while the
                        // view is being built is what silently dropped the update.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: onLoadMore)
                    }
                }
            }
        }
    }

    static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    static var sizeFormatter: ByteCountFormatter {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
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

// MARK: - Remote icon (with generated fallback)

struct ESignRemoteIcon: View {
    let url: URL?
    var fallbackName: String = ""
    /// Source / bundle identity for the generated tile. Reference
    /// `SourceRowIconPresentation` keys artwork by `sourceURL`, so two entries with the
    /// same display name must not end up with the same placeholder colour.
    var identity: String = ""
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

    /// Sources in the wild ship entries without an icon URL. Instead of a generic
    /// placeholder, draw a stable coloured tile with the first character, mirroring
    /// the reference client's generated artwork.
    private var placeholder: some View {
        let letter = Self.initial(for: fallbackName)
        let seed = identity.isEmpty ? fallbackName : "\(fallbackName)#\(identity)"
        let colors = Self.gradient(for: seed.isEmpty ? "LiveContainer" : seed)
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(letter)
                .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.95))
                .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
        }
    }

    static func initial(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    static func gradient(for name: String) -> [Color] {
        var hash: UInt32 = 2166136261
        for byte in name.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16777619
        }
        let hue = Double(hash % 360) / 360.0
        let base = Color(hue: hue, saturation: 0.55, brightness: 0.72)
        let darker = Color(hue: hue, saturation: 0.65, brightness: 0.55)
        return [base, darker]
    }
}

// MARK: - App row

struct ESignAppRowView: View {
    let app: ESignApp
    var onInstall: () -> Void
    var onDetail: () -> Void = {}
    var onPause: () -> Void = {}
    var onResume: () -> Void = {}
    var onCancel: () -> Void = {}
    /// Reference row state: `checkmark.circle.fill` when this bundle id is installed.
    var isInstalled: Bool = false

    /// Only the visible rows subscribe, so progress updates do not redraw the whole
    /// card (and never the whole catalog).
    @ObservedObject private var downloads = ESignDownloadManager.shared

    private var download: ESignDownloadManager.Download? { downloads.downloads[app.id] }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ESignRemoteIcon(url: app.iconURL, fallbackName: app.name, identity: app.bundleIdentifier, size: 58, cornerRadius: 13)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    if app.isLocked {
                        Image(systemName: "lock.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        ESignBadge(text: "lc.sources.locked".loc, color: .orange)
                    }
                    if isInstalled {
                        // Reference `SourceAppRow` state symbol for an installed app.
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .accessibilityLabel("lc.sources.installed".loc)
                    }
                    if app.isPaid {
                        ESignBadge(text: (app.isPaidBySource ? "lc.sources.filter_paid_section" : "lc.sources.filter_paid").loc,
                                   color: .pink)
                    }
                    if app.category != .all {
                        ESignBadge(text: app.category.titleKey.loc, color: .blue)
                    }
                    if app.isLanZouCloud {
                        ESignBadge(text: "lc.sources.lanzou".loc, color: .green)
                    }
                }
                // Reference `SourceAppFactRow{facts, sourceName}`: version / size /
                // date / category are chips with an icon, not one run of text.
                HStack(spacing: 5) {
                    if !app.version.isEmpty {
                        factChip("tag", app.displayVersion)
                    }
                    if let size = app.sizeText {
                        factChip("internaldrive", size)
                    }
                    if let date = app.updateDate {
                        factChip("clock", Self.dateFormatter.string(from: date))
                    }
                    if app.category != .all {
                        factChip("square.grid.2x2", app.category.titleKey.loc)
                    }
                }
                if let subtitle = app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let developer = app.developer, !developer.isEmpty {
                    Text(developer)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            trailingControls
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16)
            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("source-app-\(app.id)")
        .accessibilityLabel(accessibilityText)
        .contextMenu {
            Button {
                onDetail()
            } label: {
                Label("lc.sources.app_detail".loc, systemImage: "info.circle")
            }
            if let url = app.downloadURL {
                Button {
                    UIPasteboard.general.string = url.absoluteString
                } label: {
                    Label("lc.sources.download_url".loc, systemImage: "doc.on.doc")
                }
            }
            if !app.bundleIdentifier.isEmpty {
                Button {
                    UIPasteboard.general.string = app.bundleIdentifier
                } label: {
                    Label("lc.sources.bundle_id".loc, systemImage: "doc.on.doc")
                }
            }
        }
    }

    static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    /// Reference `SourceAppRow` action states: download / pause / resume / cancel,
    /// driven by `SourceAppDrawingActionIntent`.
    @ViewBuilder
    private var trailingControls: some View {
        switch download?.state {
        case .downloading:
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: max(0.02, download?.progress ?? 0))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "pause.fill").font(.system(size: 8, weight: .bold))
                }
                .frame(width: 26, height: 26)
                .contentShape(Circle())
                .onTapGesture { onPause() }
                .accessibilityLabel("lc.sources.pause_download".loc)

                rowIconButton("xmark", label: "lc.common.cancel") { onCancel() }
            }
        case .paused:
            HStack(spacing: 6) {
                rowIconButton("play.fill", label: "lc.sources.resume_download") { onResume() }
                rowIconButton("xmark", label: "lc.common.cancel") { onCancel() }
            }
        case .failed:
            rowIconButton("arrow.clockwise", label: "lc.sources.refresh") { onInstall() }
        default:
            // Every row downloads through the in-app queue regardless of the resolved
            // action kind: .ipa/.plist go straight in, and a page URL is still what
            // the user asked for.
            fallbackInstallButton
        }
    }

    private var fallbackInstallButton: some View {
        Button(action: onInstall) {
            Text(app.downloadURL == nil ? "lc.sources.unlock".loc : "lc.sources.download".loc)
                .font(.footnote.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.accentColor))
        }
        .buttonStyle(.plain)
    }

    private func rowIconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.loc)
    }

    private func factChip(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.caption2)
            Text(text).font(.caption2).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    /// Reference `SourceAppRow.primaryAccessibilityIdentifier` + the combined label
    /// built from the row facts.
    private var accessibilityText: String {
        var parts = [app.name]
        if !app.version.isEmpty { parts.append(app.displayVersion) }
        if let developer = app.developer, !developer.isEmpty { parts.append(developer) }
        if app.isLocked { parts.append("lc.sources.locked".loc) }
        return parts.joined(separator: ", ")
    }
}

/// Reference `SourceSegmentedControl`: equal width segments with a sliding indicator.
struct ESignSegmentedControl<Item: Hashable & Identifiable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item

    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { selection = item }
                } label: {
                    Text(title(item))
                        .font(.caption2.weight(selection == item ? .semibold : .regular))
                        .foregroundStyle(selection == item ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if selection == item {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(uiColor: UIColor.secondarySystemBackground))
                                    .matchedGeometryEffect(id: "segment", in: indicator)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == item ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Skeleton

/// Placeholder rows shown while a source is still being parsed. A 20k entry catalog
/// takes a while; a skeleton keeps the card shape stable and shows what is coming
/// instead of stacking spinners all over the screen.
struct ESignSourceSkeleton: View {
    var rowCount: Int = 4

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<rowCount, id: \.self) { index in
                ESignSkeletonRow(strength: index.isMultiple(of: 2) ? 1.0 : 0.75)
            }
        }
        .accessibilityLabel("lc.sources.loading_apps".loc)
    }
}

struct ESignSkeletonRow: View {
    var strength: Double = 1.0
    /// Inside a List the row already sits on a card, so the extra background is off.
    var showsBackground: Bool = true

    @State private var dim = false

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.10))
                .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 7) {
                bar(width: 132, height: 12)
                bar(width: 88, height: 9)
                HStack(spacing: 6) {
                    bar(width: 44, height: 13, radius: 7)
                    bar(width: 52, height: 13, radius: 7)
                    bar(width: 64, height: 13, radius: 7)
                }
            }

            Spacer(minLength: 0)

            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.primary.opacity(0.10))
                .frame(width: 76, height: 29)
        }
        .padding(10)
        .background {
            if showsBackground {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: UIColor.secondarySystemBackground))
            }
        }
        .opacity(dim ? strength * 0.55 : strength)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: dim)
        .onAppear { dim = true }
    }

    private func bar(width: CGFloat, height: CGFloat, radius: CGFloat = 4) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.primary.opacity(0.10))
            .frame(width: width, height: height)
    }
}

struct ESignBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color))
    }
}
