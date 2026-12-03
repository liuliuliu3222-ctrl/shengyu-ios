#import <Foundation/Foundation.h>

/// 捕获 Objective-C 异常的工具。AVAudioEngine 的 attach/connect/start/play、
/// installTap/removeTap 等在引擎状态异常时会抛 NSException，Swift 的 try? 无法捕获，
/// 会导致 App 直接闪退。用本工具包裹后异常被吞掉，App 不再崩溃。
@interface ObjCExceptionCatch : NSObject
/// 用 NS_NOESCAPE 标记，Swift 侧可直接传普通闭包，无需 @escaping。
/// 方法名以 run 开头，避开 Swift 3+ 对 try 前缀方法重命名为 try(_:) 的规则。
+ (BOOL)runSafe:(void (^NS_NOESCAPE)(void))block;
@end
