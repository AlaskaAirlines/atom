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

// MARK: - UserSession

/// Represents the user session a download belongs to.
///
/// A download captures the current user session when it starts and is discarded if a session ends
/// before the download completes.
struct UserSession: Hashable, Sendable {
    /// A unique value that changes each time a user session ends.
    ///
    /// Distinguishes sessions that use the same identifier and the sessions of different file caches.
    let generation: UUID

    /// The identifier provided by the application, or `nil` if a user session is not active.
    let identifier: UUID?
}
