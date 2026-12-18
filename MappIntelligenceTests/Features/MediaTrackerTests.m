//
//  MediaTrackerTests.m
//  MappIntelligenceTests
//
//  Created by Stefan Stevanovic on 20.9.22..
//  Copyright © 2022 Mapp Digital US, LLC. All rights reserved.
//

#import <XCTest/XCTest.h>
#import "MIMediaTracker.h"
#import "MIMediaEvent.h"
#import "MIMediaParameters.h"
#import "MappIntelligence.h"
#import <math.h>

@interface MIMediaTracker (Testing)
- (BOOL)shouldTrack:(MIMediaEvent *)event atTime:(NSTimeInterval)time;
@end

@interface MIMediaTrackerTests : XCTestCase
@property (nonatomic, strong) MIMediaTracker *tracker;
@end

@implementation MIMediaTrackerTests

- (void)setUp {
    [super setUp];
    self.tracker = [MIMediaTracker sharedInstance];
    [self.tracker setValue:[NSMutableDictionary dictionary] forKey:@"mediaStates"];
    [MappIntelligence shared].mediaOnDemandDeduplicationTime = 3;
    [MappIntelligence shared].mediaLiveDeduplicationTime = 60;
}

- (void)tearDown {
    [MappIntelligence shared].mediaOnDemandDeduplicationTime = 3;
    [MappIntelligence shared].mediaLiveDeduplicationTime = 60;
    self.tracker = nil;
    [super tearDown];
}

- (void)testSingletonInstance {
    MIMediaTracker *instance1 = [MIMediaTracker sharedInstance];
    MIMediaTracker *instance2 = [MIMediaTracker sharedInstance];
    XCTAssertEqual(instance1, instance2, @"MIMediaTracker should return the same instance each time");
}

- (void)testShouldTrack_LiveStream_FirstEvent {
    // Create a live stream event (duration = 0)
    MIMediaEvent *liveStreamEvent = [self createEventWithDuration:0 action:@"play"];
    
    // Ensure that the first live stream event is tracked
    BOOL shouldTrack = [self.tracker shouldTrack:liveStreamEvent];
    XCTAssertTrue(shouldTrack, @"The first live stream event should be tracked");
}

- (void)testShouldTrack_LiveStream_SameActionWithinAllowedInterval {
    // Create a live stream event (duration = 0)
    MIMediaEvent *liveStreamEvent = [self createEventWithDuration:0 action:@"play"];
    
    // Track the first event
    [self.tracker shouldTrack:liveStreamEvent];
    
    // Track the same event within the allowed interval
    BOOL shouldTrack = [self.tracker shouldTrack:liveStreamEvent];
    XCTAssertFalse(shouldTrack, @"The live stream event should not be tracked within the allowed interval if the action is the same");
}

- (void)testShouldTrack_LiveStream_DifferentActionWithinAllowedInterval {
    // Create two live stream events with different actions
    MIMediaEvent *liveStreamEventPlay = [self createEventWithDuration:0 action:@"play"];
    MIMediaEvent *liveStreamEventPause = [self createEventWithDuration:0 action:@"pause"];
    
    // Track the first event
    [self.tracker shouldTrack:liveStreamEventPlay];
    
    // Track a different action event within the allowed interval
    BOOL shouldTrack = [self.tracker shouldTrack:liveStreamEventPause];
    XCTAssertTrue(shouldTrack, @"The live stream event with a different action should be tracked even within the allowed interval");
}

- (void)testShouldTrack_LiveStream_SameActionDifferentMediaWithinAllowedInterval {
    // Create two live stream events with the same action but different media names
    MIMediaEvent *liveStreamEvent1 = [self createEventWithDuration:0 action:@"play" name:@"Episode-1"];
    MIMediaEvent *liveStreamEvent2 = [self createEventWithDuration:0 action:@"play" name:@"Episode-2"];
    
    [self.tracker shouldTrack:liveStreamEvent1];
    BOOL shouldTrack = [self.tracker shouldTrack:liveStreamEvent2];
    XCTAssertTrue(shouldTrack, @"Live stream events for different media names should be tracked even with the same action");
}

