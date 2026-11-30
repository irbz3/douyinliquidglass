// DouyinLiquidGlass - 抖音 App 内液态玻璃插件（主入口）
// 思路来源：winaviation-tweaks/liquidass（借鉴其"玻璃宿主路由 + 自绘高光"思路）
//
// v0.5 架构（针对真机反馈重构）：
//  1) 悬浮重构：底栏缩成"悬浮药丸"（左右留白、抬高、圆角、独立阴影）
//  2) 放弃全局 layoutSubviews Hook → 只对已套玻璃的类做定向 Hook（性能更优）
//  3) 磨砂底改用 UIVisualEffectView（App 进程内稳定），自绘高光保留
//  4) 深度清理黑色背景层 + 玻璃层级正确（背景之上、内容之下）
//  5) 类名调试标签：被套玻璃的视图屏幕显示类名（截图即得真实类名）
//
// 不依赖 CydiaSubstrate / ElleKit 的 %hook，纯 runtime swizzle →
// 同一 dylib：Sileo(Dopamine) 与 TrollFools(巨魔) 两条路都能加载。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "DYGlassView.h"
#import "DYGlassInjector.h"
#import "DYPrefsSupport.h"

#pragma mark - 命中判定（返回命中类别）

// 0=未命中  1=类名  2=底栏启发式  3=顶部导航启发式  4=右侧按钮启发式
static NSInteger DYHitKind(UIView *v) {
    if (!v || !v.window) return 0;
    if (!DYGlobalEnabled()) return 0;

    if (DYIsInternalView(v)) return 0;

    NSString *cls = NSStringFromClass(v.class);
    if (!cls.length) return 0;

    NSInteger decision = DYClassDecision(cls);

    if (decision == 1) {
        if (DYDebugEnabled())
            NSLog(@"[DouyinLiquidGlass] 命中(类名): %@", cls);
        return 1;
    }

    if (decision == -1) return 0;

    // 顶部导航栏：使用受限几何条件补充类名白名单，避免抖音版本更换私有类名后完全不显示。
    if (DYHeuristicTopBar(v)) {
        if (DYDebugEnabled())
            NSLog(@"[DouyinLiquidGlass] 命中(顶部导航几何): %@ frame=%@", cls,
                  NSStringFromCGRect([v convertRect:v.bounds toView:v.window]));
        return 3;
    }

    // 右侧按钮识别：保留小尺寸、靠右、垂直中段的限制。
    if (DYHeuristicSideButton(v)) {
        if (DYDebugEnabled())
            NSLog(@"[DouyinLiquidGlass] 命中(右侧按钮启发式): %@ frame=%@", cls,
                  NSStringFromCGRect([v convertRect:v.bounds toView:v.window]));
        return 4;
    }

    return 0;
}
#pragma mark - 轻量全局入口（只 Hook didMoveToWindow，每视图一次，成本极低）

@interface UIView (DouyinLiquidGlass)
- (void)dy_didMoveToWindow;
@end

static void DYTryApplyGlass(UIView *view) {
    if (!view || !view.window) return;
    @try {
        // 系统 UI 与玻璃内部视图不参与识别。
        NSString *cls = NSStringFromClass(view.class);
        if ([cls hasPrefix:@"UI"] || [cls hasPrefix:@"_UI"]) return;
        NSInteger kind = DYHitKind(view);
        if (kind > 0) DYApplyGlassToView(view, kind);
    } @catch (__unused NSException *e) {
        // 插件异常不得影响抖音原生布局。
    }
}

@implementation UIView (DouyinLiquidGlass)

- (void)dy_didMoveToWindow {
    // 交换后此 selector 指向 UIKit 原始 didMoveToWindow。
    [self dy_didMoveToWindow];
    if (!self.window) return;

    DYTryApplyGlass(self);

    // 抖音 41.x 的部分业务容器在 didMoveToWindow 时尚未完成 AutoLayout，
    // 首次 bounds/frame 可能为零或临时值。布局完成后再复查，避免顶部栏漏识别、
    // 侧边按钮在初始尺寸下误判。弱引用避免延迟任务延长视图生命周期。
    __weak UIView *weakView = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        DYTryApplyGlass(weakView);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        DYTryApplyGlass(weakView);
    });
}

@end

#pragma mark - 初始化（dylib 被加载进抖音进程时自动执行）

__attribute__((constructor))
static void DYInitialize(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // v0.5.8：首启自愈——清掉旧版残留的危险配置（红框/标签/盲猜/白名单覆盖/Enabled=NO）
        DYResetStalePrefs();

        Class uiview = [UIView class];
        Method m1 = class_getInstanceMethod(uiview, @selector(didMoveToWindow));
        Method m2 = class_getInstanceMethod(uiview, @selector(dy_didMoveToWindow));
        BOOL ok = (m1 && m2);
        if (ok) method_exchangeImplementations(m1, m2);

        // 设置/plist 改动（com.dy.liquidglass/Reload）后整体重刷
        DYObserveReload(^{
            DYRemoveAllGlass();
            DYInvalidateCaches();
        });

        if (DYDebugEnabled()) {
            NSLog(@"[DouyinLiquidGlass] 插件已加载 v0.5: didMoveToWindow=%@, 磨砂=UIVisualEffectView",
                  ok ? @"OK" : @"FAIL");
        }
    });
}
