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

/// A type representing the caching policy for downloaded files.
public enum FileCaching: Sendable {
    /// File caching is disabled.
    case disabled

    /// Cached files can be shared across users and remain available after sign-out.
    ///
    /// Use this policy only for files that anyone using the application can see.
    /// A cached file is returned without authorizing the request.
    case shared

    /// Cached files are available only to the current authenticated user
    /// and are removed when the user signs out.
    ///
    /// Files are cached only during a user session. For more information, see
    /// `FileCachePlugin.beginUserSession(identifier:)`.
    case user
}
