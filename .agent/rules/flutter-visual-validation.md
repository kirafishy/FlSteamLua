---
description: 对应用及本地 UI 包的 Flutter 界面改动执行受影响场景的 Windows Release 视觉验证。
trigger: glob
globs: "**/lib/**/*.dart"
---

# Flutter 界面视觉验证

修改应用或 `packages/prism_ui`、`packages/flapp_ui` 的布局、样式、动画或界面交互后，遵循 [Windows 界面视觉验证](../../docs/VISUAL_VALIDATION.md)。
纯注释、格式或不影响界面的逻辑改动无需运行视觉场景。

1. 复用或补充 `tool/visual_validation/` 中覆盖本次改动的场景，通过
   `python scripts/validate-windows-ui.py --scenario <name>` 运行。
2. 使用生产页面和共享组件，以隔离数据驱动类型化回调、滚动和导航。隐藏运行，
   不抢焦点、不例行注入桌面输入，不联网、连接真实 Steam 或修改用户文件。
3. 只运行受影响的场景。动画采样中间帧；异步状态检查前后几何位置；边缘漏色和
   裁剪问题检查实际像素。持续动画使用固定采样时刻。
4. 构建与运行串行，临时产物留在项目 `.temp/`。使用运行器的独立目录、复制 EXE
   与环境隔离；结束时确认 `lib/main.dart` 正式 Release 构建已恢复。
5. 检查结果文件和日志，并实际打开生成的截图。源码检查或测试通过不能作为视觉
   验证通过的依据；构建、运行、断言、截图或恢复失败都必须如实报告。
6. 类型化回调不覆盖真实鼠标悬浮、拖拽及操作系统焦点行为。改动涉及这些行为时，
   补充对应交互验证并说明其结果。

开发中的连接与热重载仍按 [Flutter 热重载规则](flutter-hot-reload.md) 执行。
