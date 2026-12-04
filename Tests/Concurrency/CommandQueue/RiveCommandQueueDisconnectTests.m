//
//  RiveCommandQueueDisconnectTests.m
//  RiveRuntimeTests
//
//  Copyright © 2026 Rive. All rights reserved.
//

#import <XCTest/XCTest.h>
#import <RiveRuntime/RiveCommandQueue.h>

@interface RiveCommandQueueDisconnectTests : XCTestCase
@end

@implementation RiveCommandQueueDisconnectTests

/**
 * A call that returns a handle runs nothing once the queue has disconnected,
 * and reports that with the null handle.
 */
- (void)test_handleReturningRequest_afterDisconnect_returnsNullHandle
{
  RiveCommandQueue* queue = [[RiveCommandQueue alloc] init];
  XCTAssertNotEqual([queue createDrawKey], 0);

  [queue disconnect];

  XCTAssertEqual([queue createDrawKey], 0);
}

/**
 * A synchronized call blocks the main thread until the server answers. No
 * server answers a disconnected queue, so each must return at once instead.
 * No server is started here: a call that reached the queue would never
 * return.
 */
- (void)test_synchronizedRequests_afterDisconnect_returnWithoutBlocking
{
  RiveCommandQueue* queue = [[RiveCommandQueue alloc] init];
  [queue disconnect];

  RiveCommandQueueFocusTraversalResult* next = [queue
      focusNextWithResultSynchronized:1];
  XCTAssertFalse(next.moved);
  XCTAssertFalse(next.focusState.hasFocus);
  RiveCommandQueueFocusTraversalResult* previous = [queue
      focusPreviousWithResultSynchronized:1];
  XCTAssertFalse(previous.moved);
  XCTAssertFalse(previous.focusState.hasFocus);
  XCTAssertFalse([queue keyInputSynchronized:1
                                         key:RiveCommandQueueKeySpace
                                   modifiers:0
                                   isPressed:YES
                                    isRepeat:NO]);
  XCTAssertFalse([queue
      focusInDirectionSynchronized:1
                         direction:RiveCommandQueueFocusDirectionLeft]);
}

/** Disconnecting twice is the same as disconnecting once. */
- (void)test_disconnect_calledTwice_hasNoFurtherEffect
{
  RiveCommandQueue* queue = [[RiveCommandQueue alloc] init];

  [queue disconnect];
  [queue disconnect];

  XCTAssertEqual([queue createDrawKey], 0);
}

@end
