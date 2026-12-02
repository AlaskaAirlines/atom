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

// MARK: - InterceptorExtensionsTests

final class InterceptorExtensionsTests: XCTestCase {
    func testAtomDoesNotReplaceFoundationDebugDescription() throws {
        // Given
        let atomImage = try imagePath(of: #selector(URLSessionTaskDelegate.urlSession(_:task:didFinishCollecting:)), in: Interceptor.self)
        let foundationClasses: [AnyClass] = [URLResponse.self, HTTPURLResponse.self, URLSessionTask.self, URLSessionTaskMetrics.self]

        // When, Then
        for foundationClass in foundationClasses {
            let owner = try imagePath(of: NSSelectorFromString("debugDescription"), in: foundationClass)

            XCTAssertNotEqual(owner, atomImage, "\(foundationClass) resolves -debugDescription to AtomNetworking")
        }
    }

    func testLoggingIsDisabledByDefault() async throws {
        // Given
        let serviceActor: ServiceActor = .init(serviceConfiguration: .init())
        let session = await serviceActor.session
        let interceptor = try XCTUnwrap(session.delegate as? Interceptor)

        defer { session.invalidateAndCancel() }

        // When
        let (task, metrics) = try await finish(syntheticRequest(), with: .success(statusCode: 200, data: .init()))

        // Then
        XCTAssertFalse(interceptor.isEnabled)
        XCTAssertNil(interceptor.logValue(for: task, metrics: metrics))
    }

    func testEnabledLoggingDescribesTheTaskWithoutCredentialsPathQueryOrBody() async throws {
        // Given
        let interceptor: Interceptor = .init(for: .network, isEnabled: true)
        let request = try syntheticRequest()
        let bodySize = try XCTUnwrap(request.httpBody?.count)
        let (task, metrics) = try await finish(request, with: .success(statusCode: 200, data: .init("{\"recordLocator\":\"SYNTHETIC-PNR\"}".utf8)))

        // When
        let logValue = try XCTUnwrap(interceptor.logValue(for: task, metrics: metrics))

        // Then
        XCTAssertTrue(logValue.contains("❗️Task id: \(task.taskIdentifier)"))
        XCTAssertTrue(logValue.contains("↖︎ Request Body: \(bodySize) bytes"))
        XCTAssertTrue(logValue.contains("↖︎ Request Header Names: [\"Authorization\", \"Cookie\"]"))
        XCTAssertTrue(logValue.contains("↖︎ Request Method: POST"))
        XCTAssertTrue(logValue.contains("↖︎ Request URL: https://api.example.test\n"))
        XCTAssertTrue(logValue.contains("↘︎ Response Code: 200"))
        XCTAssertTrue(logValue.contains("→ Duration: "))
        XCTAssertFalse(logValue.contains("Task Error"))

        for secret in ["SYNTHETIC", "Bearer", "session=", "Jane", "Testpassenger", "reservations", "token"] {
            XCTAssertFalse(logValue.contains(secret), "Log text contains \(secret)")
        }
    }

    func testEnabledLoggingReportsATransportErrorByDomainAndCodeOnly() async throws {
        // Given
        let interceptor: Interceptor = .init(for: .network, isEnabled: true)
        let (task, metrics) = try await finish(syntheticRequest(), with: .failure(URLError(.notConnectedToInternet)))
        let error = try XCTUnwrap(task.error)

        // When
        let logValue = try XCTUnwrap(interceptor.logValue(for: task, metrics: metrics))

        // Then
        XCTAssertTrue(logValue.contains("❗️Task Error: \(NSURLErrorDomain) \(NSURLErrorNotConnectedToInternet)"))
        XCTAssertFalse(logValue.contains(error.localizedDescription))
        XCTAssertFalse(logValue.contains("SYNTHETIC"))
    }
}

// MARK: - Helper Functions

extension InterceptorExtensionsTests {
    /// Returns a request carrying synthetic credentials, a confirmation code in the path, query values and passenger data.
    private func syntheticRequest() throws -> URLRequest {
        let url = try XCTUnwrap(URL(string: "https://api.example.test/v1/reservations/SYNTHETIC-PNR?token=SYNTHETIC-QUERY-TOKEN&lastName=Testpassenger"))
        var request: URLRequest = .init(url: url)

        request.httpMethod = "POST"
        request.httpBody = .init("{\"firstName\":\"Jane\",\"lastName\":\"Testpassenger\"}".utf8)
        request.setValue("Bearer SYNTHETIC-ACCESS-TOKEN", forHTTPHeaderField: "Authorization")
        request.setValue("session=SYNTHETIC-COOKIE", forHTTPHeaderField: "Cookie")

        return request
    }

    /// Runs a request through the stubbed transport and returns the finished task and its metrics.
    ///
    /// - Parameters:
    ///   - request: The request to run.
    ///   - outcome: The stubbed outcome the transport answers with.
    private func finish(_ request: URLRequest, with outcome: StubURLProtocol.Outcome) async throws -> (URLSessionTask, URLSessionTaskMetrics) {
        let recorder: MetricsRecorder = .init()
        let configuration: URLSessionConfiguration = .ephemeral

        StubURLProtocol.arm(with: outcome)

        configuration.protocolClasses = [StubURLProtocol.self]

        let session: URLSession = .init(configuration: configuration, delegate: recorder, delegateQueue: nil)

        defer { session.finishTasksAndInvalidate() }

        let task = session.dataTask(with: request)

        task.resume()

        await fulfillment(of: [recorder.completion], timeout: 5)

        return try (task, XCTUnwrap(recorder.metrics))
    }

    /// Returns the path of the loaded image that implements the given instance method.
    ///
    /// - Parameters:
    ///   - selector: The selector of the instance method to look up.
    ///   - aClass:   The class to resolve the method on, including categories and superclasses.
    private func imagePath(of selector: Selector, in aClass: AnyClass) throws -> String {
        let method = try XCTUnwrap(class_getInstanceMethod(aClass, selector))
        let implementation = unsafeBitCast(method_getImplementation(method), to: UnsafeRawPointer.self)
        var info: Dl_info = .init()

        XCTAssertNotEqual(dladdr(implementation, &info), 0)

        return try String(cString: XCTUnwrap(info.dli_fname))
    }
}

// MARK: - MetricsRecorder

/// Captures a task's metrics and signals when the task completes.
private final class MetricsRecorder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // MARK: - Properties

    /// The expectation fulfilled when the task completes.
    let completion: XCTestExpectation = .init(description: "The task completes.")

    /// The lock guarding the recorded metrics, since the session calls back on its own queue.
    private let lock: NSLock = .init()

    /// The metrics collected for the task.
    private var recorded: URLSessionTaskMetrics?

    // MARK: - Computed Properties

    /// Returns the metrics collected for the task, if any.
    var metrics: URLSessionTaskMetrics? {
        lock.lock()

        defer { lock.unlock() }

        return recorded
    }

    // MARK: - Functions

    // MARK: - URLSessionTaskDelegate

    func urlSession(_: URLSession, task _: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock()

        defer { lock.unlock() }

        recorded = metrics
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError _: (any Error)?) {
        completion.fulfill()
    }
}
