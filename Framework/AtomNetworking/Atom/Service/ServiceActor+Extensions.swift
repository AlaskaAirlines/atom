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

extension ServiceActor {
    /// Applies authorization header to a `Requestable` instance.
    ///
    /// - Parameters:
    ///   - requestable: The `Requestable` instance to apply authorization header to.
    ///
    /// - Returns: A `Requestable` with authorization header applied (if needed) or pass-through requestable.
    func applyAuthorizationHeader(to requestable: Requestable) async throws(AtomError) -> any Requestable {
        // Get the service configuration's authentication method.
        let method = serviceConfiguration.authenticationMethod

        switch method {
        case .basic:
            // Ensure the requestable requires an authorization header to be applied to it. A client has a
            // way to opt out of including the authorization header on a per-request basis even if the `authenticationMethod` is set.
            guard requestable.requiresAuthorization else {
                return requestable
            }

            // Apply basic authorization header.
            return AuthorizedRequestable(requestable: requestable, authorizationHeaderItems: [method.authorizationHeaderItem])

        case let .bearer(endpoint, credential, writable):
            // Ensure the requestable requires an authorization header to be applied to it. A client has a
            // way to opt out of including the authorization header on a per-request basis even if the `authenticationMethod` is set.
            guard requestable.requiresAuthorization else {
                return requestable
            }

            // Ensure the existing credential requires a refresh.
            if writable.tokenCredential.requiresRefresh {
                // If no refresh Task in progress, initiate a new refresh.
                if refreshTask == nil {
                    // Create a new Task for the background refresh operation.
                    refreshTask = Task {
                        // Ensure the task reference is reset after completion or failure.
                        defer { refreshTask = nil }

                        // The user session the credential belongs to.
                        let userSession = fileCacheStore?.userSession

                        // Perform the actual token refresh.
                        let refreshed = try await refreshAccessToken(using: endpoint, credential: credential, writable: writable)

                        // Another user may have signed in while the token was refreshed. Do not replace their credential.
                        try validate(userSession)

                        // Store the new credential here, not in the awaiting caller. Store and clear the task reference
                        // together without suspending, so no caller can see an expired credential with a nil task and start a
                        // second refresh using a refresh token the first call already consumed.
                        writable.tokenCredential = refreshed

                        return refreshed
                    }
                }

                // Await the in-flight Task, which has already stored the new credential, or throw on failure.
                if let refreshTask {
                    _ = try await refreshTask.typedValue()
                }
            }

            // Apply access token/credential authorization header.
            return AuthorizedRequestable(requestable: requestable, authorizationHeaderItems: [method.authorizationHeaderItem])

        case .none:
            return requestable
        }
    }

    /// Determines whether request execution should be serialized.
    ///
    /// When this returns `true`, incoming requests are queued so they wait for the refresh to complete before executing. This prevents
    /// multiple concurrent refresh attempts and ensures consistent credential usage across parallel requests.
    ///
    /// - Returns: `true` if requests should be queued; otherwise `false`.
    func needsSerialization() async -> Bool {
        guard case let .bearer(_, _, writable) = serviceConfiguration.authenticationMethod else {
            return false
        }

        return writable.tokenCredential.requiresRefresh || refreshTask != nil
    }

    /// Refreshes the current access token asynchronously.
    ///
    /// This function attempts to refresh the access token if it has expired or is about to expire. It communicates with an
    /// authentication service to get a new token and stores it securely (presumably in a keychain or similar secure storage).
    ///
    /// - Parameters:
    ///   - endpoint:   The endpoint for refreshing the access token.
    ///   - credential: The client credentials to be encoded in the body of the request.
    ///   - writable:   The writable instance used for accessing the existing access token.
    ///
    /// - Returns: A `TokenCredential` object representing the new credential.
    ///
    /// - Throws: An `AtomError` if there's an issue during the refresh process.
    private func refreshAccessToken(
        using endpoint: AuthorizationEndpoint,
        credential: ClientCredential,
        writable: any TokenCredentialWritable
    ) async throws(AtomError) -> TokenCredential {
        let authenticationEndpoint: AuthenticationEndpoint = .init(endpoint: endpoint, credential: credential, writable: writable)
        let response = try await session.data(for: authenticationEndpoint)

        return try credentialDecoder.decode(type: TokenCredential.self, from: response.data)
    }
}
