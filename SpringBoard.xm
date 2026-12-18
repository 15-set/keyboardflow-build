#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <unistd.h>

#import "KFCommon.h"

static KFSettings KFSpringBoardSettings(void) {
    return KFGetSettings();
}

@interface KFSpringBoardObserver : NSObject
@end

@implementation KFSpringBoardObserver {
    CFTimeInterval _willShowTime;
    BOOL _showInProgress;
}

- (void)start {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
    [center addObserver:self selector:@selector(keyboardDidShow:) name:UIKeyboardDidShowNotification object:nil];
    [center addObserver:self selector:@selector(keyboardDidHide:) name:UIKeyboardDidHideNotification object:nil];
    KFLog(@"role=SpringBoard event=loaded pid=%d version=0.1.0", getpid());
}

- (void)keyboardWillShow:(NSNotification *)notification {
    KFSettings settings = KFSpringBoardSettings();
    if (!settings.masterEnabled || !settings.springBoardMetricsEnabled) {
        return;
    }
    _willShowTime = CACurrentMediaTime();
    _showInProgress = YES;
    NSNumber *duration = notification.userInfo[UIKeyboardAnimationDurationUserInfoKey];
    KFLog(@"role=SpringBoard event=willShow animation_ms=%.1f", duration.doubleValue * 1000.0);
}

- (void)keyboardDidShow:(NSNotification *)notification {
    (void)notification;
    KFSettings settings = KFSpringBoardSettings();
    if (!settings.masterEnabled || !settings.springBoardMetricsEnabled || !_showInProgress) {
        return;
    }
    _showInProgress = NO;
    KFLog(@"role=SpringBoard event=didShow will_to_did_ms=%.1f",
          (CACurrentMediaTime() - _willShowTime) * 1000.0);
}

- (void)keyboardDidHide:(NSNotification *)notification {
    (void)notification;
    KFSettings settings = KFSpringBoardSettings();
    if (!settings.masterEnabled || !settings.springBoardMetricsEnabled) {
        return;
    }
    _showInProgress = NO;
    KFLog(@"role=SpringBoard event=didHide");
}

@end

static KFSpringBoardObserver *KFSpringBoardSharedObserver;

%ctor {
    @autoreleasepool {
        NSString *bundleIdentifier = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
        if (![bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            KFSpringBoardSharedObserver = [[KFSpringBoardObserver alloc] init];
            [KFSpringBoardSharedObserver start];
        });
    }
}
