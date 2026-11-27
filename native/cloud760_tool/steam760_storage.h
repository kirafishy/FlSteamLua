// SPDX-License-Identifier: MIT
#pragma once

#include "steam760_cleanup.h"

namespace Steam760Cleanup {
bool ValidStoragePath(std::string_view path, bool prefix);
bool ValidGameFileName(std::string_view name);
std::string ExecuteStorage(Storage& storage, const Request& request);
std::string ExecuteFile(Storage& storage, const Request& request);
}
