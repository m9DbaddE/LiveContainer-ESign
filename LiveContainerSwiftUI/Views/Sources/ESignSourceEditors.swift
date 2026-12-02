//
//  ESignSourceEditors.swift
//  LiveContainerSwiftUI
//
//  Add / edit / import sources, filter & sort sheets and the aggregated
//  "browse all source apps" screen.
//

import SwiftUI
import UIKit
import Foundation

// MARK: - Add

struct ESignSourceAddSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    @State private var urlText = ""
    @State private var nameText = ""
    @State private var importText = ""
    @State private var isAdding = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @FocusState private var urlFocused: Bool

    var body: some View {
        NavigationView {
            List {
                Section {
                    TextField("https://example.com/source.json", text: $urlText)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .focused($urlFocused)
                    TextField("lc.sources.name_placeholder".loc, text: $nameText)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Button {
                        Task { await add() }
                    } label: {
                        HStack {
                            if isAdding { ProgressView().controlSize(.small) }
                            Text("lc.sources.add".loc).font(.body.bold())
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isAdding || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("lc.sources.add".loc)
                } footer: {
                    Text("lc.sources.invalid_url".loc)
                        .font(.caption2)
                }

                Section {
                    TextEditor(text: $importText)
                        .frame(minHeight: 90)
                        .font(.system(.footnote, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Button {
                        Task { await importSources() }
                    } label: {
                        Text("lc.sources.import_action".loc)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(isAdding || importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("lc.sources.import".loc)
                } footer: {
                    Text("lc.sources.import_hint".loc)
                        .font(.caption2)
                }

            }
            .listStyle(.insetGrouped)
            .navigationTitle("lc.sources.add".loc)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.close".loc) { isPresented = false }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .alert("lc.common.error".loc, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("lc.sources.imported_count %@".localizeWithFormat(infoMessage ?? ""), isPresented: Binding(
            get: { infoMessage != nil },
            set: { if !$0 { infoMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { infoMessage = nil }
        }
        .onAppear { urlFocused = true }
    }

    private func add() async {
        isAdding = true
        defer { isAdding = false }
        if let error = await store.addSource(urlString: urlText, customName: nameText) {
            errorMessage = error
            return
        }
        isPresented = false
    }

    private func importSources() async {
        isAdding = true
        defer { isAdding = false }
        let count = await store.importSources(from: importText)
        if count == 0 {
            errorMessage = "lc.sources.import_empty".loc
            return
        }
        infoMessage = "\(count)"
        importText = ""
    }
}

// MARK: - Edit

struct ESignSourceEditSheet: View {
    @ObservedObject var store: ESignSourcesStore
    let entryID: String
    @Binding var isPresented: Bool

    @State private var urlText = ""
    @State private var nameText = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var entry: ESignSourcesStore.Entry? {
        store.entries.first { $0.id == entryID }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    TextField("lc.sources.url".loc, text: $urlText)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("lc.sources.name_placeholder".loc, text: $nameText)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                } header: {
                    Text("lc.sources.edit".loc)
                }

                if let entry {
                    Section {
                        HStack {
                            Text("lc.sources.count %@".localizeWithFormat("\(entry.appCount)"))
                            Spacer()
                            Text(entry.lastUpdated.map { Self.dateFormatter.string(from: $0) } ?? "-")
                                .foregroundStyle(.secondary)
                        }
                        if let unlock = entry.unlockRecord {
                            HStack {
                                Text("lc.sources.unlock".loc)
                                Spacer()
                                Text(unlock.isExpired ? "lc.sources.locked".loc : "lc.sources.unlocked".loc)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("lc.sources.metadata".loc)
                    }

                    Section {
                        Button(role: .destructive) {
                            store.removeSource(id: entryID)
                            isPresented = false
                        } label: {
                            Label("lc.sources.delete".loc, systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("lc.sources.edit".loc)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.cancel".loc) { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView().controlSize(.small) } else { Text("lc.common.save".loc) }
                    }
                    .disabled(isSaving)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            urlText = entry?.stored.url ?? ""
            nameText = entry?.stored.customName ?? ""
        }
        .alert("lc.common.error".loc, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        if store.normalizeURL(urlText.trimmingCharacters(in: .whitespacesAndNewlines)) == nil {
            errorMessage = "lc.sources.error.invalidUrl".loc
            return
        }
        await store.updateSource(id: entryID, urlString: urlText, customName: nameText)
        isPresented = false
    }
static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }
}

// MARK: - Filter

struct ESignFilterSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    var body: some View {
        NavigationView {
            List {
                Section {
                    Picker("lc.sources.filter_category".loc, selection: $store.browseCategory) {
                        ForEach(ESignCategory.allCases) { category in
                            Text(category.titleKey.loc).tag(category)
                        }
                    }
                    Picker("lc.sources.filter".loc, selection: $store.browsePrice) {
                        ForEach(ESignPriceFilter.allCases) { filter in
                            Text(filter.titleKey.loc).tag(filter)
                        }
                    }
                    Picker("lc.sources.sort".loc, selection: $store.sortMode) {
                        ForEach(ESignSortMode.allCases) { mode in
                            Text(mode.titleKey.loc).tag(mode)
                        }
                    }
                    Toggle("lc.sources.sort_ascending".loc, isOn: $store.sortAscending)
                } header: {
                    Text("lc.sources.browse_all_apps".loc)
                } footer: {
                    Text("lc.sources.filter_qnq_scope_notice".loc)
                        .font(.caption2)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("lc.sources.filter".loc)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.close".loc) { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("lc.common.reset".loc) {
                        store.browseCategory = .all
                        store.browsePrice = .all
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - Source order (reference: SourceSortSheet)

/// Drag the configured sources into a custom order and commit it on save. This is
/// the "排序" sheet in the reference; per-source app sorting lives in
/// `ESignFilterSheet` (`SourceAppsFilterSheet` in the reference).
struct ESignSourceOrderSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    @State private var orderedIDs: [String] = []
    @State private var didLoad = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(orderedIDs, id: \.self) { id in
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.secondary)
                            Text(name(for: id))
                                .lineLimit(1)
                        }
                    }
                    .onMove { indices, newOffset in
                        orderedIDs.move(fromOffsets: indices, toOffset: newOffset)
                    }
                } header: {
                    Text("lc.sources.sort".loc)
                } footer: {
                    Text("lc.sources.sort_hint".loc)
                        .font(.caption2)
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("lc.sources.sort".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.cancel".loc) { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("lc.common.save".loc) {
                        store.applySourceOrder(orderedIDs)
                        isPresented = false
                    }
                }
            }
            .onAppear {
                guard !didLoad else { return }
                orderedIDs = store.entries.map { $0.id }
                didLoad = true
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func name(for id: String) -> String {
        store.entries.first { $0.id == id }?.displayName ?? id
    }
}

// MARK: - Manage (reorder / remove)

struct ESignManageSourcesSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    @State private var selection: Set<String> = []
    @State private var pendingBatchDelete = false
    @State private var notice: String?

    private var allSelected: Bool {
        !store.entries.isEmpty && selection.count == store.entries.count
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(store.entries) { entry in
                        Button {
                            toggle(entry.id)
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { indices in
                        let ids = indices.compactMap { index -> String? in
                            guard index < store.entries.count else { return nil }
                            return store.entries[index].id
                        }
                        for id in ids {
                            store.removeSource(id: id)
                            selection.remove(id)
                        }
                    }
                } header: {
                    Text("lc.sources.manage.current".loc)
                } footer: {
                    Text("lc.sources.manage.reorder_hint".loc)
                        .font(.caption2)
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .bottom) { batchActionBar }
            .navigationTitle("lc.sources.manage".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.close".loc) { isPresented = false }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .alert("lc.sources.delete_confirm".loc, isPresented: $pendingBatchDelete) {
            Button("lc.common.remove".loc, role: .destructive) {
                store.removeSources(ids: selection)
                selection.removeAll()
            }
            Button("lc.common.cancel".loc, role: .cancel) {}
        } message: {
            Text("lc.sources.selected_count %@".localizeWithFormat("\(selection.count)"))
        }
        .alert("lc.sources.export".loc, isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }

    private func row(_ entry: ESignSourcesStore.Entry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selection.contains(entry.id) ? Color.accentColor : Color.secondary)
            ESignRemoteIcon(url: entry.iconURL, fallbackName: entry.displayName, identity: entry.stored.url, size: 32, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayName)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text(entry.stored.url)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(entry.appCount)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    /// Reference `SourceBatchActionBar`: select all + refresh / export / delete the
    /// selected sources, with a live selected count.
    private var batchActionBar: some View {
        HStack(spacing: 4) {
            Button {
                if allSelected {
                    selection.removeAll()
                } else {
                    selection = Set(store.entries.map { $0.id })
                }
            } label: {
                Text(allSelected ? "lc.sources.deselect_all".loc : "lc.sources.select_all".loc)
                    .font(.caption2)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .disabled(store.entries.isEmpty)

            Divider().frame(height: 18)

            Button {
                let ids = Array(selection)
                Task { await store.refreshSources(ids: ids) }
            } label: {
                batchItem("arrow.clockwise", "lc.sources.refresh".loc)
            }
            .buttonStyle(.plain)
            .disabled(selection.isEmpty || store.isRefreshingAll)

            Button {
                UIPasteboard.general.string = store.exportSourceText(ids: selection.isEmpty ? nil : selection)
                let count = selection.isEmpty ? store.entries.count : selection.count
                notice = "lc.sources.exported_count %@".localizeWithFormat("\(count)")
            } label: {
                batchItem("square.and.arrow.up", "lc.sources.export".loc)
            }
            .buttonStyle(.plain)
            .disabled(store.entries.isEmpty)

            Button(role: .destructive) {
                pendingBatchDelete = true
            } label: {
                batchItem("trash", "lc.common.remove".loc)
            }
            .buttonStyle(.plain)
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                Divider()
                if !selection.isEmpty {
                    Text("lc.sources.selected_count %@".localizeWithFormat("\(selection.count)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func batchItem(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 15))
            Text(title).font(.caption2).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }
}

// MARK: - Browse all apps

struct ESignAllSourcesAppsView: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool
    var onInstall: (ESignApp) -> Void
    /// Reference `AllSourceAppsSheet.onUnlockSource`: a locked row can send the user
    /// straight to that source's unlock dialog.
    var onUnlockSource: ((ESignApp) -> Void)?

    /// Reference `SourceAppAllSourcesSortOption{name, size, date, source}`: the
    /// merged list has no version dimension.
    static let aggregateSortModes: [ESignSortMode] = [.name, .size, .date, .source]

    @State private var detailApp: ESignApp?
    @State private var visibleCount = ESignSourcesStore.initialPageSize

    /// Reference `AllSourceAppsSheet.aggregateLoadState`: the merged list reports
    /// loading / partial failure / total failure and offers a retry.
    @ViewBuilder
    private var aggregateStatus: some View {
        let loadingCount = store.entries.filter { $0.isLoading }.count
        let errorCount = store.entries.filter { $0.error != nil }.count
        if loadingCount > 0 {
            // Same treatment as the source cards: skeleton rows instead of a spinner
            // next to a "loading…" label.
            ESignSkeletonRow(strength: 0.9, showsBackground: false)
            ESignSkeletonRow(strength: 0.7, showsBackground: false)
        } else if errorCount > 0 {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                Text(errorCount == store.entries.count
                     ? "lc.sources.load_failed".loc
                     : "lc.sources.partial_results".loc)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("lc.sources.refresh".loc) {
                    Task { await store.refreshAllSources() }
                }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    // Reference `AllSourceAppsSheet`: the aggregate screen states how
                    // many sources it merged and how many apps that should be.
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up.fill").font(.caption2)
                        Text("lc.sources.sources_count".loc + ": \(store.entries.filter { $0.source != nil }.count)")
                            .font(.caption2)
                        Text("·").font(.caption2)
                        Text("lc.sources.count %@".localizeWithFormat("\(store.allApps.count)"))
                            .font(.caption2)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.secondary)
                    aggregateStatus
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ESignCategory.allCases) { category in
                                ESignChip(title: category.titleKey.loc,
                                          symbol: category.symbolName,
                                          isSelected: store.browseCategory == category) {
                                    store.browseCategory = category
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ESignPriceFilter.allCases) { filter in
                                ESignChip(title: filter.titleKey.loc,
                                          symbol: nil,
                                          isSelected: store.browsePrice == filter) {
                                    store.browsePrice = filter
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.aggregateSortModes) { mode in
                                ESignChip(title: mode.titleKey.loc,
                                          symbol: nil,
                                          isSelected: store.sortMode == mode) {
                                    store.sortMode = mode
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section {
                    let apps = store.allAppsFiltered()
                    let visible = Array(apps.prefix(visibleCount))
                    if apps.isEmpty {
                        Text("lc.sources.no_apps_desc".loc)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visible) { app in
                            VStack(alignment: .leading, spacing: 2) {
                                ESignAppRowView(app: app, onInstall: {
                                    if app.downloadURL == nil, let onUnlockSource {
                                        onUnlockSource(app)
                                    } else {
                                        onInstall(app)
                                    }
                                })
                                // Reference `SourceAppFactRow.sourceName`: in the merged
                                // list every row states which source it came from.
                                Text(app.sourceIdentifier)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .padding(.leading, 8)
                            }
                            .onTapGesture { detailApp = app }
                        }
                        Text("lc.sources.showing_count %@ %@".localizeWithFormat("\(visible.count)", "\(apps.count)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if visibleCount < apps.count {
                            // Auto-extend the window; a skeleton row hints at more
                            // content instead of spinning.
                            ESignSkeletonRow(strength: 0.6, showsBackground: false)
                                .frame(height: 52)
                                .onAppear {
                                    visibleCount = min(visibleCount + ESignSourcesStore.pageSize, apps.count)
                                }
                        }
                    }
                } header: {
                    Text("lc.sources.browse_all_apps".loc)
                } footer: {
                    Text("lc.sources.browse_all_apps_hint".loc)
                        .font(.caption2)
                }
            }
            .listStyle(.plain)
            .navigationTitle("lc.sources.all_apps".loc)
            .searchable(text: $store.searchQuery, prompt: Text("lc.sources.search_all_apps".loc))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Reference `catalog.sheet.done`: the merged list closes with Done.
                    Button("lc.common.done".loc) { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(Self.aggregateSortModes) { mode in
                            Button(mode.titleKey.loc) { store.sortMode = mode }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                    }
                }
            }
            .sheet(item: $detailApp) { app in
                ESignAppDetailView(app: app, onInstall: onInstall)
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
