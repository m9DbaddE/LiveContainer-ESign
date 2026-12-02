//
//  ESignSourcesView.swift
//  LiveContainerSwiftUI
//
//  The software source hub: source cards with announcement, built-in category and
//  price filters, dynamic pagination and the UDID/unlock entry points.
//

import SwiftUI
import UIKit
import Foundation

struct ESignSourcesView: View {

    @ObservedObject private var store = ESignSourcesStore.shared

    @EnvironmentObject private var sharedModel: SharedModel

    @State private var showingAddSheet = false
    @State private var editingEntry: ESignSourcesStore.Entry?
    @State private var unlockEntry: ESignSourcesStore.Entry?
    @State private var detailApp: ESignApp?
    @State private var showingFilterSheet = false
    @State private var showingSortSheet = false
    @State private var showingManage = false
    @State private var showingDeviceSheet = false
    /// Reference: `__showDeviceUDIDPrerequisite` + `__resumesUnlockAfterDeviceUDID`.
    /// Unlocking without a device UDID first opens the UDID editor, then resumes.
    @State private var pendingUnlockAfterUDID: ESignSourcesStore.Entry?
    @State private var pendingRemoval: ESignSourcesStore.Entry?
    @State private var pendingBatchRemoval: Set<String>?
    @State private var errorMessage: String?
    @State private var showingBrowseAll = false
    @State private var isViewAppeared = false
    @State private var installNotice: ESignApp?

