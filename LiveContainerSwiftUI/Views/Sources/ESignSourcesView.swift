//
//  ESignSourcesView.swift
//  LiveContainerSwiftUI
//
//  The software source hub. Layout, wording and interaction model replicate the
//  ESign-compatible source UI: source cards with header + announcement +
//  category chips + price filter + app banners, plus the unlock entry points.
//

import SwiftUI
import UIKit
import Foundation

struct ESignSourcesView: View {

    @StateObject private var store = ESignSourcesStore()

    @EnvironmentObject private var sharedModel: SharedModel

    @State private var showingAddSheet = false
    @State private var editingEntry: ESignSourcesStore.Entry?
    @State private var unlockEntry: ESignSourcesStore.Entry?
    @State private var detailApp: ESignApp?
    @State private var showingFilterSheet = false
    @State private var showingSortSheet = false
    @State private var pendingRemoval: ESignSourcesStore.Entry?
    @State private var errorMessage: String?
    @State private var showingBrowseAll = false
    @State private var showingManage = false
    @State private var isViewAppeared = false
    @State private var installNotice: ESignApp?

    var body: some View {
        NavigationView {
            content
                .navigationTitle("lc.tabView.sources".loc)
                .toolbar { toolbar }
                .searchable(text: $store.searchQuery, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: Text("lc.sources.search_all_apps".loc))
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(isPresented: $showingAddSheet) {
            ESignSourceAddSheet(store: store, isPresented: $showingAddSheet)
        }
        .sheet(item: $editingEntry) { entry in
            ESignSourceEditSheet(store: store, entryID: entry.id, isPresented: Binding(
                get: { editingEntry != nil },
                set: { if !$0 { editingEntry = nil } }))
        }
        .sheet(item: $unlockEntry) { entry in
            ESignUnlockSheet(store: store, entryID: entry.id, isPresented: Binding(
                get: { unlockEntry != nil },
                set: { if !$0 { unlockEntry = nil } }))
        }
        .sheet(item: $detailApp) { app in
            ESignAppDetailView(app: app, onInstall: { install(app: $0) })
        }
        .sheet(isPresented: $showingFilterSheet) {
            ESignFilterSheet(store: store, isPresented: $showingFilterSheet)
        }
        .sheet(isPresented: $showingSortSheet) {
            ESignSortSheet(store: store, isPresented: $showingSortSheet)
        }
        .sheet(isPresented: $showingBrowseAll) {
            ESignAllSourcesAppsView(store: store, isPresented: $showingBrowseAll) { app in
                install(app: app)
            }
        }
        .sheet(isPresented: $showingManage) {
            ESignManageSourcesSheet(store: store, isPresented: $showingManage)
        }
        .alert("lc.common.error".loc, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("lc.sources.removeConfirmation.title".loc, isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } })
        ) {
            Button("lc.common.remove".loc, role: .destructive) {
                if let pendingRemoval { store.removeSource(id: pendingRemoval.id) }
                pendingRemoval = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("lc.sources.removeConfirmation.message %@".localizeWithFormat(pendingRemoval?.displayName ?? ""))
        }
        .alert("lc.sources.installRequiresUnlock".loc, isPresented: Binding(
            get: { installNotice != nil },
            set: { if !$0 { installNotice = nil } })
        ) {
            Button("lc.sources.unlock".loc) {
                if let app = installNotice {
                    let entry = store.entries.first { candidate in
                        candidate.source?.apps.contains { $0.id == app.id } ?? false
                    }
                    unlockEntry = entry
                }
                installNotice = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) { installNotice = nil }
        } message: {
            Text("lc.sources.unlockRequiredForApp".loc)
        }
        .onAppear {
            if sharedModel.selectedTab == .sources {
                store.loadIfNeeded()
            }
            if !isViewAppeared {
                guard sharedModel.selectedTab == .sources, let link = sharedModel.deepLink else { return }
                sharedModel.deepLink = nil
                handleURL(url: link)
                isViewAppeared = true
            }
        }
        .onChange(of: sharedModel.selectedTab) { tab in
            if tab == .sources {
                store.loadIfNeeded()
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .sources, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }

    // MARK: - Content

    private var content: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if store.entries.isEmpty {
                    emptyState
                } else {
                    summaryChips
                    if store.isRefreshingAll {
                        refreshProgressCard
                    } else if store.lastRefreshFailureCount > 0 {
                        partialFailureBanner
                    }
                    ForEach(store.entries) { entry in
                        ESignSourceCardView(
                            store: store,
                            entry: entry,
                            onRefresh: { Task { await store.refreshSource(id: entry.id) } },
                            onEdit: { editingEntry = entry },
                            onUnlock: { unlockEntry = entry },
                            onRemove: { pendingRemoval = entry },
                            onInstall: { app in install(app: app) },
                            onSelectApp: { app in detailApp = app },
                            onToggleExpand: { store.toggleExpanded(entry.id) }
                        )
                        .padding(.horizontal)
                    }
                    recommendedSection
                }
            }
            .padding(.vertical)
        }
        .refreshable {
            await store.refreshAllSources()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("lc.sources.empty".loc)
                .font(.headline)
            Text("lc.sources.empty_hint".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showingAddSheet = true
            } label: {
                Label("lc.sources.add".loc, systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 40)
            .padding(.top, 4)
        }
        .padding()
        .frame(maxWidth: .infinity)
    }

