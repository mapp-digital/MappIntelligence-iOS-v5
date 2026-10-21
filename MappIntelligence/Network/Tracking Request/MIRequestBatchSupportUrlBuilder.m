//
//  MIRequestBatchSupportUrlBuilder.m
//  MappIntelligenceSDK
//
//  Created by Stefan Stevanovic on 02/07/2020.
//  Copyright © 2020 Mapp Digital US, LLC. All rights reserved.
//

#import "MIRequestBatchSupportUrlBuilder.h"
#import "MappIntelligence.h"
#import "MIDefaultTracker.h"
#import "MIDatabaseManager.h"
#import "MIRequestData.h"
#import "MITrackerRequest.h"
#import "MappIntelligenceLogger.h"
#import "MIRequestUrlBuilder.h"

@interface MIRequestBatchSupportUrlBuilder ()

@property MIDatabaseManager* dbManager;
@property MappIntelligenceLogger* loger;

@end

@implementation MIRequestBatchSupportUrlBuilder


- (instancetype)init
{
    self = [super init];
    if (self) {
        //initialisation of base url
        MIDefaultTracker* tracker = [MIDefaultTracker sharedInstance];
        NSString *eid = [[MIDefaultTracker sharedInstance] anonymousTracking] ? @"nc=1&": [NSString stringWithFormat:@"eid=%@&", [tracker generateEverId]];
        _baseUrl = [[NSString alloc] initWithFormat:@"%@/%@/batch?%@X-WT-UA=%@", [MappIntelligence getUrl], [MappIntelligence getId],  eid, [[[MIRequestUrlBuilder alloc] init] codeString:[tracker generateUserAgent]]];
        _dbManager = [MIDatabaseManager shared];
        _loger = [MappIntelligenceLogger shared];
        
    }
    return self;
}

-(void)sendBatchForRequestsInBackground: (BOOL) background withCompletition:(void (^)(NSError *error))handler {
    (void)background;
    [_dbManager fetchAllRequestsFromInterval:[[MappIntelligence shared] batchSupportSize] andWithCompletionHandler:^(NSError * _Nonnull error, id  _Nullable data) {
        if (error) {
            handler(error);
            return;
        }
        MIRequestData* dt = (MIRequestData*)data;
        NSArray<NSString *>* bodies = [self createBatchWith:dt];
        MITrackerRequest *request = [MITrackerRequest shared];
        NSMutableArray<NSString *> *sendableBodies = [NSMutableArray array];
        for (NSString *body in bodies) {
            if (![body isEqualToString:@"wt?"]) {
                [sendableBodies addObject:body];
            }
        }
        if (sendableBodies.count == 0) {
            handler(nil);
            return;
        }

        dispatch_group_t group = dispatch_group_create();
        __block NSError *firstError = nil;
        for (NSString *body in sendableBodies) {
            dispatch_group_enter(group);
            [request sendRequestWith:[[NSURL alloc] initWithString:self->_baseUrl]
                             andBody:body
                     andCompletition:^(NSError *sendError) {
                @synchronized (self) {
                    if (sendError && !firstError) {
                        firstError = sendError;
                    }
                }
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            if (!firstError) {
                [self->_loger logObj:@"Batch request sent successfully"
                      forDescription:kMappIntelligenceLogLevelDescriptionDebug];
                [self->_dbManager removeRequestsDB:[self getRequestIDs:dt]];
            }
            handler(firstError);
        });
    }];
}

- (NSArray<NSString *> *)createBatchWith:(MIRequestData *)data {
  NSMutableArray *array = [[NSMutableArray alloc] init];
    if(data.requests.count == 0) {
        return array;
    }
  const NSUInteger maximumRequestsPerBody = 5000;
  for (NSUInteger start = 0; start < data.requests.count; start += maximumRequestsPerBody) {
    NSUInteger length = MIN(maximumRequestsPerBody, data.requests.count - start);
    NSArray *requests = [data.requests subarrayWithRange:NSMakeRange(start, length)];
    NSMutableString *body = [[NSMutableString alloc] init];
    for (MIDBRequest *req in requests) {
        NSURL *url = [req urlForBatchSupprot:YES];
        if (!url) {
            continue;
        }
        NSString *query = [url query];
        if (!query) {
            continue;
        }
        NSString* partOfBody = [query stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        if (!partOfBody || [partOfBody isEqualToString:@""] || [partOfBody isEqualToString:@" "]) {
            continue;
        }
        [body appendString:@"wt?"];
        [body appendString:partOfBody];
        [body appendString:@"\n"];
    }
    if (body.length != 0) {
        [array addObject:body];
    }
  }
  return array;
}

-(NSArray* )getRequestIDs:(MIRequestData*) data {
    NSMutableArray* array = [[NSMutableArray alloc] init];
    for (MIDBRequest* req in data.requests) {
        [array addObject:req.uniqueId];
    }
    return array;
}


@end
