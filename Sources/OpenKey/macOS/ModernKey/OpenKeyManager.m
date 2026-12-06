//
//  OpenKeyManager.m
//  OpenKey
//
//  Created by Tuyen on 1/27/19.
//  Copyright © 2019 Tuyen Mai. All rights reserved.
//

#import "OpenKeyManager.h"
#import <Carbon/Carbon.h>
#import <IOKit/IOKitLib.h>
#import <ApplicationServices/ApplicationServices.h>
#include <libproc.h>
#include <signal.h>
#include <errno.h>

@implementation OpenKeySecureInputInfo
@end

extern void OpenKeyInit(void);

extern CGEventRef OpenKeyCallback(CGEventTapProxy proxy,
                                  CGEventType type,
                                  CGEventRef event,
                                  void *refcon);

extern NSString* ConvertUtil(NSString* str);

@interface OpenKeyManager ()

@end

@implementation OpenKeyManager {

}
static BOOL _isInited = NO;

static CFMachPortRef      eventTap;
static CGEventMask        eventMask;
static CFRunLoopSourceRef runLoopSource;
static NSTimer           *tapWatchdogTimer;

+(BOOL)isInited {
    return _isInited;
}

+(BOOL)isEventTapEnabled {
    return _isInited && eventTap != NULL && CFMachPortIsValid(eventTap) && CGEventTapIsEnabled(eventTap);
}

+(void)reenableEventTap {
    if (eventTap != NULL && CFMachPortIsValid(eventTap)) {
        CGEventTapEnable(eventTap, true);
    } else if (_isInited) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self stopEventTap];
            [self initEventTap];
        });
    }
}

+(void)ensureEventTapActive {
    if (!_isInited) {
        return;
    }
    if (eventTap == NULL || !CFMachPortIsValid(eventTap)) {
        [self stopEventTap];
        [self initEventTap];
        return;
    }
    if (!CGEventTapIsEnabled(eventTap)) {
        CGEventTapEnable(eventTap, true);
    }
}

+(void)startTapWatchdog {
    if (tapWatchdogTimer != nil) {
        [tapWatchdogTimer invalidate];
        tapWatchdogTimer = nil;
    }
    tapWatchdogTimer = [NSTimer scheduledTimerWithTimeInterval:5.0
                                                       repeats:YES
                                                         block:^(NSTimer * _Nonnull timer) {
        [OpenKeyManager ensureEventTapActive];
    }];
    tapWatchdogTimer.tolerance = 1.0;
}

+(BOOL)initEventTap {
    if (_isInited) {
        [self ensureEventTapActive];
        return true;
    }
    
    //init modernKey
    OpenKeyInit();
    
    // Create an event tap. We are interested in key presses.
    eventMask = ((1 << kCGEventKeyDown) |
                 (1 << kCGEventKeyUp) |
                 (1 << kCGEventFlagsChanged) |
                 (1 << kCGEventLeftMouseDown) |
                 (1 << kCGEventRightMouseDown) |
                 (1 << kCGEventLeftMouseDragged) |
                 (1 << kCGEventRightMouseDragged));
    
    // Register at kCGAnnotatedSessionEventTap so replacement events posted via
    // CGEventTapPostEvent enter the stream AFTER kCGSessionEventTap listeners
    // (such as Chrome Remote Desktop's LocalKeyboardInputMonitorMac), preventing
    // remote desktop hosts from misclassifying Vietnamese accented output as
    // local physical keyboard activity.
    eventTap = CGEventTapCreate(kCGAnnotatedSessionEventTap,
                                kCGHeadInsertEventTap,
                                kCGEventTapOptionDefault,
                                eventMask,
                                OpenKeyCallback,
                                NULL);
    if (!eventTap) {
        // Fallback to tail of session tap if annotated tap creation is denied.
        eventTap = CGEventTapCreate(kCGSessionEventTap,
                                    kCGTailAppendEventTap,
                                    kCGEventTapOptionDefault,
                                    eventMask,
                                    OpenKeyCallback,
                                    NULL);
    }
    
    if (!eventTap) {
        
        fprintf(stderr, "failed to create event tap\n");
        return NO;
    }
    
    _isInited = YES;
    
    // Create a run loop source.
    runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0);
    
    // Add to the current run loop.
    CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, kCFRunLoopCommonModes);
    
    // Enable the event tap.
    CGEventTapEnable(eventTap, true);
    
    // Periodically verify the tap stays enabled after OOM/sleep/system stalls.
    [self startTapWatchdog];
    
    return YES;
}

