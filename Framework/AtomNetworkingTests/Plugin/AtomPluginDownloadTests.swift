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
import XCTest

// MARK: - AtomPluginDownloadTests

final class AtomPluginDownloadTests: XCTestCase {
    func testAPluginThatDoesNotImplementDownloadStillForwards() async throws {
        // Given
        let fileURL: URL = .init(fileURLWithPath: "/tmp/payload")
        let plugin: TerminalPlugin = .init(recorder: PluginRecorder())

        let next: DownloadNextHandler = .init { _ in
            AtomDownload(fileURL: fileURL, statusCode: 200)
        }

        // When
        let download: AtomDownload = try await plugin.download(TransportEndpoint(), next: next)

        // Then
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertEqual(download.fileURL, fileURL)
    }

    func testARefusingPluginShortCircuitsBeforeNextIsCalled() async {
        // Given
        let tracker: NextTracker = .init()
        let plugin: DownloadRefusingPlugin = .init()

        let next: DownloadNextHandler = .init { _ in
            tracker.markCalled()

            return AtomDownload(fileURL: .init(fileURLWithPath: "/tmp/payload"), statusCode: 200)
        }

        // When
        var thrownError: AtomError?

        do {
            _ = try await plugin.download(TransportEndpoint(), next: next)
        } catch {
            thrownError = error
        }

        // Then
        XCTAssertEqual(thrownError?.stringValue, "connectivity")
        XCTAssertFalse(tracker.isCalled)
    }

    func testAPluginCanAnswerANotModifiedResponseWithAFileItHolds() async throws {
        // Given
        let fileURL: URL = .init(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: false)

        try Data("held-bytes".utf8).write(to: fileURL)

        defer { try? FileManager.default.removeItem(at: fileURL) }

        StubURLProtocol.arm(with: .success(statusCode: 304, data: .init()), headerFields: ["ETag": "abc123"])

        let serviceConfiguration: ServiceConfiguration = .init(plugins: [NotModifiedPlugin(fileURL: fileURL)])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // The 304 travels up the chain as `AtomError.response`, which is all a revalidating plugin needs to answer it.
        XCTAssertEqual(download.fileURL, fileURL)
        XCTAssertTrue(download.isCachedData)
        XCTAssertEqual(download.statusCode, 200)
    }

    func testTheHandlerRestoresATypedErrorFromAnUntypedThrow() async {
        // Given
        let next: DownloadNextHandler = .init { _ in
            throw AtomError.requestable(.invalidURL)
        }

        // When
        var thrownError: AtomError?

        do {
            _ = try await next(TransportEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        XCTAssertEqual(thrownError?.stringValue, "requestable")
    }

    func testTheHandlerMapsAnUnrecognizedErrorToUnexpected() async {
        // Given
        struct SomeError: Error {}

        let next: DownloadNextHandler = .init { _ in
            throw SomeError()
        }

        // When
        var thrownError: AtomError?

        do {
            _ = try await next(TransportEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        XCTAssertEqual(thrownError?.stringValue, "unexpected")
    }
}
