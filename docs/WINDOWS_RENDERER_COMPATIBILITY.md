# Windows 渲染后端兼容问题

Windows 版本目前显式使用 Skia。恢复 Impeller 的工作暂缓，等待项目采用包含 ANGLE 并发修复的完整 Flutter SDK。这是临时兼容措施，不代表 Impeller 的引擎问题已在本项目中修复。用户已确认 Skia 测试版没有再发生所报告的闪退，同时反馈玻璃效果有所降级。

## 问题及上游状态

Flutter 3.50.2 stable 使用的 Windows 引擎存在 ANGLE EGL/GL 锁粒度不一致的问题。部分 EGL 调用只取得 display 锁，而 GL 绘制调用取得全局锁；IO 线程的图像上传与 raster 线程的绘制、截图回放因而可能同时访问共享的 ANGLE/D3D11 状态。

本应用中的触发操作是从库页面的游戏右键菜单进入游戏补丁导航页，短时间内继续点击“获取补丁”或“本地补丁”。等待片刻再进入通常不会触发，关闭玻璃效果仍可能闪退。Release 崩溃栈经过 `MakeImpellerSnapshotSync`、`DisplayListToTexture` 和 `RenderPassGLES`，最终在纹理、sampler 或 framebuffer 处理处发生访问冲突或进程终止。这与上游确认的并发问题相符。

[Flutter #197238](https://github.com/flutter/flutter/issues/197238) 记录了原因和修复进展。[Flutter #198072](https://github.com/flutter/flutter/pull/198072) 已将 [ANGLE 锁修复 88080](https://flutter-review.googlesource.com/c/third_party/angle/+/88080) 纳入主线，使相关 EGL 调用与 GL 调用遵守共同的锁边界。

截至 2026-12-10，上游主线已经合入修复并有验证反馈，当前采用的 3.50.2 stable 未包含该修复。上游说明不会将这次 ANGLE 更新回移到 3.50.x，计划随后续稳定版发布。因此待办事项是采用适合项目的、包含修复的 SDK，不能把“上游已合入”视为当前稳定版已经解决。

## 当前兼容措施

`windows/runner/main.cpp` 在创建 Flutter 窗口前设置：

```cpp
project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
```

此配置使用 Flutter 的原生接口，适用于 Windows Release，不依赖应用的玻璃开关或调试环境变量。应用页面、导航动画及 UI 包保持 v0.1.36 基线。此前等待补丁导航动画的试修已撤销。

当前取舍是优先保证已报告操作的稳定性，并接受玻璃效果降级。Skia 也可能通过 ANGLE 使用 GPU；该措施避开此次已确认的 Impeller 触发路径，不保证消除所有图形驱动问题。

## 恢复 Impeller 的条件

恢复工作需要完成以下步骤：

1. 从 Flutter 发布记录和引擎依赖中确认目标 SDK 已包含 #198072 对应的 ANGLE 修复，或其后续等效修复。优先采用适合生产使用的稳定版。
2. 整体升级配套的 Flutter framework、Dart SDK 与 Windows engine，更新开发和 CI 的版本配置；不单独替换 `flutter_windows.dll`。
3. 移除上述 `ImpellerSwitch::Disabled` 设置，重新构建正式入口的 Windows Release，并确认运行时使用 Impeller。
4. 实机验证“游戏右键菜单 → 游戏补丁导航页 → 立即点击获取补丁/本地补丁”，覆盖玻璃开启和关闭、快速连续进页及返回。Debug 或离屏场景通过不能代替这项验收。
5. 检查最高档和标准档玻璃的实际呈现。稳定性及玻璃效果通过后，移除本兼容措施并更新本文状态。

在这些条件满足前，继续保留 Skia。当前状态为“临时兼容有效，恢复 Impeller 待 SDK 升级与实机验收”。
