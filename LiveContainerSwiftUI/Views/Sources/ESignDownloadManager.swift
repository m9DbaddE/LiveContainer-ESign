//
//  ESignDownloadManager.swift
//  LiveContainerSwiftUI
//
//  In-app download queue for ESign source apps: start / pause / resume / cancel,
//  mirroring the reference `InAppDownloadManager` + `DownloadResumeCheckpointRuntime`
//  (the reference row exposes onPauseDownload / onResumeDownload / onCancelDownload).
//
//  A paused download keeps the `URLSession` resume data, so resuming continues from
//  the byte offset instead of restarting the whole IPA.
//

import Foundation
import Combine

final class ESignDownloadManager: NSObject, ObservableObject {

    static let shared = ESignDownloadManager()

    enum State: Equatable {
        case downloading
        case paused
        case completed(URL)
        case failed(String)
    }

    struct Download: Identifiable, Equatable {
        let id: String
        var appName: String
        var remoteURL: URL
        var state: State
        var progress: Double
        var bytesReceived: Int64
        var totalBytes: Int64
        var resumeData: Data?

        var isActive: Bool {
            switch state {
            case .downloading, .paused: return true
            default: return false
            }
        }
    }

    /// Called on the main thread once a download finished, with the local file URL.
    var onCompleted: ((URL) -> Void)?

    @Published private(set) var downloads: [String: Download] = [:]

    private var session: URLSession!
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var taskIDs: [Int: String] = [:]

    private override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 30
        config.allowsCellularAccess = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    // MARK: - Query

    func download(for appID: String) -> Download? {
        downloads[appID]
    }

    func isDownloading(_ appID: String) -> Bool {
        if case .downloading = downloads[appID]?.state { return true }
        return false
    }

    // MARK: - Control

    func start(app: ESignApp, sourceURL: URL?) {
        guard let remote = app.downloadURL else { return }
        // Restarting an entry that is already running would orphan the task.
        if tasks[app.id] != nil { return }
        var request = URLRequest(url: remote)
        request.setValue(ESignLoader.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let task = session.downloadTask(with: request)
        downloads[app.id] = Download(id: app.id, appName: app.name, remoteURL: remote,
                                     state: .downloading, progress: 0,
                                     bytesReceived: 0, totalBytes: 0, resumeData: nil)
        taskIDs[task.taskIdentifier] = app.id
        tasks[app.id] = task
        task.resume()
    }

    func pause(_ appID: String) {
        guard let task = tasks[appID] else { return }
        task.cancel(byProducingResumeData: { resumeData in
            DispatchQueue.main.async {
                self.tasks[appID] = nil
                self.downloads[appID]?.state = .paused
                self.downloads[appID]?.resumeData = resumeData
            }
        })
    }

    func resume(_ appID: String) {
        guard let entry = downloads[appID], let data = entry.resumeData, !data.isEmpty else {
            // No resume data (server ignored Range): start over from zero.
            guard let entry = downloads[appID] else { return }
            let task = session.downloadTask(with: entry.remoteURL)
            taskIDs[task.taskIdentifier] = appID
            tasks[appID] = task
            downloads[appID]?.state = .downloading
            downloads[appID]?.progress = 0
            downloads[appID]?.bytesReceived = 0
            task.resume()
            return
        }
        let task = session.downloadTask(withResumeData: data)
        taskIDs[task.taskIdentifier] = appID
        tasks[appID] = task
        downloads[appID]?.state = .downloading
        downloads[appID]?.resumeData = nil
        task.resume()
    }

    func cancel(_ appID: String) {
        tasks[appID]?.cancel()
        tasks[appID] = nil
        downloads[appID] = nil
    }

    /// Removes a finished entry once it has been handed over to the installer.
    func forget(_ appID: String) {
        guard let entry = downloads[appID] else { return }
        if case .completed(let url) = entry.state {
            try? FileManager.default.removeItem(at: url)
        }
        downloads[appID] = nil
    }
}

// MARK: - URLSessionDownloadDelegate

extension ESignDownloadManager: URLSessionDownloadDelegate {

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let taskID = downloadTask.taskIdentifier
        DispatchQueue.main.async {
            guard let id = self.taskIDs[taskID], var entry = self.downloads[id] else { return }
            guard case .downloading = entry.state else { return }
            entry.bytesReceived = totalBytesWritten
            entry.totalBytes = totalBytesExpectedToWrite
            entry.progress = totalBytesExpectedToWrite > 0
                ? min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
                : 0
            self.downloads[id] = entry
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // The temporary file disappears as soon as this method returns, so the move
        // has to happen synchronously here.
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("esign-\(UUID().uuidString)-\(downloadTask.response?.suggestedFilename ?? "app.ipa")")
        try? FileManager.default.removeItem(at: destination)
        var moved: URL?
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            moved = destination
        } catch {
            moved = nil
        }
        let taskID = downloadTask.taskIdentifier
        DispatchQueue.main.async {
            guard let id = self.taskIDs[taskID] else { return }
            self.taskIDs[taskID] = nil
            self.tasks[id] = nil
            if let moved {
                self.downloads[id]?.state = .completed(moved)
                self.downloads[id]?.progress = 1
                self.onCompleted?(moved)
            } else {
                self.downloads[id]?.state = .failed("lc.sources.err_unexpected".loc)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let taskID = task.taskIdentifier
        let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let message = error.localizedDescription
        DispatchQueue.main.async {
            guard let id = self.taskIDs[taskID] else { return }
            self.taskIDs[taskID] = nil
            self.tasks[id] = nil
            if let resumeData, !resumeData.isEmpty {
                self.downloads[id]?.state = .paused
                self.downloads[id]?.resumeData = resumeData
            } else if case .downloading = self.downloads[id]?.state {
                self.downloads[id]?.state = .failed(message)
            }
        }
    }
}