    private var summaryChips: some View {
        HStack(spacing: 10) {
            ESignStatChip(title: "lc.sources.sources_count".loc,
                          value: "\(store.entries.count)",
                          symbol: "books.vertical")
            ESignStatChip(title: "lc.sources.total_apps".loc,
                          value: "\(store.totalAppCount)",
                          symbol: "square.stack.3d.up")
            Spacer()
            Button {
                showingBrowseAll = true
            } label: {
                Label("lc.sources.browse_all_apps".loc, systemImage: "magnifyingglass")
                    .font(.footnote)
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal)
    }

    private var partialFailureBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("lc.sources.partial_results".loc)
                .font(.caption)
            Spacer()
            Button {
                Task { await store.refreshAllSources() }
            } label: {
                Text("lc.sources.refresh".loc).font(.caption)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
        .padding(.horizontal)
    }

    private var refreshProgressCard: some View {
        let total = max(store.entries.count, 1)
        let done = store.entries.filter { !$0.isLoading }.count
        let fraction = Double(done) / Double(total)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("lc.sources.refresh_progress".loc)
                    .font(.caption)
                Spacer()
                Text("\(done)/\(total)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(fraction, 0), 1))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
        .padding(.horizontal)
    }

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("lc.sources.recommended".loc)
                .font(.headline)
                .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(ESignSourcesStore.recommendedSources) { item in
                        Button {
                            Task {
                                if let error = await store.addSource(urlString: item.url) {
                                    errorMessage = error
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.name)
                                    .font(.subheadline).bold()
                                    .foregroundStyle(.primary)
                                Text(item.url)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if let notes = item.notes {
                                    Text(notes.loc)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(12)
                            .frame(width: 240, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16)
                                .fill(Color(uiColor: UIColor.secondarySystemBackground)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if store.isRefreshingAll {
                ProgressView()
            } else {
                Button {
                    Task { await store.refreshAllSources() }
                } label: {
                    Label("lc.sources.refresh_all".loc, systemImage: "arrow.clockwise")
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showingManage = true
                } label: {
                    Label("lc.sources.manage".loc, systemImage: "list.bullet")
                }
                Button {
                    showingSortSheet = true
                } label: {
                    Label("lc.sources.sort".loc, systemImage: "arrow.up.arrow.down")
                }
                Button {
                    showingFilterSheet = true
                } label: {
                    Label("lc.sources.filter".loc, systemImage: "line.3.horizontal.decrease.circle")
                }
                Button {
                    showingBrowseAll = true
                } label: {
                    Label("lc.sources.browse_all_apps".loc, systemImage: "square.grid.2x2")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showingAddSheet = true
            } label: {
                Label("lc.sources.add".loc, systemImage: "plus")
            }
        }
    }

    // MARK: - Actions

    private func install(app: ESignApp) {
        guard let url = app.downloadURL else {
            if app.isLocked || app.isPaid {
                installNotice = app
            } else {
                errorMessage = "lc.sources.no_download_url".loc
            }
            return
        }
        if url.pathExtension.lowercased() == "plist" {
            Task {
                guard let resolved = await ESignLoader.resolveManifest(url) else {
                    errorMessage = "lc.sources.err_parse_failed".loc
                    return
                }
                notifyInstall(resolved)
            }
            return
        }
        notifyInstall(url)
    }

    private func notifyInstall(_ url: URL) {
        withAnimation {
            sharedModel.selectedTab = .apps
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NotificationCenter.default.post(name: NSNotification.InstallAppNotification, object: ["url": url])
        }
    }

    private func handleURL(url: URL) {
        guard url.host?.lowercased() == "source" else { return }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        guard let sourceURL = components.queryItems?.first(where: { $0.name.lowercased() == "url" })?.value,
              !sourceURL.isEmpty else { return }
        Task {
            if let error = await store.addSource(urlString: sourceURL) {
                errorMessage = error
            }
        }
    }
}

// MARK: - Stat chip

struct ESignStatChip: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.footnote).bold()
                Text(title).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(uiColor: UIColor.secondarySystemBackground)))
    }
}
