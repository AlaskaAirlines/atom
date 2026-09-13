// AtomNetworking
//
// Copyright (c) 2025 Alaska Airlines
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation

// MARK: - Download

extension ServiceActor {
    /// Moves the downloaded file from its temporary location to Atom's downloads directory.
    ///
    /// Each file is assigned a unique name to prevent subsequent downloads
    /// from overwriting previously downloaded files.
    ///
    /// - Parameters:
    ///   - download:  The completed download.
    ///   - directory: The directory that will contain the file. Defaults to the downloads directory.
    ///
    /// - Returns: An `AtomDownload` instance containing the updated file URL.
    /// - Throws: `AtomError.session` if the file cannot be moved.
    static func retained(_ download: AtomDownload, in directory: URL = AtomDownload.downloadsDirectory) throws(AtomError) -> AtomDownload {
        let destination: URL = AtomDownload.makeFileURL(in: directory)

        do {
            try FileManager.default.moveItem(at: download.fileURL, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: download.fileURL)

            throw .session(error)
        }

        return AtomDownload(fileURL: destination, response: download.httpResponse, isCachedData: download.isCachedData, requestedAt: download.requestedAt)
    }

    /// Downloads a file using the configured plugins.
    ///
    /// - Parameters:
    ///   - requestable: The download request to process.
    ///   - userSession: The user session the download belongs to, if any.
    ///
    /// - Returns: An `AtomDownload` instance containing the file URL and response.
    /// - Throws:  An `AtomError` if the download fails, a background session is configured or the user session ends.
    func download(for requestable: any Requestable, userSession: UserSession?) async throws(AtomError) -> AtomDownload {
        // File downloads are not supported with background sessions.
        if case .background = serviceConfiguration.configuration {
            throw .session(DownloadError.backgroundSessionUnsupported)
        }

        let download = try await pluggedDownload(for: requestable, userSession: userSession)

        // The file is removed if the user session ends before it is returned.
        try validate(userSession)

        return download
    }

    /// Returns the user session a download started now would belong to.
    ///
    /// - Parameters:
    ///   - requestable: The download request to process.
    ///
    /// - Returns: A `UserSession` instance, or `nil` if the file is shared or `FileCachePlugin` is not configured.
    nonisolated func userSession(for requestable: any Requestable) -> UserSession? {
        requestable.fileCaching == .shared ? nil : fileCacheStore?.userSession
    }

    /// Checks that the user session has not ended since the download started.
    ///
    /// - Parameters:
    ///   - userSession: The user session the download belongs to, if any.
    ///
    /// - Throws: `AtomError.session` if the user session has ended.
    nonisolated func validate(_ userSession: UserSession?) throws(AtomError) {
        guard let fileCacheStore, !fileCacheStore.isCurrent(userSession) else {
            return
        }

        throw .session(DownloadError.userSessionEnded)
    }
}
