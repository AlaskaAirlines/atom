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

import SwiftUI

// MARK: - ContentView

struct ContentView: View {
    // MARK: - SwiftUI Properties

    /// View model for this view.
    @StateObject
    private var vm: ContentViewModel = .init()

    /// A flag indicating whether the downloaded image should be displayed in full screen.
    @State
    private var showImagePreview: Bool = false

    // MARK: - Content Properties

    var body: some View {
        content
            .preferredColorScheme(.dark)
            .tint(.yellow)
            .fullScreenCover(isPresented: $showImagePreview) {
                imagePreview
            }
            .alert(isPresented: $vm.showError) {
                Alert(
                    title: Text("Error"),
                    message: Text(vm.errorMessage),
                    dismissButton: .default(Text("OK"))
                )
            }
    }

    // MARK: - Content

    /// The main content of the application.
    private var content: some View {
        TabView {
            NavigationStack {
                joke
                    .navigationTitle("Random Joke")
            }
            .tabItem {
                Label("Data", systemImage: "text.quote")
            }

            NavigationStack {
                downloads
                    .navigationTitle("Downloads")
            }
            .tabItem {
                Label("Downloads", systemImage: "arrow.down.circle")
            }
        }
    }

    /// The background shared between the examples.
    private var background: some View {
        LinearGradient(
            colors: [.midnight, .black],
            startPoint: .topLeading,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    // MARK: - Joke

    /// Displays a random joke and allows the user to request another one.
    private var joke: some View {
        ZStack {
            // Set background view.
            background

            VStack(spacing: 32.0) {
                ScrollView {
                    VStack(spacing: 24.0) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 48.0))
                            .foregroundStyle(.yellow)

                        Text(vm.joke.value)
                            .font(.title2)
                            .fontWeight(.medium)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center)

                // Request another joke.
                Button {
                    Task { await vm.random() }
                } label: {
                    HStack {
                        if vm.isLoading {
                            ProgressView()
                                .tint(.black)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }

                        Text("Another Joke")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 24.0)
                    .foregroundStyle(.black)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(vm.isLoading)
            }
            .padding(24.0)
            .frame(maxWidth: 640.0)
            .modifier(FadeInModifier())
        }
    }

    // MARK: - Downloads

    /// Displays the downloaded image and its associated response information.
    private var downloads: some View {
        ZStack {
            // Set background view.
            background

            VStack(spacing: 24.0) {
                ScrollView {
                    VStack(spacing: 24.0) {
                        // Display the downloaded image or a placeholder.
                        if let image = vm.download.image {
                            downloadedImage(image)
                        } else {
                            imagePlaceholder
                        }

                        downloadDetails
                    }
                    .padding(.top, 20.0)
                }
                .scrollBounceBehavior(.basedOnSize)

                downloadButton

                removeButton
                    .padding(.top, 8.0)
                    .padding(.bottom, 16.0)
            }
            .padding(.horizontal, 20.0)
            .frame(maxWidth: 760.0)
            .modifier(FadeInModifier())
        }
    }

    /// The placeholder displayed before an image is downloaded.
    private var imagePlaceholder: some View {
        ContentUnavailableView {
            Label(
                vm.isDownloading ? "Downloading Image" : "Download an Image",
                systemImage: "photo.on.rectangle.angled"
            )
        } description: {
            Text("Download an image from Alaska Airlines, then download it again to see how file caching works.")
        }
        .frame(maxWidth: .infinity)
        .frame(height: 240.0)
        .background(.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 20.0, style: .continuous))
    }

    /// Displays information about the most recent download.
    private var downloadDetails: some View {
        VStack(spacing: 16.0) {
            LabeledContent("Source") {
                if vm.download.image != nil {
                    Label(
                        vm.download.isCachedData ? "File Cache" : "Network",
                        systemImage: vm.download.isCachedData ? "internaldrive" : "network"
                    )
                    .foregroundStyle(vm.download.isCachedData ? Color.mint : Color.white)
                } else {
                    Text("--")
                }
            }

            Divider()

            LabeledContent("File Size", value: vm.download.image == nil ? "--" : vm.download.fileSize)

            Divider()

            LabeledContent("HTTP Status", value: vm.download.statusCode.map(String.init) ?? "--")
        }
        .padding(20.0)
        .background(.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 16.0, style: .continuous))
    }

    /// Downloads the image or retrieves it from the cache.
    private var downloadButton: some View {
        Button {
            Task { await vm.downloadImage() }
        } label: {
            HStack {
                if vm.isDownloading {
                    ProgressView()
                        .tint(.black)

                    Text("Downloading...")
                } else {
                    Image(systemName: "arrow.down.circle")

                    Text(vm.download.image == nil ? "Download Image" : "Download Again")
                }
            }
            .fontWeight(.semibold)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .frame(height: 24.0)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(vm.isDownloading || vm.isRemoving)
    }

    /// Removes the downloaded image from the cache.
    private var removeButton: some View {
        Button {
            Task { await vm.removeImage() }
        } label: {
            Label("Remove from Cache", systemImage: "trash")
                .fontWeight(.medium)
        }
        .tint(.white)
        .disabled(vm.download.image == nil || vm.isDownloading || vm.isRemoving)
    }

    // MARK: - Image Preview

    /// Displays the downloaded image in full screen.
    private var imagePreview: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
                .ignoresSafeArea()

            if let image = vm.download.image {
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Dismiss the image preview.
            Button {
                showImagePreview = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding()
            }
            .accessibilityLabel("Close Image")
        }
    }

    // MARK: - Functions

    /// Displays the downloaded image and allows the user to view it in full screen.
    ///
    /// - Parameters:
    ///   - image: The downloaded image to display.
    private func downloadedImage(_ image: Image) -> some View {
        Button {
            showImagePreview = true
        } label: {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 240.0)
                .overlay {
                    image
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(12.0)
                        .background(.black.opacity(0.5), in: Circle())
                        .padding(12.0)
                }
        }
        .buttonStyle(.plain)
        .clipShape(RoundedRectangle(cornerRadius: 20.0, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 12.0, y: 6.0)
        .accessibilityLabel("View Image in Full Screen")
    }
}

// MARK: - FadeInModifier

/// Fades in the content when the view appears.
private struct FadeInModifier: ViewModifier {
    // MARK: - SwiftUI Properties

    /// A flag indicating whether the user prefers reduced motion.
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    /// A flag indicating whether the content is visible.
    @State
    private var isVisible: Bool = false

    // MARK: - Functions

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1.0 : 0.0)
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    isVisible = true
                }
            }
            .onDisappear {
                isVisible = false
            }
    }
}

// MARK: - Preview

#Preview {
    ContentView()
}
