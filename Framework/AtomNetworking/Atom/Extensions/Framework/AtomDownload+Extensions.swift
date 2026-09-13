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

// MARK: - Helper Properties and Methods

extension AtomDownload {
    /// The directory containing downloaded files.
    ///
    /// Files from previous application launches are removed the first time
    /// the directory is accessed.
    static let downloadsDirectory: URL = {
        let fileManager: FileManager = .default
        let base: URL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        let directory: URL = base.appendingPathComponent("com.alaskaair.AtomNetworking/Downloads", isDirectory: true)

        try? fileManager.removeItem(at: directory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        return directory
    }()

    /// Returns `true` if the download was unsuccessful.
    public var isFailure: Bool { !isSuccess }

    /// Returns `true` if the HTTP status code is within the `200...299` range.
    public var isSuccess: Bool {
        guard let statusCode else {
            return false
        }

        return (200 ... 299).contains(statusCode)
    }

    /// Creates an `AtomDownload` instance given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - fileURL: The URL of the downloaded file.
    ///   - response: The response returned by `URLSession`. Defaults to `nil`.
    ///   - isCachedData: A flag indicating whether the file was retrieved from the cache. Defaults to `false`.
    ///   - requestedAt: The time the download was requested. Defaults to `nil`.
    init(fileURL: URL, response: URLResponse? = nil, isCachedData: Bool = false, requestedAt: ContinuousClock.Instant? = nil) {
        self.fileURL = fileURL
        self.httpResponse = response as? HTTPURLResponse
        self.isCachedData = isCachedData
        self.requestedAt = requestedAt
    }

    /// Creates an `AtomDownload` instance given the provided parameter(s).
    ///
    /// Use this initializer when implementing a custom plugin that returns a previously downloaded file.
    /// Any response headers provided are available through `httpResponse`.
    ///
    /// - Parameters:
    ///   - fileURL: The URL of the file.
    ///   - statusCode: The HTTP status code.
    ///   - headerFields: The HTTP response headers. Defaults to `nil`.
    ///   - isCachedData: A flag indicating whether the file was retrieved from the cache. Defaults to `false`.
    public init(fileURL: URL, statusCode: Int, headerFields: [String: String]? = nil, isCachedData: Bool = false) {
        self.fileURL = fileURL
        self.httpResponse = .init(statusCode: statusCode, headerFields: headerFields)
        self.isCachedData = isCachedData
        self.requestedAt = nil
    }

    /// Returns a unique file URL in the provided directory.
    ///
    /// Creates the directory if it does not exist.
    ///
    /// - Parameters:
    ///   - directory: The directory that will contain the file. Defaults to the downloads directory.
    static func makeFileURL(in directory: URL = downloadsDirectory) -> URL {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        return directory.appendingPathComponent(UUID().uuidString, isDirectory: false)
    }
}
