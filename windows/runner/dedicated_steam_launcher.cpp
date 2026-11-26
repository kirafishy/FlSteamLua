#include <windows.h>
#include <shellapi.h>
#include <tlhelp32.h>

#include <algorithm>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>
#include <utility>
#include <vector>

namespace {

namespace fs = std::filesystem;

std::wstring ErrorText(DWORD error) {
  wchar_t* message = nullptr;
  const DWORD length =
      FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
                         FORMAT_MESSAGE_IGNORE_INSERTS,
                     nullptr, error, 0,
                     reinterpret_cast<wchar_t*>(&message), 0, nullptr);
  if (length == 0 || message == nullptr) {
    return L"Windows error " + std::to_wstring(error);
  }
  std::wstring result(message, length);
  LocalFree(message);
  while (!result.empty() &&
         (result.back() == L'\r' || result.back() == L'\n' ||
          result.back() == L' ')) {
    result.pop_back();
  }
  return result;
}

std::string Utf8(const std::wstring& value) {
  if (value.empty()) return {};
  const int length = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                                         value.data(),
                                         static_cast<int>(value.size()),
                                         nullptr, 0, nullptr, nullptr);
  if (length <= 0) return {};
  std::string result(static_cast<size_t>(length), '\0');
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value.data(),
                      static_cast<int>(value.size()), result.data(), length,
                      nullptr, nullptr);
  return result;
}

std::wstring Utf16FromUtf8(const std::string& value) {
  if (value.empty()) return {};
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                         value.data(),
                                         static_cast<int>(value.size()),
                                         nullptr, 0);
  if (length <= 0) return {};
  std::wstring result(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
                      static_cast<int>(value.size()), result.data(), length);
  return result;
}

void Log(const std::wstring& kernel_root, const std::wstring& message) {
  CreateDirectoryW(kernel_root.c_str(), nullptr);
  const std::wstring path = kernel_root + L"\\launcher.log";
  HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA,
                            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                            OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  const std::string bytes = Utf8(message + L"\r\n");
  DWORD written = 0;
  WriteFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &written,
            nullptr);
  CloseHandle(file);
}

bool IsSteamRunning() {
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return false;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  bool found = false;
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (_wcsicmp(entry.szExeFile, L"steam.exe") == 0) {
        found = true;
        break;
      }
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return found;
}

std::wstring ReadIniValue(const std::wstring& config_path,
                          const wchar_t* key) {
  std::ifstream input(config_path, std::ios::binary);
  if (!input) return {};
  std::string bytes((std::istreambuf_iterator<char>(input)),
                    std::istreambuf_iterator<char>());
  if (bytes.size() >= 3 && static_cast<unsigned char>(bytes[0]) == 0xEF &&
      static_cast<unsigned char>(bytes[1]) == 0xBB &&
      static_cast<unsigned char>(bytes[2]) == 0xBF) {
    bytes.erase(0, 3);
  }
  const std::wstring text = Utf16FromUtf8(bytes);
  const std::wstring prefix = std::wstring(key) + L"=";
  size_t start = 0;
  while (start <= text.size()) {
    size_t end = text.find_first_of(L"\r\n", start);
    if (end == std::wstring::npos) end = text.size();
    const std::wstring line = text.substr(start, end - start);
    if (line.rfind(prefix, 0) == 0) {
      return line.substr(prefix.size());
    }
    if (end == text.size()) break;
    start = end + 1;
    if (start < text.size() && text[start] == L'\n' &&
        text[end] == L'\r') {
      start++;
    }
  }
  return {};
}

std::wstring BuildEnvironmentBlock(const std::wstring& kernel_root) {
  std::vector<std::wstring> entries{
      L"CR_STATE_DIR=" + kernel_root,
  };
  wchar_t* parent = GetEnvironmentStringsW();
  if (parent != nullptr) {
    for (wchar_t* cursor = parent; *cursor != L'\0';
         cursor += std::wcslen(cursor) + 1) {
      std::wstring entry(cursor);
      if (entry.rfind(L"CR_STATE_DIR=", 0) == 0) {
        continue;
      }
      entries.push_back(std::move(entry));
    }
    FreeEnvironmentStringsW(parent);
  }
  std::sort(entries.begin(), entries.end(),
            [](const std::wstring& left, const std::wstring& right) {
              return _wcsicmp(left.c_str(), right.c_str()) < 0;
            });
  std::wstring block;
  for (const auto& entry : entries) {
    block += entry;
    block.push_back(L'\0');
  }
  block.push_back(L'\0');
  return block;
}

