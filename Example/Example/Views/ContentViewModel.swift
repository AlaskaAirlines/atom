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

// MARK: - ContentViewModel

@MainActor
final class ContentViewModel: ObservableObject {
    // MARK: - Properties

    /// The most recent download to display.
    @Published
    var download: ImageDownload = .default

    /// The joke to display on successful fetch.
    @Published
    var joke: Joke = .default

    /// A flag indicating whether an image is being downloaded.
    @Published
    var isDownloading: Bool = false

    /// A flag indicating whether a joke is being fetched.
    @Published
    var isLoading: Bool = false

    /// A flag indicating whether the cached image is being removed.
    @Published
    var isRemoving: Bool = false

    /// A flag indicating whether an error alert should be shown.
    @Published
    var showError: Bool = false

    /// The error message to display.
    @Published
    var errorMessage: String = ""

    // MARK: - Functions

    /// Downloads an image to a file on disk.
    ///
    /// Subsequent requests retrieve the image from the cache if the file
    /// is still available and has not expired.
    func downloadImage() async {
        guard !isDownloading, !isRemoving else {
            return
        }

        isDownloading = true

        defer { isDownloading = false }

        do {
            let atomDownload = try await atom.enqueue(ImageEndpoint.photo).download()
            let imageDownload = ImageDownload(download: atomDownload)

            // Verify that the downloaded file contains a valid image.
            guard imageDownload.image != nil else {
                errorMessage = "Unable to display the downloaded image."
                showError = true

                return
            }

            download = imageDownload
        } catch {
            // Print the error to the debug console.
            print(error)

            errorMessage = error.localizedDescription
            showError = true
        }
    }

    /// Fetches a random joke.
    func random() async {
        guard !isLoading else {
            return
        }

        isLoading = true

        defer { isLoading = false }

        do {
            joke = try await atom.enqueue(JokeEndpoint.random).resume(expecting: Joke.self)
        } catch {
            // Print the error to the debug console.
            print(error)

            errorMessage = error.localizedDescription
            showError = true
        }
    }

    /// Removes the downloaded image from the cache.
    func removeImage() async {
        guard !isDownloading, !isRemoving else {
            return
        }

        isRemoving = true

        defer { isRemoving = false }

        do {
            try await fileCache.remove(for: ImageEndpoint.photo)

            // Reset the image displayed in the view.
            download = .default
        } catch {
            // Print the error to the debug console.
            print(error)

            errorMessage = error.localizedDescription
            showError = true
        }
    }
}
