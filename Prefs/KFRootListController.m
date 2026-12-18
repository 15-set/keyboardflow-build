#import "KFRootListController.h"

static NSString *const KFPrefsDomain = @"com.colorblack.keyboardflow";
static NSString *const KFPrefsChangedNotification = @"com.colorblack.keyboardflow/prefsChanged";

@implementation KFRootListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"键盘流畅度";
    if ([[self specifiers] count] == 0) {
        [self setSpecifiers:[self loadSpecifiersFromPlistName:@"Root" target:self]];
    }
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    CFPreferencesAppSynchronize((__bridge CFStringRef)KFPrefsDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)KFPrefsChangedNotification,
                                         NULL,
                                         NULL,
                                         true);
}

@end
