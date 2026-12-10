#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "single_instance.h"
#include "store_activation.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  InstanceMutex instance_mutex;
  if (!instance_mutex.valid()) return EXIT_FAILURE;
  auto command_line_arguments = GetCommandLineArguments();
  const uint32_t app_id = StoreActivationAppId(command_line_arguments);
  if (instance_mutex.already_running()) {
    return ActivateExistingInstance(app_id) ? EXIT_SUCCESS : EXIT_FAILURE;
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  // Flutter 3.50.2's ANGLE EGL/GL lock mismatch corrupts shared GPU state.
  // Restore Impeller after docs/WINDOWS_RENDERER_COMPATIBILITY.md is resolved.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  if (app_id == 0) {
    project.set_dart_entrypoint_arguments(std::move(command_line_arguments));
  }

  FlutterWindow window(project, app_id);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 820);
  if (!window.Create(L"FlSteamLua", origin, size)) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
