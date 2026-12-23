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
import os

// MARK: - FileCacheStore

/// Manages cached files and their metadata.
///
/// The index is loaded from disk on first use and saved when files are added or removed.
/// Each cache hit returns a copy so removing or replacing the cached file won't affect the caller.
///
/// User-specific files and their copies are removed when the user session ends.
actor FileCacheStore {
    // MARK: - Properties

    /// The maximum size of the cache, in bytes.
    private let capacity: Int

    /// The last time the cache was cleared.
    private var clearedAt: ContinuousClock.Instant?

    /// The current user session.
    ///
    /// Updated only by the actor. The lock allows other types to read it synchronously.
    private let currentUserSession: OSAllocatedUnfairLock<UserSession> = .init(initialState: UserSession(generation: .init(), identifier: nil))

    /// The directory containing the cached files and the index.
    private let directory: URL

    /// The number of callers waiting for each file, including callers sharing a download.
    private var pendingDownloadCounts: [String: Int] = .init()

    /// The cached file entries, indexed by cache key.
    private var entries: [String: FileCacheEntry] = .init()

    /// How long a cached file remains valid, in seconds.
    private let expiresAfter: TimeInterval

    /// A flag indicating whether the cache index has been loaded.
    private var isIndexLoaded: Bool = false

    /// The last removal time for each file with a pending download.
    private var removedAtByKey: [String: ContinuousClock.Instant] = .init()

    /// The directory containing the files downloaded during the current user session.
    private lazy var userDownloadsDirectory: URL = AtomDownload.downloadsDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    // MARK: - Computed Properties

    /// Returns the total size of the files in the cache index, in bytes.
    var currentByteCount: Int {
        loadIndexIfNeeded()

        return entries.values.reduce(0) { $0 + $1.byteCount }
    }

    /// Returns the current user session.
    nonisolated var userSession: UserSession {
        currentUserSession.withLock { $0 }
    }

    /// Returns the URL of the cache index.
    private var indexURL: URL {
        directory.appendingPathComponent("index.json", isDirectory: false)
    }

    // MARK: - Lifecycle

    /// Creates a `FileCacheStore` given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - capacity: The maximum size of the cache, in bytes. Zero or less disables storage.
    ///   - expiresAfter: How long a cached file remains valid, in seconds. Zero or less disables storage.
    ///   - directory: The directory reserved for the cached files and the index.
    init(capacity: Int, expiresAfter: TimeInterval, directory: URL) {
        self.capacity = capacity
        self.directory = directory
        self.expiresAfter = expiresAfter
    }

    // MARK: - Static Functions

    /// Returns the size of the file in bytes, or `nil` if the size is unavailable.
    ///
    /// - Parameters:
    ///   - url: The URL of the file.
    private static func byteCount(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    /// Checks that a key read from the index contains exactly 64 lowercase hexadecimal characters.
    ///
    /// - Parameters:
    ///   - string: The cache key to validate.
    private static func isValidKey(_ string: String) -> Bool {
        string.count == 64 && string.allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// Returns `true` if the response includes `no-store` in its `Cache-Control` header.
    ///
    /// - Parameters:
    ///   - response: The HTTP response.
    private static func preventsCaching(_ response: HTTPURLResponse) -> Bool {
        guard let headerValue = response.value(forHTTPHeaderField: "Cache-Control") else {
            return false
        }

        return headerValue.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-store" }
    }

    /// Checks whether the name matches a cached file or its temporary copy.
    ///
    /// - Parameters:
    ///   - name: The file name to check.
    private static func isCacheFileName(_ name: String) -> Bool {
        isValidKey(name.hasSuffix(".tmp") ? String(name.dropLast(4)) : name)
    }

    /// Removes files or directories, ignoring any that do not exist.
    ///
    /// - Parameters:
    ///   - urls: The URLs of the files or directories to remove.
    ///
    /// - Throws: An error if a file cannot be removed. The remaining files are still removed.
    private static func removeItems(at urls: [URL]) throws {
        var removalError: Error?

        for url in urls {
            do {
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                removalError = error
            }
        }

        if let removalError {
            throw removalError
        }
    }

    // MARK: - Functions

    /// Begins a user session and removes the files of any other user session.
    ///
    /// Has no effect if the user session is already active. A file that cannot be removed
    /// is not available to the new user session.
    ///
    /// - Parameters:
    ///   - identifier: The identifier of the user session.
    func beginUserSession(identifier: UUID) {
        guard userSession.identifier != identifier else {
            return
        }

        try? replaceUserSession(with: identifier)
    }

    /// Returns a copy of the cached file if it's still valid.
    ///
    /// If this returns `nil`, the store tracks a pending download. The caller must call
    /// `store(_:for:requestedAt:userSession:now:)` on success or `endDownload(for:)` on failure.
    ///
    /// - Parameters:
    ///   - key: The cache key.
    ///   - url: The original request URL used to recreate the response.
    ///   - userSession: The user session the download belongs to, or `nil` if the file is shared.
    ///   - now: The date used to check whether the file has expired.
    func cachedDownload(for key: String, url: URL, userSession: UserSession?, now: Date = .init()) -> AtomDownload? {
        loadIndexIfNeeded()

        if isCurrent(userSession), let download = readCachedDownload(for: key, url: url, now: now) {
            return download
        }

        pendingDownloadCounts[key, default: 0] += 1

        return nil
    }

    /// Finishes tracking one caller's download.
    ///
    /// Once the last caller finishes, the store no longer needs the file's removal time.
    ///
    /// - Parameters:
    ///   - key: The cache key.
    func endDownload(for key: String) {
        guard let count = pendingDownloadCounts[key] else {
            return
        }

        if count > 1 {
            pendingDownloadCounts[key] = count - 1
        } else {
            pendingDownloadCounts[key] = nil
            removedAtByKey[key] = nil
        }
    }

    /// Ends the current user session and removes its files.
    ///
    /// - Throws: `AtomError.session` if a file cannot be removed.
    func endUserSession() throws(AtomError) {
        do {
            try replaceUserSession(with: nil)
        } catch {
            throw .session(error)
        }
    }

    /// Checks that a user session has not ended since the download started.
    ///
    /// - Parameters:
    ///   - userSession: The user session the download belongs to, or `nil` if the file is shared.
    nonisolated func isCurrent(_ userSession: UserSession?) -> Bool {
        userSession.map { $0.generation == self.userSession.generation } ?? true
    }

    /// Removes the cached file and its entry from the index.
    ///
    /// A download that started before removal can still finish, but its result won't be cached.
    ///
    /// - Parameters:
    ///   - key: The cache key.
    func remove(for key: String) {
        loadIndexIfNeeded()

        if pendingDownloadCounts[key] != nil {
            removedAtByKey[key] = .now
        }

        guard entries[key] != nil else {
            return
        }

        removeEntry(for: key)
        saveIndex()
    }

    /// Removes all cached files and clears the index.
    ///
    /// Downloads that started before the cache was cleared can still finish, but their results won't be cached.
    func removeAll() {
        loadIndexIfNeeded()

        clearedAt = .now

        for key in entries.keys {
            try? FileManager.default.removeItem(at: cachedFileURL(for: key))
        }

        entries.removeAll()

        saveIndex()
    }

    /// Moves the downloaded file from its temporary location to a directory managed by Atom.
    ///
    /// If a user session is active, the file is removed when the session ends.
    ///
    /// - Parameters:
    ///   - download: The completed download.
    ///   - userSession: The user session the download belongs to.
    ///
    /// - Throws: `AtomError.session` if the user session has ended or the file cannot be moved.
    func retained(_ download: AtomDownload, for userSession: UserSession) throws(AtomError) -> AtomDownload {
        guard isCurrent(userSession) else {
            try? FileManager.default.removeItem(at: download.fileURL)

            throw .session(DownloadError.userSessionEnded)
        }

        let isActive: Bool = self.userSession.identifier != nil

        return try ServiceActor.retained(download, in: isActive ? userDownloadsDirectory : AtomDownload.downloadsDirectory)
    }

    /// Caches a copy of the downloaded file and updates the index.
    ///
    /// Only HTTP 200 responses that fit in the cache and allow storage are eligible.
    /// If the copy fails, the caller can still use the original file.
    ///
    /// - Parameters:
    ///   - download: The completed download.
    ///   - key: The cache key.
    ///   - requestedAt: When the download was requested.
    ///   - userSession: The user session the download belongs to, or `nil` if the file is shared.
    ///   - now: The date used to calculate when the cached file expires.
    func store(_ download: AtomDownload, for key: String, requestedAt: ContinuousClock.Instant, userSession: UserSession?, now: Date = .init()) {
        loadIndexIfNeeded()

        // Read the removal time before the last caller clears it.
        let removedAt: ContinuousClock.Instant? = [removedAtByKey[key], clearedAt].compactMap { $0 }.max()

        endDownload(for: key)

        guard isCurrent(userSession), capacity > 0, expiresAfter > 0, !download.isCachedData, let response = download.httpResponse else {
            return
        }

        guard response.statusCode == 200, !FileCacheStore.preventsCaching(response) else {
            return
        }

        if let removedAt, requestedAt <= removedAt {
            return
        }

        // Ignore a shared download already stored or an older download that finished later.
        if let storedRequestedAt = entries[key]?.requestedAt, storedRequestedAt >= requestedAt {
            return
        }

        guard let byteCount = FileCacheStore.byteCount(of: download.fileURL), byteCount <= capacity else {
            return
        }

        let fileManager: FileManager = .default
        let cachedFile: URL = cachedFileURL(for: key)
        let temporaryFile: URL = cachedFile.appendingPathExtension("tmp")

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? fileManager.removeItem(at: temporaryFile)
            try fileManager.copyItem(at: download.fileURL, to: temporaryFile)
            _ = try fileManager.replaceItemAt(cachedFile, withItemAt: temporaryFile)
        } catch {
            try? fileManager.removeItem(at: temporaryFile)

            return
        }

        entries[key] = FileCacheEntry(
            byteCount: byteCount,
            contentType: response.value(forHTTPHeaderField: "Content-Type"),
            lastAccessedAt: now,
            requestedAt: requestedAt,
            storedAt: now,
            userSessionIdentifier: userSession?.identifier
        )

        evictIfNeeded(protecting: key)
        saveIndex()
    }

    /// Removes the least recently used files when the cache exceeds its capacity.
    ///
    /// The target is 90% of capacity to leave room for new files. The file just added is always kept.
    ///
    /// - Parameters:
    ///   - key: The cache key of the file to keep, if any.
    ///
    /// - Returns: `true` if the cache exceeded its capacity.
    @discardableResult
    private func evictIfNeeded(protecting key: String?) -> Bool {
        var total: Int = entries.values.reduce(0) { $0 + $1.byteCount }

        guard total > capacity else {
            return false
        }

        // Subtract 10% to avoid overflow when capacity is close to Int.max.
        let targetByteCount: Int = capacity - capacity / 10
        let sortedEntries = entries.filter { $0.key != key }.sorted { $0.value.lastAccessedAt < $1.value.lastAccessedAt }

        for (entryKey, entry) in sortedEntries where total > targetByteCount {
            removeEntry(for: entryKey)

            total -= entry.byteCount
        }

        return true
    }

    /// Loads the index once and checks it against the files on disk.
    ///
    /// Drops invalid entries, updates file sizes and removes unlisted cache files and temporary copies.
    /// Applies the current capacity in case it changed since the last launch.
    private func loadIndexIfNeeded() {
        guard !isIndexLoaded else {
            return
        }

        isIndexLoaded = true

        let data: Data? = try? Data(contentsOf: indexURL)
        let decoded: [String: FileCacheEntry]? = data.flatMap { try? JSONDecoder().decode([String: FileCacheEntry].self, from: $0) }

        var indexNeedsSaving: Bool = data != nil && decoded == nil

        for (key, entry) in decoded ?? .init() {
            guard FileCacheStore.isValidKey(key), let byteCount = FileCacheStore.byteCount(of: cachedFileURL(for: key)) else {
                indexNeedsSaving = true

                continue
            }

            entries[key] = entry
            entries[key]?.byteCount = byteCount
        }

        try? removeUnlistedFiles()

        if evictIfNeeded(protecting: nil) || indexNeedsSaving {
            saveIndex()
        }
    }

    /// Returns the URL of the cached file.
    ///
    /// - Parameters:
    ///   - key: The cache key used as the file name.
    private func cachedFileURL(for key: String) -> URL {
        directory.appendingPathComponent(key, isDirectory: false)
    }

    /// Deletes the cached file and removes its entry from the in-memory index. The caller saves the updated index.
    ///
    /// - Parameters:
    ///   - key: The cache key.
    private func removeEntry(for key: String) {
        try? FileManager.default.removeItem(at: cachedFileURL(for: key))

        entries[key] = nil
    }

    /// Removes cached files and temporary copies that are not listed in the index.
    ///
    /// - Throws: An error if the directory cannot be read or a file cannot be removed.
    private func removeUnlistedFiles() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return
        }

        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let unlistedNames: [String] = names.filter { entries[$0] == nil && FileCacheStore.isCacheFileName($0) }

        try FileCacheStore.removeItems(at: unlistedNames.map { cachedFileURL(for: $0) })
    }

    /// Replaces the current user session and removes the files of every other user session.
    ///
    /// Downloads that belong to the previous user session can no longer return or cache a file.
    ///
    /// - Parameters:
    ///   - identifier: The identifier of the new user session, or `nil` to end the current one.
    ///
    /// - Throws: An error if a file cannot be removed.
    private func replaceUserSession(with identifier: UUID?) throws {
        currentUserSession.withLock { userSession in
            // A download that started without a user session remains valid when one begins.
            let generation: UUID = userSession.identifier == nil ? userSession.generation : .init()

            userSession = UserSession(generation: generation, identifier: identifier)
        }

        loadIndexIfNeeded()

        let userKeys: [String] = entries.filter { $0.value.userSessionIdentifier != nil && $0.value.userSessionIdentifier != identifier }.map(\.key)

        // Update the index first. If the application terminates before the files are removed,
        // they are no longer listed and are removed when the index is loaded again.
        if !userKeys.isEmpty {
            userKeys.forEach { entries[$0] = nil }
            saveIndex()
        }

        // Remove the downloaded files even if a cached file cannot be removed.
        let cachedFilesRemoval: Result<Void, Error> = .init { try removeUnlistedFiles() }

        try FileCacheStore.removeItems(at: [userDownloadsDirectory])
        try cachedFilesRemoval.get()
    }

    /// Writes the index to disk, replacing the previous index in one step.
    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(entries) else {
            return
        }

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: indexURL, options: .atomic)
    }

    /// Returns a copy of a valid cached file and updates its last access date.
    ///
    /// Removes the entry if the file is missing, expired or dated in the future.
    ///
    /// - Parameters:
    ///   - key: The cache key.
    ///   - url: The original request URL used to recreate the response.
    ///   - now: The date used to check whether the file has expired.
    private func readCachedDownload(for key: String, url: URL, now: Date) -> AtomDownload? {
        guard let entry = entries[key] else {
            return nil
        }

        let age: TimeInterval = now.timeIntervalSince(entry.storedAt)
        let cachedFile: URL = cachedFileURL(for: key)

        guard age >= 0, age < expiresAfter, FileManager.default.fileExists(atPath: cachedFile.path) else {
            removeEntry(for: key)
            saveIndex()

            return nil
        }

        let isShared: Bool = entry.userSessionIdentifier == nil
        let fileURL: URL = AtomDownload.makeFileURL(in: isShared ? AtomDownload.downloadsDirectory : userDownloadsDirectory)

        do {
            try FileManager.default.copyItem(at: cachedFile, to: fileURL)
        } catch {
            return nil
        }

        // Save the access date with the next index update to avoid a disk write on every read.
        entries[key]?.lastAccessedAt = now

        let headerFields: [String: String]? = entry.contentType.map { ["Content-Type": $0] }
        let response: HTTPURLResponse? = .init(url: url, statusCode: 200, httpVersion: nil, headerFields: headerFields)

        return AtomDownload(fileURL: fileURL, response: response, isCachedData: true)
    }
}
