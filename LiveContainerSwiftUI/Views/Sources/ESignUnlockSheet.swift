//
//  ESignUnlockSheet.swift
//  LiveContainerSwiftUI
//
//  Unlock flow: the device UDID is typed by the user (empty by default) and can
//  either redeem an unlock code or restore an existing unlock for that device.
//

import SwiftUI
import UIKit
import Foundation

struct ESignUnlockSheet: View {
    @ObservedObject var store: ESignSourcesStore
    let entryID: String
    @Binding var isPresented: Bool

    @State private var udid = ""
    @State private var code = ""
    /// Which unlock operation is in flight. The reference models this as
    /// `SourceAppsSheet.UnlockOperation { code, restore }` and shows a different
    /// progress overlay text for each.
    @State private var operation: Operation?
    @State private var dialogStatus: ESignUnlockDialogStatus?
    @FocusState private var focus: Field?

    private enum Field { case udid, code }
    private enum Operation { case code, restore }

    private var isWorking: Bool { operation != nil }

    private var workingText: String {
        operation == .restore ? "lc.sources.restoring_unlock".loc : "lc.sources.unlocking".loc
    }

    private var entry: ESignSourcesStore.Entry? {
        store.entries.first { $0.id == entryID }
    }

    /// Purchase / code page advertised by the source, if any.
    private var unlockInfoURL: URL? {
        entry?.source?.payURL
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
                }

                Section {
                    TextField("lc.sources.device_udid_placeholder".loc, text: $udid)
                        .autocapitalization(.allCharacters)
                        .disableAutocorrection(true)
                        .textContentType(.none)
                        .font(.system(.footnote, design: .monospaced))
                        .focused($focus, equals: .udid)
                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.string = udid
                        } label: {
                            Label("lc.sources.copy_udid".loc, systemImage: "doc.on.doc")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                        Button {
                            udid = UIPasteboard.general.string ?? udid
                        } label: {
                            Label("lc.sources.paste_udid".loc, systemImage: "doc.on.clipboard")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("lc.sources.device_udid".loc)
                } footer: {
                    Text("lc.sources.device_udid_hint".loc)
                        .font(.caption2)
                }

                Section {
                    TextField("lc.sources.unlock_code".loc, text: $code)
                        .autocapitalization(.allCharacters)
                        .disableAutocorrection(true)
                        .textContentType(.oneTimeCode)
                        .focused($focus, equals: .code)
                    Button {
                        Task { await unlock() }
                    } label: {
                        HStack {
                            if operation == .code { ProgressView().controlSize(.small) }
                            Text(operation == .code ? "lc.sources.unlocking".loc : "lc.sources.unlock".loc).font(.body.bold())
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isWorking || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || udid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("lc.sources.unlock_code".loc)
                } footer: {
                    Text("lc.sources.unlock_hint".loc)
                        .font(.caption2)
                }

                if let infoURL = unlockInfoURL {
                    Section {
                        Button {
                            // Opens the purchase / code page. The sheet stays alive while
                            // the browser covers it, so the user comes back to the exact
                            // state they left (reference: `__pendingUnlockBrowserURL`).
                            UIApplication.shared.open(infoURL)
                        } label: {
                            Label("lc.sources.get_code".loc, systemImage: "key")
                                .frame(maxWidth: .infinity)
                        }
                    } footer: {
                        Text("lc.sources.get_code_hint".loc)
                            .font(.caption2)
                    }
                }

                Section {
                    Button {
                        Task { await restore() }
                    } label: {
                        HStack {
                            if operation == .restore { ProgressView().controlSize(.small) }
                            Text(operation == .restore ? "lc.sources.restoring_unlock".loc : "lc.sources.restore_unlock".loc)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(isWorking || udid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("lc.sources.restore_unlock_hint".loc)
                        .font(.caption2)
                }

                // The destructive clear lives in its own section: as a second row of
                // the section above, its row separator was drawn with a leading inset
                // and looked like a half line.
                if entry?.unlockRecord != nil {
                    Section {
                        Button(role: .destructive) {
                            if let urlString = entry?.stored.url {
                                store.clearUnlock(urlString: urlString)
                            }
                            code = ""
                            dialogStatus = nil
                        } label: {
                            Text("lc.sources.clear_unlock".loc)
                                .frame(maxWidth: .infinity)
                        }
                    }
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
                    ProgressView(workingText)
                        .padding(24)
                        .background(RoundedRectangle(cornerRadius: 16)
                            .fill(Color(uiColor: UIColor.secondarySystemBackground)))
                }
            }
            .onAppear {
                udid = store.deviceUDID
                code = entry?.unlockRecord?.code ?? ""
                if udid.isEmpty { focus = .udid }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .alert(dialogStatus?.title ?? "", isPresented: Binding(
            get: { dialogStatus != nil },
            set: { if !$0 { dialogStatus = nil } })
        ) {
            Button("lc.common.ok".loc, role: .cancel) {
                let succeeded = dialogStatus?.title == "lc.sources.unlocked".loc
                dialogStatus = nil
                if succeeded { isPresented = false }
            }
        } message: {
            Text(dialogStatus?.message ?? "")
        }
    }

    private func persistUDID() {
        let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != store.deviceUDID {
            store.updateDeviceUDID(trimmed)
        }
    }

    private func unlock() async {
        persistUDID()
        operation = .code
        defer { operation = nil }
        if let error = await store.unlockSource(id: entryID, code: code) {
            dialogStatus = ESignUnlockDialogStatus(title: "lc.sources.unlock_failed".loc, message: error)
            return
        }
        dialogStatus = ESignUnlockDialogStatus(title: "lc.sources.unlocked".loc,
                                               message: "lc.sources.unlocked".loc)
    }

    private func restore() async {
        persistUDID()
        operation = .restore
        defer { operation = nil }
        if let error = await store.restoreUnlock(id: entryID) {
            dialogStatus = ESignUnlockDialogStatus(title: "lc.sources.restore_unlock_failed".loc, message: error)
            return
        }
        dialogStatus = ESignUnlockDialogStatus(title: "lc.sources.unlocked".loc,
                                               message: "lc.sources.restore_unlocked".loc)
    }
}
