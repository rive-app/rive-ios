//
//  _RiveCommandServer_Private.h
//  RiveRuntime
//
//  Copyright © 2026 Rive. All rights reserved.
//

#ifndef _RiveCommandServer_Private_h
#define _RiveCommandServer_Private_h

#import <RiveRuntime/RiveCommandServer.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Internal RiveCommandServer API, shared with the unit tests so that both
 * sides compile against one declaration.
 */
@interface RiveCommandServer ()

/**
 * The queue on which this server's blocking processing loop runs. Tests
 * queue work behind the loop on it to observe when the loop has exited.
 */
@property(nonatomic, readonly) dispatch_queue_t _dispatchQueue;

/**
 * Returns the shared concurrent queue used by command servers created with
 * the public initializer.
 *
 * @return A concurrent user-initiated dispatch queue
 */
+ (dispatch_queue_t)_sharedDispatchQueue;

/**
 * Initializes a command server that runs its processing loop on the supplied
 * dispatch queue. The public initializer uses the SDK-managed queue,
 * and tests supply their own queue to observe when the loop has exited.
 *
 * @param commandQueue The command queue from which to process commands
 * @param renderContext The render context used for drawing Rive graphics
 * @param dispatchQueue The queue on which the blocking processing loop runs
 * @return An initialized RiveCommandServer instance
 */
- (instancetype)_initWithCommandQueue:(RiveCommandQueue*)commandQueue
                        renderContext:
                            (id<_RiveUIRenderContextProtocol>)renderContext
                        dispatchQueue:(dispatch_queue_t)dispatchQueue;

/**
 * Atomically reserves the server's one processing loop.
 *
 * @return YES for the first call, or NO once a loop has been scheduled, even
 *         after that loop has exited
 */
- (BOOL)_reserveProcessingLoop;

@end

NS_ASSUME_NONNULL_END

#endif /* _RiveCommandServer_Private_h */
