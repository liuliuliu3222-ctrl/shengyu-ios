#import <Foundation/Foundation.h>

/// 捕获 Objective-C 异常的工具。AVAudioEngine 的 attach/connect/start/play、
/// installTap/removeTap 等在引擎状态异常时会抛 NSException，Swift 的 try? 无法捕获，
/// 会导致 App 直接闪退。用本工具包裹后异常被吞掉，App 不再崩溃。
@interface ObjCExceptionCatch : NSObject
/// block 标记为 noescape，Swift 侧可直接传普通闭包，无需 @escaping。
+ (BOOL)tryBlock:(void (^__attribute__((noescape))(void)))block;
@end
