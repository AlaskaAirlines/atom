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

import AtomNetworking
import SwiftUI

// MARK: - ImageDownload

struct ImageDownload {
    // MARK: - Properties

    /// The downloaded image, if available.
    let image: Image?

    /// The size of the downloaded file.
    let fileSize: String

    /// A flag indicating whether the image was retrieved from the cache.
    let isCachedData: Bool

    /// The HTTP status code returned by the service.
    let statusCode: Int?
}

// MARK: - Helper Properties and Methods

extension ImageDownload {
    /// The default image download displayed before an image is downloaded.
    static let `default`: ImageDownload = .init(
        image: nil,
        fileSize: "",
        isCachedData: false,
        statusCode: nil
    )

    /// Creates an `ImageDownload` instance given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - download: The `AtomDownload` instance containing the downloaded file and response.
    init(download: AtomDownload) {
        // Create an image from the downloaded file.
        if let image = UIImage(contentsOfFile: download.fileURL.path) {
            self.image = Image(uiImage: image)
        } else {
            self.image = nil
        }

        // Retrieve and format the size of the downloaded file.
        let values = try? download.fileURL.resourceValues(forKeys: [.fileSizeKey])

        if let fileSize = values?.fileSize {
            self.fileSize = ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
        } else {
            self.fileSize = "Unknown"
        }

        self.isCachedData = download.isCachedData
        self.statusCode = download.statusCode
    }
}