+(BOOL)stopEventTap {
    if (tapWatchdogTimer != nil) {
        [tapWatchdogTimer invalidate];
        tapWatchdogTimer = nil;
    }
    if (_isInited) { //release all object
        if (runLoopSource != NULL) {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, kCFRunLoopCommonModes);
            CFRelease(runLoopSource);
            runLoopSource = NULL;
        }
        
        if (eventTap != NULL) {
            CGEventTapEnable(eventTap, false);
            CFMachPortInvalidate(eventTap);
            CFRelease(eventTap);
            eventTap = NULL;
        }
        
        _isInited = false;
    }
    return YES;
}

+(NSArray*)getTableCodes {
    return [[NSArray alloc] initWithObjects:
            @"Unicode",
            @"TCVN3 (ABC)",
            @"VNI Windows",
            @"Unicode tổ hợp",
            @"Vietnamese Locale CP 1258", nil];
}

+(NSString*)getBuildDate {
    return [NSString stringWithUTF8String:__DATE__];
}

#pragma mark -Convert feature
+(BOOL)quickConvert {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    NSString *htmlString = [pasteboard stringForType:NSPasteboardTypeHTML];
    NSString *rawString = [pasteboard stringForType:NSPasteboardTypeString];
    bool converted = false;
    if (htmlString != nil) {
        htmlString = ConvertUtil(htmlString);
        converted = true;
    }
    if (rawString != nil) {
        rawString = ConvertUtil(rawString);
        converted = true;
    }
    if (converted) {
        [pasteboard clearContents];
        if (htmlString != nil)
            [pasteboard setString:htmlString forType:NSPasteboardTypeHTML];
        if (rawString != nil)
            [pasteboard setString:rawString forType:NSPasteboardTypeString];
        
        return YES;
    }
    return NO;
}

+(void)showMessage:(NSWindow*)window message:(NSString*)msg subMsg:(NSString*)subMsg {
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:msg];
    [alert setInformativeText:subMsg];
    [alert addButtonWithTitle:@"OK"];
    if (window) {
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse returnCode) {
        }];
    } else {
        [alert runModal];
    }
}

#pragma mark -AutoUpdate feature

+(void)checkNewVersion:(NSWindow*)parent callbackFunc:(CheckNewVersionCallback) callback {
    //load new version config
    NSURLSession *aSession = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]];
    [[aSession dataTaskWithURL:[NSURL URLWithString:@"https://raw.githubusercontent.com/tuyenvm/OpenKey/master/version.json"] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (((NSHTTPURLResponse *)response).statusCode == 200) {
            if (data) {
                if(NSClassFromString(@"NSJSONSerialization")) {
                    NSError *error = nil;
                    id object = [NSJSONSerialization
                                 JSONObjectWithData:data
                                 options:0
                                 error:&error];
                    
                    if(error) {  }
                    if([object isKindOfClass:[NSDictionary class]]) {
                        NSDictionary *results = object;
                        NSDictionary *ver = [results valueForKey:@"latestVersion"];
                        NSString* versionCodeString = [ver valueForKey:@"versionCode"];
                        int versionCode = (int)[versionCodeString integerValue];
                        int currentVersionCode = (int)[((NSString*)[[NSBundle mainBundle] objectForInfoDictionaryKey: @"CFBundleVersion"]) integerValue];
                        
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (callback != nil) {
                                callback();
                            }
                            if (versionCode > currentVersionCode || callback != nil) {
                                [self showUpdateMessage:parent needUpdating:versionCode > currentVersionCode newVersion:[ver valueForKey:@"versionName"]];
                            }
                        });
                    }
                    else {
                        //oh my god
                    }
                }
                else {
                    //can not parse json
                }
            }
        }
    }] resume];
}

+(void)showUpdateMessage:(NSWindow*)parent needUpdating:(BOOL)needUpdating newVersion:(NSString*)versionString {
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:(needUpdating ? [NSString stringWithFormat:@"OpenKey Có phiên bản mới (%@), bạn có muốn cập nhật không?", versionString] : @"Bạn đang dùng phiên bản mới nhất!")];
    [alert setInformativeText:(needUpdating ? @"Bấm 'Có' để cập nhật OpenKey." : @"")];
    
    if (!needUpdating) {
        [alert addButtonWithTitle:@"OK"];
    } else {
        [alert addButtonWithTitle:@"Có"];
        [alert addButtonWithTitle:@"Không"];
    }
    if (parent == nil) {
        [alert.window makeKeyAndOrderFront:nil];
        [alert.window setLevel:NSStatusWindowLevel];
        NSModalResponse res = [alert runModal];
        if (res == 1000 && needUpdating) {
            [self launchUpdateHelper];
        }
    } else {
        [alert beginSheetModalForWindow:parent completionHandler:^(NSModalResponse returnCode) {
            if (returnCode == 1000 && needUpdating) {
                [self launchUpdateHelper];
            }
        }];
    }
}

