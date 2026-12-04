//
//  RiveCommandQueueBatchDeliveryTests.mm
//  RiveRuntimeTests
//
//  Copyright © 2026 Rive. All rights reserved.
//

#import <Metal/Metal.h>
#import <XCTest/XCTest.h>
#import <RiveRuntime/RiveCommandQueue.h>
#import <RiveRuntime/RiveCommandServer.h>
#import <RiveRuntime/RiveRenderImageListener.h>
#import "RiveConcurrency_Private.hh"
#import "../CommandServer/RiveCommandServer+ExitExpectation.h"
#import "../Renderer/RecordingRenderContext.h"

#if defined(RIVE_CANVAS) && defined(RIVE_ORE)

/** An image listener that runs a block when its decode request is answered. */
@interface _BatchDeliveryImageListener : NSObject <RiveRenderImageListener>
/** Called on the main thread, from inside the queue's drain. */
@property(nonatomic, copy) void (^onReply)(void);
@end

@implementation _BatchDeliveryImageListener

- (void)onRenderImageDecoded:(uint64_t)renderImageHandle
                   requestID:(uint64_t)requestID
{
  self.onReply();
}

- (void)onRenderImageError:(uint64_t)renderImageHandle
                 requestID:(uint64_t)requestID
                   message:(NSString*)message
{
  // Either outcome is a reply posted by the decode command, which is all
  // these tests observe.
  self.onReply();
}

- (void)onRenderImageDeleted:(uint64_t)renderImageHandle
                   requestID:(uint64_t)requestID
{}

@end

/**
 * A C++ image listener that runs a block when its decode request is answered.
 * Used to queue a decode straight on the C++ queue, without the signal the
 * Objective-C wrapper queues behind it.
 */
class _BatchDeliveryRawImageListener
    : public rive::CommandQueue::RenderImageListener
{
public:
  /** Called on the main thread, from inside the queue's drain. */
  void (^onReply)(void) = nil;

  void onRenderImageDecoded(
      const rive::RenderImageHandle, uint64_t requestId) override
  {
    onReply();
  }

  void onRenderImageError(
      const rive::RenderImageHandle,
      uint64_t requestId,
      std::string error) override
  {
    // Either outcome is a reply posted by the decode command.
    onReply();
  }
};

/**
 * Holds the command server until the test opens it. A lock rather than a
 * semaphore, so Xcode's Thread Performance Checker can see who the server is
 * waiting on and does not report a priority inversion.
 */
@interface _BatchDeliveryServerGate : NSObject
- (void)open;
- (void)waitUntilOpen;
@end

@implementation _BatchDeliveryServerGate
{
  NSLock* _lock;
}

- (instancetype)init
{
  if (self = [super init])
  {
    _lock = [[NSLock alloc] init];
    [_lock lock];
  }
  return self;
}

- (void)open
{
  [_lock unlock];
}

- (void)waitUntilOpen
{
  [_lock lock];
  [_lock unlock];
}

@end

@interface RiveCommandQueueBatchDeliveryTests : XCTestCase
@end

@implementation RiveCommandQueueBatchDeliveryTests

/**
 * A reply must reach the main thread while a slower command queued after it
 * in the same server batch is still running, not once that batch ends.
 */
