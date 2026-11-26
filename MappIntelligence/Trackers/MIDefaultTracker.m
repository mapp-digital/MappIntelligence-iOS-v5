//
//  MIDefaultTracker.m
//  MappIntelligenceSDK
//
//  Created by Vladan Randjelovic on 11/02/2020.
//  Copyright © 2020 Mapp Digital US, LLC. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "MIDefaultTracker.h"
#import "MappIntelligenceLogger.h"
#import "MappIntelligence.h"
#import "MIProperties.h"
#import "MIEnvironment.h"
#import "MIConfiguration.h"
#import "MIRequestTrackerBuilder.h"
#import "MITrackerRequest.h"
#import "MIRequestUrlBuilder.h"
#import "MIUIFlowObserver.h"
#import "MIDatabaseManager.h"
#import "MIRequestData.h"
#import "MIRequestBatchSupportUrlBuilder.h"

#ifdef DEBUG
// Test-only hook to override database manager singleton
@interface MIDatabaseManager (TestHook)
+ (void)setShared:(MIDatabaseManager *)manager;
@end
#endif

#import <objc/runtime.h>

@implementation NSThread(isLocking)

static int waiting_condition_key;

-(BOOL) isWaitingOnCondition {
    // here, we sleep for a microsecond (1 millionth of a second) so that the
    // other thread can catch up,  and actually call 'wait'. This time
    // interval is so small that you will never notice it in an actual
    // application, it's just here because of how multithreaded
    // applications work.
    usleep(1);

    BOOL val = [objc_getAssociatedObject(self, &waiting_condition_key) boolValue];

    // sleep before and after so it works on both edges
    usleep(1);

    return val;
}

-(void) setIsWaitingOnCondition:(BOOL) value {
        objc_setAssociatedObject(self, &waiting_condition_key, @(value), OBJC_ASSOCIATION_RETAIN);
}

@end

@implementation NSCondition(isLocking)

+(void) load {
    Method old = class_getInstanceMethod(self, @selector(wait));
    Method new = class_getInstanceMethod(self, @selector(_wait));

    method_exchangeImplementations(old, new);
}

-(void) _wait {
    // this is the replacement for the original wait method
    [[NSThread currentThread] setIsWaitingOnCondition:YES];

    // call  the original implementation, which now resides in the same name as this method
    [self _wait];

    [[NSThread currentThread] setIsWaitingOnCondition:NO];
}

@end


#define appHibernationDate @"appHibernationDate"
#define appVersion @"appVersion"
#define configuration @"configuration"
#define everId @"everId"
#define anonymous @"anonymous"
#define legacyEverId @"webtrekk.everId"
#define isFirstEventOfApp @"isFirstEventOfApp"
#define legacyIsFirstEventOfApp @"webtrekk.isFirstEventOfApp"

@interface MIDefaultTracker ()

@property MIConfiguration *config;
@property MappIntelligenceLogger *logger;
@property MITrackingEvent *event;
@property MIRequestUrlBuilder *requestUrlBuilder;
@property NSMutableArray<void (^)(void)> *pendingBatchSends;
@property BOOL batchSendInProgress;
@property NSUserDefaults* defaults;
@property BOOL isFirstEventOpen;
@property BOOL isFirstEventOfSession;
@property MIUIFlowObserver *flowObserver;
@property NSCondition *conditionUntilGetFNS;
@property dispatch_queue_t queue;

- (void)enqueueRequestForEvent:(MITrackingEvent *)event;
- (MIProperties *)generateRequestProperties;

@end

@implementation MIDefaultTracker : NSObject

static MIDefaultTracker *sharedTracker = nil;
static NSString *everID;
static NSString *userAgent;

+ (nullable instancetype)sharedInstance {

  static MIDefaultTracker *shared = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    shared = [[MIDefaultTracker alloc] init];
  });
  return shared;
}

+ (BOOL)isAnonymousTrackingEnabled {
  return [[MIDefaultTracker sharedDefaults] boolForKey:anonymous];
}