- (void)testShouldTrack_NonLiveStream_FirstEvent {
    // Create a non-live stream event (duration > 0)
    MIMediaEvent *nonLiveStreamEvent = [self createEventWithDuration:@100 action:@"play"];
    
    // Ensure that the first non-live stream event is tracked
    BOOL shouldTrack = [self.tracker shouldTrack:nonLiveStreamEvent];
    XCTAssertTrue(shouldTrack, @"The first non-live stream event should be tracked");
}

- (void)testShouldTrack_NonLiveStream_SameActionWithinAllowedInterval {
    // Create a non-live stream event (duration > 0)
    MIMediaEvent *nonLiveStreamEvent = [self createEventWithDuration:@100 action:@"play"];
    
    // Track the first event
    [self.tracker shouldTrack:nonLiveStreamEvent];
    
    // Track the same event within the allowed interval
    BOOL shouldTrack = [self.tracker shouldTrack:nonLiveStreamEvent];
    XCTAssertFalse(shouldTrack, @"The non-live stream event should not be tracked within the allowed interval if the action is the same");
}

- (void)testShouldTrack_NonLiveStream_DifferentActionWithinAllowedInterval {
    // Create two non-live stream events with different actions
    MIMediaEvent *nonLiveStreamEventPlay = [self createEventWithDuration:@100 action:@"play"];
    MIMediaEvent *nonLiveStreamEventPause = [self createEventWithDuration:@100 action:@"pause"];
    
    // Track the first event
    [self.tracker shouldTrack:nonLiveStreamEventPlay];
    
    // Track a different action event within the allowed interval
    BOOL shouldTrack = [self.tracker shouldTrack:nonLiveStreamEventPause];
    XCTAssertTrue(shouldTrack, @"The non-live stream event with a different action should be tracked even within the allowed interval");
}

- (void)testShouldTrack_NonLiveStream_SameActionDifferentMediaWithinAllowedInterval {
    // Create two non-live stream events with the same action but different media names
    MIMediaEvent *nonLiveStreamEvent1 = [self createEventWithDuration:@100 action:@"play" name:@"Episode-1"];
    MIMediaEvent *nonLiveStreamEvent2 = [self createEventWithDuration:@100 action:@"play" name:@"Episode-2"];
    
    [self.tracker shouldTrack:nonLiveStreamEvent1];
    BOOL shouldTrack = [self.tracker shouldTrack:nonLiveStreamEvent2];
    XCTAssertTrue(shouldTrack, @"Non-live stream events for different media names should be tracked even with the same action");
}

- (void)testConsecutiveActionsAndInterveningActions {
    MIMediaEvent *play = [self createEventWithDuration:@100 action:@"play"];
    MIMediaEvent *pause = [self createEventWithDuration:@100 action:@"pause"];
    XCTAssertTrue([self.tracker shouldTrack:play atTime:0]);
    XCTAssertFalse([self.tracker shouldTrack:play atTime:1]);
    XCTAssertTrue([self.tracker shouldTrack:pause atTime:1.5]);
    XCTAssertTrue([self.tracker shouldTrack:play atTime:2]);
    XCTAssertFalse([self.tracker shouldTrack:play atTime:4.9]);
    XCTAssertTrue([self.tracker shouldTrack:play atTime:5]);
}

- (void)testSeparateMediaAndConfigurableIntervals {
    MIMediaEvent *first = [self createEventWithDuration:@100 action:@"play" name:@"first"];
    MIMediaEvent *second = [self createEventWithDuration:@100 action:@"play" name:@"second"];
    [MappIntelligence shared].mediaOnDemandDeduplicationTime = 2;
    XCTAssertTrue([self.tracker shouldTrack:first atTime:0]);
    XCTAssertTrue([self.tracker shouldTrack:second atTime:1]);
    XCTAssertFalse([self.tracker shouldTrack:first atTime:1]);
    XCTAssertTrue([self.tracker shouldTrack:first atTime:2]);
    [MappIntelligence shared].mediaOnDemandDeduplicationTime = 0;
    XCTAssertTrue([self.tracker shouldTrack:first atTime:2]);
}

