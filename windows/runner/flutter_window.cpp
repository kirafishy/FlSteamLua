#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "single_instance.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             uint32_t app_id)
    : project_(project) {
  if (app_id != 0) pending_imports_.push_back(app_id);
}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Receive launches while the Flutter engine and Dart UI are starting.
  if (!IsVisualValidation()) {
    SetPropW(GetHandle(), kInstanceProperty, reinterpret_cast<HANDLE>(1));
  }
  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  store_activation_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "flsteamlua/store_activation",
          &flutter::StandardMethodCodec::GetInstance());
  store_activation_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() != "takePending") {
          result->NotImplemented();
        } else if (pending_imports_.empty()) {
          result->Success();
        } else {
          const int64_t app_id = pending_imports_.front();
          pending_imports_.pop_front();
          result->Success(flutter::EncodableValue(app_id));
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    first_frame_ready_ = true;
    this->Show();
    if (activation_requested_) {
      SetForegroundWindow(GetHandle());
      activation_requested_ = false;
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (GetHandle()) RemovePropW(GetHandle(), kInstanceProperty);
  store_activation_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == InstanceActivationMessage()) {
    if (IsVisualValidation()) return 0;
    if (lparam != 0 || wparam > UINT32_MAX) return 0;
    if (wparam != 0) {
      pending_imports_.push_back(static_cast<uint32_t>(wparam));
      if (store_activation_) store_activation_->InvokeMethod("pending", nullptr);
    }
    // A second launch during shader preparation stays queued until startup.
    if (!first_frame_ready_) {
      activation_requested_ = true;
      return 0;
    }
    ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(hwnd);
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
