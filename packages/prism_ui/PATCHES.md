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
  its transition durations to zero when reduced motion is active.
- `lib/null_status.dart` accepts a caller-supplied search empty state and a
  `scrollable` option. Embedded list and sliver states can use the page's
  existing scroll view instead of adding a nested viewport.
- `lib/popup.dart` supports a custom leading widget on menu items, with the
  same measured icon slot used by glyph-leading items.
- `lib/text_field.dart` uses the theme's platform for selection and cursor
  behavior. Cursor opacity animates only on iOS; Windows and the other
  platforms keep the standard blinking cursor.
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