    var body: some View {
        NavigationView {
            content
                .navigationTitle("lc.tabView.sources".loc)
                .toolbar { toolbar }
                .searchable(text: $store.searchQuery, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: Text("lc.sources.search_all_apps".loc))
                .safeAreaInset(edge: .bottom) {
                    if store.isSelectingSources {
                        batchSelectionBar
                    } else {
                        fixedActionArea
                    }
                }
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
            ESignSourceOrderSheet(store: store, isPresented: $showingSortSheet)
        }
        .sheet(isPresented: $showingManage) {
            ESignManageSourcesSheet(store: store, isPresented: $showingManage)
        }
        .sheet(isPresented: $showingDeviceSheet) {
            ESignDeviceSheet(store: store, isPresented: $showingDeviceSheet)
        }
        .sheet(isPresented: $showingBrowseAll) {
            ESignAllSourcesAppsView(store: store, isPresented: $showingBrowseAll, onInstall: { app in
                install(app: app)
            }, onUnlockSource: { app in
                // Reference `AllSourceAppsSheet.onUnlockSource`: close the merged list
                // and open that source's unlock flow.
                guard let entry = store.entries.first(where: { $0.source?.name == app.sourceIdentifier }) else { return }
                showingBrowseAll = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    requestUnlock(entry)
                }
            })
        }
        .alert("lc.common.error".loc, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(store.notice ?? "", isPresented: Binding(
            get: { store.notice != nil },
            set: { if !$0 { store.notice = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { store.notice = nil }
        }
        .alert("lc.sources.delete_confirm".loc, isPresented: Binding(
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
        .alert("lc.sources.delete_confirm".loc, isPresented: Binding(
            get: { pendingBatchRemoval != nil },
            set: { if !$0 { pendingBatchRemoval = nil } })
        ) {
            Button("lc.common.remove".loc, role: .destructive) {
                if let ids = pendingBatchRemoval {
                    store.removeSources(ids: ids)
                    store.endSourceSelection()
                }
                pendingBatchRemoval = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) { pendingBatchRemoval = nil }
        } message: {
            Text("lc.sources.selected_count %@"
                .localizeWithFormat("\(pendingBatchRemoval?.count ?? 0)"))
        }
        .alert("lc.sources.installRequiresUnlock".loc, isPresented: Binding(
            get: { installNotice != nil },
            set: { if !$0 { installNotice = nil } })
        ) {
            Button("lc.sources.unlock".loc) {
                if let app = installNotice,
                   let entry = store.entries.first(where: { candidate in
                       candidate.source?.apps.contains { $0.id == app.id } ?? false
                   }) {
                    requestUnlock(entry)
                }
                installNotice = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) { installNotice = nil }
        } message: {
            Text("lc.sources.unlockRequiredForApp".loc)
        }
        .onChange(of: showingDeviceSheet) { presented in
            guard !presented, let entry = pendingUnlockAfterUDID else { return }
            pendingUnlockAfterUDID = nil
            // Only resume when the user actually filled something in.
            guard !store.deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            unlockEntry = entry
        }
        .onAppear {
            // A finished in-app download is handed to the installer exactly like a
            // remote URL would be.
            ESignDownloadManager.shared.onCompleted = { url in
                notifyInstall(url)
            }
            // Rows mark apps that are already installed (reference state symbol).
            store.updateInstalledBundleIDs(sharedModel.apps.map { $0.bundleIdentifier })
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

    private static let topAnchorID = "sources-top"

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    Color.clear.frame(height: 1).id(Self.topAnchorID)
                    if store.entries.isEmpty {
                        emptyState
                    } else {
                        summaryChips(proxy)
                        if store.entries.allSatisfy({ $0.source == nil && $0.error != nil }) {
                            // Reference `SourceListContentView.onRetry`: an entirely failed
                            // list still offers a retry.
                            Button {
                                Task { await store.refreshAllSources() }
                            } label: {
                                Label("lc.sources.refresh_all".loc, systemImage: "arrow.clockwise.circle")
                                    .font(.footnote)
                            }
                            .buttonStyle(.bordered)
                        }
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
                                onUnlock: { requestUnlock(entry) },
                                onRemove: { pendingRemoval = entry },
                                onInstall: { app in install(app: app) },
                                onSelectApp: { app in detailApp = app },
                                onToggleExpand: { store.toggleExpanded(entry.id) },
                                onLoadMore: { store.loadMore(for: entry.id) },
                                isSelecting: store.isSelectingSources,
                                isSelected: store.selectedSourceIDs.contains(entry.id),
                                onToggleSelection: { store.toggleSourceSelection(entry.id) }
                            )
                            .onLongPressGesture {
                                store.beginSourceSelection(startingWith: entry.id)
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                .padding(.vertical)
            }
        }
    }

    private var emptyState: some View {
        // Reference `sourcesAreEmpty` renders the empty title and the add action; the
        // extra hint line was a local addition.
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("lc.sources.empty".loc)
                .font(.headline)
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

    private func summaryChips(_ proxy: ScrollViewProxy) -> some View {
        // Only the two page level totals live here; per source facts belong to the
        // card chips (reference `SourceMetadataChips`), and browse-all is one of the
        // fixed actions at the bottom.
        HStack(spacing: 10) {
            ESignStatChip(title: "lc.sources.sources_count".loc,
                          value: "\(store.entries.count)",
                          symbol: "books.vertical")
            ESignStatChip(title: "lc.sources.total_apps".loc,
                          value: "\(store.totalAppCount)",
                          symbol: "square.stack.3d.up")
            Spacer()
            // Reference `scrollToTopRequest`: jumping back to the first row.
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(Self.topAnchorID, anchor: .top)
                }
            } label: {
                Image(systemName: "arrow.up.to.line")
                    .font(.footnote)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("lc.sources.scroll_to_top".loc)
        }
        .padding(.horizontal)
    }

    private var partialFailureBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("lc.sources.refresh_all_partial".loc)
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

    /// Batch refresh progress with a cancel action, mirroring the reference
    /// `SourceRefreshProgressCard` (`catalog.batchOperation.progress` / `.cancel`).
    private var refreshProgressCard: some View {
        let total = max(store.entries.count, 1)
        let fraction = min(max(store.refreshAllProgress, 0), 1)
        let done = Int((fraction * Double(total)).rounded())
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("lc.sources.refresh_progress".loc)
                    .font(.caption)
                Spacer()
                Text("\(done)/\(total)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    store.cancelRefreshAll()
                } label: {
                    Text("lc.common.cancel".loc).font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
            ProgressView(value: fraction)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(done)/\(total)")
        .accessibilityHint("lc.sources.refresh_all_hint".loc)
    }

    // MARK: - Batch selection

    /// Reference `SourceBatchActionBar`: selected count, select all, batch refresh /
    /// export / delete and a way out of selection mode.
    private var batchSelectionBar: some View {
        let allSelected = !store.entries.isEmpty && store.selectedSourceIDs.count == store.entries.count
        return HStack(spacing: 6) {
            Button {
                if allSelected {
                    store.endSourceSelection()
                } else {
                    store.selectAllSources()
                }
            } label: {
                Text((allSelected ? "lc.sources.deselect_all" : "lc.sources.select_all").loc)
                    .font(.caption2)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)

            Text("lc.sources.selected_count %@".localizeWithFormat("\(store.selectedSourceIDs.count)"))
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button {
                Task { await store.refreshSources(ids: Array(store.selectedSourceIDs)) }
            } label: {
                batchIcon("arrow.clockwise", "lc.sources.refresh")
            }
            .buttonStyle(.plain)
            .disabled(store.selectedSourceIDs.isEmpty || store.isRefreshingAll)

            Button {
                UIPasteboard.general.string = store.exportSourceText(ids: store.selectedSourceIDs)
                store.notice = "lc.sources.exported_count %@"
                    .localizeWithFormat("\(store.selectedSourceIDs.count)")
            } label: {
                batchIcon("square.and.arrow.up", "lc.sources.export")
            }
            .buttonStyle(.plain)
            .disabled(store.selectedSourceIDs.isEmpty)

            Button(role: .destructive) {
                pendingBatchRemoval = store.selectedSourceIDs
            } label: {
                batchIcon("trash", "lc.common.remove")
            }
            .buttonStyle(.plain)
            .disabled(store.selectedSourceIDs.isEmpty)

            Button {
                store.endSourceSelection()
            } label: {
                Text("lc.common.done".loc)
                    .font(.caption2)
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func batchIcon(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15))
            .frame(maxWidth: .infinity)
            .accessibilityLabel(label.loc)
    }

    // MARK: - Fixed action area

    /// Bottom bar of the reference `SourceFixedActionArea`: browse all source apps,
    /// refresh every source, reorder the sources. Each action carries its hint.
    private var fixedActionArea: some View {
        HStack(spacing: 8) {
            fixedAction("lc.sources.browse_all_apps", "square.grid.2x2.fill",
                        hint: "lc.sources.browse_all_apps_hint",
                        enabled: !store.entries.isEmpty) {
                showingBrowseAll = true
            }
            fixedAction("lc.sources.refresh_all", "arrow.clockwise.circle",
                        hint: "lc.sources.refresh_all_hint",
                        enabled: !store.entries.isEmpty && !store.isRefreshingAll) {
                Task { await store.refreshAllSources() }
            }
            fixedAction("lc.sources.sort", "arrow.up.arrow.down.circle",
                        hint: "lc.sources.sort_hint",
                        enabled: store.entries.count > 1) {
                showingSortSheet = true
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func fixedAction(_ titleKey: String, _ symbol: String, hint: String,
                             enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 16))
                Text(titleKey.loc).font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .foregroundStyle(enabled ? Color.accentColor : Color.secondary.opacity(0.55))
        .accessibilityHint(hint.loc)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            // Reference keeps the button in place and disables it while refreshing
            // (isRefreshDisabled) instead of swapping it for a spinner.
            Button {
                Task { await store.refreshAllSources() }
            } label: {
                Label("lc.sources.refresh_all".loc, systemImage: "arrow.clockwise.circle")
            }
            .disabled(store.isRefreshingAll || store.entries.isEmpty)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showingDeviceSheet = true
                } label: {
                    Label("lc.sources.device_udid".loc, systemImage: "iphone.gen3")
                }
                Button {
                    showingManage = true
                } label: {
                    Label("lc.sources.manage".loc, systemImage: "list.bullet")
                }
                Button {
                    showingSortSheet = true
                } label: {
                    Label("lc.sources.sort".loc, systemImage: "arrow.up.arrow.down.circle")
                }
                Button {
                    showingFilterSheet = true
                } label: {
                    Label("lc.sources.filter".loc, systemImage: "line.3.horizontal.decrease.circle")
                }
                Button {
                    showingBrowseAll = true
                } label: {
                    Label("lc.sources.browse_all_apps".loc, systemImage: "square.grid.2x2.fill")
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

    /// Opens the unlock flow, first asking for the device UDID when it is still
    /// empty (reference: `__showDeviceUDIDPrerequisite`).
    private func requestUnlock(_ entry: ESignSourcesStore.Entry) {
        if store.deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingUnlockAfterUDID = entry
            showingDeviceSheet = true
        } else {
            unlockEntry = entry
        }
    }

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
                var resolvedApp = app
                resolvedApp.downloadURL = resolved
                ESignDownloadManager.shared.start(app: resolvedApp, sourceURL: app.downloadURL)
            }
            return
        }
        // Reference: the row owns the transfer (download / pause / resume / cancel)
        // and only hands the finished file to the installer.
        ESignDownloadManager.shared.start(app: app, sourceURL: app.downloadURL)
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
                Text(value).font(.footnote).fontWeight(.bold)
                Text(title).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(uiColor: UIColor.secondarySystemBackground)))
    }
}

// MARK: - Device UDID sheet

struct ESignDeviceSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    @State private var udid: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("lc.sources.device_udid_placeholder".loc, text: $udid)
                        .autocapitalization(.allCharacters)
                        .disableAutocorrection(true)
                        .textContentType(.none)
                        .focused($focused)
                        .font(.system(.footnote, design: .monospaced))
                    if !udid.isEmpty {
                        Button {
                            UIPasteboard.general.string = udid
                        } label: {
                            Label("lc.sources.copy_udid".loc, systemImage: "doc.on.doc")
                        }
                    }
                    Button(role: .destructive) {
                        udid = ""
                    } label: {
                        Text("lc.sources.clear_udid".loc)
                    }
                } header: {
                    Text("lc.sources.device_udid".loc)
                } footer: {
                    Text("lc.sources.device_udid_hint".loc)
                        .font(.caption2)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("lc.sources.device_udid".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.cancel".loc) { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("lc.common.save".loc) {
                        store.updateDeviceUDID(udid)
                        isPresented = false
                    }
                }
            }
            .onAppear {
                udid = store.deviceUDID
                focused = udid.isEmpty
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
