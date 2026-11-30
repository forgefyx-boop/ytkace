#import "PlaybackStartPosition.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../../UI/Notice.h"
#import "../../UI/OverlayButtonHost.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const YTKACEPlaybackStartPositionKey =
    @"YTKACE.Preference.Playback.StartPosition";
static NSString *const YTKACEPlaybackResumeOverridesKey =
    @"YTKACE.Preference.Playback.ResumeOverrides";

static NSDictionary<NSString *, NSNumber *> *YTKACEPlaybackResumeOverrides(void) {
    id value = [NSUserDefaults.standardUserDefaults
        objectForKey:YTKACEPlaybackResumeOverridesKey];
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

static id YTKACEPlaybackStartValue(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (object == nil || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *YTKACEPlaybackStartVideoID(id player) {
    NSArray<NSArray<NSString *> *> *paths = @[
        @[@"currentVideoID"],
        @[@"contentVideoID"],
        @[@"activeVideo", @"videoID"],
        @[@"activeVideo", @"videoId"],
        @[@"contentPlayerResponse", @"playerData", @"videoDetails", @"videoId"],
        @[@"playerResponse", @"playerData", @"videoDetails", @"videoId"]
    ];
    for (NSArray<NSString *> *path in paths) {
        id value = player;
        for (NSString *part in path) {
            value = YTKACEPlaybackStartValue(value, part);
        }
        if ([value isKindOfClass:NSString.class] &&
            [(NSString *)value length] != 0) {
            return value;
        }
    }
    return nil;
}

static NSString *YTKACEPlaybackStartVideoIDFromOverlay(UIView *overlay) {
    UIResponder *responder = overlay;
    for (NSUInteger depth = 0; responder != nil && depth < 28; depth++) {
        NSString *videoID = YTKACEPlaybackStartVideoID(responder);
        if (videoID.length != 0) return videoID;
        responder = responder.nextResponder;
    }
    return nil;
}

// The setting only overrides YouTube's initial resume seek. Later user seeks
// and playback-error recovery seeks are left alone.
double YTKACEPlaybackStartPositionAdjustedSeek(id player,
                                                double requestedTime) {
    static NSString *lastVideoID;
    static BOOL initialResumeHandled;
    static CFTimeInterval videoObservedAt;
    NSInteger mode = [NSUserDefaults.standardUserDefaults
        integerForKey:YTKACEPlaybackStartPositionKey];
    if (mode != 1) return requestedTime;

    NSString *videoID = YTKACEPlaybackStartVideoID(player);
    if (videoID.length == 0) return requestedTime;
    if (![videoID isEqualToString:lastVideoID]) {
        lastVideoID = [videoID copy];
        videoObservedAt = CACurrentMediaTime();
        initialResumeHandled = NO;
    }
    if (initialResumeHandled || requestedTime <= 1.0) return requestedTime;
    // Do not treat a seek made well after the player opened as its resume seek.
    if (CACurrentMediaTime() - videoObservedAt > 8.0) {
        initialResumeHandled = YES;
        return requestedTime;
    }

    initialResumeHandled = YES;
    if ([YTKACEPlaybackResumeOverrides()[videoID] boolValue]) {
        YTKACEDownloadLog(@"start", @"resume exception video=%@", videoID);
        return requestedTime;
    }

    YTKACEDownloadLog(@"start", @"override resume video=%@ time=%.2f",
                      videoID, requestedTime);
    return 0.0;
}

@interface YTKACEPlaybackStartCoordinator : NSObject
@property(nonatomic, weak) UIView *overlay;
@property(nonatomic, weak) UIButton *button;
@property(nonatomic, copy) NSString *currentVideoID;
+ (instancetype)sharedCoordinator;
- (void)toggleResumeForCurrentVideo;
- (BOOL)resumeOverrideEnabledForCurrentVideo;
- (void)updateButton;
@end

@implementation YTKACEPlaybackStartCoordinator

+ (instancetype)sharedCoordinator {
    static YTKACEPlaybackStartCoordinator *coordinator;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        coordinator = [YTKACEPlaybackStartCoordinator new];
    });
    return coordinator;
}

- (void)updateButton {
    NSString *videoID = YTKACEPlaybackStartVideoIDFromOverlay(self.overlay);
    self.currentVideoID = videoID;
    BOOL allowed = videoID.length != 0 &&
        [YTKACEPlaybackResumeOverrides()[videoID] boolValue];
    UIImage *image = [UIImage systemImageNamed:
        allowed ? @"bookmark.fill" : @"bookmark"];
    [self.button setImage:image forState:UIControlStateNormal];
    self.button.hidden =
        [NSUserDefaults.standardUserDefaults integerForKey:
            YTKACEPlaybackStartPositionKey] != 1;
    self.button.accessibilityLabel = allowed
        ? YTKACELocalized(@"Use default start time for this video")
        : YTKACELocalized(@"Save where I left off for this video");
}

- (BOOL)resumeOverrideEnabledForCurrentVideo {
    NSString *videoID = YTKACEPlaybackStartVideoIDFromOverlay(self.overlay);
    self.currentVideoID = videoID;
    return videoID.length != 0 &&
        [YTKACEPlaybackResumeOverrides()[videoID] boolValue];
}

- (void)toggleResumeForCurrentVideo {
    NSString *videoID = YTKACEPlaybackStartVideoIDFromOverlay(self.overlay);
    if (videoID.length == 0) {
        YTKACEShowNotice(YTKACELocalized(@"Could not identify this video."));
        return;
    }
    NSMutableDictionary<NSString *, NSNumber *> *updated =
        [YTKACEPlaybackResumeOverrides() mutableCopy];
    BOOL enabled = ![updated[videoID] boolValue];
    if (enabled) {
        updated[videoID] = @YES;
    } else {
        [updated removeObjectForKey:videoID];
    }
    [NSUserDefaults.standardUserDefaults
        setObject:updated forKey:YTKACEPlaybackResumeOverridesKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    [self updateButton];
    YTKACEShowNotice(YTKACELocalized(enabled
        ? @"This video will resume where you left off."
        : @"This video will use the default start position."));
}

@end


void YTKACEPlaybackStartAddSettingsMenuItem(id sheet) {
    if ([NSUserDefaults.standardUserDefaults integerForKey:
            YTKACEPlaybackStartPositionKey] != 1) return;
    YTKACEPlaybackStartCoordinator *coordinator =
        YTKACEPlaybackStartCoordinator.sharedCoordinator;
    if (![coordinator resumeOverrideEnabledForCurrentVideo]) {
        if (coordinator.currentVideoID.length == 0) return;
    }

    Class actionClass = NSClassFromString(@"YTActionSheetAction");
    SEL make = NSSelectorFromString(@"actionWithTitle:iconImage:style:handler:");
    SEL add = NSSelectorFromString(@"addAction:");
    if (actionClass == Nil || ![actionClass respondsToSelector:make] ||
        sheet == nil || ![sheet respondsToSelector:add]) return;

    const BOOL saved = [coordinator resumeOverrideEnabledForCurrentVideo];
    NSString *title = YTKACELocalized(saved
        ? @"Use default start time (00:00)"
        : @"Save where I left off for this video");
    UIImage *icon = [[UIImage systemImageNamed:saved ? @"arrow.counterclockwise" : @"bookmark"]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    id action = ((id (*)(id, SEL, id, id, NSInteger, id))objc_msgSend)(
        actionClass, make, title, icon, 0, ^(__unused id selected) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [coordinator toggleResumeForCurrentVideo];
                });
        });
    if (action != nil) {
        ((void (*)(id, SEL, id))objc_msgSend)(sheet, add, action);
    }
}

void YTKACEInstallPlaybackStartPositionUI(void) {
    YTKACERegisterOverlayConfigurator(@"startposition",
        ^(UIView *overlay, UIStackView *stack) {
            YTKACEPlaybackStartCoordinator *coordinator =
                YTKACEPlaybackStartCoordinator.sharedCoordinator;
            coordinator.overlay = overlay;
            UIButton *button = YTKACEOverlayButton(
                stack, @"YTKACE Save Resume", @"bookmark",
                coordinator, @selector(toggleResumeForCurrentVideo));
            coordinator.button = button;
            button.hidden = [NSUserDefaults.standardUserDefaults
                integerForKey:YTKACEPlaybackStartPositionKey] != 1;
            [coordinator updateButton];
        });
}
