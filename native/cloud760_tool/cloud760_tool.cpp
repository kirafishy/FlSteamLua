// SPDX-License-Identifier: MIT
// Adapted from CloudRedirect. See LICENSE and README.md in this directory.
// Headless x64 Steam Cloud 760 helper. Uses the installed steamclient64.dll.
#define WIN32_LEAN_AND_MEAN
#include <Windows.h>

#include "steam760_cleanup.h"
#include "json.h"

#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace fs = std::filesystem;
namespace Cleanup = Steam760Cleanup;

namespace {

static_assert(sizeof(void*) == 8, "cloud760_tool requires an x64 build");
constexpr uint32_t kCloudAppId = 760;

class FileHandle final {
public:
    HANDLE value = INVALID_HANDLE_VALUE;
    FileHandle() = default;
    FileHandle(const FileHandle&) = delete;
    FileHandle& operator=(const FileHandle&) = delete;
    ~FileHandle() {
        if (value != INVALID_HANDLE_VALUE)
            CloseHandle(value);
    }
};

class SteamError final : public std::runtime_error {
public:
    explicit SteamError(const char* code) : std::runtime_error(code) {}
};

// SteamClient020 / SteamUtils010 / RemoteStorage016 slots are from Valve's
// Steamworks SDK 1.54 headers. The Windows x64 ABI passes an explicit this.
template <typename Result, typename... Args>
Result Invoke(void* object, size_t slot, Args... args) {
    using Function = Result(__fastcall*)(void*, Args...);
    const auto table = *reinterpret_cast<void***>(object);
    return reinterpret_cast<Function>(table[slot])(object, args...);
}

class SteamClientStorage final : public Cleanup::Storage {
public:
    SteamClientStorage() = default;
    SteamClientStorage(const SteamClientStorage&) = delete;
    SteamClientStorage& operator=(const SteamClientStorage&) = delete;

    ~SteamClientStorage() override {
        if (client_ && user_)
            Invoke<void>(client_, 4, pipe_, user_);
        if (client_ && pipe_)
            Invoke<bool>(client_, 1, pipe_);
        if (module_)
            FreeLibrary(module_);
    }

