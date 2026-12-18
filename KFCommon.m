#import "KFCommon.h"

#import <CoreFoundation/CoreFoundation.h>
#import <fcntl.h>
#import <os/log.h>
#import <os/lock.h>
#import <stdarg.h>
#import <stdio.h>
#import <sys/stat.h>
#import <unistd.h>

static os_unfair_lock KFSettingsLock = OS_UNFAIR_LOCK_INIT;
static KFSettings KFCurrentSettings = { YES, YES, YES, YES, YES };
static dispatch_queue_t KFLogQueue;
static dispatch_once_t KFLogQueueOnce;

static BOOL KFCopyPreferenceBool(NSString *key, BOOL fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                         (__bridge CFStringRef)KFPreferencesDomain);
    if (value == NULL) {
        return fallback;
    }

    BOOL result = fallback;
    CFTypeID type = CFGetTypeID(value);
    if (type == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value);
    } else if (type == CFNumberGetTypeID()) {
        int number = 0;
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &number)) {
            result = number != 0;
        }
    }
    CFRelease(value);
    return result;
}

static void KFReloadSettings(void) {
    KFSettings settings;
    settings.masterEnabled = KFCopyPreferenceBool(@"Enabled", YES);
    settings.hostPrewarmEnabled = KFCopyPreferenceBool(@"HostPrewarmEnabled", YES);
    settings.extensionMetricsEnabled = KFCopyPreferenceBool(@"ExtensionMetricsEnabled", YES);
    settings.springBoardMetricsEnabled = KFCopyPreferenceBool(@"SpringBoardMetricsEnabled", YES);
    settings.fileLoggingEnabled = KFCopyPreferenceBool(@"FileLoggingEnabled", YES);

    os_unfair_lock_lock(&KFSettingsLock);
    KFCurrentSettings = settings;
    os_unfair_lock_unlock(&KFSettingsLock);
}

static void KFDarwinPreferenceCallback(CFNotificationCenterRef center,
                                       void *observer,
                                       CFNotificationName name,
                                       const void *object,
                                       CFDictionaryRef userInfo) {
    (void)center;
    (void)observer;
    (void)name;
    (void)object;
    (void)userInfo;
    KFReloadSettings();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:KFPreferencesDidChangeNotification
                                                            object:nil];
    });
}

KFSettings KFGetSettings(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        KFReloadSettings();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        KFDarwinPreferenceCallback,
                                        (__bridge CFStringRef)KFPreferencesDidChangeNotification,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    });

    os_unfair_lock_lock(&KFSettingsLock);
    KFSettings settings = KFCurrentSettings;
    os_unfair_lock_unlock(&KFSettingsLock);
    return settings;
}

static void KFAppendLine(NSString *line) {
    static NSString *const path = @"/var/mobile/Library/Logs/KeyboardFlow.log";
    static NSString *const oldPath = @"/var/mobile/Library/Logs/KeyboardFlow.old.log";
    static NSDateFormatter *formatter;
    static dispatch_once_t formatterOnce;
    dispatch_once(&formatterOnce, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    });

    NSString *output = [NSString stringWithFormat:@"[%@] %@\n",
                        [formatter stringFromDate:[NSDate date]], line];
    const char *fileSystemPath = path.fileSystemRepresentation;
    int descriptor = open(fileSystemPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (descriptor < 0) {
        return;
    }

    off_t size = lseek(descriptor, 0, SEEK_END);
    if (size > 512 * 1024) {
        close(descriptor);
        rename(fileSystemPath, oldPath.fileSystemRepresentation);
        descriptor = open(fileSystemPath, O_WRONLY | O_CREAT | O_APPEND | O_TRUNC, 0644);
        if (descriptor < 0) {
            return;
        }
    }

    NSData *data = [output dataUsingEncoding:NSUTF8StringEncoding];
    (void)write(descriptor, data.bytes, data.length);
    close(descriptor);
}

void KFLog(NSString *format, ...) {
    if (!KFGetSettings().fileLoggingEnabled) {
        return;
    }

    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);

    static os_log_t log;
    static dispatch_once_t logOnce;
    dispatch_once(&logOnce, ^{
        log = os_log_create("com.colorblack.keyboardflow", "Keyboard");
    });
    os_log(log, "%{public}s", message.UTF8String);

    dispatch_once(&KFLogQueueOnce, ^{
        KFLogQueue = dispatch_queue_create("com.colorblack.keyboardflow.logging", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(KFLogQueue, ^{
        KFAppendLine(message);
    });
}
