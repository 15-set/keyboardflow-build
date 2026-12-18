#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

static NSString *const KFPreferencesDomain = @"com.colorblack.keyboardflow";
static NSString *const KFPreferencesDidChangeNotification = @"com.colorblack.keyboardflow/prefsChanged";

typedef struct {
    BOOL masterEnabled;
    BOOL hostPrewarmEnabled;
    BOOL extensionMetricsEnabled;
    BOOL springBoardMetricsEnabled;
    BOOL fileLoggingEnabled;
} KFSettings;

#ifdef __cplusplus
extern "C" {
#endif

KFSettings KFGetSettings(void);
void KFLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
