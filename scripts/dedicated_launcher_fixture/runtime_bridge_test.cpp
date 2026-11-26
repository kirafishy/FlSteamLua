// Exercise the production bridge without creating or injecting a Steam process.
#include "../../windows/runner/dedicated_steam_launcher.cpp"

#include <iostream>
#include <stdexcept>

namespace {

void Require(bool condition, const char* message) {
  if (!condition) throw std::runtime_error(message);
}

void Write(const fs::path& path, const std::string& contents) {
  fs::create_directories(path.parent_path());
  std::ofstream output(path, std::ios::binary | std::ios::trunc);
  output << contents;
  Require(static_cast<bool>(output), "fixture file could not be written");
}

std::string Read(const fs::path& path) {
  std::ifstream input(path, std::ios::binary);
  Require(static_cast<bool>(input), "expected file is missing");
  return {std::istreambuf_iterator<char>(input),
          std::istreambuf_iterator<char>()};
}

class FileLock {
 public:
  FileLock(const fs::path& path, DWORD sharing)
      : handle_(CreateFileW(path.c_str(), GENERIC_READ, sharing, nullptr,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr)) {
    Require(handle_ != INVALID_HANDLE_VALUE, "fixture lock could not be opened");
  }
  ~FileLock() { CloseHandle(handle_); }

 private:
  HANDLE handle_;
};

struct Fixture {
  explicit Fixture(const fs::path& root)
      : steam(root / L"Steam"), kernel(root / L"Kernel") {
    fs::create_directories(steam);
    Write(kernel / L"opensteamtool.toml", "[diversion]\nenabled=true\n");
    Write(kernel / L"cloud_redirect.dll", "dedicated-plugin");
    Write(kernel / L"opensteamtool" / L"pattern" / L"old.toml", "old-cache");
  }

  void AddOriginals() const {
    Write(steam / L"opensteamtool.toml", "original-config");
    Write(steam / L"cloud_redirect.dll", "original-plugin");
    Write(steam / L"cloud_redirect.log", "original-log");
    Write(steam / L"opensteamtool" / L"original-state.txt", "original-state");
    Write(steam / L"bin" / L"diversion64.dll", "original-diversion");
  }

  void CheckOriginals() const {
    Require(Read(steam / L"opensteamtool.toml") == "original-config",
            "original configuration was not restored");
    Require(Read(steam / L"cloud_redirect.dll") == "original-plugin",
            "original plugin was not restored");
    Require(Read(steam / L"cloud_redirect.log") == "original-log",
            "original log was not restored");
    Require(Read(steam / L"opensteamtool" / L"original-state.txt") == "original-state",
            "untouched original data was removed");
    Require(Read(steam / L"bin" / L"diversion64.dll") == "original-diversion",
            "untouched original diversion DLL was removed");
  }

  bool Stage() {
    error.clear();
    return StageRuntimeBridge(steam.wstring(), kernel.wstring(), &backup, &error);
  }

  bool Cleanup(bool persist) {
    error.clear();
    return CleanupRuntimeBridge(
        steam.wstring(), kernel.wstring(), backup,
        persist ? BridgeCleanupMode::preserveRuntime : BridgeCleanupMode::rollback,
        &error);
  }

  void AddRuntimeData() const {
    Write(steam / L"opensteamtool" / L"pattern" / L"steamclient" / L"new.toml",
          "downloaded-signatures");
    Write(steam / L"opensteamtool" / L"main.log", "runtime-log");
    Write(steam / L"cloud_redirect.log", "runtime-cloud-log");
  }

  void CheckRuntimeData() const {
    Require(Read(kernel / L"opensteamtool" / L"pattern" / L"steamclient" / L"new.toml") ==
                "downloaded-signatures",
            "runtime signatures were not saved");
    Require(Read(kernel / L"opensteamtool" / L"main.log") == "runtime-log",
            "runtime kernel log was not saved");
    Require(Read(kernel / L"cloud_redirect.log") == "runtime-cloud-log",
            "runtime cloud log was not saved");
  }