- (instancetype)init {
  if (!sharedTracker) {
    sharedTracker = [super init];
//      if (_anonymousTracking == NULL) {
//          _anonymousTracking = [[MIDefaultTracker sharedDefaults] boolForKey:anonymous];
//      }
      NSNumber *number = @1;
     [[NSUserDefaults standardUserDefaults] setObject: number forKey:@"FirstOpen"];
     [[NSUserDefaults standardUserDefaults] synchronize];
      _isItFlutter = NO;
    _temporaryID = NULL;
    everID = [sharedTracker generateEverId];
    _config = [[MIConfiguration alloc] init];
    _logger = [MappIntelligenceLogger shared];
    _defaults = [NSUserDefaults standardUserDefaults];
    _usageStatistics = [[MIUsageStatistics alloc] init];
    _flowObserver = [[MIUIFlowObserver alloc] initWith:self];
    [_flowObserver setup];
    _conditionUntilGetFNS = [[NSCondition alloc] init];
    _isReady = NO;
    [self generateUserAgent];
    [self initializeTracking];
      //it seems that is impossible to have queues on both places, so I will use the same one from database
      _queue = [[MIDatabaseManager shared] getExecutionQueue];
      //dispatch_queue_create("Inserting Requests", NULL);
      //this is added here because Flutter change the order of methods execution and the request was not sent at all.
      // Delay execution of my block for 10 seconds.
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
          [self fireSignal];
      });
  }
  return sharedTracker;
}

- (NSString*)generateUserAgent {
  NSString *properties = [MIEnvironment.operatingSystemName
      stringByAppendingFormat:@" %@; %@; %@", MIEnvironment.operatingSystemVersionString,
                            MIEnvironment.deviceModelString,
                          [[NSLocale currentLocale]     localeIdentifier]];
  userAgent =
      [[NSString alloc] initWithFormat:@"Tracking Library %@ (%@))",
       MappIntelligence.version, properties];
    return userAgent;
}

- (void)initializeTracking {
  _config.serverUrl = [[NSURL alloc] initWithString:[MappIntelligence getUrl]];
  _config.MappIntelligenceId = [MappIntelligence getId];
  _config.requestInterval = [[MappIntelligence shared] requestInterval];
  _requestUrlBuilder =
      [[MIRequestUrlBuilder alloc] initWithUrl:_config.serverUrl
                                   andWithId:_config.MappIntelligenceId];
}

- (void)setupVersion:(NSString *)version andPlatform:(NSString *)platform {
    _version = version;
    _platform = platform;
}

- (BOOL)isBackgroundSendoutEnabled {
    return [[MappIntelligence shared] enableBackgroundSendout];
}

- (BOOL)isUserMatchingEnabled {
    return [[MappIntelligence shared] enableUserMatching];
}

- (void)sendRequestFromDatabaseWithCompletionHandler:(void (^)(NSError * _Nullable))handler {
    // When batch is OFF, we still fetch a window of requests and send them one by one.
    // Choose a reasonable fixed window size for non-batch mode.
    const double nonBatchWindow = 1000.0;
    double fetchLimit = ([[MappIntelligence shared] batchSupportEnabled] ? [[MappIntelligence shared] batchSupportSize] : nonBatchWindow);
    [[MIDatabaseManager shared] fetchAllRequestsFromInterval: fetchLimit andWithCompletionHandler:^(NSError * _Nonnull error, id  _Nullable data) {
        if (error) {
            handler(error);
            return;
        }
        MIRequestData* dt = (MIRequestData*)data;
        [dt sendAllRequestsWithCompletitionHandler:^(NSError * _Nullable sendError) {
            if(sendError) {
                [self->_logger logObj:[[NSString alloc] initWithFormat:@"An error occurred while sending track requests to Mapp Intelligence: %@!", [sendError description]] forDescription:kMappIntelligenceLogLevelDescriptionDebug];
            }
            handler(sendError);
        }];
    }];
}

- (void)removeAllRequestsFromDBWithCompletionHandler:(void (^)(NSError * _Nullable))handler {
    [[MIDatabaseManager shared] deleteAllRequest];
    //TODO: handle deletation error
    handler(nil);
}
- (void)sendBatchForRequestInBackground:(BOOL)background withCompletionHandler:(void (^)(NSError * _Nullable))handler {
    void (^send)(void) = ^{
        MIRequestBatchSupportUrlBuilder *builder = [[MIRequestBatchSupportUrlBuilder alloc] init];
        [builder sendBatchForRequestsInBackground:background withCompletition:^(NSError *error) {
            if (error) {
                [self->_logger logObj:@"An error occurred while sending batch requests to Mapp Intelligence." forDescription:kMappIntelligenceLogLevelDescriptionDebug];
            }

            void (^nextSend)(void) = nil;
            @synchronized (self) {
                [self.pendingBatchSends removeObjectAtIndex:0];
                if (self.pendingBatchSends.count > 0) {
                    nextSend = self.pendingBatchSends.firstObject;
                } else {
                    self.batchSendInProgress = NO;
                }
            }
            handler(error);
            if (nextSend) {
                nextSend();
            }
        }];
    };

    BOOL shouldStart = NO;
    @synchronized (self) {
        if (!self.pendingBatchSends) {
            self.pendingBatchSends = [NSMutableArray array];
        }
        [self.pendingBatchSends addObject:[send copy]];
        if (!self.batchSendInProgress) {
            self.batchSendInProgress = YES;
            shouldStart = YES;
        }
    }
    // Keep the next fetch behind the previous POST and database deletion.
    if (shouldStart) {
        send();
    }
}