+(void)launchUpdateHelper {
    //check update app has exist or not
    NSError *copyError = nil;
    NSString* target = [NSString stringWithFormat:@"%@/OpenKeyUpdate.app", [self getApplicationSupportFolder]];
    [[NSFileManager defaultManager] removeItemAtPath:target error:&copyError];
    if (![[NSFileManager defaultManager] fileExistsAtPath:target]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:[self getApplicationSupportFolder] withIntermediateDirectories:YES attributes:nil error:nil];
        
        if (![[NSFileManager defaultManager] copyItemAtPath:[self getUpdateBundlePath] toPath:target error:&copyError]) {
            NSLog(@"Error on copy");
        }
    }
    
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSURL *url = [NSURL fileURLWithPath:[workspace fullPathForApplication:target]];
    NSError *error = nil;
    NSArray *arguments = [NSArray arrayWithObjects: @"yeah", nil];
    [workspace launchApplicationAtURL:url options:0 configuration:[NSDictionary dictionaryWithObject:arguments forKey:NSWorkspaceLaunchConfigurationArguments] error:&error];
    
    [NSApp terminate:0]; //exit main app
}

+(NSString*)getApplicationSupportFolder {
    NSArray *paths = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *applicationSupportDirectory = [paths firstObject];
    return [NSString stringWithFormat:@"%@/OpenKey", applicationSupportDirectory];
}

+(NSString*)getUpdateBundlePath {
    NSString *currentpath = [[NSBundle mainBundle] bundlePath];
    return [NSString stringWithFormat:@"%@/Contents/Library/LoginItems/OpenKeyUpdate.app", currentpath];
}

#pragma mark - Secure Input Detection

static dispatch_queue_t _secureInputQueue = nil;
static CFAbsoluteTime _secureInputStartTime = 0;
static pid_t _initialCulpritPid = 0;
static pid_t _initialFrontmostPid = 0;
static BOOL _secureInputScanInFlight = NO;

static BOOL ok_isProcessAlive(pid_t pid) {
    if (pid <= 0) return NO;
    return (kill(pid, 0) == 0 || errno == EPERM);
}

static NSString *ok_executablePathForPid(pid_t pid) {
    if (pid <= 0) return nil;
    char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
    int ret = proc_pidpath(pid, pathBuf, sizeof(pathBuf));
    if (ret > 0) {
        return [NSString stringWithUTF8String:pathBuf];
    }
    return nil;
}

static BOOL ok_isLoginWindowPid(pid_t pid) {
    if (pid <= 0) return NO;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app != nil && [app.bundleIdentifier isEqualToString:@"com.apple.loginwindow"]) {
        return YES;
    }
    NSString *path = ok_executablePathForPid(pid);
    if (path != nil && [path hasSuffix:@"/loginwindow"]) {
        return YES;
    }
    return NO;
}

static pid_t ok_queryIOKitSecureInputPID(void) {
    io_registry_entry_t root = IORegistryGetRootEntry(kIOMainPortDefault);
    if (root == IO_OBJECT_NULL) {
        return 0;
    }
    CFTypeRef consoleUsersRef = IORegistryEntryCreateCFProperty(root, CFSTR("IOConsoleUsers"), kCFAllocatorDefault, 0);
    IOObjectRelease(root);
    if (consoleUsersRef == NULL) {
        return 0;
    }

    pid_t result = 0;
    if (CFGetTypeID(consoleUsersRef) == CFArrayGetTypeID()) {
        NSArray *users = (__bridge NSArray *)consoleUsersRef;
        uid_t myUid = getuid();
        for (id item in users) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *dict = (NSDictionary *)item;
            NSNumber *securePid = dict[@"kCGSSessionSecureInputPID"];
            if (![securePid isKindOfClass:[NSNumber class]] || [securePid intValue] <= 0) continue;
            NSNumber *uidNum = dict[@"kCGSSessionUserIDKey"];
            NSNumber *onConsole = dict[@"kCGSSessionOnConsoleKey"];
            if ((uidNum != nil && (uid_t)[uidNum unsignedIntValue] == myUid) ||
                (onConsole != nil && [onConsole boolValue])) {
                result = (pid_t)[securePid intValue];
                break;
            }
            if (result == 0) {
                result = (pid_t)[securePid intValue];
            }
        }
    }
    CFRelease(consoleUsersRef);
    return result;
}

