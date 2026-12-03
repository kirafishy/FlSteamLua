// Compile the production worker with one test-only pause immediately after
// Windows creates its suspended child, before control returns to the worker.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>

static BOOL WINAPI FixtureCreateProcessW(
    LPCWSTR application, LPWSTR command, LPSECURITY_ATTRIBUTES processSecurity,
    LPSECURITY_ATTRIBUTES threadSecurity, BOOL inheritHandles, DWORD flags,
    LPVOID environment, LPCWSTR directory, LPSTARTUPINFOW startup,
    LPPROCESS_INFORMATION process) {
  const BOOL created = CreateProcessW(application, command, processSecurity,
      threadSecurity, inheritHandles, flags, environment, directory, startup, process);
  wchar_t path[32768]{};
  if (created && GetEnvironmentVariableW(L"FL_CLOUD760_STARTUP_PID_FILE", path, 32768)) {
    FILE* output = nullptr;
    if (_wfopen_s(&output, path, L"wb") == 0 && output) {
      std::fprintf(output, "%lu", process->dwProcessId);
      std::fclose(output);
      Sleep(INFINITE);
    }
  }
  return created;
}

#define CreateProcessW FixtureCreateProcessW
#include "../../../windows/runner/cloud_sync_worker.cpp"
