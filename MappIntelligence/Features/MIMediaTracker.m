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
    if (duration && (![duration isKindOfClass:[NSNumber class]] ||
                     isnan(duration.doubleValue) || duration.doubleValue < 0)) {
        return NO;
    }
    BOOL isLive = duration == nil || duration.doubleValue == 0 || isinf(duration.doubleValue);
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
            NSUInteger count = [state[@"positionCount"] unsignedIntegerValue];
            NSTimeInterval interval = isLive ? 60 : 10;
            if ((!isLive && count >= 60) ||
                (lastPositionTime && now - lastPositionTime.doubleValue < interval)) {
                return NO;
            }
            state[@"positionTime"] = @(now);
            if (!isLive) {
                state[@"positionCount"] = @(count + 1);
            }
        } else {
            NSString *previousAction = state[@"action"];
            NSNumber *previousTime = state[@"actionTime"];
            NSTimeInterval interval = isLive ? [MappIntelligence shared].mediaLiveDeduplicationTime
                                            : [MappIntelligence shared].mediaOnDemandDeduplicationTime;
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