- (void)testLiveDurationZeroAndIndependentLiveSetting {
    MIMediaEvent *event = [self createEventWithDuration:@0 action:@"play"];
    XCTAssertTrue([self.tracker shouldTrack:event atTime:0]);
    XCTAssertFalse([self.tracker shouldTrack:event atTime:59]);
    XCTAssertTrue([self.tracker shouldTrack:event atTime:60]);
    MIMediaEvent *infinite = [self createEventWithDuration:@(INFINITY) action:@"play" name:@"infinite"];
    NSPredicate *durationPredicate = [NSPredicate predicateWithBlock:^BOOL(NSURLQueryItem *item, NSDictionary *bindings) {
        return [item.name isEqualToString:@"mt2"];
    }];
    NSURLQueryItem *durationItem = [[infinite.mediaParameters.asQueryItems filteredArrayUsingPredicate:durationPredicate] firstObject];
    XCTAssertEqualObjects(durationItem.value, @"0");
    XCTAssertTrue([self.tracker shouldTrack:infinite atTime:0]);
    XCTAssertFalse([self.tracker shouldTrack:infinite atTime:59]);
    [MappIntelligence shared].mediaLiveDeduplicationTime = 0;
    XCTAssertTrue([self.tracker shouldTrack:event atTime:60]);
}

- (void)testPositionRateLimitAndInvalidEventsDoNotChangeState {
    MIMediaEvent *position = [self createEventWithDuration:@100 action:@"pos"];
    MIMediaEvent *other = [self createEventWithDuration:@100 action:@"pos" name:@"other"];
    XCTAssertTrue([self.tracker shouldTrack:position atTime:0]);
    XCTAssertFalse([self.tracker shouldTrack:position atTime:9]);
    XCTAssertTrue([self.tracker shouldTrack:other atTime:9]);
    position.mediaParameters.position = nil;
    XCTAssertFalse([self.tracker shouldTrack:position atTime:10]);
    position.mediaParameters.position = @1;
    XCTAssertTrue([self.tracker shouldTrack:position atTime:10]);

    MIMediaEvent *live = [self createEventWithDuration:@0 action:@"pos" name:@"live"];
    XCTAssertTrue([self.tracker shouldTrack:live atTime:0]);
    XCTAssertFalse([self.tracker shouldTrack:live atTime:59]);
    XCTAssertTrue([self.tracker shouldTrack:live atTime:60]);
}

- (void)testConcurrentIdenticalEventsAreFilteredAtomically {
    MIMediaEvent *event = [self createEventWithDuration:@100 action:@"play"];
    __block NSUInteger accepted = 0;
    NSObject *countLock = [[NSObject alloc] init];

    dispatch_apply(100, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
        if ([self.tracker shouldTrack:event]) {
            @synchronized (countLock) {
                accepted++;
            }
        }
    });

    XCTAssertEqual(accepted, 1);
}

- (void)testInterveningPositionAndEofActions {
    MIMediaEvent *play = [self createEventWithDuration:@100 action:@"play"];
    MIMediaEvent *position = [self createEventWithDuration:@100 action:@"pos"];
    MIMediaEvent *eof = [self createEventWithDuration:@100 action:@"eof"];
    XCTAssertTrue([self.tracker shouldTrack:play atTime:0]);
    XCTAssertTrue([self.tracker shouldTrack:position atTime:1]);
    XCTAssertTrue([self.tracker shouldTrack:play atTime:2]);
    XCTAssertTrue([self.tracker shouldTrack:eof atTime:2.1]);
    XCTAssertTrue([self.tracker shouldTrack:play atTime:2.2]);
    [MappIntelligence shared].mediaOnDemandDeduplicationTime = 0;
    XCTAssertFalse([self.tracker shouldTrack:position atTime:2.3]);
}

