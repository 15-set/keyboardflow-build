#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <unistd.h>

#import "KFCommon.h"

typedef NS_ENUM(NSInteger, KFProcessKind) {
    KFProcessKindUnknown = 0,
    KFProcessKindWeChat,
    KFProcessKindWeTypeApp,
    KFProcessKindWeTypeKeyboard
};

static CFTimeInterval KFProcessStartTime;
static char KFWillAppearTimeKey;
static char KFFirstLayoutKey;

static KFProcessKind KFCurrentProcessKind(void) {
    NSString *bundleIdentifier = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    if ([bundleIdentifier isEqualToString:@"com.tencent.xin"]) {
        return KFProcessKindWeChat;
    }
    if ([bundleIdentifier isEqualToString:@"com.tencent.wetype"]) {
        return KFProcessKindWeTypeApp;
    }
    if ([bundleIdentifier isEqualToString:@"com.tencent.wetype.keyboard"]) {
        return KFProcessKindWeTypeKeyboard;
    }
    return KFProcessKindUnknown;
}

@interface KFHostObserver : NSObject
@end

@implementation KFHostObserver {
    CFTimeInterval _willShowTime;
    BOOL _showInProgress;
    BOOL _prewarmScheduled;
    BOOL _prewarmCompleted;
}

- (void)startForProcess:(KFProcessKind)kind {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    if (kind == KFProcessKindWeChat) {
        [center addObserver:self selector:@selector(applicationDidFinishLaunching:) name:UIApplicationDidFinishLaunchingNotification object:nil];
        [center addObserver:self selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:self selector:@selector(preferencesDidChange:) name:KFPreferencesDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
        [center addObserver:self selector:@selector(keyboardDidShow:) name:UIKeyboardDidShowNotification object:nil];
    }
    KFLog(@"role=%@ event=loaded pid=%d version=0.1.0",
          kind == KFProcessKindWeChat ? @"WeChatHost" : @"WeTypeApp", getpid());
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self schedulePrewarm];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    (void)notification;
    [self schedulePrewarm];
}

- (void)preferencesDidChange:(NSNotification *)notification {
    (void)notification;
    [self schedulePrewarm];
}

- (void)schedulePrewarm {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self schedulePrewarm];
        });
        return;
    }
    if (_prewarmCompleted || _prewarmScheduled) {
        return;
    }

    _prewarmScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        self->_prewarmScheduled = NO;
        KFSettings settings = KFGetSettings();
        if (!settings.masterEnabled || !settings.hostPrewarmEnabled || self->_prewarmCompleted) {
            return;
        }
        [self prewarmKeyboardFrameworks];
        self->_prewarmCompleted = YES;
    });
}

- (void)prewarmKeyboardFrameworks {
    CFTimeInterval start = CACurrentMediaTime();
    NSUInteger inputModeCount = 0;
    BOOL keyboardImplementationAvailable = NO;

    @autoreleasepool {
        Class inputModeClass = NSClassFromString(@"UITextInputMode");
        SEL activeInputModesSelector = NSSelectorFromString(@"activeInputModes");
        if (inputModeClass != Nil && [inputModeClass respondsToSelector:activeInputModesSelector]) {
            id (*sendNoArgument)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
            id modes = sendNoArgument(inputModeClass, activeInputModesSelector);
            if ([modes isKindOfClass:NSArray.class]) {
                inputModeCount = [modes count];
            }
        }

        Class keyboardImplementation = NSClassFromString(@"UIKeyboardImpl");
        SEL sharedInstanceSelector = NSSelectorFromString(@"sharedInstance");
        if (keyboardImplementation != Nil && [keyboardImplementation respondsToSelector:sharedInstanceSelector]) {
            id (*sendNoArgument)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
            (void)sendNoArgument(keyboardImplementation, sharedInstanceSelector);
            keyboardImplementationAvailable = YES;
        }
    }

    KFLog(@"role=WeChatHost event=prewarm input_modes=%lu keyboard_impl=%d elapsed_ms=%.1f",
          (unsigned long)inputModeCount,
          keyboardImplementationAvailable,
          (CACurrentMediaTime() - start) * 1000.0);
}

