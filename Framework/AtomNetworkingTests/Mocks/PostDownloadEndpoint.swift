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

@testable import AtomNetworking
import Foundation

// MARK: - PostDownloadEndpoint

/// A non-GET download, used to prove the cache leaves side effecting requests alone.
struct PostDownloadEndpoint: Requestable {
    // MARK: - Computed Properties

    /// The HTTP method this endpoint resolves to.
    var method: HTTPMethod {
        .post(Data())
    }

    /// A flag indicating whether Atom applies an authorization header to this request.
    var requiresAuthorization: Bool {
        false
    }

    // MARK: - Functions

    func baseURL() throws(AtomError) -> BaseURL {
        try .init(host: "api.alaskaair.com")
    }

    func path() throws(AtomError) -> URLPath {
        try .init("/image")
    }
}
