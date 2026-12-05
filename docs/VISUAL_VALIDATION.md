# Windows 界面视觉验证

界面改动完成后，运行受影响的场景，检查 Windows Release 实际渲染的截图。
源码对照、静态分析和 widget 测试用于验证结构与行为，不能代替查看渲染结果。
日常调试和热重载见 [Windows 调试](DEBUGGING.md)。

## 运行场景

在仓库根目录执行：

```powershell
python scripts/validate-windows-ui.py --scenario welcome
python scripts/validate-windows-ui.py --scenario library
python scripts/validate-windows-ui.py --scenario patch_configuration
python scripts/validate-windows-ui.py --scenario patch_import
```

`welcome` 场景由 `tool/visual_validation/welcome.dart` 和同名 JSON 配置组成。
JSON 的 `captures` 列出预期截图文件名，`timeout_seconds` 指定场景运行超时。
Dart 入口直接使用生产页面和共享组件，以测试数据驱动操作。

`library` 场景渲染生产 Lua 库页面和游戏卡片，封面从本地生成并写入隔离缓存，
不扫描真实 Steam。场景覆盖 1566×1018 三列、760×560 窄窗及两种尺寸的 1.5 倍字号，
还用 1253×814 逻辑尺寸和紧凑侧栏重现较窄的三列卡片。截图采用 1.25 倍像素密度。
场景检查 AppID 单行完整显示、编辑按钮、Lua 开关和管理菜单均位于卡片内，并记录
所有 Flutter 渲染异常。新增库卡片布局改动可直接运行此场景。

`patch_configuration` 在隔离目录安装本地样本，检查 OnlineFix 和 V38 配置侧栏、
常用语言菜单、手动填写、默认语言注释以及保存结果，包含窄窗和大字号截图。

`patch_import` 从真实库页面打开本地补丁页，通过拖拽回调一次导入两个本地样本，
检查当前游戏绑定、源文件与缓存一致、底层库页面停止接收拖拽及返回后的恢复。
截图覆盖空态、拖入提示与导入列表；此场景不模拟操作系统的实际鼠标拖拽。

运行器按顺序构建场景的 Windows Release、复制运行文件、执行场景，最后重新构建
`lib/main.dart` 的正式 Release。即使场景失败，也在 `finally` 中尝试恢复正式构建。
超时会终止本次启动的进程树；若终止失败，运行器报告失败并停止后续构建，需先处理
日志中的进程，再恢复正式构建。
同一仓库的视觉验证和其他 Windows 构建须串行执行，避免共用构建目录互相覆盖。

每次运行使用独立目录：

```text
.temp/visual-validation/<scenario>/<unique-run>/
  build.log
  runtime.log
  restore.log
  receipt.json
  runtime/
  output/
    render-result.json
    *.png
    fixture/
```

场景进程的 `TEMP`、`TMP`、`APPDATA` 和 `LOCALAPPDATA` 均指向此次运行的隔离目录，
`FLSTEAMLUA_VISUAL_OUTPUT` 指向 `output/`。运行器只替换复制到 `runtime/` 的 EXE
中的单实例互斥量名称，使其与用户正在运行的应用分开；原 EXE 不作修改。
运行器为场景进程设置 `FLSTEAMLUA_VISUAL_VALIDATION=1`，让原生窗口从创建阶段禁止显示、
激活和请求焦点。环境变量仅传给子进程，不修改调用者环境；标准构建产物仍保留在
`build/` 和 `.dart_tool/`。

## 场景如何操作页面

场景通过控件的类型化回调、`ScrollPosition` 和 `Navigator` 驱动页面，使用
`RepaintBoundary.toImage` 获取真实渲染结果。进程隐藏启动，不抢占焦点，不注入鼠标
或键盘输入。数据和配置使用隔离样本，场景不联网、不连接真实 Steam，也不安装或
修改用户文件。

验证范围应对应本次改动：

- 布局改动检查内容是否被工具栏遮挡、窄窗和大字号是否溢出。
- 切页和入场动画检查有代表性的中间帧，覆盖前进、返回和减少动画设置。
- 异步加载或任务状态改动比较开始、运行、完成前后的几何位置，检查是否跳动。
- 裁剪、透明背景或页面边缘问题采样实际像素，检查相邻内容是否溢出。

持续动画使用确定的时间点采样，不等待所有动画停止。已有场景能覆盖时直接扩展；
临时排查脚本放在 `.temp/`，需要重复使用的场景和辅助代码放在 `tool/visual_validation/`。

## 结果与判定

运行目录保留 `output/render-result.json`、`receipt.json`、构建日志、运行日志和正式构建恢复
日志。`render-result.json` 记录场景断言、运行异常与截图；`receipt.json` 记录本次运行
及其产物。预期截图以场景 JSON 的 `captures` 为准。

场景构建、运行、断言、截图生成或正式构建恢复任一步失败，整次验证都视为失败。
排除具体失败原因后，只重跑受影响的场景；无新改动或未解决问题时，不重复全套验证。

生成截图后必须实际打开查看，确认最终画面和相关中间帧，并检查结果文件中的异常。
报告应说明验证了哪些页面、尺寸、状态以及仍未验证的交互。类型化回调验证不代表
真实鼠标悬浮、拖拽或操作系统焦点行为已经通过；只有改动涉及这些行为时，才补充
对应的实际交互验证，并单独记录结果。