- (NSString *)generateEverId {
    if (_anonymousTracking) {
        return @"";
    }
  NSString *tmpEverId = [[MIDefaultTracker sharedDefaults] stringForKey:everId];
  // https://nshipster.com/nil/ read for more explanation
  if (tmpEverId != nil) {
      [[MIDefaultTracker sharedDefaults] setValue:tmpEverId forKey:everId];
      [[MIDefaultTracker sharedDefaults] synchronize];
      everID = tmpEverId;
    return tmpEverId;
  } else {
      tmpEverId = [self getNewEverID];
      [[MIDefaultTracker sharedDefaults] setValue:tmpEverId forKey:everId];
      [[MIDefaultTracker sharedDefaults] synchronize];
      everID = tmpEverId;
    return tmpEverId;
  }

  return @"";
}

- (void)setAnonymousTracking:(BOOL)anonymousTracking {
    _anonymousTracking = anonymousTracking;
    [[MIDefaultTracker sharedDefaults] setBool:anonymousTracking forKey:anonymous];
    if (anonymousTracking) {
        [[MIDefaultTracker sharedDefaults] removeObjectForKey:everId];
    }
    [[MIDefaultTracker sharedDefaults] synchronize];
}
- (void)setIsItFlutter:(BOOL)isItFlutter {
    _isItFlutter = isItFlutter;
}

- (void)setEverIDFromString:(NSString *_Nonnull)everIDString {
    [[[MIDefaultTracker sharedInstance] usageStatistics] setSetEverId:[NSNumber numberWithInt:1]];
    if (_anonymousTracking) {
        [[MappIntelligenceLogger shared] logObj:@"It is not possible to set ever ID while anonymous tracking is turn on." forDescription:kMappIntelligenceLogLevelDescriptionDebug];
        return;
    }
    everID = everIDString;
    [[MIDefaultTracker sharedDefaults] setValue:everIDString forKey:everId];
    [[MIDefaultTracker sharedDefaults] synchronize];
    [[sharedTracker usageStatistics] setSetEverId:[NSNumber numberWithInt:1]];
}

- (NSString *)getNewEverID {
    if (_anonymousTracking) {
        [[MappIntelligenceLogger shared] logObj:@"It is not possible to generate new ever ID while anonymous tracking is turn on." forDescription:kMappIntelligenceLogLevelDescriptionDebug];
    }
  NSString *tmpEverId = [[NSString alloc]
      initWithFormat:@"6%010.0f%08u",
                     [[[NSDate alloc] init] timeIntervalSince1970],
                     arc4random_uniform(99999999) + 1];
  [[MIDefaultTracker sharedDefaults] setValue:tmpEverId forKey:everId];

  if ([everId isEqual:[[NSNull alloc] init]]) {
    @throw @"Cannot generate everID";
  }
  return tmpEverId;
}
- (NSError *_Nullable)track:(UIViewController *)controller {
  NSString *CurrentSelectedCViewController =
      NSStringFromClass([controller class]);
  return [self trackWith:CurrentSelectedCViewController];
}
- (NSError *)trackWithEvent:(MITrackingEvent *)event {
      if (![_defaults stringForKey:isFirstEventOfApp]) {
        [_defaults setBool:YES forKey:isFirstEventOfApp];
        [_defaults synchronize];
        _isFirstEventOpen = YES;
        _isFirstEventOfSession = YES;
      } else {
        _isFirstEventOpen = NO;
      }
    
      dispatch_async(_queue,
                     ^(void) {
                       // Background Thread
                       [self->_conditionUntilGetFNS lock];
                       while (!self->_isReady)
                         [self->_conditionUntilGetFNS wait];
                         [self enqueueRequestForEvent:event];
                         [self->_conditionUntilGetFNS signal];
                         [self->_conditionUntilGetFNS unlock];
                     });
        
        return NULL;
}

