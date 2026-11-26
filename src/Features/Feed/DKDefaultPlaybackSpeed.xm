// 视频默认倍速：沿用原生播放器的倍速接口，不拦截手动倍速操作。
// 播放器类与生命周期入口参考 Wtrwx/DYYY（MIT），DYYY.xm。
// https://github.com/Wtrwx/DYYY/blob/49867e183ed4a4fa51c70f70f0e28504fbf1c3b8/DYYY.xm

#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <string.h>

// 单选下标同时用于界面与运行时；第 0 项不写入播放器。
static const double kDKPlaybackRates[] = { 0.0, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0 };
static NSArray<NSString *> *DKPlaybackSpeedOptions(void) {
    return @[ @"跟随抖音", @"0.5x", @"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", @"2.5x", @"3.0x" ];
}

static double DKDefaultPlaybackRate(void) {
    NSInteger index = DKPrefInteger(DKKeyDefaultPlaybackSpeed);
    if (index <= 0 || index >= (NSInteger)(sizeof(kDKPlaybackRates) / sizeof(kDKPlaybackRates[0]))) return 0.0;
    return kDKPlaybackRates[index];
}

// 私有接口在不同版本可能缺失或改变签名；仅在 ABI 一致时调用或安装 hook。
static BOOL DKSpeedMethodMatches(Class cls, SEL selector, const char *argumentType) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != (argumentType ? 3u : 2u)) return NO;
    char type[32] = {};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, @encode(void)) != 0) return NO;
    if (!argumentType) return YES;
    method_getArgumentType(method, 2, type, sizeof(type));
    return strcmp(type, argumentType) == 0;
}

static char kDKApplyingPlaybackRate;

static void DKApplyDefaultPlaybackRate(id player) {
    if (!player || DKDefaultPlaybackRate() <= 0.0) return;
    if (!NSThread.isMainThread) {
        __weak id weakPlayer = player;
        dispatch_async(dispatch_get_main_queue(), ^{ DKApplyDefaultPlaybackRate(weakPlayer); });
        return;
    }

    double rate = DKDefaultPlaybackRate();
    SEL selector = @selector(setVideoControllerPlaybackRate:);
    if (rate <= 0.0 || ![player respondsToSelector:selector]
        || !DKSpeedMethodMatches(object_getClass(player), selector, @encode(double))
        || objc_getAssociatedObject(player, &kDKApplyingPlaybackRate)) return;

    // 避免原生 setter 内部触发播放器生命周期时递归设置倍速。
    objc_setAssociatedObject(player, &kDKApplyingPlaybackRate, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        ((void (*)(id, SEL, double))objc_msgSend)(player, selector, rate);
    } @catch (NSException *exception) {
        NSLog(@"[DYKiller] 设置默认倍速失败：%@", exception.name);
    } @finally {
        objc_setAssociatedObject(player, &kDKApplyingPlaybackRate, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%group DKDefaultSpeedAwemePrepare
%hook AWEAwemePlayVideoViewController
- (void)prepareForDisplay {
    %orig;
    DKApplyDefaultPlaybackRate(self);
}
%end
%end

%group DKDefaultSpeedAwemeAutoPlay
%hook AWEAwemePlayVideoViewController
- (void)setIsAutoPlay:(BOOL)autoPlay {
    %orig;
    if (autoPlay) DKApplyDefaultPlaybackRate(self);
}
%end
%end

%group DKDefaultSpeedFeedPrepare
%hook AWEDPlayerFeedPlayerViewController
- (void)prepareForDisplay {
    %orig;
    DKApplyDefaultPlaybackRate(self);
}
%end
%end

%group DKDefaultSpeedFeedAutoPlay
%hook AWEDPlayerFeedPlayerViewController
- (void)setIsAutoPlay:(BOOL)autoPlay {
    %orig;
    if (autoPlay) DKApplyDefaultPlaybackRate(self);
}
%end
%end

%group DKDefaultSpeedMergePrepare
%hook AWEDPlayerViewController_Merge
- (void)prepareForDisplay {
    %orig;
    DKApplyDefaultPlaybackRate(self);
}
%end
%end

%group DKDefaultSpeedMergeAutoPlay
%hook AWEDPlayerViewController_Merge
- (void)setIsAutoPlay:(BOOL)autoPlay {
    %orig;
    if (autoPlay) DKApplyDefaultPlaybackRate(self);
}
%end
%end

%ctor {
    DKSettingsRegister(DKKeyDefaultPlaybackSpeed, ^AWESettingItemModel *{
        return DKSettingsWithInfo(DKMakeChoice(DKKeyDefaultPlaybackSpeed, @"默认倍速", DKPlaybackSpeedOptions()),
            @"选择视频的默认播放倍速。跟随抖音时不干预原生播放；其他档位在视频准备显示或开启自动播放时生效，不拦截手动调速。");
    });

    SEL prepare = @selector(prepareForDisplay);
    SEL autoPlay = @selector(setIsAutoPlay:);
    SEL rate = @selector(setVideoControllerPlaybackRate:);

    Class aweme = NSClassFromString(@"AWEAwemePlayVideoViewController");
    if (DKSpeedMethodMatches(aweme, rate, @encode(double))) {
        if (DKSpeedMethodMatches(aweme, prepare, NULL)) %init(DKDefaultSpeedAwemePrepare);
        if (DKSpeedMethodMatches(aweme, autoPlay, @encode(BOOL))) %init(DKDefaultSpeedAwemeAutoPlay);
    }

    Class feed = NSClassFromString(@"AWEDPlayerFeedPlayerViewController");
    if (DKSpeedMethodMatches(feed, rate, @encode(double))) {
        if (DKSpeedMethodMatches(feed, prepare, NULL)) %init(DKDefaultSpeedFeedPrepare);
        if (DKSpeedMethodMatches(feed, autoPlay, @encode(BOOL))) %init(DKDefaultSpeedFeedAutoPlay);
    }

    Class merge = NSClassFromString(@"AWEDPlayerViewController_Merge");
    if (DKSpeedMethodMatches(merge, rate, @encode(double))) {
        if (DKSpeedMethodMatches(merge, prepare, NULL)) %init(DKDefaultSpeedMergePrepare);
        if (DKSpeedMethodMatches(merge, autoPlay, @encode(BOOL))) %init(DKDefaultSpeedMergeAutoPlay);
    }
}
