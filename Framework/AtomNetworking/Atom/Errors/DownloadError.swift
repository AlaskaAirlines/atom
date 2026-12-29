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

// MARK: - DownloadError

/// Represents an error that may occur when downloading a file.
enum DownloadError: LocalizedError {
    /// The service is configured with a background session.
    case backgroundSessionUnsupported

    /// The user session ended before the request completed.
    case userSessionEnded

    // MARK: - Computed Properties

    /// A localized description of the error.
    var errorDescription: String? {
        switch self {
        case .backgroundSessionUnsupported:
            "Atom does not support file downloads with a background session. Configure the service with .default or .ephemeral instead."

        case .userSessionEnded:
            "The user session ended before the request completed."
        }
    }
}