- (void)keyboardWillShow:(NSNotification *)notification {
    KFSettings settings = KFGetSettings();
    if (!settings.masterEnabled) {
        return;
    }
    _willShowTime = CACurrentMediaTime();
    _showInProgress = YES;
    NSNumber *duration = notification.userInfo[UIKeyboardAnimationDurationUserInfoKey];
    KFLog(@"role=WeChatHost event=willShow animation_ms=%.1f", duration.doubleValue * 1000.0);
}

- (void)keyboardDidShow:(NSNotification *)notification {
    (void)notification;
    KFSettings settings = KFGetSettings();
    if (!settings.masterEnabled || !_showInProgress) {
        return;
    }
    _showInProgress = NO;
    KFLog(@"role=WeChatHost event=didShow will_to_did_ms=%.1f",
          (CACurrentMediaTime() - _willShowTime) * 1000.0);
}

@end

static KFHostObserver *KFHostSharedObserver;

%group KFExtensionHooks

%hook UIInputViewController

- (void)viewDidLoad {
    KFSettings settings = KFGetSettings();
    BOOL metrics = settings.masterEnabled && settings.extensionMetricsEnabled;
    CFTimeInterval start = metrics ? CACurrentMediaTime() : 0;
    %orig;
    if (metrics) {
        CFTimeInterval end = CACurrentMediaTime();
        KFLog(@"role=WeTypeKeyboard event=viewDidLoad original_ms=%.1f since_load_ms=%.1f",
              (end - start) * 1000.0,
              (end - KFProcessStartTime) * 1000.0);
    }
}

- (void)viewWillAppear:(BOOL)animated {
    KFSettings settings = KFGetSettings();
    BOOL metrics = settings.masterEnabled && settings.extensionMetricsEnabled;
    CFTimeInterval start = metrics ? CACurrentMediaTime() : 0;
    %orig;
    if (metrics) {
        CFTimeInterval end = CACurrentMediaTime();
        objc_setAssociatedObject(self, &KFWillAppearTimeKey, @(start), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        KFLog(@"role=WeTypeKeyboard event=viewWillAppear original_ms=%.1f since_load_ms=%.1f",
              (end - start) * 1000.0,
              (end - KFProcessStartTime) * 1000.0);
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    KFSettings settings = KFGetSettings();
    if (!settings.masterEnabled || !settings.extensionMetricsEnabled) {
        return;
    }
    if (objc_getAssociatedObject(self, &KFFirstLayoutKey) != nil) {
        return;
    }
    objc_setAssociatedObject(self, &KFFirstLayoutKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSNumber *willAppear = objc_getAssociatedObject(self, &KFWillAppearTimeKey);
    KFLog(@"role=WeTypeKeyboard event=firstLayout since_load_ms=%.1f will_to_layout_ms=%.1f",
          (CACurrentMediaTime() - KFProcessStartTime) * 1000.0,
          willAppear == nil ? -1.0 : (CACurrentMediaTime() - willAppear.doubleValue) * 1000.0);
}

- (void)viewDidAppear:(BOOL)animated {
    KFSettings settings = KFGetSettings();
    BOOL metrics = settings.masterEnabled && settings.extensionMetricsEnabled;
    CFTimeInterval start = metrics ? CACurrentMediaTime() : 0;
    %orig;
    if (metrics) {
        CFTimeInterval end = CACurrentMediaTime();
        NSNumber *willAppear = objc_getAssociatedObject(self, &KFWillAppearTimeKey);
        KFLog(@"role=WeTypeKeyboard event=viewDidAppear original_ms=%.1f will_to_did_ms=%.1f since_load_ms=%.1f",
              (end - start) * 1000.0,
              willAppear == nil ? -1.0 : (end - willAppear.doubleValue) * 1000.0,
              (end - KFProcessStartTime) * 1000.0);
        objc_setAssociatedObject(self, &KFWillAppearTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%end

%end

%ctor {
    @autoreleasepool {
        KFProcessStartTime = CACurrentMediaTime();
        KFProcessKind kind = KFCurrentProcessKind();
        if (kind == KFProcessKindUnknown) {
            return;
        }
        if (kind == KFProcessKindWeTypeKeyboard) {
            KFLog(@"role=WeTypeKeyboard event=processLoaded pid=%d version=0.1.0", getpid());
            %init(KFExtensionHooks);
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            KFHostSharedObserver = [[KFHostObserver alloc] init];
            [KFHostSharedObserver startForProcess:kind];
        });
    }
}