- (void)test_reply_isDeliveredWhileALaterCommandInTheSameBatchRuns
{
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  XCTAssertNotNil(device);
  NSURL* url = [[NSBundle bundleForClass:[self class]] URLForResource:@"1x1_png"
                                                        withExtension:@"png"];
  NSData* data = [NSData dataWithContentsOfURL:url];
  XCTAssertNotNil(data);

  RiveCommandQueue* queue = [[RiveCommandQueue alloc] init];
  RiveCommandServer* server = [RiveCommandServer
      serverOnSerialQueueWithCommandQueue:queue
                            renderContext:[[RecordingRenderContext alloc]
                                              initWithDevice:device]];
  XCTestExpectation* serverExited = [server serveUntilDisconnectExpectingExit];
  // Waited on with XCTWaiter, so a timeout returns a result to check instead
  // of failing before the slow command is released.
  XCTestExpectation* replied = [[XCTestExpectation alloc]
      initWithDescription:@"Replied"];
  _BatchDeliveryImageListener* listener = [[_BatchDeliveryImageListener alloc]
      init];
  listener.onReply = ^{
    [replied fulfill];
  };

  // Stand-ins for slow commands. Each blocks the server until the test
  // opens its gate, and the test always does, so neither needs a timeout.
  _BatchDeliveryServerGate* serverGate = [[_BatchDeliveryServerGate alloc]
      init];
  _BatchDeliveryServerGate* slowCommandGate = [[_BatchDeliveryServerGate alloc]
      init];
  // The decode and the slow command are queued only once the server is
  // inside this command. Its batch is closed by then, so they always share
  // the next one, whatever the timing.
  dispatch_semaphore_t serverHeld = dispatch_semaphore_create(0);
  queue.commandQueue->runOnce([serverHeld, serverGate](rive::CommandServer*) {
    dispatch_semaphore_signal(serverHeld);
    [serverGate waitUntilOpen];
  });
  intptr_t timedOut = dispatch_semaphore_wait(
      serverHeld, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
  XCTAssertEqual(timedOut, 0, @"The server never started processing");
  [queue decodeImage:data listener:listener requestID:queue.nextRequestID];
  queue.commandQueue->runOnce([slowCommandGate](rive::CommandServer*) {
    [slowCommandGate waitUntilOpen];
  });
  [serverGate open];

  // The slow command cannot finish before this wait ends, so the reply can
  // only arrive here if it was delivered while that command was running.
  XCTWaiterResult result = [XCTWaiter waitForExpectations:@[ replied ]
                                                  timeout:1];
  [slowCommandGate open];
  XCTAssertEqual(
      result,
      XCTWaiterResultCompleted,
      @"The reply waited for the command queued after it");

  [queue disconnect];
  [self waitForExpectations:@[ serverExited ] timeout:1];
}

/**
 * A request and the signal queued behind it are submitted separately, so the
 * server can close a batch between them. The reply's own signal then runs
 * only in the next batch, after this batch's draws. The reply must still
 * reach the main thread while a draw in its batch is running.
 */
- (void)test_reply_whoseSignalMissedTheBatch_isDeliveredWhileADrawRuns
{
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  XCTAssertNotNil(device);
  NSURL* url = [[NSBundle bundleForClass:[self class]] URLForResource:@"1x1_png"
                                                        withExtension:@"png"];
  NSData* data = [NSData dataWithContentsOfURL:url];
  XCTAssertNotNil(data);

  RiveCommandQueue* queue = [[RiveCommandQueue alloc] init];
  RiveCommandServer* server = [RiveCommandServer
      serverOnSerialQueueWithCommandQueue:queue
                            renderContext:[[RecordingRenderContext alloc]
                                              initWithDevice:device]];
  XCTestExpectation* serverExited = [server serveUntilDisconnectExpectingExit];
  XCTestExpectation* replied = [[XCTestExpectation alloc]
      initWithDescription:@"Replied"];
  _BatchDeliveryRawImageListener*
      listener = new _BatchDeliveryRawImageListener();
  listener->onReply = ^{
    [replied fulfill];
  };

  // Each blocks the server until the test opens it, and the test always
  // does, so neither needs a timeout.
  _BatchDeliveryServerGate* serverGate = [[_BatchDeliveryServerGate alloc]
      init];
  _BatchDeliveryServerGate* drawGate = [[_BatchDeliveryServerGate alloc] init];
  dispatch_semaphore_t serverHeld = dispatch_semaphore_create(0);
  queue.commandQueue->runOnce([serverHeld, serverGate](rive::CommandServer*) {
    dispatch_semaphore_signal(serverHeld);
    [serverGate waitUntilOpen];
  });
  intptr_t timedOut = dispatch_semaphore_wait(
      serverHeld, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
  XCTAssertEqual(timedOut, 0, @"The server never started processing");

  // Queued while the server is held, so both land in its next batch. The
  // decode goes straight to the C++ queue: a request with no signal behind
  // it is what the server sees when it closes the batch between the two.
  [queue draw:[queue createDrawKey]
      callback:^(void* commandServer) {
        [drawGate waitUntilOpen];
      }];
  const uint8_t* bytes = static_cast<const uint8_t*>(data.bytes);
  queue.commandQueue->decodeImage(
      std::vector<uint8_t>(bytes, bytes + data.length),
      listener,
      queue.nextRequestID);
  [serverGate open];

  // The draw cannot finish before this wait ends, so the reply can only
  // arrive here if it was delivered while the draw was running.
  XCTWaiterResult result = [XCTWaiter waitForExpectations:@[ replied ]
                                                  timeout:1];
  [drawGate open];
  XCTAssertEqual(
      result, XCTWaiterResultCompleted, @"The reply waited for the draw");

  [queue disconnect];
  [self waitForExpectations:@[ serverExited ] timeout:1];
  delete listener;
}

@end

#endif
