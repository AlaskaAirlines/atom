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

extension URLSessionTask {
    /// Returns a textual representation of this instance for Atom's opt-in logging.
    ///
    /// Errors are reported by domain and code only, since their descriptions can carry request data.
    var atomLogDescription: String {
        let serverError = (error as NSError?).map { "\n❗️Task Error: \($0.domain) \($0.code)" } ?? .init()
        let identifier: String = .init("❗️Task id: \(taskIdentifier)")
        let request = originalRequest?.atomLogDescription ?? .init()
        let serverResponse = response?.atomLogDescription ?? .init()

        return """

        \(identifier)
        \(request)
        \(serverResponse)\(serverError)
        """
    }
}