bool Exists(const std::wstring& path) {
  return GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
}

bool IsDirectory(const std::wstring& path) {
  const DWORD attributes = GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

bool RemovePath(const std::wstring& path, std::wstring* error) {
  std::error_code ec;
  fs::remove_all(fs::path(path), ec);
  if (ec) {
    *error = L"Failed to remove " + path + L": " +
             Utf16FromUtf8(ec.message());
    return false;
  }
  return true;
}

bool CopyPath(const std::wstring& source, const std::wstring& target,
              std::wstring* error) {
  std::error_code ec;
  fs::create_directories(fs::path(target).parent_path(), ec);
  if (ec) {
    *error = L"Failed to create parent directory for " + target;
    return false;
  }
  if (IsDirectory(source)) {
    fs::copy(fs::path(source), fs::path(target),
             fs::copy_options::recursive |
                 fs::copy_options::overwrite_existing,
             ec);
  } else if (!CopyFileW(source.c_str(), target.c_str(), FALSE)) {
    *error = L"Failed to copy " + source + L": " +
             ErrorText(GetLastError());
    return false;
  }
  if (ec) {
    *error = L"Failed to copy " + source + L": " +
             Utf16FromUtf8(ec.message());
    return false;
  }
  return true;
}

bool BackupIfPresent(const std::wstring& target, const std::wstring& backup,
                     std::wstring* error) {
  if (!Exists(target)) return true;
  return CopyPath(target, backup, error);
}

bool RemoveIfPresent(const std::wstring& path, std::wstring* error) {
  if (!Exists(path)) return true;
  return RemovePath(path, error);
}

struct RuntimeBridgeEntry {
  const wchar_t* target;
  const wchar_t* backup;
};

constexpr RuntimeBridgeEntry kRuntimeBridgeEntries[] = {
    {L"opensteamtool.toml", L"opensteamtool.toml.backup"},
    {L"cloud_redirect.dll", L"cloud_redirect.dll.backup"},
    {L"cloud_redirect.log", L"cloud_redirect.log.backup"},
    {L"opensteamtool", L"opensteamtool.backup"},
    {L"bin\\diversion64.dll", L"bin\\diversion64.dll.backup"},
};

std::wstring JoinPath(const std::wstring& root, const wchar_t* relative) {
  return root + L"\\" + relative;
}

void AppendError(std::wstring* destination, const std::wstring& error) {
  if (!destination->empty()) destination->append(L"; ");
  destination->append(error);
}

bool WriteBridgeMarker(const std::wstring& path, std::wstring* error) {
  std::error_code ec;
  fs::create_directories(fs::path(path).parent_path(), ec);
  if (ec) {
    *error = L"Failed to create bridge marker directory: " +
             Utf16FromUtf8(ec.message());
    return false;
  }
  HANDLE marker = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (marker == INVALID_HANDLE_VALUE) {
    *error = L"Failed to write bridge marker: " + ErrorText(GetLastError());
    return false;
  }
  CloseHandle(marker);
  return true;
}

enum class BridgeCleanupMode { rollback, preserveRuntime };

bool CleanupRuntimeBridge(const std::wstring& steam_root,
                          const std::wstring& kernel_root,
                          const std::wstring& backup_root,
                          BridgeCleanupMode mode,
                          std::wstring* error) {
  if (!Exists(backup_root + L"\\transaction.created") && Exists(backup_root)) {
    std::error_code ec;
    if (!fs::is_empty(fs::path(backup_root), ec) || ec) {
      *error = L"Unrecognized launcher bridge backup; retained for recovery: " +
               backup_root;
      return false;
    }
  }
  const std::wstring ready = backup_root + L"\\runtime.ready";
  if (mode == BridgeCleanupMode::preserveRuntime && Exists(ready)) {
    for (const wchar_t* path : {L"opensteamtool", L"cloud_redirect.log"}) {
      const std::wstring source = JoinPath(steam_root, path);
      if (Exists(source) && !CopyPath(source, JoinPath(kernel_root, path), error)) {
        // Keep both runtime data and backups intact until saving can be retried.
        return false;
      }
    }
  }
  // A retry after a partial restore must not save restored originals as runtime
  // data. Failed launches deliberately discard their temporary bridge instead.
  if (!RemoveIfPresent(ready, error)) return false;

  bool succeeded = true;
  for (const auto& entry : kRuntimeBridgeEntries) {
    const std::wstring backup = JoinPath(backup_root, entry.backup);
    const std::wstring prepared = backup + L".prepared";
    if (!Exists(prepared)) continue;
    std::wstring remove_error;
    if (!RemoveIfPresent(JoinPath(steam_root, entry.target), &remove_error)) {
      AppendError(error, remove_error);
      succeeded = false;
      continue;
    }
    std::wstring restore_error;
    if (Exists(backup) &&
        !CopyPath(backup, JoinPath(steam_root, entry.target), &restore_error)) {
      AppendError(error, restore_error);
      succeeded = false;
      continue;
    }
    if (!RemoveIfPresent(prepared, &remove_error)) {
      AppendError(error, remove_error);
      succeeded = false;
    }
  }
  if (!succeeded) return false;

  std::error_code ec;
  fs::remove_all(fs::path(backup_root), ec);
  if (ec) {
    AppendError(error, L"Failed to remove launcher bridge backup: " +
                           Utf16FromUtf8(ec.message()));
    return false;
  }
  return true;
}

bool StageRuntimeBridge(const std::wstring& steam_root,
                        const std::wstring& kernel_root,
                        std::wstring* backup_root,
                        std::wstring* error) {
  // OpenSteamTool resolves its TOML, Lua roots and data directory from the
  // Steam executable path. Keep the installed kernel in FlSteamLua's external
  // root and expose only the files the public core build expects for one run.
  const std::wstring source_config =
      kernel_root + L"\\opensteamtool.toml";
  const std::wstring source_data = kernel_root + L"\\opensteamtool";
  if (!Exists(source_config)) {
    *error = L"opensteamtool.toml is missing from the dedicated directory";
    return false;
  }
  if (!IsDirectory(source_data)) {
    *error = L"opensteamtool data is missing from the dedicated directory";
    return false;
  }
  const std::wstring runtime_parent = kernel_root + L"\\.launcher-runtime";
  std::error_code stale_error;
  if (fs::exists(runtime_parent, stale_error)) {
    for (const auto& entry :
         fs::directory_iterator(runtime_parent, stale_error)) {
      if (entry.is_directory()) {
        std::wstring restore_error;
        if (!CleanupRuntimeBridge(steam_root, kernel_root, entry.path().wstring(),
                                  BridgeCleanupMode::preserveRuntime,
                                  &restore_error)) {
          *error = L"Could not restore a stale launcher bridge: " +
                   restore_error;
          return false;
        }
      }
    }
  }
  *backup_root = kernel_root + L"\\.launcher-runtime\\" +
                 std::to_wstring(GetCurrentProcessId());
  std::error_code ec;
  fs::remove_all(fs::path(*backup_root), ec);
  ec.clear();
  fs::create_directories(fs::path(*backup_root), ec);
  if (ec) {
    *error = L"Failed to create launcher bridge backup directory";
    return false;
  }
  if (!WriteBridgeMarker(*backup_root + L"\\transaction.created", error)) {
    return false;
  }

  for (const auto& entry : kRuntimeBridgeEntries) {
    const std::wstring backup = JoinPath(*backup_root, entry.backup);
    if (!BackupIfPresent(JoinPath(steam_root, entry.target),
                         backup, error)) {
      return false;
    }
    // Only entries with a completed backup (or a recorded absence) belong to
    // this transaction. A later failure must leave all other paths untouched.
    if (!WriteBridgeMarker(backup + L".prepared", error)) {
      return false;
    }
    if (!RemoveIfPresent(JoinPath(steam_root, entry.target), error)) {
      return false;
    }
  }
  const std::wstring source_dll = kernel_root + L"\\cloud_redirect.dll";
  if (Exists(source_dll) &&
      !CopyPath(source_dll, steam_root + L"\\cloud_redirect.dll", error)) {
    return false;
  }
  if (!CopyPath(source_config, steam_root + L"\\opensteamtool.toml", error)) {
    return false;
  }

  const std::wstring target_data = steam_root + L"\\opensteamtool";
  return CopyPath(source_data, target_data, error) &&
         WriteBridgeMarker(*backup_root + L"\\runtime.ready", error);
}

bool SpawnCleanupProcess(const std::wstring& steam_root,
                         const std::wstring& kernel_root,
                         const std::wstring& backup_root,
                         DWORD steam_pid,
                         std::wstring* error) {
  wchar_t executable[32768]{};
  const DWORD length =
      GetModuleFileNameW(nullptr, executable, static_cast<DWORD>(std::size(executable)));
  if (length == 0 ||
      length >= static_cast<DWORD>(std::size(executable))) {
    *error = L"Could not resolve the Steam launcher path";
    return false;
  }
  std::wstring command_line =
      L"\"" + std::wstring(executable) + L"\" --cleanup " +
      std::to_wstring(steam_pid) + L" \"" + steam_root + L"\" \"" +
      kernel_root + L"\" \"" + backup_root + L"\"";
  std::vector<wchar_t> mutable_command(command_line.begin(),
                                       command_line.end());
  mutable_command.push_back(L'\0');
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(executable, mutable_command.data(), nullptr, nullptr,
                      FALSE, CREATE_NO_WINDOW, nullptr, kernel_root.c_str(),
                      &startup, &process)) {
    *error = L"Could not start the Steam launcher cleanup worker: " +
             ErrorText(GetLastError());
    return false;
  }
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return true;
}

