//
//  AppDelegate.m
//  ModernKey
//
//  Created by Tuyen on 1/18/19.
//  Copyright © 2019 Tuyen Mai. All rights reserved.
//

#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
#import <ServiceManagement/ServiceManagement.h>
#include <libproc.h>
#include <sys/proc_info.h>
#import "AppDelegate.h"
#import "ViewController.h"
#import "OpenKeyManager.h"
#import "MJAccessibilityUtils.h"

AppDelegate* appDelegate;
extern ViewController* viewController;
extern void OnTableCodeChange(void);
extern void OnInputMethodChanged(void);
extern void RequestNewSession(void);
extern void OnActiveAppChanged(void);
extern void queryFrontMostApp(void);

//see document in Engine.h
int vLanguage = 1;
int vInputType = 0;
int vFreeMark = 0;
int vCodeTable = 0;
int vCheckSpelling = 1;
int vUseModernOrthography = 1;
int vQuickTelex = 0;
#define DEFAULT_SWITCH_STATUS 0x7A000206 //default option + z
int vSwitchKeyStatus = DEFAULT_SWITCH_STATUS;
int vRestoreIfWrongSpelling = 0;
int vFixRecommendBrowser = 1;
int vUseMacro = 1;
int vUseMacroInEnglishMode = 1;
int vAutoCapsMacro = 0;
int vSendKeyStepByStep = 0;
int vUseSmartSwitchKey = 1;
int vUpperCaseFirstChar = 0;
int vTempOffSpelling = 0;
int vAllowConsonantZFWJ = 0;
int vQuickStartConsonant = 0;
int vQuickEndConsonant = 0;
int vRememberCode = 1; //new on version 2.0
int vOtherLanguage = 1; //new on version 2.0
int vTempOffOpenKey = 0; //new on version 2.0

int vShowIconOnDock = 0; //new on version 2.0

int vPerformLayoutCompat = 0;

//beta feature
int vFixChromiumBrowser = 0; //new on version 2.0

extern int convertToolHotKey;
extern bool convertToolDontAlertWhenCompleted;

@interface AppDelegate () <NSMenuDelegate>

@end


@implementation AppDelegate {
    NSWindowController *_mainWC;
    NSWindowController *_macroWC;
    NSWindowController *_convertWC;
    NSWindowController *_aboutWC;
    
    NSStatusItem *statusItem;
    NSMenu *theMenu;
    
    NSMenuItem* menuInputMethod;
    
    NSMenuItem* mnuTelex;
    NSMenuItem* mnuVNI;
    NSMenuItem* mnuSimpleTelex1;
    NSMenuItem* mnuSimpleTelex2;
    
    NSMenuItem* mnuUnicode;
    NSMenuItem* mnuTCVN;
    NSMenuItem* mnuVNIWindows;
    
    NSMenuItem* mnuUnicodeComposite;
    NSMenuItem* mnuVietnameseLocaleCP1258;
    
    NSMenuItem* mnuQuickConvert;
    id<NSObject> _latencyActivity;

    // Secure Input monitoring & warning UI
    NSMenuItem* mnuSecureInputHeader;
    NSMenuItem* mnuSecureInputSource;
    NSMenuItem* mnuSecureInputWindow;
    NSMenuItem* mnuSecureInputFocusApp;
    NSMenuItem* mnuSecureInputSeparator;
    NSTimer* _secureInputTimer;
    OpenKeySecureInputInfo* _secureInputInfo;
    NSPanel* _secureInputToastPanel;
    NSTimer* _secureInputToastHideTimer;
    CFAbsoluteTime _lastToastShownTime;
    BOOL _toastShownForCurrentEpisode;
}

