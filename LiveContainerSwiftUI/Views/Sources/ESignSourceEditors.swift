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
                    TextField("lc.sources.name_optional".loc, text: $nameText)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Button {
                        Task { await add() }
                    } label: {
                        HStack {
                            if isAdding { ProgressView().controlSize(.small) }
                            Text("lc.sources.add".loc).bold()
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
                    TextField("lc.sources.name_optional".loc, text: $nameText)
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

// MARK: - Sort

struct ESignSortSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(ESignSortMode.allCases) { mode in
                        Button {
                            store.sortMode = mode
                        } label: {
                            HStack {
                                Text(mode.titleKey.loc)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if store.sortMode == mode {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                    Toggle("lc.sources.sort_ascending".loc, isOn: $store.sortAscending)
                } header: {
                    Text("lc.sources.sort".loc)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("lc.sources.sort".loc)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("lc.common.done".loc) { isPresented = false }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - Manage (reorder / remove)

struct ESignManageSourcesSheet: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool

    @State private var selection: Set<String> = []

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(store.entries) { entry in
                        HStack(spacing: 10) {
                            ESignRemoteIcon(url: entry.iconURL, size: 32, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.displayName)
                                    .font(.subheadline).bold()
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
                    }
                    .onMove { indices, newOffset in
                        store.moveSource(from: indices, to: newOffset)
                    }
                    .onDelete { indices in
                        let ids = indices.compactMap { index -> String? in
                            guard index < store.entries.count else { return nil }
                            return store.entries[index].id
                        }
                        for id in ids {
                            store.removeSource(id: id)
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
            .environment(\.editMode, .constant(.active))
            .navigationTitle("lc.sources.manage".loc)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.close".loc) { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = store.entries.map { $0.stored.url }.joined(separator: "\n")
                    } label: {
                        Label("lc.sources.export".loc, systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - Browse all apps

struct ESignAllSourcesAppsView: View {
    @ObservedObject var store: ESignSourcesStore
    @Binding var isPresented: Bool
    var onInstall: (ESignApp) -> Void

    @State private var detailApp: ESignApp?
    @State private var visibleCount = ESignSourcesStore.initialPageSize

    var body: some View {
        NavigationView {
            List {
                Section {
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
                            ESignAppRowView(app: app, onInstall: { onInstall(app) })
                                .onTapGesture { detailApp = app }
                        }
                        Text("lc.sources.showing_count %@ %@".localizeWithFormat("\(visible.count)", "\(apps.count)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if visibleCount < apps.count {
                            HStack {
                                Spacer()
                                ProgressView().controlSize(.small)
                                Spacer()
                            }
                            .frame(height: 32)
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
                    Button("lc.common.close".loc) { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(ESignSortMode.allCases) { mode in
                            Button(mode.titleKey.loc) { store.sortMode = mode }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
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
