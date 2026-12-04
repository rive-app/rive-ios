//
//  RiveCommandServer.mm
//  RiveRuntime
//
//  Created by David Skuza on 5/14/25.
//  Copyright © 2025 Rive. All rights reserved.
//

#import <Rive.h>
#import <RivePrivateHeaders.h>
#import <RiveRuntime/RiveFactory.h>
#import <RiveRuntime/RiveCommandQueue.h>
#import <RiveRuntime/RenderContext.h>
#import <RiveRuntime/_RiveUIRenderContextProtocol.h>
#import "RivePrivateHeaders.h"
#import "RiveConcurrency_Private.hh"
#import "_RiveCommandServer_Private.h"

NS_ASSUME_NONNULL_BEGIN

@implementation RiveCommandServer
{
  /** The retained command queue from which commands are processed. */
  RiveCommandQueue* _commandQueue;
  /** The retained render context paired with the command queue. */
  id<_RiveUIRenderContextProtocol> _renderContext;
  /** The queue on which the blocking processing loop runs. */
  dispatch_queue_t _dispatchQueue;
  /**
   * Whether the processing loop has been scheduled. Never cleared: a command
   * queue delivers no messages once it has disconnected, so there is nothing
   * to gain from serving it again.
   */
  BOOL _hasScheduledLoop;
  /** Serializes processing-loop reservation. */
  NSObject* _connectionStateLock;
}

/**
 * Initializes a command server with its command-processing pipeline.
 *
 * The server retains both dependencies and initializes its processing-loop
 * state as disconnected.
 *
 * @param commandQueue The command queue from which to process commands
 * @param renderContext The render context paired with the command queue
 * @return An initialized RiveCommandServer instance
 */
- (instancetype)initWithCommandQueue:(RiveCommandQueue*)commandQueue
                       renderContext:
                           (id<_RiveUIRenderContextProtocol>)renderContext
{
  return [self _initWithCommandQueue:commandQueue
                       renderContext:renderContext
                       dispatchQueue:[RiveCommandServer _sharedDispatchQueue]];
}

/**
 * Initializes a command server whose processing loop runs on the supplied
 * dispatch queue.
 *
 * @param commandQueue The command queue from which to process commands
 * @param renderContext The render context paired with the command queue
 * @param dispatchQueue The queue on which the blocking processing loop runs
 * @return An initialized RiveCommandServer instance
 */
- (instancetype)_initWithCommandQueue:(RiveCommandQueue*)commandQueue
                        renderContext:
                            (id<_RiveUIRenderContextProtocol>)renderContext
                        dispatchQueue:(dispatch_queue_t)dispatchQueue
{
  if (self = [super init])
  {
    _commandQueue = commandQueue;
    _renderContext = renderContext;
    _dispatchQueue = dispatchQueue;
    _hasScheduledLoop = NO;
    _connectionStateLock = [[NSObject alloc] init];
  }
  return self;
}

/**
 * Schedules the command server's processing loop on its dispatch queue. Only
 * the first call has any effect: a disconnected command queue delivers no
 * further messages and queues no further commands, so a loop started after
 * the first one exited would have nothing to run and would never return.
 */
- (void)serveUntilDisconnect
{
  if (![self _reserveProcessingLoop])
  {
    return;
  }
  __weak RiveCommandServer* weakSelf = self;
  dispatch_async(_dispatchQueue, ^{
    __strong RiveCommandServer* strongSelf = weakSelf;
    if (!strongSelf)
      return;

    id<_RiveUIRenderContextProtocol> renderContext = strongSelf->_renderContext;
    // The factory is borrowed from the context. The inner scope guarantees
    // the C++ server—and objects imported through it—are destroyed before
    // the context ends the processing session that owns that factory.
    rive::Factory* factory = [renderContext beginCommandProcessing];
    {
      rive::CommandServer commandServer(
          strongSelf->_commandQueue.commandQueue, factory);
      // Equivalent to serveUntilDisconnect(), but wakes the main queue
      // after each batch that posted messages.
      RiveCommandQueue* commandQueue = strongSelf->_commandQueue;
      BOOL isServing = YES;
      while (isServing)
      {
        // This block runs for the worker's lifetime, so without a pool per
        // batch anything autoreleased on this thread would live that long.
        @autoreleasepool
        {
          isServing = commandServer.waitCommands();
          if (isServing)
          {
            [commandQueue _wakeIfNeeded];
          }
        }
      }
    }
    [renderContext endCommandProcessing];
  });
}

/**
 * Atomically reserves the server's one processing loop.
 *
 * @return YES for the first call, or NO once a loop has been scheduled, even
 *         after that loop has exited
 */
- (BOOL)_reserveProcessingLoop
{
  @synchronized(_connectionStateLock)
  {
    if (_hasScheduledLoop)
    {
      return NO;
    }
    _hasScheduledLoop = YES;
    return YES;
  }
}

// MARK: - Private

- (dispatch_queue_t)_dispatchQueue
{
  return _dispatchQueue;
}

/**
 * Returns the shared concurrent queue used by command servers created with
 * the public initializer. Independent
 * workers can run their blocking command loops in parallel on this queue.
 *
 * @return A concurrent user-initiated dispatch queue
 */
+ (dispatch_queue_t)_sharedDispatchQueue
{
  static dispatch_once_t onceToken;
  static dispatch_queue_t dispatchQueue;
  dispatch_once(&onceToken, ^{
    auto attrs = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_USER_INITIATED, -1);
    dispatchQueue = dispatch_queue_create("app.rive.command-server", attrs);
  });
  return dispatchQueue;
}

@end

NS_ASSUME_NONNULL_END
