#if RIVE_CANVAS

import Metal
import XCTest
@testable import RiveRuntime

extension Worker {
    /// A worker with a real command queue and server, together with the
    /// pieces a test needs to observe its teardown.
    struct ObservedWorker {
        /// The worker. Its render context records draws on the CPU.
        let worker: Worker
        /// The worker's command queue.
        let commandQueue: CommandQueue
        /// Fulfilled once the command server has left its processing loop
        /// and released its references, which happens after the worker stops.
        let serverExited: XCTestExpectation
    }

    /// Creates a worker whose command server runs on its own serial queue, so
    /// a test can await the server's exit instead of timing it.
    ///
    /// The worker uses a recording render context, so no GPU context is
    /// created and no test waits on shader compilation.
    /// The server is already serving when this returns.
    @MainActor
    static func observingServerExit() throws -> ObservedWorker {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderContext = RecordingRenderContext(device: device)
        let commandQueue = CommandQueue()
        let commandServer = CommandServer.onSerialQueue(
            commandQueue: commandQueue,
            renderContext: renderContext
        )
        // Started here, not by the worker's deferred start, so the exit
        // expectation is queued directly behind the loop. The worker's own
        // start then has no effect, because a server only ever serves once.
        let serverExited = commandServer.serveUntilDisconnectExpectingExit()
        let workerService = WorkerService(dependencies: .init(
            commandQueue: commandQueue,
            commandServer: commandServer,
            renderContext: renderContext
        ))
        return ObservedWorker(
            worker: Worker(dependencies: .init(workerService: workerService)),
            commandQueue: commandQueue,
            serverExited: serverExited
        )
    }
}

#endif