static NSString *ok_queryFocusedWindowTitleForPid(pid_t pid) {
    if (pid <= 0) return nil;
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    if (appEl == NULL) return nil;
    AXUIElementSetMessagingTimeout(appEl, 0.15f);

    NSString *title = nil;
    CFTypeRef windowRef = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &windowRef) == kAXErrorSuccess && windowRef != NULL) {
        CFTypeRef titleRef = NULL;
        if (AXUIElementCopyAttributeValue((AXUIElementRef)windowRef, kAXTitleAttribute, &titleRef) == kAXErrorSuccess && titleRef != NULL) {
            if (CFGetTypeID(titleRef) == CFStringGetTypeID()) {
                NSString *candidate = (__bridge NSString *)titleRef;
                if (candidate.length > 0) {
                    title = [candidate copy];
                }
            }
            CFRelease(titleRef);
        }
        CFRelease(windowRef);
    }

    if (title == nil) {
        CFTypeRef windowsRef = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &windowsRef) == kAXErrorSuccess && windowsRef != NULL) {
            if (CFGetTypeID(windowsRef) == CFArrayGetTypeID()) {
                NSArray *windows = (__bridge NSArray *)windowsRef;
                for (id win in windows) {
                    CFTypeRef titleRef = NULL;
                    if (AXUIElementCopyAttributeValue((__bridge AXUIElementRef)win, kAXTitleAttribute, &titleRef) == kAXErrorSuccess && titleRef != NULL) {
                        if (CFGetTypeID(titleRef) == CFStringGetTypeID()) {
                            NSString *candidate = (__bridge NSString *)titleRef;
                            if (candidate.length > 0) {
                                title = [candidate copy];
                                CFRelease(titleRef);
                                break;
                            }
                        }
                        CFRelease(titleRef);
                    }
                }
            }
            CFRelease(windowsRef);
        }
    }

    CFRelease(appEl);
    return title;
}

static BOOL ok_hasFocusedSecureTextField(pid_t pid) {
    if (pid <= 0) return NO;
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    if (appEl == NULL) return NO;
    AXUIElementSetMessagingTimeout(appEl, 0.10f);

    BOOL isSecure = NO;
    CFTypeRef focusedEl = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute, &focusedEl) == kAXErrorSuccess && focusedEl != NULL) {
        CFTypeRef subroleRef = NULL;
        if (AXUIElementCopyAttributeValue((AXUIElementRef)focusedEl, kAXSubroleAttribute, &subroleRef) == kAXErrorSuccess && subroleRef != NULL) {
            if (CFGetTypeID(subroleRef) == CFStringGetTypeID()) {
                NSString *subrole = (__bridge NSString *)subroleRef;
                if ([subrole isEqualToString:(NSString *)kAXSecureTextFieldSubrole]) {
                    isSecure = YES;
                }
            }
            CFRelease(subroleRef);
        }
        CFRelease(focusedEl);
    }

    CFRelease(appEl);
    return isSecure;
}

static pid_t ok_findPidWithFocusedSecureTextField(NSString **outWindowTitle) {
    pid_t myPid = [[NSProcessInfo processInfo] processIdentifier];
    NSArray<NSRunningApplication *> *apps = [[NSWorkspace sharedWorkspace] runningApplications];
    for (NSRunningApplication *app in apps) {
        if (app.activationPolicy != NSApplicationActivationPolicyRegular) continue;
        pid_t pid = app.processIdentifier;
        if (pid <= 0 || pid == myPid) continue;
        if (ok_hasFocusedSecureTextField(pid)) {
            if (outWindowTitle != NULL) {
                *outWindowTitle = ok_queryFocusedWindowTitleForPid(pid);
            }
            return pid;
        }
    }
    return 0;
}

+(BOOL)isSecureInputEnabled {
    return IsSecureEventInputEnabled() ? YES : NO;
}

+(void)resetSecureInputTracking {
    _secureInputStartTime = 0;
    _initialCulpritPid = 0;
    _initialFrontmostPid = 0;
}

