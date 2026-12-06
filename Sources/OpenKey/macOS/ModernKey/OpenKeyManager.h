//
//  OpenKeyManager.h
//  ModernKey
//
//  Created by Tuyen on 1/27/19.
//  Copyright © 2019 Tuyen Mai. All rights reserved.
//

#ifndef OpenKeyManager_h
#define OpenKeyManager_h

#import <Cocoa/Cocoa.h>

typedef void (^CheckNewVersionCallback)(void);

@interface OpenKeySecureInputInfo : NSObject
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) pid_t pid;
@property (nonatomic, assign) pid_t rawSystemPid;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, copy) NSString *windowTitle;
@property (nonatomic, copy) NSString *executablePath;
@property (nonatomic, assign) BOOL isLoginWindow;
@property (nonatomic, assign) BOOL detectedByPasswordField;
@property (nonatomic, assign) BOOL detectedByInitialTrigger;
@property (nonatomic, assign) NSTimeInterval activeDuration;
@end

@interface OpenKeyManager : NSObject
+(BOOL)isInited;
+(BOOL)initEventTap;
+(BOOL)stopEventTap;
+(void)reenableEventTap;
+(void)ensureEventTapActive;
+(BOOL)isEventTapEnabled;

+(BOOL)isSecureInputEnabled;
+(void)inspectSecureInputWithCompletion:(void (^)(OpenKeySecureInputInfo *info))completion;
+(void)resetSecureInputTracking;

+(NSArray*)getTableCodes;

+(NSString*)getBuildDate;
+(void)showMessage:(NSWindow*)window message:(NSString*)msg subMsg:(NSString*)subMsg;

+(BOOL)quickConvert;

+(void)checkNewVersion:(NSWindow*)parent callbackFunc:(CheckNewVersionCallback) callback;
@end

#endif /* OpenKeyManager_h */