-(void)askPermission {
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText: [NSString stringWithFormat:@"OpenKey cần bạn cấp quyền để có thể hoạt động!"]];
    [alert setInformativeText:@"Vui lòng chạy lại ứng dụng sau khi cấp quyền."];

    [alert addButtonWithTitle:@"Không"];
    [alert addButtonWithTitle:@"Cấp quyền"];

    [alert.window makeKeyAndOrderFront:nil];
    [alert.window setLevel:NSStatusWindowLevel];

    NSModalResponse res = [alert runModal];

    if (res == 1001) {
        MJAccessibilityOpenPanel();
    }

    [NSApp terminate:0];
}

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    appDelegate = self;
    
    [self registerSupportedNotification];
    
    //set quick tooltip
    [[NSUserDefaults standardUserDefaults] setObject: [NSNumber numberWithInt: 50]
                                              forKey: @"NSInitialToolTipDelay"];
    
    //check whether this app has been launched before that or not
    //Only check instances owned by current user (for multi-user/Fast User Switching support)
    uid_t currentUID = getuid();
    NSArray<NSRunningApplication *>* runningApps = [[NSWorkspace sharedWorkspace] runningApplications];
    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    BOOL alreadyRunning = NO;

    for (NSRunningApplication *app in runningApps) {
        if ([app.bundleIdentifier isEqualToString:OPENKEY_BUNDLE] &&
            app.processIdentifier != myPID) {
            pid_t pid = app.processIdentifier;
            struct proc_bsdinfo proc;
            int size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &proc, sizeof(proc));
            if (size == sizeof(proc) && proc.pbi_uid == currentUID) {
                alreadyRunning = YES;
                break;
            }
        }
    }

    if (alreadyRunning) {
        [NSApp terminate:nil];
        return;
    }
    
    // check if user granted Accessabilty permission
    if (!MJAccessibilityIsEnabled()) {
        [self askPermission];
        return;
    }
    
    vShowIconOnDock = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"vShowIconOnDock"];
    if (vShowIconOnDock)
        [NSApp setActivationPolicy: NSApplicationActivationPolicyRegular];
    
    if (vSwitchKeyStatus & 0x8000)
        NSBeep();

    [self createStatusBarMenu];
    
    // Prevent macOS App Nap / low-QoS throttling so the CGEventTap stays
    // responsive under memory pressure and avoids WindowServer tap timeouts.
    _latencyActivity = [[NSProcessInfo processInfo]
        beginActivityWithOptions:(NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical)
                          reason:@"Low-latency Vietnamese keyboard input tap"];

    //init
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![OpenKeyManager initEventTap]) {
            [self onControlPanelSelected];
        } else {
            NSInteger showui = [[NSUserDefaults standardUserDefaults] integerForKey:@"ShowUIOnStartup"];
            if (showui == 1) {
                [self onControlPanelSelected];
            }
        }
        [self setQuickConvertString];
    });
    
    //load default config if is first launch
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"NonFirstTime"] == 0) {
        [self loadDefaultConfig];
    }
    [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:@"NonFirstTime"];
    
    //check update if enable
    NSInteger dontCheckUpdate = [[NSUserDefaults standardUserDefaults] integerForKey:@"DontCheckUpdate"];
    if (!dontCheckUpdate)
        [OpenKeyManager checkNewVersion:nil callbackFunc:nil];
    
    //correct run on startup
    NSInteger val = [[NSUserDefaults standardUserDefaults] integerForKey:@"RunOnStartup"];
    [appDelegate setRunOnStartup:val];

    [self startSecureInputMonitor];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [self onControlPanelSelected];
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)aNotification {
    [self stopSecureInputMonitor];
    [OpenKeyManager stopEventTap];
    if (_latencyActivity != nil) {
        [[NSProcessInfo processInfo] endActivity:_latencyActivity];
        _latencyActivity = nil;
    }
}