- (NSError *)trackWithCustomEvent:(MITrackingEvent *)event {
      if (![_defaults stringForKey:isFirstEventOfApp]) {
        [_defaults setBool:YES forKey:isFirstEventOfApp];
        [_defaults synchronize];
        _isFirstEventOpen = YES;
        _isFirstEventOfSession = YES;
      } else {
        _isFirstEventOpen = NO;
      }
    
      dispatch_async(_queue,
                     ^(void) {
                       // Background Thread
                       [self->_conditionUntilGetFNS lock];
                       while (!self->_isReady)
                         [self->_conditionUntilGetFNS wait];
                         [self enqueueRequestForCustomEvent:event];
                         [self->_conditionUntilGetFNS signal];
                         [self->_conditionUntilGetFNS unlock];
                     });
        
        return NULL;
}

- (NSError *_Nullable)trackWith:(NSString *)name {
  if ([_config.MappIntelligenceId isEqual:@""] ||
      [_config.serverUrl.absoluteString isEqual:@""]) {
    NSString *msg =
        @"Request cannot be sent without a track domain and trackID.";
    [_logger logObj:msg
        forDescription:kMappIntelligenceLogLevelDescriptionError];
    NSString *domain = @"com.mapp.mappIntelligenceSDK.ErrorDomain";
    NSString *desc = NSLocalizedString(msg, @"");
    NSDictionary *userInfo = @{NSLocalizedDescriptionKey : desc};
    NSError *error =
        [NSError errorWithDomain:domain code:-101 userInfo:userInfo];
    return error;
  }
  if ([name length] > 255) {
      NSString *msg =
      @"ContentID contains more than 255 characters, characters will be removed automatically.";
    [_logger logObj:msg
        forDescription:kMappIntelligenceLogLevelDescriptionWarning];
      NSRange range = NSMakeRange(0, 254);
      name =  [name substringWithRange:range];
  }
  if (![_defaults stringForKey:isFirstEventOfApp]) {
    [_defaults setBool:YES forKey:isFirstEventOfApp];
    [_defaults synchronize];
    _isFirstEventOpen = YES;
    _isFirstEventOfSession = YES;
  } else {
    _isFirstEventOpen = NO;
  }

  [_logger logObj:[[NSString alloc] initWithFormat:@"Content ID is: %@", name]
      forDescription:kMappIntelligenceLogLevelDescriptionDebug];

  // create request with page event
    MITrackingEvent *event = [[MITrackingEvent alloc] init];
  [event setPageName:name];

  dispatch_async(_queue,
                 ^(void) {
                   // Background Thread
                   [self->_conditionUntilGetFNS lock];
                   while (!self->_isReady)
                     [self->_conditionUntilGetFNS wait];
                   //dispatch_async(dispatch_get_main_queue(), ^(void) {
                     // Run UI Updates
                     [self enqueueRequestForEvent:event];
                     [self->_conditionUntilGetFNS signal];
                     [self->_conditionUntilGetFNS unlock];
                   //});
                 });
    
    return NULL;
}

- (void)enqueueRequestForEvent:(MITrackingEvent *)event {
  MIProperties *requestProperties = [self generateRequestProperties];
  requestProperties.locale = [NSLocale currentLocale];

  [requestProperties setIsFirstEventOfApp:_isFirstEventOpen];
  [requestProperties setIsFirstEventOfSession:_isFirstEventOfSession];
  [requestProperties setIsFirstEventAfterAppUpdate:NO];
  //[requestProperties setEverId:[[MIDefaultTracker sharedDefaults] stringForKey:everId]];

  MIRequestTrackerBuilder *builder =
      [[MIRequestTrackerBuilder alloc] initWithConfoguration:self.config];

    MITrackerRequest *request =
      [builder createRequestWith:event andWith:requestProperties];
    NSURL* url = [_requestUrlBuilder urlForRequest:request withCustomData:NO];
    MIDBRequest *r = [self->_requestUrlBuilder dbRequest];
    if (!url)
        return;
    [r setStatus:ACTIVE];
    BOOL status = [[MIDatabaseManager shared] insertRequest:r];
    [_logger logObj:[NSString stringWithFormat: @"request written with success: %d", status] forDescription:kMappIntelligenceLogLevelDescriptionDebug];
  _isFirstEventOfSession = NO;
  _isFirstEventOpen = NO;
}

- (MIProperties *)generateRequestProperties {
  return [[MIProperties alloc] initWithEverID:everID
                            andSamplingRate:0
                               withTimeZone:[NSTimeZone localTimeZone]
                              withTimestamp:[NSDate date]
                              withUserAgent:userAgent];
}

+ (NSUserDefaults *)sharedDefaults {
  return [NSUserDefaults standardUserDefaults];
}

