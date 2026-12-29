//
//  CommandQueueMessageDeliveryTests.swift
//  RiveRuntimeTests
//
//  Covers automatic message delivery with a real command queue and server:
//  replies arrive without a view or any manual draining, and nothing is
//  delivered once a worker has stopped. Workers use a recording render
//  context, so nothing here waits on shader compilation.
//

#if RIVE_CANVAS

import XCTest
@testable import RiveRuntime

final class CommandQueueMessageDeliveryTests: XCTestCase {
    /// How long any single reply or server event may take. Every wait ends
    /// on an event, so this only bounds a failure; it leaves room for the
    /// first file load in a cold process.
    private let timeout: TimeInterval = 5

    // MARK: - Delivery

    /// Many requests issued in one turn are answered by far fewer wake-ups
    /// than requests. Every one must still be delivered.
    @MainActor
    func test_concurrentRequests_allResolveWithoutAView() async throws {
        let worker = try Worker.observingServerExit().worker
        let file = try await makeFile(worker: worker)
        let replied = expectation(description: "Every request was answered")
        replied.expectedFulfillmentCount = 200

        for _ in 0..<200 {
            Task { @MainActor in
                let names = try? await file.getArtboardNames()
                XCTAssertEqual(names?.isEmpty, false)
                replied.fulfill()
            }
        }

        await fulfillment(of: [replied], timeout: timeout)
    }

    /// Each request is issued from the continuation of the previous reply,
    /// after the drain that delivered it has returned, so the server is idle
    /// every time. Each request must trigger its own wake-up.
    @MainActor
    func test_requestsIssuedFromReplies_allResolve() async throws {
        let worker = try Worker.observingServerExit().worker
        let file = try await makeFile(worker: worker)

        for _ in 0..<200 {
            let names = try await reply("artboard names") {
                try await file.getArtboardNames()
            }
            XCTAssertFalse(names.isEmpty)
        }
    }

    /// A reply written before a draw in the same server batch must reach the
    /// main actor while that draw is still running, not after it.
    @MainActor
    func test_replyPostedBeforeDraw_isDeliveredWhileDrawing() async throws {
        let worker = try Worker.observingServerExit().worker
        let file = try await makeFile(worker: worker)
        let commandQueue = worker.dependencies.workerService.dependencies.commandQueue
        let serverGate = await holdServer(commandQueue)
        // The draw waits at this gate without a timeout; the test always
        // opens it, including when the reply never arrives.
        let drawGate = ServerGate()
        defer { drawGate.open() }

        // Queued while the server is held, so both land in its next batch.
        commandQueue.draw(commandQueue.createDrawKey()) { _ in
            drawGate.waitUntilOpen()
        }
        let issued = expectation(description: "The request was issued")
        let replied = expectation(description: "The reply was delivered")
        Task { @MainActor in
            // Everything from here to the request's suspension runs without
            // leaving the main actor, so the test resumes only after the
            // command has been queued.
            issued.fulfill()
            _ = try? await file.getArtboardNames()
            replied.fulfill()
        }
        await fulfillment(of: [issued], timeout: timeout)
        serverGate.open()

        // The draw cannot finish until this test lets it, so the reply can
        // only arrive here if it was delivered while the draw was running.
        await fulfillment(of: [replied], timeout: timeout)
    }

    // MARK: - Teardown