-(void) createStatusBarMenu {
    NSStatusBar *statusBar = [NSStatusBar systemStatusBar];
    statusItem = [statusBar statusItemWithLength:NSVariableStatusItemLength];
    statusItem.button.image = [NSImage imageNamed:@"Status"];
    statusItem.button.alternateImage = [NSImage imageNamed:@"StatusHighlighted"];
    
    theMenu = [[NSMenu alloc] initWithTitle:@""];
    [theMenu setAutoenablesItems:NO];
    [theMenu setDelegate:self];

    mnuSecureInputHeader = [theMenu addItemWithTitle:@"⚠️ Bị chặn bởi Secure Input (xem chi tiết...)"
                                              action:@selector(onShowSecureInputDetails)
                                       keyEquivalent:@""];
    mnuSecureInputHeader.hidden = YES;

    mnuSecureInputSource = [theMenu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    mnuSecureInputSource.enabled = NO;
    mnuSecureInputSource.hidden = YES;

    mnuSecureInputWindow = [theMenu addItemWithTitle:@"" action:nil keyEquivalent:@""];
    mnuSecureInputWindow.enabled = NO;
    mnuSecureInputWindow.hidden = YES;

    mnuSecureInputFocusApp = [theMenu addItemWithTitle:@""
                                                action:@selector(onFocusSecureInputApp)
                                         keyEquivalent:@""];
    mnuSecureInputFocusApp.hidden = YES;

    mnuSecureInputSeparator = [NSMenuItem separatorItem];
    mnuSecureInputSeparator.hidden = YES;
    [theMenu addItem:mnuSecureInputSeparator];

    menuInputMethod = [theMenu addItemWithTitle:@"Bật Tiếng Việt"
                                                     action:@selector(onInputMethodSelected)
                                              keyEquivalent:@""];
    [theMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem* menuInputType = [theMenu addItemWithTitle:@"Kiểu gõ" action:nil keyEquivalent:@""];
    
    [theMenu addItem:[NSMenuItem separatorItem]];
    
    mnuUnicode = [theMenu addItemWithTitle:@"Unicode dựng sẵn" action:@selector(onCodeSelected:) keyEquivalent:@""];
    mnuUnicode.tag = 0;
    mnuTCVN = [theMenu addItemWithTitle:@"TCVN3 (ABC)" action:@selector(onCodeSelected:) keyEquivalent:@""];
    mnuTCVN.tag = 1;
    mnuVNIWindows = [theMenu addItemWithTitle:@"VNI Windows" action:@selector(onCodeSelected:) keyEquivalent:@""];
    mnuVNIWindows.tag = 2;
    NSMenuItem* menuCode = [theMenu addItemWithTitle:@"Bảng mã khác" action:nil keyEquivalent:@""];
    
    [theMenu addItem:[NSMenuItem separatorItem]];
    
    [theMenu addItemWithTitle:@"Công cụ chuyển mã..." action:@selector(onConvertTool) keyEquivalent:@""];
    mnuQuickConvert = [theMenu addItemWithTitle:@"Chuyển mã nhanh" action:@selector(onQuickConvert) keyEquivalent:@""];
    
    [theMenu addItem:[NSMenuItem separatorItem]];
    
    [theMenu addItemWithTitle:@"Bảng điều khiển..." action:@selector(onControlPanelSelected) keyEquivalent:@""];
    [theMenu addItemWithTitle:@"Gõ tắt..." action:@selector(onMacroSelected) keyEquivalent:@""];
    [theMenu addItemWithTitle:@"Giới thiệu" action:@selector(onAboutSelected) keyEquivalent:@""];
    [theMenu addItem:[NSMenuItem separatorItem]];
    
    [theMenu addItemWithTitle:@"Thoát" action:@selector(terminate:) keyEquivalent:@"q"];
    
    
    [self setInputTypeMenu:menuInputType];
    [self setCodeMenu:menuCode];
    
    //set menu
    [statusItem setMenu:theMenu];
    
    [self fillData];
}

-(void)setQuickConvertString {
    NSMutableString* hotKey = [NSMutableString stringWithString:@""];
    bool hasAdd = false;
    if (convertToolHotKey & 0x100) {
        [hotKey appendString:@"⌃"];
        hasAdd = true;
    }
    if (convertToolHotKey & 0x200) {
        if (hasAdd)
            [hotKey appendString:@" + "];
        [hotKey appendString:@"⌥"];
        hasAdd = true;
    }
    if (convertToolHotKey & 0x400) {
        if (hasAdd)
            [hotKey appendString:@" + "];
        [hotKey appendString:@"⌘"];
        hasAdd = true;
    }
    if (convertToolHotKey & 0x800) {
        if (hasAdd)
            [hotKey appendString:@" + "];
        [hotKey appendString:@"⇧"];
        hasAdd = true;
    }
    
    unsigned short k = ((convertToolHotKey>>24) & 0xFF);
    if (k != 0xFE) {
        if (hasAdd)
            [hotKey appendString:@" + "];
        if (k == kVK_Space)
            [hotKey appendFormat:@"%@", @"␣ "];
        else
            [hotKey appendFormat:@"%c", k];
    }
    [mnuQuickConvert setTitle: hasAdd ? [NSString stringWithFormat:@"Chuyển mã nhanh - [%@]", [hotKey uppercaseString]] : @"Chuyển mã nhanh"];
}

-(void)loadDefaultConfig {
    vLanguage = 1; [[NSUserDefaults standardUserDefaults] setInteger:vLanguage forKey:@"InputMethod"];
    vInputType = 0; [[NSUserDefaults standardUserDefaults] setInteger:vInputType forKey:@"InputType"];
    vFreeMark = 0; [[NSUserDefaults standardUserDefaults] setInteger:vFreeMark forKey:@"FreeMark"];
    vCheckSpelling = 1; [[NSUserDefaults standardUserDefaults] setInteger:vCheckSpelling forKey:@"Spelling"];
    vCodeTable = 0; [[NSUserDefaults standardUserDefaults] setInteger:vCodeTable forKey:@"CodeTable"];
    vSwitchKeyStatus = DEFAULT_SWITCH_STATUS; [[NSUserDefaults standardUserDefaults] setInteger:vCodeTable forKey:@"SwitchKeyStatus"];
    vQuickTelex = 0; [[NSUserDefaults standardUserDefaults] setInteger:vQuickTelex forKey:@"QuickTelex"];
    vUseModernOrthography = 0; [[NSUserDefaults standardUserDefaults] setInteger:vUseModernOrthography forKey:@"ModernOrthography"];
    vRestoreIfWrongSpelling = 0; [[NSUserDefaults standardUserDefaults] setInteger:vRestoreIfWrongSpelling forKey:@"RestoreIfInvalidWord"];
    vFixRecommendBrowser = 1; [[NSUserDefaults standardUserDefaults] setInteger:vFixRecommendBrowser forKey:@"FixRecommendBrowser"];
    vUseMacro = 1; [[NSUserDefaults standardUserDefaults] setInteger:vUseMacro forKey:@"UseMacro"];
    vUseMacroInEnglishMode = 0; [[NSUserDefaults standardUserDefaults] setInteger:vUseMacroInEnglishMode forKey:@"UseMacroInEnglishMode"];
    vSendKeyStepByStep = 0;[[NSUserDefaults standardUserDefaults] setInteger:vUseMacroInEnglishMode forKey:@"SendKeyStepByStep"];
    vUseSmartSwitchKey = 1;[[NSUserDefaults standardUserDefaults] setInteger:vUseSmartSwitchKey forKey:@"UseSmartSwitchKey"];
    vUpperCaseFirstChar = 0;[[NSUserDefaults standardUserDefaults] setInteger:vUpperCaseFirstChar forKey:@"UpperCaseFirstChar"];
    vTempOffSpelling = 0;[[NSUserDefaults standardUserDefaults] setInteger:vTempOffSpelling forKey:@"vTempOffSpelling"];
    vAllowConsonantZFWJ = 0;[[NSUserDefaults standardUserDefaults] setInteger:vAllowConsonantZFWJ forKey:@"vAllowConsonantZFWJ"];
    vQuickStartConsonant = 0;[[NSUserDefaults standardUserDefaults] setInteger:vQuickStartConsonant forKey:@"vQuickStartConsonant"];
    vQuickEndConsonant = 0;[[NSUserDefaults standardUserDefaults] setInteger:vQuickEndConsonant forKey:@"vQuickEndConsonant"];
    vRememberCode = 1;[[NSUserDefaults standardUserDefaults] setInteger:vRememberCode forKey:@"vRememberCode"];
    vOtherLanguage = 1;[[NSUserDefaults standardUserDefaults] setInteger:vOtherLanguage forKey:@"vOtherLanguage"];
    vTempOffOpenKey = 0;[[NSUserDefaults standardUserDefaults] setInteger:vTempOffOpenKey forKey:@"vTempOffOpenKey"];
    vShowIconOnDock = 0;[[NSUserDefaults standardUserDefaults] setInteger:vShowIconOnDock forKey:@"vShowIconOnDock"];
    vFixChromiumBrowser = 0;[[NSUserDefaults standardUserDefaults] setInteger:vFixChromiumBrowser forKey:@"vFixChromiumBrowser"];
    vPerformLayoutCompat = 0;[[NSUserDefaults standardUserDefaults] setInteger:vPerformLayoutCompat forKey:@"vPerformLayoutCompat"];

    [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:@"GrayIcon"];
    [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:@"RunOnStartup"];

    [self fillData];
    [viewController fillData];
}

-(void)setRunOnStartup:(BOOL)val {
    CFStringRef appId = (__bridge CFStringRef)@"com.tuyenmai.OpenKeyHelper";
    SMLoginItemSetEnabled(appId, val);
}

-(void)setGrayIcon:(BOOL)val {
    [self fillData];
}

-(void)showIconOnDock:(BOOL)val {
    [NSApp setActivationPolicy: val ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory];
}

#pragma mark -StatusBar menu data

- (void)setInputTypeMenu:(NSMenuItem*) parent {
    //sub for Kieu Go
    NSMenu *sub = [[NSMenu alloc] initWithTitle:@""];
    [sub setAutoenablesItems:NO];
    mnuTelex = [sub addItemWithTitle:@"Telex" action:@selector(onInputTypeSelected:) keyEquivalent:@""];
    mnuTelex.tag = 0;
    mnuVNI = [sub addItemWithTitle:@"VNI" action:@selector(onInputTypeSelected:) keyEquivalent:@""];
    mnuVNI.tag = 1;
    mnuSimpleTelex1 = [sub addItemWithTitle:@"Simple Telex 1" action:@selector(onInputTypeSelected:) keyEquivalent:@""];
    mnuSimpleTelex1.tag = 2;
    mnuSimpleTelex2 = [sub addItemWithTitle:@"Simple Telex 2" action:@selector(onInputTypeSelected:) keyEquivalent:@""];
    mnuSimpleTelex2.tag = 3;
    [theMenu setSubmenu:sub forItem:parent];
}

- (void)setCodeMenu:(NSMenuItem*) parent {
    //sub for Code
    NSMenu *sub = [[NSMenu alloc] initWithTitle:@""];
    [sub setAutoenablesItems:NO];
    mnuUnicodeComposite = [sub addItemWithTitle:@"Unicode tổ hợp" action:@selector(onCodeSelected:) keyEquivalent:@""];
    mnuUnicodeComposite.tag = 3;
    mnuVietnameseLocaleCP1258 = [sub addItemWithTitle:@"Vietnamese Locale CP 1258" action:@selector(onCodeSelected:) keyEquivalent:@""];
    mnuVietnameseLocaleCP1258.tag = 4;
    
    [theMenu setSubmenu:sub forItem:parent];
}

- (void) fillData {
    //fill data
    NSInteger intInputMethod = [[NSUserDefaults standardUserDefaults] integerForKey:@"InputMethod"];
    NSInteger grayIcon = [[NSUserDefaults standardUserDefaults] integerForKey:@"GrayIcon"];
    if (intInputMethod == 1) {
        [menuInputMethod setState:NSControlStateValueOn];
        statusItem.button.image = [NSImage imageNamed:@"Status"];
        [statusItem.button.image setTemplate:(grayIcon ? YES : NO)];
        statusItem.button.alternateImage = [NSImage imageNamed:@"StatusHighlighted"];
    } else {
        [menuInputMethod setState:NSControlStateValueOff];
        statusItem.button.image = [NSImage imageNamed:@"StatusEng"];
        [statusItem.button.image setTemplate:(grayIcon ? YES : NO)];
        statusItem.button.alternateImage = [NSImage imageNamed:@"StatusHighlightedEng"];
    }
    vLanguage = (int)intInputMethod;
    
    NSInteger intInputType = [[NSUserDefaults standardUserDefaults] integerForKey:@"InputType"];
    [mnuTelex setState:NSControlStateValueOff];
    [mnuVNI setState:NSControlStateValueOff];
    [mnuSimpleTelex1 setState:NSControlStateValueOff];
    [mnuSimpleTelex2 setState:NSControlStateValueOff];
    if (intInputType == 0) {
        [mnuTelex setState:NSControlStateValueOn];
    } else if (intInputType == 1) {
        [mnuVNI setState:NSControlStateValueOn];
    } else if (intInputType == 2) {
        [mnuSimpleTelex1 setState:NSControlStateValueOn];
    } else if (intInputType == 3) {
        [mnuSimpleTelex2 setState:NSControlStateValueOn];
    }
    vInputType = (int)intInputType;
    
    NSInteger intSwitchKeyStatus = [[NSUserDefaults standardUserDefaults] integerForKey:@"SwitchKeyStatus"];
    vSwitchKeyStatus = (int)intSwitchKeyStatus;
    if (vSwitchKeyStatus == 0)
        vSwitchKeyStatus = DEFAULT_SWITCH_STATUS;
    
    NSInteger intCode = [[NSUserDefaults standardUserDefaults] integerForKey:@"CodeTable"];
    [mnuUnicode setState:NSControlStateValueOff];
    [mnuTCVN setState:NSControlStateValueOff];
    [mnuVNIWindows setState:NSControlStateValueOff];
    [mnuUnicodeComposite setState:NSControlStateValueOff];
    [mnuVietnameseLocaleCP1258 setState:NSControlStateValueOff];
    if (intCode == 0) {
        [mnuUnicode setState:NSControlStateValueOn];
    } else if (intCode == 1) {
        [mnuTCVN setState:NSControlStateValueOn];
    } else if (intCode == 2) {
        [mnuVNIWindows setState:NSControlStateValueOn];
    } else if (intCode == 3) {
        [mnuUnicodeComposite setState:NSControlStateValueOn];
    } else if (intCode == 4) {
        [mnuVietnameseLocaleCP1258 setState:NSControlStateValueOn];
    }
    vCodeTable = (int)intCode;
    
    //
    NSInteger intRunOnStartup = [[NSUserDefaults standardUserDefaults] integerForKey:@"RunOnStartup"];
    [self setRunOnStartup:intRunOnStartup ? YES : NO];

    [self updateSecureInputStatusBarBadge];
}

-(void)onImputMethodChanged:(BOOL)willNotify {
    NSInteger intInputMethod = [[NSUserDefaults standardUserDefaults] integerForKey:@"InputMethod"];
    if (intInputMethod == 0)
        intInputMethod = 1;
    else
        intInputMethod = 0;
    vLanguage = (int)intInputMethod;
    [[NSUserDefaults standardUserDefaults] setInteger:intInputMethod forKey:@"InputMethod"];

    [self fillData];
    [viewController fillData];
    
    if (willNotify)
        OnInputMethodChanged();
}

#pragma mark -StatusBar menu action
- (void)onInputMethodSelected {
    [self onImputMethodChanged:YES];
}

- (void)onInputTypeSelected:(id)sender {
    NSMenuItem *menuItem = (NSMenuItem*) sender;
    [self onInputTypeSelectedIndex:(int)menuItem.tag];
}

- (void)onInputTypeSelectedIndex:(int)index {
    [[NSUserDefaults standardUserDefaults] setInteger:index forKey:@"InputType"];
    vInputType = index;
    [self fillData];
    [viewController fillData];
}

- (void)onCodeTableChanged:(int)index {
    [[NSUserDefaults standardUserDefaults] setInteger:index forKey:@"CodeTable"];
    vCodeTable = index;
    [self fillData];
    [viewController fillData];
    OnTableCodeChange();
}

- (void)onCodeSelected:(id)sender {
    NSMenuItem *menuItem = (NSMenuItem*) sender;
    [self onCodeTableChanged:(int)menuItem.tag];
}

-(void)onConvertTool {
    if (_convertWC == nil) {
        _convertWC = [[NSStoryboard storyboardWithName:@"Main" bundle:nil] instantiateControllerWithIdentifier:@"ConvertWindow"];
    }
    //[OpenKeyManager showDockIcon:YES];
    if ([_convertWC.window isVisible])
        return;
    [_convertWC.window makeKeyAndOrderFront:nil];
    [_convertWC.window setLevel:NSFloatingWindowLevel];
}

-(void)onQuickConvert {
    if ([OpenKeyManager quickConvert]) {
        if (!convertToolDontAlertWhenCompleted) {
            [OpenKeyManager showMessage: nil message:@"Chuyển mã thành công!" subMsg:@"Kết quả đã được lưu trong clipboard."];
        }
    } else {
        [OpenKeyManager showMessage: nil message:@"Không có dữ liệu trong clipboard!" subMsg:@"Hãy sao chép một đoạn text để chuyển đổi!"];
    }
}

-(void) onControlPanelSelected {
    if (_mainWC == nil) {
        _mainWC = [[NSStoryboard storyboardWithName:@"Main" bundle:nil] instantiateControllerWithIdentifier:@"OpenKey"];
    }
    //[OpenKeyManager showDockIcon:YES];
    if ([_mainWC.window isVisible]) {
        return;
    }
    [_mainWC.window makeKeyAndOrderFront:nil];
    [_mainWC.window setLevel:NSFloatingWindowLevel];
}

-(void) onMacroSelected {
    if (_macroWC == nil) {
        _macroWC = [[NSStoryboard storyboardWithName:@"Main" bundle:nil] instantiateControllerWithIdentifier:@"MacroWindow"];
    }
    //[OpenKeyManager showDockIcon:YES];
    if ([_macroWC.window isVisible])
        return;
    
    [_macroWC.window makeKeyAndOrderFront:nil];
    [_macroWC.window setLevel:NSFloatingWindowLevel];
}

-(void) onAboutSelected {
    if (_aboutWC == nil) {
        _aboutWC = [[NSStoryboard storyboardWithName:@"Main" bundle:nil] instantiateControllerWithIdentifier:@"AboutWindow"];
    }
    //[OpenKeyManager showDockIcon:YES];
    if ([_aboutWC.window isVisible])
        return;

    [_aboutWC.window makeKeyAndOrderFront:nil];
    [_aboutWC.window setLevel:NSFloatingWindowLevel];
}

#pragma mark -Short key event
-(void)onSwitchLanguage {
    [self onInputMethodSelected];
    [viewController fillData];
}

#pragma mark Reset OpenKey after mac computer awake
-(void)receiveWakeNote: (NSNotification*)note {
    if ([OpenKeyManager isInited]) {
        [OpenKeyManager ensureEventTapActive];
    } else {
        [OpenKeyManager initEventTap];
    }
    [self checkSecureInputNow];
}

-(void)receiveSleepNote: (NSNotification*)note {
    [OpenKeyManager stopEventTap];
}

-(void)receiveActiveSpaceChanged: (NSNotification*)note {
    RequestNewSession();
    [self checkSecureInputNow];
}

-(void)activeAppChanged: (NSNotification*)note {
    if ([OpenKeyManager isInited]) {
        if (vUseSmartSwitchKey) {
            OnActiveAppChanged();
        } else {
            queryFrontMostApp();
        }
    }
    [self checkSecureInputNow];
}

#pragma mark - Secure Input Monitor & Warning UI

-(void)startSecureInputMonitor {
    [self stopSecureInputMonitor];
    _secureInputTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                        repeats:YES
                                                          block:^(NSTimer * _Nonnull timer) {
        [self checkSecureInputNow];
    }];
    _secureInputTimer.tolerance = 0.5;
    [self checkSecureInputNow];
}

-(void)stopSecureInputMonitor {
    if (_secureInputTimer != nil) {
        [_secureInputTimer invalidate];
        _secureInputTimer = nil;
    }
    [self hideSecureInputToast];
}

-(void)menuWillOpen:(NSMenu *)menu {
    if (menu == theMenu) {
        [self checkSecureInputNow];
    }
}

-(void)checkSecureInputNow {
    __weak AppDelegate *weakSelf = self;
    [OpenKeyManager inspectSecureInputWithCompletion:^(OpenKeySecureInputInfo *info) {
        AppDelegate *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        [strongSelf handleSecureInputInfo:info];
    }];
}

-(NSString *)truncatedString:(NSString *)str maxLength:(NSUInteger)maxLen {
    if (str.length <= maxLen) return str;
    return [[str substringToIndex:(maxLen - 1)] stringByAppendingString:@"…"];
}

-(void)handleSecureInputInfo:(OpenKeySecureInputInfo *)info {
    BOOL wasEnabled = (_secureInputInfo != nil && _secureInputInfo.enabled);
    _secureInputInfo = info;

    if (!info.enabled) {
        _toastShownForCurrentEpisode = NO;
        if (wasEnabled) {
            [self hideSecureInputToast];
        }
        [self updateSecureInputMenuItems];
        [self updateSecureInputStatusBarBadge];
        return;
    }

    [self updateSecureInputMenuItems];
    [self updateSecureInputStatusBarBadge];

    // Show a non-activating HUD warning only when Secure Input is actually blocking
    // typing outside the culprit app, or stuck for a prolonged duration.
    NSRunningApplication *frontApp = [[NSWorkspace sharedWorkspace] frontmostApplication];
    pid_t frontPid = frontApp ? frontApp.processIdentifier : 0;
    BOOL switchedAwayFromCulprit = (info.pid > 0 && !info.isLoginWindow && frontPid > 0 && frontPid != info.pid);
    BOOL stuckLong = (info.activeDuration >= 8.0);
    BOOL shouldWarn = switchedAwayFromCulprit || info.isLoginWindow || stuckLong;

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (shouldWarn && (!_toastShownForCurrentEpisode || (switchedAwayFromCulprit && (now - _lastToastShownTime) >= 45.0))) {
        _toastShownForCurrentEpisode = YES;
        _lastToastShownTime = now;
        [self showSecureInputToastWithInfo:info];
    }
}

-(void)updateSecureInputStatusBarBadge {
    if (statusItem == nil || statusItem.button == nil) return;
    if (_secureInputInfo == nil || !_secureInputInfo.enabled) {
        statusItem.button.attributedTitle = [[NSAttributedString alloc] initWithString:@""];
        statusItem.button.toolTip = nil;
        return;
    }

    NSColor *badgeColor = [NSColor systemOrangeColor];
    NSRunningApplication *frontApp = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (_secureInputInfo.isLoginWindow ||
        (_secureInputInfo.pid > 0 && frontApp != nil && frontApp.processIdentifier != _secureInputInfo.pid)) {
        badgeColor = [NSColor systemRedColor];
    }

    NSDictionary *attrs = @{
        NSForegroundColorAttributeName: badgeColor,
        NSFontAttributeName: [NSFont boldSystemFontOfSize:12.0]
    };
    statusItem.button.attributedTitle = [[NSAttributedString alloc] initWithString:@" ⚠" attributes:attrs];

    NSMutableString *tip = [NSMutableString stringWithString:@"OpenKey đang bị chặn bởi Secure Input"];
    if (_secureInputInfo.isLoginWindow) {
        [tip appendFormat:@"\nmacOS báo: loginwindow (PID %d)\nKiểm tra cửa sổ Chrome/trình duyệt đang focus ô mật khẩu hoặc khóa/mở lại màn hình.", _secureInputInfo.pid];
    } else if (_secureInputInfo.pid > 0) {
        [tip appendFormat:@"\nỨng dụng: %@ (PID %d)", _secureInputInfo.appName, _secureInputInfo.pid];
        if (_secureInputInfo.windowTitle.length > 0) {
            [tip appendFormat:@"\nCửa sổ: %@", [self truncatedString:_secureInputInfo.windowTitle maxLength:60]];
        }
    }
    statusItem.button.toolTip = tip;
}

-(void)updateSecureInputMenuItems {
    BOOL active = (_secureInputInfo != nil && _secureInputInfo.enabled);
    mnuSecureInputHeader.hidden = !active;
    mnuSecureInputSource.hidden = !active;
    mnuSecureInputSeparator.hidden = !active;

    if (!active) {
        mnuSecureInputWindow.hidden = YES;
        mnuSecureInputFocusApp.hidden = YES;
        return;
    }

    if (_secureInputInfo.isLoginWindow) {
        mnuSecureInputSource.title = [NSString stringWithFormat:@"   macOS báo: loginwindow (PID %d) — kiểm tra ô mật khẩu trình duyệt!", _secureInputInfo.pid];
        mnuSecureInputWindow.hidden = YES;
        mnuSecureInputFocusApp.hidden = YES;
    } else {
        NSString *tag = @"";
        if (_secureInputInfo.detectedByPasswordField) {
            tag = @" [ô mật khẩu]";
        } else if (_secureInputInfo.detectedByInitialTrigger) {
            tag = @" [kích hoạt trước đó]";
        }
        mnuSecureInputSource.title = [NSString stringWithFormat:@"   Ứng dụng: %@ (PID %d)%@", _secureInputInfo.appName, _secureInputInfo.pid, tag];

        if (_secureInputInfo.windowTitle.length > 0) {
            mnuSecureInputWindow.title = [NSString stringWithFormat:@"   Cửa sổ: %@", [self truncatedString:_secureInputInfo.windowTitle maxLength:48]];
            mnuSecureInputWindow.hidden = NO;
        } else {
            mnuSecureInputWindow.hidden = YES;
        }

        if (_secureInputInfo.pid > 0) {
            mnuSecureInputFocusApp.title = [NSString stringWithFormat:@"   → Mở cửa sổ %@", _secureInputInfo.appName];
            mnuSecureInputFocusApp.hidden = NO;
        } else {
            mnuSecureInputFocusApp.hidden = YES;
        }
    }
}

-(void)onFocusSecureInputApp {
    if (_secureInputInfo == nil || !_secureInputInfo.enabled || _secureInputInfo.pid <= 0 || _secureInputInfo.isLoginWindow) {
        return;
    }
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:_secureInputInfo.pid];
    if (app != nil) {
        [app activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
    }
    [self hideSecureInputToast];
}

-(void)onShowSecureInputDetails {
    [self hideSecureInputToast];
    if (_secureInputInfo == nil || !_secureInputInfo.enabled) {
        return;
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"OpenKey đang bị macOS Secure Input chặn";

    NSMutableString *msg = [NSMutableString string];
    if (_secureInputInfo.isLoginWindow) {
        [msg appendFormat:@"macOS đang báo giữ Secure Input bởi: loginwindow (PID %d).\n\n", _secureInputInfo.pid];
        [msg appendString:@"Lưu ý: macOS thường vẫn hiển thị loginwindow ngay cả khi thủ phạm thực sự là 1 cửa sổ Chrome/trình duyệt đang focus vào ô mật khẩu.\n\n"];
        [msg appendString:@"Cách xử lý:\n"];
        [msg appendString:@"1. Kiểm tra các cửa sổ Chrome / trình duyệt (kể cả cửa sổ ẩn) xem có ô nhập mật khẩu nào đang có con trỏ không → click ra ngoài hoặc đóng tab/cửa sổ đó.\n"];
        [msg appendString:@"2. Nếu đang dùng Terminal / iTerm2 → tắt mục Secure Keyboard Entry trong menu.\n"];
        [msg appendString:@"3. Nếu không có app nào trên → bấm Ctrl + Cmd + Q để khóa và mở khóa lại màn hình."];
    } else {
        [msg appendFormat:@"Ứng dụng đang giữ Secure Input: %@ (PID %d)\n", _secureInputInfo.appName, _secureInputInfo.pid];
        if (_secureInputInfo.windowTitle.length > 0) {
            [msg appendFormat:@"Cửa sổ: %@\n", _secureInputInfo.windowTitle];
        }
        if (_secureInputInfo.executablePath.length > 0) {
            [msg appendFormat:@"Đường dẫn: %@\n", _secureInputInfo.executablePath];
        }
        if (_secureInputInfo.detectedByPasswordField) {
            [msg appendString:@"Phát hiện: Có ô mật khẩu (AXSecureTextField) đang được focus trong ứng dụng này.\n"];
        } else if (_secureInputInfo.rawSystemPid > 0 && _secureInputInfo.rawSystemPid != _secureInputInfo.pid) {
            [msg appendFormat:@"Ghi chú: macOS hiện báo PID %d nhưng %@ là ứng dụng giữ Secure Input trước đó.\n", _secureInputInfo.rawSystemPid, _secureInputInfo.appName];
        }
        [msg appendString:@"\nCách xử lý: Mở cửa sổ ứng dụng đó, click ra ngoài ô mật khẩu hoặc đóng cửa sổ/tab đăng nhập đi. OpenKey sẽ tự gõ lại tiếng Việt ngay lập tức."];
    }

    alert.informativeText = msg;

    BOOL canActivate = (_secureInputInfo.pid > 0 && !_secureInputInfo.isLoginWindow);
    if (canActivate) {
        [alert addButtonWithTitle:[NSString stringWithFormat:@"Mở %@", _secureInputInfo.appName]];
    }
    [alert addButtonWithTitle:@"Đóng"];

    [alert.window makeKeyAndOrderFront:nil];
    [alert.window setLevel:NSStatusWindowLevel];
    NSModalResponse res = [alert runModal];
    if (canActivate && res == NSAlertFirstButtonReturn) {
        [self onFocusSecureInputApp];
    }
}

-(void)showSecureInputToastWithInfo:(OpenKeySecureInputInfo *)info {
    [self hideSecureInputToast];

    CGFloat width = 360.0;
    CGFloat height = 84.0;
    NSScreen *screen = [NSScreen mainScreen] ?: [[NSScreen screens] firstObject];
    if (screen == nil) return;

    NSRect visible = screen.visibleFrame;
    NSRect frame = NSMakeRect(NSMaxX(visible) - width - 16.0,
                              NSMaxY(visible) - height - 16.0,
                              width,
                              height);

    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.level = NSStatusWindowLevel;
    panel.opaque = NO;
    panel.backgroundColor = [NSColor clearColor];
    panel.hasShadow = YES;
    panel.hidesOnDeactivate = NO;
    panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary);

    NSVisualEffectView *bg = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    bg.material = NSVisualEffectMaterialHUDWindow;
    bg.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    bg.state = NSVisualEffectStateActive;
    bg.wantsLayer = YES;
    bg.layer.cornerRadius = 12.0;
    bg.layer.masksToBounds = YES;
    bg.layer.borderWidth = 1.0;
    bg.layer.borderColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.75].CGColor;

    NSTextField *titleLabel = [NSTextField labelWithString:@"⚠️ OpenKey bị chặn bởi Secure Input"];
    titleLabel.frame = NSMakeRect(14, height - 30, width - 44, 20);
    titleLabel.font = [NSFont boldSystemFontOfSize:13.0];
    titleLabel.textColor = [NSColor systemOrangeColor];
    [bg addSubview:titleLabel];

    NSString *bodyText = nil;
    if (info.isLoginWindow) {
        bodyText = @"macOS báo loginwindow — kiểm tra cửa sổ Chrome/trình duyệt đang focus ô mật khẩu (hoặc bấm để xem hướng dẫn).";
    } else {
        NSMutableString *s = [NSMutableString stringWithFormat:@"%@ (PID %d)", info.appName, info.pid];
        if (info.windowTitle.length > 0) {
            [s appendFormat:@" — %@", [self truncatedString:info.windowTitle maxLength:42]];
        }
        [s appendString:@"\nBấm vào đây để mở cửa sổ và thoát ô mật khẩu."];
        bodyText = s;
    }

    NSTextField *bodyLabel = [NSTextField wrappingLabelWithString:bodyText];
    bodyLabel.frame = NSMakeRect(14, 10, width - 28, height - 42);
    bodyLabel.font = [NSFont systemFontOfSize:11.5];
    bodyLabel.textColor = [NSColor labelColor];
    bodyLabel.maximumNumberOfLines = 3;
    [bg addSubview:bodyLabel];

    NSButton *closeBtn = [NSButton buttonWithTitle:@"✕" target:self action:@selector(hideSecureInputToast)];
    closeBtn.bordered = NO;
    closeBtn.frame = NSMakeRect(width - 28, height - 28, 20, 20);
    closeBtn.font = [NSFont systemFontOfSize:12.0];
    [bg addSubview:closeBtn];

    NSClickGestureRecognizer *click = [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(onToastClicked:)];
    [bg addGestureRecognizer:click];

    panel.contentView = bg;
    [panel orderFrontRegardless];
    _secureInputToastPanel = panel;

    _secureInputToastHideTimer = [NSTimer scheduledTimerWithTimeInterval:6.0
                                                                 repeats:NO
                                                                   block:^(NSTimer * _Nonnull timer) {
        [self hideSecureInputToast];
    }];
}