- (void)testPositionIntervalsFollowDurationAndHaveNoCountCap {
    NSArray *durations = @[@18000, @1800, @300];
    NSArray *intervals = @[@300, @30, @10];
    for (NSUInteger i = 0; i < durations.count; i++) {
        MIMediaEvent *event = [self createEventWithDuration:durations[i] action:@"pos"
                                                      name:[NSString stringWithFormat:@"media%lu", (unsigned long)i]];
        NSTimeInterval interval = [intervals[i] doubleValue];
        XCTAssertTrue([self.tracker shouldTrack:event atTime:0]);
        XCTAssertFalse([self.tracker shouldTrack:event atTime:interval - 0.1]);
        XCTAssertTrue([self.tracker shouldTrack:event atTime:interval]);
    }
    MIMediaEvent *event = [self createEventWithDuration:@300 action:@"pos" name:@"replay"];
    for (NSUInteger i = 0; i < 61; i++) {
        XCTAssertTrue([self.tracker shouldTrack:event atTime:i * 10]);
    }
}

- (void)testNonpositiveAndNullDurationsAreLive {
    NSArray *durations = @[@0, @(-1), [NSNull null]];
    for (NSUInteger i = 0; i < durations.count; i++) {
        MIMediaEvent *event = [self createEventWithDuration:durations[i] action:@"pos"
                                                      name:[NSString stringWithFormat:@"live%lu", (unsigned long)i]];
        XCTAssertTrue([self.tracker shouldTrack:event atTime:0]);
        XCTAssertFalse([self.tracker shouldTrack:event atTime:59]);
        XCTAssertTrue([self.tracker shouldTrack:event atTime:60]);
        NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSURLQueryItem *item, NSDictionary *bindings) {
            return [item.name isEqualToString:@"mt2"];
        }];
        XCTAssertEqualObjects([[event.mediaParameters.asQueryItems filteredArrayUsingPredicate:predicate] firstObject].value, @"0");
    }
}

- (void)testDeduplicationSettingsAreIndependentPerMedia {
    [[MappIntelligence shared] setMediaDeduplicationTimesForMedia:@"first" onDemand:2 live:4];
    [[MappIntelligence shared] setMediaDeduplicationTimesForMedia:@"second" onDemand:5 live:0];
    MIMediaEvent *first = [self createEventWithDuration:@100 action:@"play" name:@"first"];
    MIMediaEvent *second = [self createEventWithDuration:@100 action:@"play" name:@"second"];
    XCTAssertTrue([self.tracker shouldTrack:first atTime:0]);
    XCTAssertTrue([self.tracker shouldTrack:second atTime:0]);
    XCTAssertTrue([self.tracker shouldTrack:first atTime:2]);
    XCTAssertFalse([self.tracker shouldTrack:second atTime:2]);
    XCTAssertTrue([self.tracker shouldTrack:second atTime:5]);
    MIMediaEvent *firstLive = [self createEventWithDuration:@0 action:@"pause" name:@"first"];
    MIMediaEvent *secondLive = [self createEventWithDuration:@0 action:@"pause" name:@"second"];
    XCTAssertTrue([self.tracker shouldTrack:firstLive atTime:6]);
    XCTAssertTrue([self.tracker shouldTrack:secondLive atTime:6]);
    XCTAssertFalse([self.tracker shouldTrack:firstLive atTime:7]);
    XCTAssertTrue([self.tracker shouldTrack:secondLive atTime:7]);
}

#pragma mark - Helper Methods

- (MIMediaEvent *)createEventWithDuration:(NSNumber *)duration action:(NSString *)action {
    return [self createEventWithDuration:duration action:action name:@"TestMediaParamterName"];
}

- (MIMediaEvent *)createEventWithDuration:(NSNumber *)duration action:(NSString *)action name:(NSString *)name {
    MIMediaParameters *params = [[MIMediaParameters alloc] initWith:name action:action position:@1.0 duration:duration];
    MIMediaEvent *event = [[MIMediaEvent alloc] initWithPageName:@"TestMediaName" parameters:params];
    return event;
}

@end

