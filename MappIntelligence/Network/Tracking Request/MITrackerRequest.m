//
//  TrackerRequest.m
//  MappIntelligenceSDK
//
//  Created by Stefan Stevanovic on 2/12/20.
//  Copyright © 2020 Mapp Digital US, LLC. All rights reserved.
//

#import "MITrackerRequest.h"
#import "MappIntelligenceLogger.h"
#import "Reachability.h"

@interface MITrackerRequest ()

@property MappIntelligenceLogger *loger;
@property NSURLSession *urlSession;
- (NSError *)errorForResponse:(NSURLResponse *)response transportError:(NSError *)transportError;

@end

@implementation MITrackerRequest
static MITrackerRequest *sharedInstance = nil;

+ (nullable instancetype)shared {
    static MITrackerRequest *shared = nil;

    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{

      shared = [[MITrackerRequest alloc] init];
    });

    return shared;
}

- (instancetype)init {
    if (!sharedInstance) {
      sharedInstance = [super init];
        _loger = [MappIntelligenceLogger shared];
        _urlSession = [NSURLSession sharedSession];
        [self createUrlSession];

    }
    return sharedInstance;
}

- (instancetype)initWithEvent:(MITrackingEvent *)event
            andWithProperties:(MIProperties *)properties {
  self = [self init];
  [self setEvent:event];
  [self setProperties:properties];
  return self;
}

- (NSURLSession *)sessionForRequest {
  Class testProtocolClass = NSClassFromString(@"MITestURLProtocol");
  if (testProtocolClass && [testProtocolClass isSubclassOfClass:[NSURLProtocol class]]) {
      NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
      configuration.protocolClasses = @[ testProtocolClass ];
      return [NSURLSession sessionWithConfiguration:configuration];
  }
  return _urlSession;
}

- (void)sendRequestWith:(NSURL *)url andCompletition:(nonnull void (^)(NSError * _Nonnull))handler {
  [_loger logObj:[[NSString alloc]
                     initWithFormat:@"Tracking Request: %@", [url absoluteURL]]
      forDescription:kMappIntelligenceLogLevelDescriptionInfo];

  NSURLSession *session = [self sessionForRequest];

  [[session
        dataTaskWithURL:url
      completionHandler:^(NSData *_Nullable data,
                          NSURLResponse *_Nullable response,
                          NSError *_Nullable error) {
        NSError *responseError = [self errorForResponse:response transportError:error];
        if (!responseError) {
          [self->_loger logObj:[[NSString alloc]
                                   initWithFormat:
                                       @"Response from tracking server: %@",
                                       [response description]]
                forDescription:kMappIntelligenceLogLevelDescriptionDebug];
        }
        handler(responseError);
      }] resume];
}

- (void)sendRequestWith:(NSURL *)url andBody:(NSString*)body andCompletition:(nonnull void (^)(NSError * _Nonnull))handler {
    NSURLRequest* request = [self createRequest:url andBody:body];
    NSURLSession *session = [self sessionForRequest];
    
    [[session dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSError *responseError = [self errorForResponse:response transportError:error];
        if (!responseError) {
            [self->_loger logObj:[[NSString alloc]
                                  initWithFormat:
                                  @"Response from tracking server for sended batch support: %@",
                                  [response description]]
                  forDescription:kMappIntelligenceLogLevelDescriptionDebug];
        }
        handler(responseError);
    }] resume];
}


- (void)sendBackgroundRequestWith:(NSURL *)url andBody:(NSString*)body {
    [self sendRequestWith:url andBody:body andCompletition:^(NSError *error) {
        // Retained for binary compatibility. UIApplication manages the
        // background execution time for this regular URL session request.
    }];
}

- (NSError *)errorForResponse:(NSURLResponse *)response transportError:(NSError *)transportError {
    if (transportError) {
        return transportError;
    }
    if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
        return [NSError errorWithDomain:@"com.mapp.intelligence.network"
                                   code:-1
                               userInfo:@{NSLocalizedDescriptionKey: @"The tracking server returned an invalid response."}];
    }
    NSInteger statusCode = [(NSHTTPURLResponse *)response statusCode];
    if (statusCode < 200 || statusCode >= 300) {
        return [NSError errorWithDomain:@"com.mapp.intelligence.network"
                                   code:statusCode
                               userInfo:@{NSLocalizedDescriptionKey: [NSHTTPURLResponse localizedStringForStatusCode:statusCode]}];
    }
    return nil;
}

- (NSURLRequest*) createRequest:(NSURL *)url andBody:(NSString*)body {
    [_loger logObj:[[NSString alloc]
                       initWithFormat:@"Tracking Request: %@ with body: %@", [url absoluteURL], body]
        forDescription:kMappIntelligenceLogLevelDescriptionInfo];

      NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
          cachePolicy:NSURLRequestUseProtocolCachePolicy
      timeoutInterval:60.0];
      [request addValue:@"text/plain; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
      [request addValue:@"text/plain; charset=utf-8" forHTTPHeaderField:@"Accept"];

      [request setHTTPMethod:@"POST"];
      [request setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO]];
    return request;
}


- (void)createUrlSession {
  NSURLSessionConfiguration *urlSessionConfiguration =
      [NSURLSessionConfiguration ephemeralSessionConfiguration];
  [urlSessionConfiguration
      setHTTPCookieAcceptPolicy:NSHTTPCookieAcceptPolicyNever];
  [urlSessionConfiguration setHTTPShouldSetCookies:NO];
  [urlSessionConfiguration setURLCache:NULL];
  [urlSessionConfiguration setURLCredentialStorage:NULL];
  [urlSessionConfiguration
      setRequestCachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData];
  [urlSessionConfiguration setShouldUseExtendedBackgroundIdleMode:YES];

  Class testProtocolClass = NSClassFromString(@"MITestURLProtocol");
  if (testProtocolClass && [testProtocolClass isSubclassOfClass:[NSURLProtocol class]]) {
      urlSessionConfiguration.protocolClasses = @[ testProtocolClass ];
  }

  _urlSession = [NSURLSession sessionWithConfiguration:urlSessionConfiguration];
  [_urlSession setSessionDescription:@"Mapp Intelligence Tracking"];
}

@end
