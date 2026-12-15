#include <windows.h>
#include <shellapi.h>

#include <filesystem>
#include <string>

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  std::wstring executable(32768, L'\0');
  const DWORD length = GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length == 0 || length >= executable.size()) return 1;
  executable.resize(length);

  const auto directory = std::filesystem::path(executable).parent_path();
  const auto gui = directory / L"gullix_desktop.exe";
  const auto result = ShellExecuteW(nullptr, L"runas", gui.c_str(), nullptr,
                                    directory.c_str(), SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(result) > 32 ? 0 : 1;
}