-(void)onToastClicked:(id)sender {
    if (_secureInputInfo != nil && _secureInputInfo.enabled && _secureInputInfo.pid > 0 && !_secureInputInfo.isLoginWindow) {
        [self onFocusSecureInputApp];
    } else {
        [self onShowSecureInputDetails];
    }
}

-(void)hideSecureInputToast {
    if (_secureInputToastHideTimer != nil) {
        [_secureInputToastHideTimer invalidate];
        _secureInputToastHideTimer = nil;
    }
    if (_secureInputToastPanel != nil) {
        [_secureInputToastPanel orderOut:nil];
        _secureInputToastPanel = nil;
    }
}

-(void)registerSupportedNotification {
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver: self
                                                           selector: @selector(receiveWakeNote:)
                                                               name: NSWorkspaceDidWakeNotification object: NULL];
    
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver: self
                                                           selector: @selector(receiveSleepNote:)
                                                               name: NSWorkspaceWillSleepNotification object: NULL];
    
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver: self
                                                           selector: @selector(receiveActiveSpaceChanged:)
                                                               name: NSWorkspaceActiveSpaceDidChangeNotification object: NULL];
    
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver: self
                                                           selector: @selector(activeAppChanged:)
                                                               name: NSWorkspaceDidActivateApplicationNotification object: NULL];
}
@end
