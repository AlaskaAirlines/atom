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

extension URLSession {
    /// Convenience method to download a file using a `Requestable`.
    ///
    /// - Parameters:
    ///   - requestable: The `Requestable` instance used to download the file.
    ///
    /// - Returns: An `AtomDownload` instance containing the file URL and `HTTPURLResponse`.
    ///
    /// - Throws: An error if request initialization fails, if `URLSession` returns an error,
    ///           or if the response status code falls outside the `200...299` range.
    func download(for requestable: Requestable) async throws(AtomError) -> AtomDownload {
        do {
            let request = try URLRequest(downloading: requestable)
            let requestedAt: ContinuousClock.Instant = .now
            let (fileURL, response) = try await download(for: request)
            let atomDownload: AtomDownload = .init(fileURL: fileURL, response: response, requestedAt: requestedAt)

            // Validate the response returned by the service.
            guard atomDownload.isSuccess else {
                // Remove the temporary file without loading its contents into memory.
                try? FileManager.default.removeItem(at: fileURL)

                // Create an error that includes the response object.
                let error: AtomError = .response(AtomResponse(response: response))

                if requestable.isAuthenticationEndpoint, error.isBadRequest {
                    // Notify observers that a token refresh has failed.
                    NotificationCenter.default.post(name: Atom.didFailToRefreshAccessToken, object: nil, userInfo: ["error": error])
                } else if error.isAuthorizationFailure {
                    // Notify observers that request authorization has failed.
                    NotificationCenter.default.post(name: Atom.didFailToAuthorizeRequest, object: nil, userInfo: ["error": error])
                }

                throw error
            }

            return atomDownload

        } catch let error as AtomError {
            // Preserve the original AtomError.
            throw error

        } catch {
            // Check if the download failed due to a lack of internet connectivity.
            guard (error as NSError).code != NSURLErrorNotConnectedToInternet else {
                throw .connectivity(ConnectivityError(reason: .transport, underlyingError: error))
            }

            // Create and throw an AtomError with the URLSession error.
            throw .session(error)
        }
    }

    /// Convenience method to load data using a `Requestable`, creates and resumes a `URLRequest` internally.
    ///
    /// - Parameters:
    ///   - requestable: The requestable for which to load data.
    ///
    /// - Returns: `AtomResponse` instance containing `Data` and `HTTPURLResponse`.
    ///
    /// - Throws: An error if request initialization fails, if URLSession returns an error, or if the response is invalid.
    func data(for requestable: Requestable) async throws(AtomError) -> AtomResponse {
        do {
            let request = try URLRequest(requestable: requestable)
            let (data, response) = try await data(for: request)
            let atomResponse: AtomResponse = .init(data: data, response: response)

            // Process the response returned by the service, ensuring it falls within the expected range.
            guard atomResponse.isSuccess else {
                // Create an error that includes the response object.
                let error: AtomError = .response(atomResponse)

                // Checks if the error is related to:
                //
                // - Token Refresh Failure: Posts `Atom.didFailToRefreshAccessToken` notification.
                // - Authorization Failure: Posts `Atom.didFailToAuthorizeRequest` notification.
                //
                // Both notifications include the error in `userInfo`.
                if requestable.isAuthenticationEndpoint, error.isBadRequest {
                    // Notify observers that a token refresh has failed.
                    NotificationCenter.default.post(name: Atom.didFailToRefreshAccessToken, object: nil, userInfo: ["error": error])
                } else if error.isAuthorizationFailure {
                    // Notify observers that request authorization has failed.
                    NotificationCenter.default.post(name: Atom.didFailToAuthorizeRequest, object: nil, userInfo: ["error": error])
                }

                throw error
            }

            return atomResponse

        } catch let error as AtomError {
            // Rethrow the error that occurred. This happens when URLRequest initialization fails.
            throw error

        } catch {
            // A request lost to being offline is reported as its own case rather than as a generic transport failure.
            guard (error as NSError).code != NSURLErrorNotConnectedToInternet else {
                throw .connectivity(ConnectivityError(reason: .transport, underlyingError: error))
            }

            // Creates and throws an AtomError with the URLSession error.
            throw .session(error)
        }
    }
}