bool WriteRemoteBytes(HANDLE process, void* remote, const void* source,
                      size_t length) {
  SIZE_T written = 0;
  return WriteProcessMemory(process, remote, source, length, &written) != 0 &&
         written == length;
}

bool LaunchSuspendedAndInject(const std::wstring& steam_root,
                              const std::wstring& kernel_root,
                              const std::wstring& backup_root,
                              std::wstring* error) {
  const std::wstring steam_exe = steam_root + L"\\steam.exe";
  const std::wstring kernel_dll = kernel_root + L"\\OpenSteamTool.dll";
  if (GetFileAttributesW(steam_exe.c_str()) == INVALID_FILE_ATTRIBUTES) {
    *error = L"Steam executable is missing: " + steam_exe;
    return false;
  }
  if (GetFileAttributesW(kernel_dll.c_str()) == INVALID_FILE_ATTRIBUTES) {
    *error = L"Kernel DLL is missing: " + kernel_dll;
    return false;
  }
  std::wstring environment = BuildEnvironmentBlock(kernel_root);

  std::wstring command_line = L"\"" + steam_exe + L"\" -websocket";
  std::vector<wchar_t> mutable_command(command_line.begin(),
                                       command_line.end());
  mutable_command.push_back(L'\0');
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(steam_exe.c_str(), mutable_command.data(), nullptr,
                      nullptr, FALSE,
                      CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT,
                      environment.data(),
                      steam_root.c_str(), &startup, &process)) {
    *error = L"CreateProcessW failed: " + ErrorText(GetLastError());
    return false;
  }

  void* remote_dll = VirtualAllocEx(
      process.hProcess, nullptr,
      (kernel_dll.size() + 1) * sizeof(wchar_t),
      MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
  if (remote_dll == nullptr) {
    *error = L"VirtualAllocEx failed: " + ErrorText(GetLastError());
    TerminateProcess(process.hProcess, 1);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    return false;
  }

  bool injected = false;
  HANDLE remote_thread = nullptr;
  do {
    if (!WriteRemoteBytes(process.hProcess, remote_dll, kernel_dll.c_str(),
                          (kernel_dll.size() + 1) * sizeof(wchar_t))) {
      *error = L"WriteProcessMemory failed: " + ErrorText(GetLastError());
      break;
    }
    HMODULE kernel32 = GetModuleHandleW(L"kernel32.dll");
    if (kernel32 == nullptr) {
      *error = L"GetModuleHandleW failed: " + ErrorText(GetLastError());
      break;
    }
    const FARPROC load_library = GetProcAddress(kernel32, "LoadLibraryW");
    if (load_library == nullptr) {
      *error = L"LoadLibraryW was not found";
      break;
    }
    remote_thread = CreateRemoteThread(
        process.hProcess, nullptr, 0,
        reinterpret_cast<LPTHREAD_START_ROUTINE>(load_library), remote_dll, 0,
        nullptr);
    if (remote_thread == nullptr) {
      *error = L"CreateRemoteThread failed: " + ErrorText(GetLastError());
      break;
    }
    const DWORD wait = WaitForSingleObject(remote_thread, 30000);
    if (wait != WAIT_OBJECT_0) {
      *error = wait == WAIT_TIMEOUT
                   ? L"LoadLibraryW timed out"
                   : L"Waiting for LoadLibraryW failed: " + ErrorText(wait);
      break;
    }
    DWORD load_result = 0;
    if (!GetExitCodeThread(remote_thread, &load_result)) {
      *error =
          L"GetExitCodeThread failed: " + ErrorText(GetLastError());
      break;
    }
    if (load_result == 0) {
      *error = L"OpenSteamTool.dll could not be loaded by Steam";
      break;
    }
    injected = true;
  } while (false);

  if (remote_thread != nullptr) CloseHandle(remote_thread);
  VirtualFreeEx(process.hProcess, remote_dll, 0, MEM_RELEASE);
  if (injected &&
      ResumeThread(process.hThread) != static_cast<DWORD>(-1) &&
      SpawnCleanupProcess(steam_root, kernel_root, backup_root,
                          process.dwProcessId, error)) {
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    return true;
  }
  if (injected && error->empty()) {
    *error = L"ResumeThread failed: " + ErrorText(GetLastError());
  }
  TerminateProcess(process.hProcess, 1);
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return false;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE,
                      _In_ wchar_t*, _In_ int) {
  int argument_count = 0;
  LPWSTR* arguments = CommandLineToArgvW(GetCommandLineW(), &argument_count);
  if (arguments != nullptr && argument_count >= 6 &&
      _wcsicmp(arguments[1], L"--cleanup") == 0) {
    const DWORD steam_pid =
        static_cast<DWORD>(wcstoul(arguments[2], nullptr, 10));
    HANDLE steam_process =
        OpenProcess(SYNCHRONIZE, FALSE, steam_pid);
    if (steam_process != nullptr) {
      WaitForSingleObject(steam_process, INFINITE);
      CloseHandle(steam_process);
    }
    std::wstring cleanup_error;
    if (!CleanupRuntimeBridge(arguments[3], arguments[4], arguments[5],
                              BridgeCleanupMode::preserveRuntime,
                              &cleanup_error)) {
      Log(arguments[4],
          L"Runtime bridge cleanup failed: " + cleanup_error);
    }
    LocalFree(arguments);
    return 0;
  }
  if (arguments != nullptr) LocalFree(arguments);

  wchar_t local_app_data[32768]{};
  const DWORD local_app_data_length =
      GetEnvironmentVariableW(L"LOCALAPPDATA", local_app_data, 32768);
  if (local_app_data_length == 0 || local_app_data_length >= 32768) {
    return 1;
  }
  const std::wstring default_root =
      std::wstring(local_app_data) + L"\\FlSteamLua\\ost";
  const std::wstring config = default_root + L"\\launch.ini";
  const std::wstring configured_steam =
      ReadIniValue(config, L"SteamRoot");
  const std::wstring configured_kernel =
      ReadIniValue(config, L"KernelRoot");
  const std::wstring steam_root =
      configured_steam.empty() ? L"" : configured_steam;
  const std::wstring kernel_root =
      configured_kernel.empty() ? default_root : configured_kernel;
  if (steam_root.empty()) {
    Log(kernel_root, L"SteamRoot is missing from launch.ini");
    return 2;
  }
  if (IsSteamRunning()) {
    Log(kernel_root, L"Steam is already running; injection was not repeated");
    return 0;
  }
  std::wstring backup_root;
  std::wstring error;
  if (!StageRuntimeBridge(steam_root, kernel_root, &backup_root, &error)) {
    if (!backup_root.empty()) {
      std::wstring cleanup_error;
      if (!CleanupRuntimeBridge(steam_root, kernel_root, backup_root,
                                BridgeCleanupMode::rollback, &cleanup_error)) {
        AppendError(&error, L"Rollback failed: " + cleanup_error);
      }
    }
    Log(kernel_root, L"Runtime bridge failed: " + error);
    return 4;
  }
  if (!LaunchSuspendedAndInject(steam_root, kernel_root, backup_root, &error)) {
    std::wstring cleanup_error;
    if (!CleanupRuntimeBridge(steam_root, kernel_root, backup_root,
                              BridgeCleanupMode::rollback, &cleanup_error)) {
      AppendError(&error, L"Rollback failed: " + cleanup_error);
    }
    Log(kernel_root, L"Launch failed: " + error);
    return 3;
  }
  Log(kernel_root, L"Steam started with OpenSteamTool.dll");
  return 0;
}