- (void)initHibernate {
  NSDate *date = [[NSDate alloc] init];
  [_logger logObj:[[NSString alloc] initWithFormat:@"save current date for "
                                                   @"session detection %@ "
                                                   @"with defaults %d",
                                                   date, _defaults == NULL]
      forDescription:kMappIntelligenceLogLevelDescriptionDebug];
  [_defaults setObject:date forKey:appHibernationDate];
  _isReady = NO;
}
- (void)updateFirstSessionWith:(UIApplicationState)state {
  if (state == UIApplicationStateInactive) {
    _isFirstEventOfSession = YES;
     [self checkIfAppUpdated];
  } else {
    _isFirstEventOfSession = NO;
  }
  [self fireSignal];
//  [self checkIfAppUpdated];
}

- (void)fireSignal {
  _isReady = YES;
  [_conditionUntilGetFNS signal];
  [_conditionUntilGetFNS unlock];
}

- (void)reset {
  sharedTracker = NULL;
  sharedTracker = [self init];
  _isReady = YES;
  [_defaults removeObjectForKey:isFirstEventOfApp];
  [_defaults synchronize];
  everID = [self getNewEverID];
}

- (void) checkIfAppUpdated {
    if (!_queue) {
        return;
    }
    if (MIEnvironment.appUpdated) {
        _isFirstEventOfSession = YES;
        MIActionEvent *updateEvent = [[MIActionEvent alloc] initWithName:@"webtrekk_ignore"];
        updateEvent.sessionParameters = [[MISessionParameters alloc] initWithParameters: @{@815:@"1"}];
        [self trackWithEvent: updateEvent];
    }
}

- (void)enqueueRequestForCustomEvent:(MITrackingEvent *)event {
    MIProperties *requestProperties = [self generateRequestProperties];
    requestProperties.locale = [NSLocale currentLocale];

    [requestProperties setIsFirstEventOfApp:_isFirstEventOpen];
    [requestProperties setIsFirstEventOfSession:_isFirstEventOfSession];
    [requestProperties setIsFirstEventAfterAppUpdate:NO];
    [requestProperties setEverId:[[MIDefaultTracker sharedDefaults] stringForKey:everId]];

    MIRequestTrackerBuilder *builder =
        [[MIRequestTrackerBuilder alloc] initWithConfoguration:self.config];

      MITrackerRequest *request =
        [builder createRequestWith:event andWith:requestProperties];
    NSURL* url = [_requestUrlBuilder urlForRequest:request withCustomData:YES];
      MIDBRequest *r = [self->_requestUrlBuilder dbRequest];
    if (!url)
        return;
      [r setStatus:ACTIVE];
      BOOL status = [[MIDatabaseManager shared] insertRequest:r];
      [_logger logObj:[NSString stringWithFormat: @"request written with success: %d", status] forDescription:kMappIntelligenceLogLevelDescriptionDebug];
    _isFirstEventOfSession = NO;
    _isFirstEventOpen = NO;
}

-(void) migrateData {
    NSString *legacyEID = [[MIDefaultTracker sharedDefaults] stringForKey:legacyEverId];
    if (legacyEID != nil) {
        [[MIDefaultTracker sharedDefaults] setValue:legacyEID forKey:everId];
    }
    if ([[MIDefaultTracker sharedDefaults] stringForKey:legacyIsFirstEventOfApp]) {
        [[MIDefaultTracker sharedDefaults] setBool:NO forKey:isFirstEventOfApp];
    }
}

@end
#ifdef DEBUG
#import "MIDatabaseManager.h"

static MIDatabaseManager *_mi_test_shared_db_manager = nil;

@interface MIDatabaseManager (TestHookPrivate)
+ (MIDatabaseManager *)shared;
@end

@implementation MIDatabaseManager (TestHook)
+ (void)setShared:(MIDatabaseManager *)manager {
    _mi_test_shared_db_manager = manager;
}
@end

// Swizzle +shared to return the test instance when set.
__attribute__((constructor)) static void mi_override_dbmanager_shared(void) {
    Class cls = object_getClass([MIDatabaseManager class]);
    SEL originalSel = @selector(shared);
    Method originalMethod = class_getClassMethod(cls, originalSel);
    if (!originalMethod) { return; }

    IMP originalIMP = method_getImplementation(originalMethod);
    IMP newIMP = imp_implementationWithBlock(^id(id _self){
        if (_mi_test_shared_db_manager) {
            return _mi_test_shared_db_manager;
        }
        typedef id (*Fn)(id, SEL);
        return ((Fn)originalIMP)(_self, originalSel);
    });
    method_setImplementation(originalMethod, newIMP);
}
#endif
