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

extension URL {
    /// A static property representing an empty URL, initialized with a forward slash.
    ///
    /// This can be useful for scenarios where a placeholder URL is required,
    /// such as in initializers or as a default value where a valid URL object is expected.
    ///
    /// - Note: Although it's considered "empty", it actually points to the root directory
    ///   of the current server or filesystem context.
    static let empty: URL? = .init(string: "/")

    /// Returns this URL for Atom's opt-in logging: scheme and host only.
    ///
    /// The path, query, fragment and user info are left out, since they can carry credentials or guest data.
    var atomLogDescription: String {
        guard
            let components = URLComponents(url: self, resolvingAgainstBaseURL: true),
            let scheme = components.scheme,
            let host = components.host
        else {
            return "none"
        }

        return "\(scheme)://\(host)"
    }
}
