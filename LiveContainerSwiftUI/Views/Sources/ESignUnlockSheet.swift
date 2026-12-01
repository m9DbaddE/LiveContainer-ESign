//
//  ESignUnlockSheet.swift
//  LiveContainerSwiftUI
//
//  Source unlock flow: unlock code entry, device identity display and the
//  "restore unlock" path that re-validates a stored code.
//

import SwiftUI
import UIKit
import Foundation

struct ESignUnlockSheet: View {
    @ObservedObject var store: ESignSourcesStore
    let entryID: String
    @Binding var isPresented: Bool

    @State private var code = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var showUDID = false

    private var entry: ESignSourcesStore.Entry? {
        store.entries.first { $0.id == entryID }
    }

    private var deviceIdentifier: String {
        ESignDeviceIdentity.shared.identifier
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack {
                        Text("lc.sources.source".loc)
                        Spacer()
                        Text(entry?.displayName ?? "-")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    HStack {
                        Text("lc.sources.locked".loc)
                        Spacer()
                        Text((entry?.isLocked ?? false) ? "lc.sources.locked".loc : "lc.sources.unlocked".loc)
                            .foregroundStyle((entry?.isLocked ?? false) ? .orange : .green)
                    }
                } header: {
                    Text("lc.sources.unlock".loc)
                } footer: {
                    Text("lc.sources.unlock_hint".loc)
                        .font(.caption2)
                }

                Section {
                    TextField("lc.sources.unlock_code".loc, text: $code)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .textContentType(.oneTimeCode)
                    Button {
                        Task { await unlock() }
                    } label: {
                        HStack {
                            if isWorking { ProgressView().controlSize(.small) }
                            Text(isWorking ? "lc.sources.unlocking".loc : "lc.sources.unlock".loc).bold()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isWorking || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("lc.sources.unlock_code".loc)
                }

                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("lc.sources.device_udid".loc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(showUDID ? deviceIdentifier : "••••••••-••••••••")
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button {
                            showUDID.toggle()
                        } label: {
                            Image(systemName: showUDID ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        Button {
                            UIPasteboard.general.string = deviceIdentifier
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                    }
                    Button {
                        Task { await restore() }
                    } label: {
                        HStack {
                            if isWorking { ProgressView().controlSize(.small) }
                            Text("lc.sources.restore_unlock".loc)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isWorking)
                    if entry?.unlockRecord != nil {
                        Button(role: .destructive) {
                            if let urlString = entry?.stored.url {
                                store.clearUnlock(urlString: urlString)
                            }
                            code = ""
                        } label: {
                            Text("lc.sources.clear_unlock".loc)
                                .frame(maxWidth: .infinity)
                        }
                    }
                } header: {
                    Text("lc.sources.device_udid".loc)
                } footer: {
                    Text("lc.sources.unlock_device_udid_required".loc)
                        .font(.caption2)
                }
            }
            .navigationTitle("lc.sources.unlock".loc)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("lc.common.close".loc) { isPresented = false }
                }
            }
            .overlay {
                if isWorking {
                    ProgressView("lc.sources.unlocking".loc)
                        .padding(24)
                        .background(RoundedRectangle(cornerRadius: 16)
                            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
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
        .alert("lc.sources.unlocked".loc, isPresented: Binding(
            get: { successMessage != nil },
            set: { if !$0 { successMessage = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) {
                successMessage = nil
                isPresented = false
            }
        } message: {
            Text(successMessage ?? "")
        }
    }

    private func unlock() async {
        isWorking = true
        defer { isWorking = false }
        if let error = await store.unlockSource(id: entryID, code: code) {
            errorMessage = error
            return
        }
        successMessage = "lc.sources.unlocked".loc
    }

    private func restore() async {
        isWorking = true
        defer { isWorking = false }
        if entry?.unlockRecord == nil {
            errorMessage = "lc.sources.restore_unlock_failed".loc
            return
        }
        if let error = await store.restoreUnlock(id: entryID) {
            errorMessage = error
            return
        }
        successMessage = "lc.sources.restore_unlocked".loc
    }
}
