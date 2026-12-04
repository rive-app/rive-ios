//
//  RiveCommandServer+ExitExpectation.m
//  RiveRuntimeTests
//
//  Copyright © 2026 Rive. All rights reserved.
//

#import "RiveCommandServer+ExitExpectation.h"
#import "_RiveCommandServer_Private.h"

@implementation RiveCommandServer (ExitExpectation)

+ (instancetype)
    serverOnSerialQueueWithCommandQueue:(RiveCommandQueue*)commandQueue
                          renderContext:
                              (id<_RiveUIRenderContextProtocol>)renderContext
{
  // Same quality of service as the SDK-managed queue, so the server is
  // scheduled as it is in production.
  int relativePriority = 0;
  dispatch_qos_class_t qos = dispatch_queue_get_qos_class(
      [RiveCommandServer _sharedDispatchQueue], &relativePriority);
  dispatch_queue_attr_t attributes = dispatch_queue_attr_make_with_qos_class(
      DISPATCH_QUEUE_SERIAL, qos, relativePriority);
  // Pop an autorelease pool after every block, so nothing the loop's block
  // autoreleased is still alive when the exit expectation is fulfilled.
  attributes = dispatch_queue_attr_make_with_autorelease_frequency(
      attributes, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
  dispatch_queue_t serialQueue = dispatch_queue_create(
      "app.rive.tests.command-server", attributes);
  return [[RiveCommandServer alloc] _initWithCommandQueue:commandQueue
                                            renderContext:renderContext
                                            dispatchQueue:serialQueue];
}

- (XCTestExpectation*)serveUntilDisconnectExpectingExit
{
  XCTestExpectation* exited = [[XCTestExpectation alloc]
      initWithDescription:@"Command server loop exited"];
  [self serveUntilDisconnect];
  // The queue is serial, so this runs only after the loop's block has
  // returned and released what it captured.
  dispatch_async(self._dispatchQueue, ^{
    [exited fulfill];
  });
  return exited;
}

@end
