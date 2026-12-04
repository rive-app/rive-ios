//
//  RiveCommandServer+ExitExpectation.h
//  RiveRuntimeTests
//
//  Copyright © 2026 Rive. All rights reserved.
//

#import <XCTest/XCTest.h>
#import <RiveRuntime/RiveCommandServer.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Lets a test observe when a real command server has left its processing
 * loop, so teardown can be awaited instead of timed.
 */
@interface RiveCommandServer (ExitExpectation)

/**
 * Creates a command server whose processing loop runs on its own serial
 * dispatch queue, so that work queued behind the loop runs only after the
 * loop has returned.
 *
 * @param commandQueue The command queue from which to process commands
 * @param renderContext The render context paired with the command queue
 * @return A server ready for serveUntilDisconnectExpectingExit. Returned
 *         retained, never autoreleased, so a test that measures object
 *         lifetimes controls exactly when the server is released.
 */
+ (instancetype)
    serverOnSerialQueueWithCommandQueue:(RiveCommandQueue*)commandQueue
                          renderContext:
                              (id<_RiveUIRenderContextProtocol>)renderContext
    NS_RETURNS_RETAINED
    NS_SWIFT_NAME(onSerialQueue(commandQueue:renderContext:));

/**
 * Starts the processing loop and returns an expectation fulfilled once the
 * loop has exited and its block has released every reference it held,
 * including those to the server and its command queue.
 *
 * Call once, on a server created with
 * serverOnSerialQueueWithCommandQueue:renderContext:. Later calls to
 * serveUntilDisconnect have no effect, even after the loop has exited.
 *
 * @return The expectation fulfilled after the loop exits
 */
- (XCTestExpectation*)serveUntilDisconnectExpectingExit;

@end

NS_ASSUME_NONNULL_END
