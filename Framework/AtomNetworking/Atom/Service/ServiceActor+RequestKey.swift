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

extension ServiceActor {
    /// A type identifying a request for deduplication.
    ///
    /// Data requests are identified by their HTTP method and URL before authorization.
    /// Downloads are identified after authorization and also take into account HTTP
    /// headers, session cookies, cookie handling preferences and the user session.
    struct RequestKey: Hashable, Sendable {
        /// The session cookies associated with the download request.
        let cookies: String

        /// A flag indicating whether automatic cookie handling is enabled.
        let handlesCookies: Bool

        /// The HTTP headers associated with the download request.
        let headerFields: [String: String]

        /// The HTTP method associated with the request.
        let method: String

        /// The absolute URL of the request, including any query parameters.
        let url: String

        /// The user session the download belongs to, or `nil` if the file is shared.
        let userSession: UserSession?
    }
}
