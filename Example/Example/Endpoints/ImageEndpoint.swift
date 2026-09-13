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
import Foundation

// MARK: - ImageEndpoint

enum ImageEndpoint: Requestable {
    /// Downloads an image from the Alaska Airlines content delivery network.
    case photo

    // MARK: - Computed Properties

    /// The image is the same for all users and is eligible for caching.
    var fileCaching: FileCaching {
        .shared
    }

    /// The query parameters used to specify the desired image width.
    var queryItems: [QueryItem]? {
        [QueryItem(name: "width", value: "1600")]
    }

    /// Authorization is not required to download the image.
    var requiresAuthorization: Bool {
        false
    }

    // MARK: - Functions

    func baseURL() throws(AtomError) -> BaseURL {
        try BaseURL(host: "images.contentstack.io")
    }

    func path() throws(AtomError) -> URLPath {
        try URLPath("/v3/assets/blt2cefe12c88e9dd91/blt4ba23282c7c7b1e7/bag-tag-hero.jpg")
    }
}
