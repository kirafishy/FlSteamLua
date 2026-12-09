# Local patches

- `lib/app.dart` exposes `themeTransitionBuilder` while retaining Prism's
  `ThemeCrossFade` as the default. The application composes its reduced-motion
  and lifecycle-aware Flapp transition at the Prism app boundary.
- `lib/collapsible_section.dart` lets `CollapsibleHeader` hide its count and
  accept a label style, for application sections whose count is not useful or
  whose header follows an existing local hierarchy.
- `lib/context_menu.dart` forwards an optional `maxVisibleItems` cap to the
  popup menu, allowing a caller to keep large library menus within the window.
- `lib/navigator.dart` lets `FadePageRoute` carry `RouteSettings` and reduce
  its transition durations to zero when reduced motion is active. Fade pages
  reuse the existing sheet-cover snapshot: glass pages stay live, while
  non-glass pages use a snapshot only while a covering sheet moves.
- `lib/null_status.dart` accepts a caller-supplied search empty state and a
  `scrollable` option. Embedded list and sliver states can use the page's
  existing scroll view instead of adding a nested viewport. The switcher
  respects `isLoading` after the initial reveal, so later caller-requested
  loading states remain visible.
- `lib/popup.dart` supports a custom leading widget on menu items, with the
  same measured icon slot used by glyph-leading items. A submenu reports its
  unfolding height to popup placement while keeping its content fully laid
  out, so menus near the window edge move smoothly during opening and closing.
  Desktop rows keep the regular trailing inset beside checkmarks and arrows,
  leaving room for the scrollbar's expanded thumb without covering the glyphs.
  The menu's compact scrollbar lane also stays outside each row's hover fill;
  intrinsic and lazy menu widths include the same lane.
- `lib/text_field.dart` uses the theme's platform for selection and cursor
  behavior. Cursor opacity animates only on iOS; Windows and the other
  platforms keep the standard blinking cursor.
- `lib/liquid_glass.dart` loads its shader from the package resource path so
  Flutter can bundle and resolve the shader from this vendored package.
- `lib/sidebar.dart` adds a typed `footerBuilder` and a reduced-motion input
  to `NavigationSidebar`. FlSteamLua's desktop shell has application actions
  below its destinations, and its existing reduced-motion setting also covers
  the expanded/compact pane and selection indicator. The default footer remains
  empty, so other Prism consumers keep the upstream behavior.
- The sidebar initializes its overlay animation in `initState`, where the
  active ticker scope is available. This is required because the overlay
  controller is otherwise first accessed after a user opens the narrow-window
  sidebar. The patch also makes the selection indicator honor reduced motion
  and ignores selected indices outside the destination list.
- `lib/paged_sheet.dart` lets callers choose card, fade, or zero-duration motion
  for pages pushed inside a sheet. FlSteamLua maps its page-motion setting to
  this typed option; the sheet route itself keeps its own presentation.
- `lib/scroll.dart` restores the desktop scrollbar spacing from FlSteamLua
  v0.1.35: a stable lane accommodates the widest thumb, and page padding
  accounts for that lane. Menus use their own compact lane; sheets and alerts
  retain their existing content insets. Explicit scrollbars without a supplied
  controller own one shared with their scroll view, suppressing a second bar.
  The patch preserves Prism's hover, drag, scrub, and fade behavior.
