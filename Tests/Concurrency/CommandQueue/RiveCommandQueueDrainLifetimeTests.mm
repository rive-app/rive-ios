//
//  RiveCommandQueueDrainLifetimeTests.mm
//  RiveRuntimeTests
//
//  Copyright © 2026 Rive. All rights reserved.
//

#import <Metal/Metal.h>
#import <XCTest/XCTest.h>
#import <RiveRuntime/RiveCommandQueue.h>
#import <RiveRuntime/RiveCommandServer.h>
#import <RiveRuntime/RiveFileListener.h>
#import "../CommandServer/RiveCommandServer+ExitExpectation.h"
#import "../Renderer/RecordingRenderContext.h"

#if defined(RIVE_CANVAS) && defined(RIVE_ORE)

/** A file listener that runs a block when its file finishes loading. */
@interface _DrainLifetimeFileListener : NSObject <RiveFileListener>
/** Called on the main thread, from inside the queue's drain. */
@property(nonatomic, copy) void (^onLoaded)(void);
@end

@implementation _DrainLifetimeFileListener

- (void)onFileLoaded:(uint64_t)handle requestID:(uint64_t)requestID
{
  if (self.onLoaded)
  {
    self.onLoaded();
  }
}

- (void)onFileDeleted:(uint64_t)handle requestID:(uint64_t)requestID
{}
- (void)onFileError:(uint64_t)fileHandle
          requestID:(uint64_t)requestID
            message:(NSString*)message
{}
- (void)onArtboardInstantiated:(uint64_t)fileHandle
                     requestID:(uint64_t)requestID
                artboardHandle:(uint64_t)artboardHandle
{}
- (void)onViewModelInstanceInstantiated:(uint64_t)fileHandle
                              requestID:(uint64_t)requestID
                viewModelInstanceHandle:(uint64_t)viewModelInstanceHandle
{}
- (void)onArtboardsListed:(uint64_t)fileHandle
                requestID:(uint64_t)requestID
                    names:(NSArray<NSString*>*)names
{}
- (void)onViewModelsListed:(uint64_t)fileHandle
                 requestID:(uint64_t)requestID
                     names:(NSArray<NSString*>*)names
{}
- (void)onGlobalViewModelsListed:(uint64_t)fileHandle
                       requestID:(uint64_t)requestID
                           names:(NSArray<NSString*>*)names
{}
- (void)onViewModelInstanceNamesListed:(uint64_t)fileHandle
                             requestID:(uint64_t)requestID
                         viewModelName:(NSString*)viewModelName
                                 names:(NSArray<NSString*>*)names
{}
- (void)onViewModelPropertiesListed:(uint64_t)fileHandle
                          requestID:(uint64_t)requestID
                      viewModelName:(NSString*)viewModelName
                         properties:
                             (NSArray<NSDictionary<NSString*, id>*>*)properties
{}
- (void)onViewModelEnumsListed:(uint64_t)fileHandle
                     requestID:(uint64_t)requestID
                         enums:(NSArray<NSDictionary<NSString*, id>*>*)enums
{}
- (void)onFileAssetsListed:(uint64_t)fileHandle
                 requestID:(uint64_t)requestID
                    assets:(NSArray<NSDictionary<NSString*, id>*>*)assets
{}

@end

@interface RiveCommandQueueDrainLifetimeTests : XCTestCase
@end

@implementation RiveCommandQueueDrainLifetimeTests

/**
 * A caller that drains through a reference it does not own gives the queue
 * nothing to stay alive on. If a callback inside that drain disconnects and
 * drops every other reference, the queue must keep itself alive until the
 * drain returns, and must not stay alive afterwards.
 */
- (void)
    test_processMessages_calledWithoutACallerReference_keepsQueueAliveOnlyForTheDrain
{
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  XCTAssertNotNil(device);
  NSURL* url = [[NSBundle bundleForClass:[self class]] URLForResource:@"marty"
                                                        withExtension:@"riv"];
  NSData* data = [NSData dataWithContentsOfURL:url];
  XCTAssertNotNil(data);

  __weak RiveCommandQueue* weakQueue = nil;
  __block BOOL callbackFinished = NO;
  __block BOOL wasAliveInsideCallback = NO;
  __block XCTWaiterResult serverExit = XCTWaiterResultTimedOut;
  _DrainLifetimeFileListener* listener = [[_DrainLifetimeFileListener alloc]
      init];

  @autoreleasepool
  {
    __block RiveCommandQueue* queue = [[RiveCommandQueue alloc] init];
    __block RiveCommandServer* server = [RiveCommandServer
        serverOnSerialQueueWithCommandQueue:queue
                              renderContext:[[RecordingRenderContext alloc]
                                                initWithDevice:device]];
    weakQueue = queue;
    XCTestExpectation*
        serverExited = [server serveUntilDisconnectExpectingExit];
    __unsafe_unretained RiveCommandQueue* unownedQueue = queue;

    listener.onLoaded = ^{
      [queue disconnect];
      queue = nil;
      server = nil;
      // Once the server has left its loop, this drain holds the only
      // reference to the queue. Waiting services the run loop, which is
      // safe here: the queue is disconnected, so it delivers nothing.
      serverExit = [XCTWaiter waitForExpectations:@[ serverExited ] timeout:1];
      @autoreleasepool
      {
        wasAliveInsideCallback = weakQueue != nil;
      }
      callbackFinished = YES;
    };

    [queue loadFile:data
                 deferDecoding:NO
        runtimeExtensionGrants:@[]
                      observer:listener
                     requestID:queue.nextRequestID];
    // The server runs draws after the commands queued with them, so this
    // one runs once the file-loaded reply has been posted.
    dispatch_semaphore_t replyPosted = dispatch_semaphore_create(0);
    [queue draw:[queue createDrawKey]
        callback:^(void* commandServer) {
          dispatch_semaphore_signal(replyPosted);
        }];
    // The main thread stays blocked here, so the queue's own wake-up cannot
    // deliver the reply first. The explicit drain below must do it. An
    // expectation would service the run loop and let that wake-up run.
    intptr_t timedOut = dispatch_semaphore_wait(
        replyPosted, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
    XCTAssertEqual(timedOut, 0, @"The server never processed the file load");
    [unownedQueue processMessages];
  }

  XCTAssertTrue(callbackFinished, @"The file-loaded callback never ran");
  XCTAssertEqual(
      serverExit, XCTWaiterResultCompleted, @"The server never left its loop");
  XCTAssertTrue(
      wasAliveInsideCallback,
      @"The queue was deallocated while it was draining");
  XCTAssertNil(
      weakQueue, @"The drain must not keep the queue alive afterwards");
}

@end

#endif