    /// Replies the server posts after the worker has stopped must not be
    /// delivered, even by an explicit drain.
    @MainActor
    func test_stop_withReplyInFlight_deliversNothing() async throws {
        let observed = try Worker.observingServerExit()
        let commandQueue = observed.commandQueue
        let listener = MockFileListener()
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "marty", withExtension: "riv"))
        // Read before holding the server, so nothing can throw while it is
        // held and leave it waiting.
        let data = try Data(contentsOf: url)
        let serverGate = await holdServer(commandQueue)

        // Queued while the server is held, so neither has been answered when
        // the worker stops.
        let fileHandle = commandQueue.loadFile(
            data,
            deferDecoding: false,
            runtimeExtensionGrants: [],
            observer: listener,
            requestID: commandQueue.nextRequestID
        )
        commandQueue.requestArtboardNames(fileHandle, requestID: commandQueue.nextRequestID)
        observed.worker.dependencies.workerService.stop()
        serverGate.open()

        // The server answers both requests before it reaches the disconnect.
        await fulfillment(of: [observed.serverExited], timeout: timeout)
        commandQueue.processMessages()

        // Listeners are called from inside the drain, so these are final.
        XCTAssertEqual(listener.capturedFileHandle, 0)
        XCTAssertNil(listener.capturedArtboardNames)
    }

    /// Stopping workers repeatedly with requests and draws in flight must be
    /// safe: the server keeps signalling briefly after the queue stops.
    @MainActor
    func test_stop_withWorkInFlight_isSafeWhenRepeated() async throws {
        for _ in 0..<40 {
            let observed = try Worker.observingServerExit()
            let file = try await makeFile(worker: observed.worker)
            let issued = expectation(description: "Every request was issued")
            issued.expectedFulfillmentCount = 8

            var requests: [Task<Void, Never>] = []
            for _ in 0..<8 {
                requests.append(Task { @MainActor in
                    issued.fulfill()
                    _ = try? await file.getArtboardNames()
                })
            }
            observed.commandQueue.draw(observed.commandQueue.createDrawKey()) { _ in }
            await fulfillment(of: [issued], timeout: timeout)
            observed.worker.dependencies.workerService.stop()
            requests.forEach { $0.cancel() }

            await fulfillment(of: [observed.serverExited], timeout: timeout)
        }
    }

    // MARK: - Helpers

    /// Loads a small file used as the target of cheap requests.
    @MainActor
    private func makeFile(worker: Worker) async throws -> File {
        try await reply("file load") {
            try await File(source: .local("marty", Bundle(for: Self.self)), worker: worker)
        }
    }

    /// Runs a request and returns its reply, failing the test if the reply
    /// has not been delivered within the timeout. A lost wake-up therefore
    /// fails by name instead of stalling the run.
    @MainActor
    private func reply<Value: Sendable>(
        _ description: String,
        from request: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        let replied = expectation(description: "Reply delivered: \(description)")
        let task = Task { @MainActor in
            defer { replied.fulfill() }
            return try await request()
        }
        let result = await XCTWaiter().fulfillment(of: [replied], timeout: timeout)
        guard result == .completed else {
            task.cancel()
            throw ReplyTimedOut(description: description)
        }
        return try await task.value
    }

    /// Occupies the command server with a draw that blocks until the returned
    /// gate is opened. Commands queued in the meantime are processed together
    /// in the server's next batch. The draw waits without a timeout, so every
    /// caller must open the gate on every path.
    @MainActor
    private func holdServer(_ commandQueue: CommandQueueProtocol) async -> ServerGate {
        let gate = ServerGate()
        let held = expectation(description: "The server is held")
        commandQueue.draw(commandQueue.createDrawKey()) { _ in
            held.fulfill()
            gate.waitUntilOpen()
        }
        await fulfillment(of: [held], timeout: timeout)
        return gate
    }
}

/// Holds the command server until the test opens it. A lock rather than a
/// semaphore, so Xcode's Thread Performance Checker can see who the server is
/// waiting on and does not report a priority inversion.
private final class ServerGate: @unchecked Sendable {
    private let lock = NSLock()

    @MainActor
    init() {
        lock.lock()
    }

    @MainActor
    func open() {
        lock.unlock()
    }

    func waitUntilOpen() {
        lock.lock()
        lock.unlock()
    }
}

/// Thrown when a reply is not delivered within the test's timeout.
private struct ReplyTimedOut: Error {
    /// What the reply was for.
    let description: String
}

#endif