  fs::path steam;
  fs::path kernel;
  std::wstring backup;
  std::wstring error;
};

void EarlyFailure(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  {
    FileLock locked(fixture.steam / L"opensteamtool.toml", FILE_SHARE_READ);
    Require(!fixture.Stage(), "locked first entry should prevent staging");
    Require(!fixture.Cleanup(false), "locked first entry should defer rollback");
    fixture.CheckOriginals();
  }
  Require(fixture.Cleanup(false), "rollback should succeed once the lock is released");
  fixture.CheckOriginals();
}

void MiddleFailure(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  {
    FileLock locked(fixture.steam / L"cloud_redirect.dll", FILE_SHARE_READ);
    Require(!fixture.Stage(), "locked middle entry should prevent staging");
    Require(!fixture.Cleanup(false), "locked middle entry should defer rollback");
    fixture.CheckOriginals();
  }
  Require(fixture.Cleanup(false), "middle failure should be recoverable");
  fixture.CheckOriginals();
}

void SuccessfulCleanup(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  Require(fixture.Stage(), "normal staging failed");
  fixture.AddRuntimeData();
  Require(fixture.Cleanup(true), "normal cleanup failed");
  fixture.CheckOriginals();
  fixture.CheckRuntimeData();
  Require(!fs::exists(fixture.backup), "completed backup directory was retained");
  Require(!fs::exists(fixture.kernel / L"opensteamtool" / L"original-state.txt"),
          "original Steam data leaked into the dedicated directory");
}

void CleanupWithoutOriginals(const fs::path& root) {
  Fixture fixture(root);
  Require(fixture.Stage(), "staging into an empty Steam directory failed");
  fixture.AddRuntimeData();
  Require(fixture.Cleanup(true), "cleanup without originals failed");
  fixture.CheckRuntimeData();
  for (const auto& entry : kRuntimeBridgeEntries) {
    Require(!fs::exists(fixture.steam / entry.target),
            "temporary bridge was left in the Steam directory");
  }
}

void PayloadCopyFailure(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  {
    FileLock locked(fixture.kernel / L"opensteamtool" / L"pattern" / L"old.toml", 0);
    Require(!fixture.Stage(), "locked source data should prevent copying");
  }
  Require(fixture.Cleanup(false), "failed payload copy could not be rolled back");
  fixture.CheckOriginals();
  Require(!fs::exists(fixture.kernel / L"opensteamtool" / L"original-state.txt"),
          "rollback persisted data that did not belong to this run");
}

void BackupCopyFailure(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  {
    FileLock locked(fixture.steam / L"cloud_redirect.dll", 0);
    Require(!fixture.Stage(), "unreadable original should prevent its backup");
    Require(fixture.Cleanup(false), "untouched locked entry should not block rollback");
    Require(fs::exists(fixture.steam / L"cloud_redirect.dll"),
            "original with a failed backup was removed");
  }
  fixture.CheckOriginals();
}

void FailedLaunchDoesNotPersist(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  Require(fixture.Stage(), "staging before a launch failure failed");
  fixture.AddRuntimeData();
  Require(fixture.Cleanup(false), "launch failure could not be rolled back");
  fixture.CheckOriginals();
  Require(!fs::exists(fixture.kernel / L"opensteamtool" / L"main.log"),
          "failed launch persisted its temporary data");
}

void FailedSaveKeepsRuntime(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  Require(fixture.Stage(), "staging before a save failure failed");
  fixture.AddRuntimeData();
  const fs::path cache = fixture.kernel / L"opensteamtool" / L"pattern" /
      L"steamclient" / L"new.toml";
  Write(cache, "previous-value");
  {
    FileLock locked(cache, FILE_SHARE_READ);
    Require(!fixture.Cleanup(true), "locked destination should defer persistence");
    Require(fs::exists(fixture.backup), "failed persistence discarded original backups");
    Require(Read(fixture.steam / L"opensteamtool.toml") ==
                "[diversion]\nenabled=true\n",
            "failed persistence began restoring before runtime data was safe");
    Require(fs::exists(fixture.steam / L"opensteamtool" / L"main.log"),
            "failed persistence discarded runtime data");
  }
  Require(fixture.Cleanup(true), "runtime persistence could not be retried");
  fixture.CheckOriginals();
  fixture.CheckRuntimeData();
}

void PartialRestoreRetry(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  Require(fixture.Stage(), "staging before a restore retry failed");
  fixture.AddRuntimeData();
  {
    FileLock locked(fixture.steam / L"cloud_redirect.dll", FILE_SHARE_READ);
    Require(!fixture.Cleanup(true), "locked runtime plugin should defer restoration");
    fixture.CheckRuntimeData();
  }
  Require(fixture.Cleanup(true), "partial restoration could not be retried");
  fixture.CheckOriginals();
  fixture.CheckRuntimeData();
  Require(!fs::exists(fixture.kernel / L"opensteamtool" / L"original-state.txt"),
          "cleanup retry copied restored original data into the dedicated directory");
}

void StaleRecovery(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  Require(fixture.Stage(), "initial staging for stale recovery failed");
  fixture.AddRuntimeData();
  Require(fixture.Stage(), "stale completed bridge could not be recovered");
  fixture.CheckRuntimeData();
  Require(Read(fixture.steam / L"opensteamtool" / L"main.log") == "runtime-log",
          "next run did not receive the saved runtime data");
  Require(fixture.Cleanup(true), "recovered bridge cleanup failed");
  fixture.CheckOriginals();
}

void UnrecognizedBackupPreserved(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  const fs::path old_backup = fixture.kernel / L".launcher-runtime" / L"old-run";
  Write(old_backup / L"opensteamtool.toml.backup", "unrecovered-original-config");
  Write(old_backup / L"opensteamtool.backup" / L"old-state.txt", "unrecovered-state");
  fixture.backup = old_backup.wstring();
  Require(!fixture.Cleanup(true), "unrecognized backup must require recovery");
  Require(fixture.error.find(L"retained for recovery") != std::wstring::npos,
          "unrecognized backup did not explain why it was retained");
  Require(!fixture.Stage(), "staging must stop before replacing an unrecognized backup");
  Require(Read(old_backup / L"opensteamtool.toml.backup") ==
              "unrecovered-original-config",
          "unrecognized original configuration backup was removed");
  Require(Read(old_backup / L"opensteamtool.backup" / L"old-state.txt") ==
              "unrecovered-state",
          "unrecognized original data backup was removed");
  fixture.CheckOriginals();
}

void CompletedRestoreCleanupRetry(const fs::path& root) {
  Fixture fixture(root);
  fixture.AddOriginals();
  Require(fixture.Stage(), "staging before final cleanup retry failed");
  fixture.AddRuntimeData();
  {
    FileLock locked(fs::path(fixture.backup) / L"transaction.created", FILE_SHARE_READ);
    Require(!fixture.Cleanup(true), "locked transaction marker should defer final cleanup");
    fixture.CheckOriginals();
    fixture.CheckRuntimeData();
    for (const auto& entry : kRuntimeBridgeEntries) {
      Require(!fs::exists(JoinPath(fixture.backup, entry.backup) + L".prepared"),
              "restored entry still carries its prepared marker");
    }
  }
  Require(fixture.Cleanup(true), "completed transaction could not finish final cleanup");
  Require(!fs::exists(fixture.backup), "completed transaction directory was retained");
  fixture.CheckOriginals();
  fixture.CheckRuntimeData();
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc != 2) return 2;
  const fs::path root = fs::path(argv[1]) /
      (std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64()));
  const std::pair<const char*, void (*)(const fs::path&)> cases[] = {
      {"early failure preserves untouched originals", EarlyFailure},
      {"middle failure preserves untouched originals", MiddleFailure},
      {"normal exit saves runtime data and restores originals", SuccessfulCleanup},
      {"normal exit removes bridges without original files", CleanupWithoutOriginals},
      {"payload copy failure rolls back without persistence", PayloadCopyFailure},
      {"backup failure leaves unreadable originals untouched", BackupCopyFailure},
      {"failed launch discards its temporary runtime data", FailedLaunchDoesNotPersist},
      {"failed persistence retains runtime data for retry", FailedSaveKeepsRuntime},
      {"partial restore retry does not persist original data", PartialRestoreRetry},
      {"next launch recovers and saves a stale completed bridge", StaleRecovery},
      {"unrecognized backups are preserved before staging", UnrecognizedBackupPreserved},
      {"completed restore can retry final backup cleanup", CompletedRestoreCleanupRetry},
  };
  int failures = 0;
  for (size_t index = 0; index < std::size(cases); index++) {
    try {
      cases[index].second(root / std::to_wstring(index));
      std::cout << "PASS: " << cases[index].first << '\n';
    } catch (const std::exception& error) {
      failures++;
      std::cerr << "FAIL: " << cases[index].first << ": " << error.what() << '\n';
    }
  }
  if (failures == 0) {
    fs::remove_all(root);
  } else {
    std::cerr << "Evidence directory: " << Utf8(root.wstring()) << '\n';
  }
  return failures == 0 ? 0 : 1;
}