    void Connect(const fs::path& steamDirectory) {
        if (!fs::is_directory(steamDirectory) ||
            !fs::is_regular_file(steamDirectory / L"steamclient64.dll"))
            throw SteamError("invalid_steam_directory");

        // Environment changes are confined to this independent helper process.
        // Windows environment variable names are case-insensitive.
        if (!SetEnvironmentVariableW(L"SteamAppId", L"760") ||
            !SetEnvironmentVariableW(L"SteamGameId", L"760"))
            throw SteamError("environment_setup_failed");

        const fs::path modulePath = steamDirectory / L"steamclient64.dll";
        module_ = LoadLibraryExW(modulePath.c_str(), nullptr,
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
        if (!module_)
            throw SteamError("steamclient_load_failed");

        using CreateInterface = void*(__cdecl*)(const char*, int*);
        const auto create = reinterpret_cast<CreateInterface>(
            GetProcAddress(module_, "CreateInterface"));
        if (!create)
            throw SteamError("steamclient_factory_unavailable");

        client_ = create("SteamClient020", nullptr);
        if (!client_)
            throw SteamError("steam_client_interface_unavailable");

        pipe_ = Invoke<int32_t>(client_, 0);
        if (!pipe_)
            throw SteamError("steam_pipe_unavailable");

        user_ = Invoke<int32_t>(client_, 2, pipe_);
        if (!user_)
            throw SteamError("steam_user_unavailable");

        void* user = Invoke<void*>(client_, 5, user_, pipe_, "SteamUser023");
        if (!user || !Invoke<bool>(user, 1))
            throw SteamError("steam_user_not_logged_in");
        uint64_t steamId = 0;
        const auto returned = Invoke<uint64_t>(user, 2, &steamId);
        if ((steamId >> 32) != 0x01100001) steamId = returned;
        if ((steamId >> 32) != 0x01100001 || !(accountId_ = static_cast<uint32_t>(steamId)))
            throw SteamError("steam_account_id_unavailable");

        void* utils = Invoke<void*>(client_, 9, pipe_, "SteamUtils010");
        if (!utils)
            throw SteamError("steam_utils_interface_unavailable");
        if (Invoke<uint32_t>(utils, 9) != kCloudAppId)
            throw SteamError("steam_app_id_mismatch");

        // The public RemoteStorage getter has no AppID argument. Obtain it
        // only after confirming the newly created connection targets 760.
        remote_ = Invoke<void*>(client_, 17, user_, pipe_,
            "STEAMREMOTESTORAGE_INTERFACE_VERSION016");
        if (!remote_)
            throw SteamError("steam_remote_storage_unavailable");
    }

    bool GetQuota(Cleanup::Quota& out) override {
        Cleanup::Quota quota{};
        if (!Invoke<bool>(remote_, 20, &quota.total, &quota.available))
            return false;
        quota.accountEnabled = Invoke<bool>(remote_, 21);
        quota.appEnabled = Invoke<bool>(remote_, 22);
        out = quota;
        return true;
    }

    bool List(std::vector<Cleanup::File>& out) override {
        const int32_t count = Invoke<int32_t>(remote_, 18);
        if (count < 0)
            return false;

        std::vector<Cleanup::File> files;
        files.reserve(static_cast<size_t>(count));
        for (int32_t index = 0; index < count; ++index) {
            int32_t size = 0;
            const char* nativeName = Invoke<const char*>(remote_, 19, index, &size);
            if (!nativeName || size < 0)
                return false;

            // Copy the borrowed filename before calling any other Steam API.
            Cleanup::File file{};
            file.name = nativeName;
            file.size = static_cast<uint64_t>(size);
            file.timestamp = Invoke<int64_t>(remote_, 16, file.name.c_str());
            file.persisted = Invoke<bool>(remote_, 14, file.name.c_str());
            files.push_back(std::move(file));
        }
        out = std::move(files);
        return true;
    }

    bool DeleteFile(const std::string& name) override {
        return Invoke<bool>(remote_, 6, name.c_str());
    }

    uint32_t AccountId() const override { return accountId_; }

    bool FileExists(const std::string& name) override {
        return Invoke<bool>(remote_, 13, name.c_str());
    }

    bool ReadFile(const std::string& name, std::vector<uint8_t>& out) override {
        const auto size = Invoke<int32_t>(remote_, 15, name.c_str());
        if (size < 0 || static_cast<size_t>(size) > Cleanup::MaxStorageBytes) return false;
        std::vector<uint8_t> bytes(static_cast<size_t>(size));
        if (size && Invoke<int32_t>(remote_, 1, name.c_str(), bytes.data(), size) != size) return false;
        out = std::move(bytes);
        return true;
    }

    bool WriteFile(const std::string& name, const std::vector<uint8_t>& data) override {
        const uint8_t empty = 0;
        return Invoke<bool>(remote_, 0, name.c_str(), data.empty() ? &empty : data.data(),
                             static_cast<int32_t>(data.size()));
    }

private:
    HMODULE module_ = nullptr;
    void* client_ = nullptr;
    void* remote_ = nullptr;
    int32_t pipe_ = 0;
    int32_t user_ = 0;
    uint32_t accountId_ = 0;
};

struct Options {
    fs::path steamDirectory;
    fs::path requestFile;
    fs::path resultFile;
};

Options ParseOptions(int argc, wchar_t** argv) {
    Options options;
    bool haveSteam = false;
    bool haveRequest = false;
    bool haveResult = false;
    for (int index = 1; index < argc; ++index) {
        const std::wstring argument = argv[index];
        if (index + 1 == argc)
            throw std::invalid_argument("missing_option_value");
        if (argument == L"--steam-path" && !haveSteam) {
            options.steamDirectory = argv[++index];
            haveSteam = true;
        } else if (argument == L"--request-file" && !haveRequest) {
            options.requestFile = argv[++index];
            haveRequest = true;
        } else if (argument == L"--result-file" && !haveResult) {
            options.resultFile = argv[++index];
            haveResult = true;
        } else {
            throw std::invalid_argument("invalid_arguments");
        }
    }
    if (!haveSteam || !haveRequest || !haveResult ||
        options.steamDirectory.empty() || options.requestFile.empty() ||
        options.resultFile.empty())
        throw std::invalid_argument("missing_required_option");

    options.steamDirectory = fs::absolute(options.steamDirectory).lexically_normal();
    options.requestFile = fs::absolute(options.requestFile).lexically_normal();
    options.resultFile = fs::absolute(options.resultFile).lexically_normal();

    const auto& requestName = options.requestFile.native();
    const auto& resultName = options.resultFile.native();
    if (CompareStringOrdinal(
            requestName.c_str(), static_cast<int>(requestName.size()),
            resultName.c_str(), static_cast<int>(resultName.size()), TRUE) == CSTR_EQUAL ||
        (fs::exists(options.resultFile) &&
         fs::equivalent(options.requestFile, options.resultFile)))
        throw std::invalid_argument("request_and_result_must_differ");
    return options;
}

std::string ReadRequest(const fs::path& path) {
    FileHandle input;
    input.value = CreateFileW(path.c_str(), GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL, nullptr);
    if (input.value == INVALID_HANDLE_VALUE)
        throw std::runtime_error("request_file_unreadable");
    LARGE_INTEGER length{};
    if (!GetFileSizeEx(input.value, &length) || length.QuadPart < 0 ||
        length.QuadPart > static_cast<int64_t>(Cleanup::MaxRequestBytes))
        throw std::runtime_error("request_file_too_large");
    std::string request(static_cast<size_t>(length.QuadPart), '\0');
    DWORD read = 0;
    if (!ReadFile(input.value, request.data(), static_cast<DWORD>(request.size()),
            &read, nullptr) || read != request.size())
        throw std::runtime_error("request_file_read_failed");
    return request;
}

bool WriteResult(FileHandle& output, const std::string& json) {
    size_t position = 0;
    while (position < json.size()) {
        const size_t remaining = json.size() - position;
        const DWORD count = static_cast<DWORD>(remaining > 65536 ? 65536 : remaining);
        DWORD written = 0;
        if (!WriteFile(output.value, json.data() + position, count, &written, nullptr) ||
            written != count)
            return false;
        position += written;
    }
    DWORD written = 0;
    return WriteFile(output.value, "\n", 1, &written, nullptr) && written == 1 &&
        FlushFileBuffers(output.value);
}

std::string Failure(const std::string& code) {
    return "{\"ok\":false,\"app_id\":760,\"error\":" +
        Json::Stringify(Json::String(code)) + "}";
}

void Usage() {
    std::fputs(
        "cloud760_tool - native x64 Steam Cloud 760 helper\n"
        "Usage:\n"
        "  cloud760_tool --steam-path <Steam directory>\n"
        "    --request-file <UTF-8 JSON file> --result-file <JSON file>\n"
        "  cloud760_tool --help\n",
        stdout);
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    if (argc == 2 && std::wstring(argv[1]) == L"--help") {
        Usage();
        return 0;
    }

    Options options;
    std::string requestJson;
    FileHandle output;
    try {
        options = ParseOptions(argc, argv);
        requestJson = ReadRequest(options.requestFile);
        output.value = CreateFileW(options.resultFile.c_str(), GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, CREATE_ALWAYS,
            FILE_ATTRIBUTE_NORMAL, nullptr);
        if (output.value == INVALID_HANDLE_VALUE)
            throw std::runtime_error("result_file_unwritable");
    } catch (const std::exception& error) {
        std::fprintf(stderr, "cloud760_tool: %s\n", error.what());
        return 2;
    }

    Cleanup::Request request{};
    std::string requestError;
    if (!Cleanup::ParseRequest(requestJson, request, requestError))
        return WriteResult(output, Failure(requestError)) ? 0 : 3;

    // Malformed requests are rejected even without a Steam installation. No
    // Steam module or environment change occurs before validation completes.
    try {
        std::string result;
        {
            SteamClientStorage storage;
            storage.Connect(options.steamDirectory);
            result = Cleanup::Execute(storage, request);
        }
        return WriteResult(output, result) ? 0 : 3;
    } catch (const SteamError& error) {
        std::fprintf(stderr, "cloud760_tool: %s\n", error.what());
        return WriteResult(output, Failure(error.what())) ? 0 : 3;
    } catch (const std::exception&) {
        std::fputs("cloud760_tool: operation_failed\n", stderr);
        return WriteResult(output, Failure("operation_failed")) ? 0 : 3;
    }
}
