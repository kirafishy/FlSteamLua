# UI 上游组件与本地适配

[English](UPSTREAM_COMPONENTS.en.md)

本文记录 UI 源码的固定基线、应用扩展和必要的本地差异，供维护与上游同步使用。包职责见 [UI 架构](UI_ARCHITECTURE.md)，其他来源及许可见[上游来源](UPSTREAMS.md)。

## 固定源码基线

| 来源 | 修订 | 用途 |
| --- | --- | --- |
| [concord-net/FlClash](https://github.com/concord-net/FlClash) | `deba70d80d2af509171f9c6465de9d14719f0399` | 桌面页面与组件组合参考。 |
| FlClash 的 `plugins/prism_ui` | `cae9a43572bddb9b20b9350ef7fde3f434a758c7` | 完整引入 `packages/prism_ui` 的通用组件源码。 |
| 早期 FlClash 呈现适配 | `7fd417fb9a9a277c6a9339a8ac87f907df7c25f7` | Flapp 部分表单、记录、图标、反馈和主题扩展的来源；对应文件头保留来源。 |

Prism 和从 FlClash 改编的文件保留 GPL-3.0 版权与 SPDX 声明。上游基线与文件自身的说明共同确定源码来源，不以旧迁移清单代替当前代码。

## 应用扩展映射

| 应用能力 | 本地位置 | 来源或扩展原因 |
| --- | --- | --- |
| 页面工具栏、搜索、表单与侧栏组合 | `packages/flapp_ui/lib/scaffold.dart`、`toolbar_search.dart`、`form_page.dart`、`form_row.dart`、`side_sheet.dart` | FlClash scaffold、搜索和表单模式；保留应用标签、操作组与导航接口。 |
| 记录与表格 | `record.dart`、`record_table.dart` | FlClash 记录表呈现，移除其业务 provider，接收游戏或日志数据。 |
| 仪表盘、主题预览与过渡 | `dashboard_card.dart`、`theme_preview.dart`、`theme_transition.dart` | FlClash dashboard、MiniScreen 和主题过渡；适配桌面窗口与应用生命周期。 |
| 代码编辑与文档 | `code_editor.dart`、`code_forge_presentation.dart`、`markdown.dart` | FlClash EditorView 与官方 CodeForge；Prism 未提供 Markdown 和完整编辑器宿主呈现。 |
| 固定表面操作按钮 | `action_button.dart` | 组合 Prism 按钮与表面，满足无法容纳弹性绘制的工具栏或内容槽。 |
| 状态、图片、进度与业务选择器 | Flapp 对应扩展及 `lib/app/presentation`、`lib/features` | 共享控件接收业务数据，Steam、存档和传输操作仍由应用服务负责。 |

CodeForge 使用官方 `9.10.0` Dart 实现，MIT 原始声明与资源保留在 `third_party/code_forge`。编辑器宿主接口、上下文菜单、焦点与呈现适配详见[本地补丁](../third_party/code_forge/PATCHES.md)，不引入 FlClash fork 的 Rust 运行时。

## Prism 本地差异

以下记录相对于固定 Prism 基线的必要差异。文件均位于 `packages/prism_ui`：

| 文件或组 | 差异与原因 |
| --- | --- |
| `lib/app.dart` | 增加 `themeTransitionBuilder`，让应用接入桌面生命周期感知的主题过渡，同时保留 Prism 默认实现。 |
| `lib/collapsible_section.dart` | 折叠标题可选择计数与标签样式，支持不同业务分组。 |
| `lib/context_menu.dart`、`lib/popup.dart` | 透传菜单可见项上限，子菜单展开时同步更新定位尺寸，适配长游戏菜单和屏幕边缘。 |
| `lib/scroll.dart` | 为桌面滚动条保留稳定内容通道；显式包装器管理自己的控制器，避免重复自动滚动条。 |
| `lib/dialog.dart`、`lib/form_sheet.dart`、`lib/side_sheet.dart` | 共享 sheet 滚动条度量；对话框兼顾正文内边距和减少动画设置。 |
| `lib/navigation_bar.dart`、`lib/sidebar.dart` | 扩展选中表面、页脚和减少动画选项，支持桌面侧栏组合。 |
| `lib/motion.dart`、`lib/page_transition.dart` | SpringCurve 支持初速度，提供用于保留导航栈的 CardPageTransition。 |
| `lib/navigator.dart`、`lib/paged_sheet.dart` | 支持页面覆盖快照及卡片、淡入或无动画的嵌套 sheet 路由。 |
| `lib/null_status.dart` | 可传入搜索空态，空态可嵌入现有滚动区域，避免额外 viewport。 |
| `lib/text_field.dart` | 按目标平台决定光标淡入动画，避免桌面输入沿用移动端行为。 |
| `lib/common_button.dart` | 按钮禁用时先清除按压状态，避免子控件同步时在构建阶段重复通知。 |
| `lib/liquid_glass.dart` | 首个 raster 帧后共享加载 shader；加载期间沿用 Prism frost 呈现。 |
| `shaders/liquid_glass.frag` | GLES 合并 frost 采样循环，保留采样点和权重；捕获背景显式使用 mip-0，降低编译与重复采样成本。 |
| `lib/press_sparkle.dart` | 保留位置式 uniform 接口，对新 Flutter SDK 的弃用提示作局部处理。 |

`liquid_glass_capture.dart` 与 `goo.dart` 使用固定上游实现。Windows 语义节点映射属于应用桌面边界，说明见 [UI 架构](UI_ARCHITECTURE.md)。

## 维护方式

本地参考 checkout 位于 Git common directory 下的 `references/FlClash`，可在普通 checkout 和 worktree 中统一解析：

```powershell
$referenceRoot = Join-Path (git rev-parse --path-format=absolute --git-common-dir).Trim() 'references/FlClash'
$prismReference = Join-Path $referenceRoot 'plugins/prism_ui'
```

同步上游时，对照固定修订与本地差异，保留仍有应用需求的接口和原始许可。源码版本变更后同时更新本表与相关文件说明。各业务页面的功能说明分别保留在对应使用文档中。
