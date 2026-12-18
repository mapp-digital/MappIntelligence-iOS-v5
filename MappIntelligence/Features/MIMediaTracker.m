//
//  MIMediaTracker.m
//  MappIntelligenceSDK
//
//  Created by Miroljub Stoilkovic on 08/01/2021.
//  Copyright © 2021 Mapp Digital US, LLC. All rights reserved.
//

#import "MIMediaTracker.h"
#import "MappIntelligence.h"
#import <math.h>

@interface MIMediaTracker ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary *> *mediaStates;
@end

@implementation MIMediaTracker

+ (nullable instancetype)sharedInstance {
    static MIMediaTracker *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[MIMediaTracker alloc] init];
        shared.mediaStates = [NSMutableDictionary dictionary];
    });
    return shared;
}

- (void)setDeduplicationTimesForMedia:(NSString *)name onDemand:(NSTimeInterval)onDemand live:(NSTimeInterval)live {
    if (![name isKindOfClass:[NSString class]] || name.length == 0 ||
        !isfinite(onDemand) || onDemand < 0 || !isfinite(live) || live < 0) {
        return;
    }
    @synchronized (self) {
        NSMutableDictionary *state = self.mediaStates[name];
        if (!state) {
            state = [NSMutableDictionary dictionary];
            self.mediaStates[name] = state;
        }
        state[@"onDemandInterval"] = @(onDemand);
        state[@"liveInterval"] = @(live);
    }
}

- (BOOL)shouldTrack:(MIMediaEvent *)event {
    @synchronized (self) {
        return [self shouldTrack:event atTime:[NSProcessInfo processInfo].systemUptime];
    }
}

// All decisions and state updates for a media event must happen atomically.
- (BOOL)shouldTrack:(MIMediaEvent *)event atTime:(NSTimeInterval)now {
    MIMediaParameters *parameters = event.mediaParameters;
    if (![parameters.name isKindOfClass:[NSString class]] || parameters.name.length == 0 ||
        ![parameters.action isKindOfClass:[NSString class]] || parameters.action.length == 0) {
        return NO;
    }

    BOOL isPosition = [parameters.action isEqualToString:@"pos"];
    NSNumber *duration = parameters.duration;
    if ((id)duration == [NSNull null]) {
        duration = nil;
    }
    if (duration && (![duration isKindOfClass:[NSNumber class]] || isnan(duration.doubleValue))) {
        return NO;
    }
    BOOL isLive = duration == nil || duration.doubleValue <= 0 || isinf(duration.doubleValue);
    NSNumber *position = parameters.position;
    if ((isPosition && !position) ||
        (position && (![position isKindOfClass:[NSNumber class]] ||
                      !isfinite(position.doubleValue) || position.doubleValue < 0))) {
        return NO;
    }

    @synchronized (self) {
        NSMutableDictionary *state = self.mediaStates[parameters.name];
        if (!state) {
            state = [NSMutableDictionary dictionary];
            self.mediaStates[parameters.name] = state;
        }

        if (isPosition) {
            NSNumber *lastPositionTime = state[@"positionTime"];
            NSTimeInterval interval = isLive ? 60 : MAX(10, duration.doubleValue / 60.0);
            if (lastPositionTime && now - lastPositionTime.doubleValue < interval) {
                return NO;
            }
            state[@"positionTime"] = @(now);
        } else {
            NSString *previousAction = state[@"action"];
            NSNumber *previousTime = state[@"actionTime"];
            NSNumber *configuredInterval = state[isLive ? @"liveInterval" : @"onDemandInterval"];
            NSTimeInterval interval = configuredInterval ? configuredInterval.doubleValue
                : (isLive ? [MappIntelligence shared].mediaLiveDeduplicationTime
                          : [MappIntelligence shared].mediaOnDemandDeduplicationTime);
            if (interval > 0 && [previousAction isEqualToString:parameters.action] &&
                previousTime && now - previousTime.doubleValue < interval) {
                return NO;
            }
        }

        state[@"action"] = parameters.action;
        state[@"actionTime"] = @(now);
        return YES;
    }
}

@end