+(void)inspectSecureInputWithCompletion:(void (^)(OpenKeySecureInputInfo *info))completion {
    if (completion == nil) return;

    BOOL enabled = IsSecureEventInputEnabled() ? YES : NO;
    if (!enabled) {
        [self resetSecureInputTracking];
        OpenKeySecureInputInfo *info = [[OpenKeySecureInputInfo alloc] init];
        info.enabled = NO;
        if ([NSThread isMainThread]) {
            completion(info);
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(info);
            });
        }
        return;
    }

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (_secureInputStartTime == 0) {
        _secureInputStartTime = now;
        NSRunningApplication *frontApp = [[NSWorkspace sharedWorkspace] frontmostApplication];
        pid_t myPid = [[NSProcessInfo processInfo] processIdentifier];
        if (frontApp != nil && frontApp.processIdentifier > 0 && frontApp.processIdentifier != myPid) {
            if (![frontApp.bundleIdentifier isEqualToString:@"com.apple.loginwindow"]) {
                _initialFrontmostPid = frontApp.processIdentifier;
            }
        }
    }
    NSTimeInterval duration = now - _secureInputStartTime;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _secureInputQueue = dispatch_queue_create("com.tuyenmai.openkey.secureinput", DISPATCH_QUEUE_SERIAL);
    });

    if (_secureInputScanInFlight) {
        return;
    }
    _secureInputScanInFlight = YES;

    pid_t initialCulpritSnapshot = _initialCulpritPid;
    pid_t initialFrontmostSnapshot = _initialFrontmostPid;

    dispatch_async(_secureInputQueue, ^{
        OpenKeySecureInputInfo *info = [[OpenKeySecureInputInfo alloc] init];
        info.enabled = YES;
        info.activeDuration = duration;

        pid_t rawPid = ok_queryIOKitSecureInputPID();
        info.rawSystemPid = rawPid;

        BOOL rawIsLoginWindow = ok_isLoginWindowPid(rawPid);
        pid_t resolvedPid = 0;
        NSString *resolvedWindowTitle = nil;

        if (rawPid > 0 && !rawIsLoginWindow && ok_isProcessAlive(rawPid)) {
            resolvedPid = rawPid;
            info.detectedByPasswordField = ok_hasFocusedSecureTextField(rawPid);
            resolvedWindowTitle = ok_queryFocusedWindowTitleForPid(rawPid);
            _initialCulpritPid = rawPid;
        } else {
            // macOS often reports loginwindow (or 0) even when another app (e.g. a Chrome
            // window with a focused password field) is actually holding Secure Input.
            // Scan running apps via Accessibility for an active AXSecureTextField first.
            NSString *axTitle = nil;
            pid_t axPid = ok_findPidWithFocusedSecureTextField(&axTitle);
            if (axPid > 0) {
                resolvedPid = axPid;
                resolvedWindowTitle = axTitle;
                info.detectedByPasswordField = YES;
                _initialCulpritPid = axPid;
            } else if (initialCulpritSnapshot > 0 && !ok_isLoginWindowPid(initialCulpritSnapshot) && ok_isProcessAlive(initialCulpritSnapshot)) {
                resolvedPid = initialCulpritSnapshot;
                resolvedWindowTitle = ok_queryFocusedWindowTitleForPid(initialCulpritSnapshot);
                info.detectedByInitialTrigger = YES;
            } else if (initialFrontmostSnapshot > 0 && !ok_isLoginWindowPid(initialFrontmostSnapshot) && ok_isProcessAlive(initialFrontmostSnapshot) && rawPid == 0) {
                resolvedPid = initialFrontmostSnapshot;
                resolvedWindowTitle = ok_queryFocusedWindowTitleForPid(initialFrontmostSnapshot);
                info.detectedByInitialTrigger = YES;
            } else if (rawPid > 0) {
                resolvedPid = rawPid;
                info.isLoginWindow = rawIsLoginWindow;
            }
        }

        info.pid = resolvedPid;
        info.windowTitle = resolvedWindowTitle;
        if (resolvedPid > 0) {
            info.executablePath = ok_executablePathForPid(resolvedPid);
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:resolvedPid];
            if (app != nil && app.localizedName.length > 0) {
                info.appName = app.localizedName;
            } else if (info.executablePath.length > 0) {
                info.appName = [info.executablePath lastPathComponent];
            } else {
                info.appName = [NSString stringWithFormat:@"PID %d", resolvedPid];
            }
        } else {
            info.appName = @"Không xác định";
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            _secureInputScanInFlight = NO;
            // Re-verify Secure Input wasn't released while scanning
            if (!IsSecureEventInputEnabled()) {
                [OpenKeyManager resetSecureInputTracking];
                OpenKeySecureInputInfo *cleared = [[OpenKeySecureInputInfo alloc] init];
                cleared.enabled = NO;
                completion(cleared);
            } else {
                completion(info);
            }
        });
    });
}
@end
