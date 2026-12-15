#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <filesystem>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {
void MigrateStartupEntry() {
  const wchar_t* run_key = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
  std::wstring executable(32768, L'\0');
  const DWORD length = GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length == 0 || length >= executable.size()) return;
  executable.resize(length);

  const auto previous = L"\"" + executable + L"\"";
  std::wstring command(previous.size() + 1, L'\0');
  DWORD size = static_cast<DWORD>(command.size() * sizeof(wchar_t));
  if (RegGetValueW(HKEY_CURRENT_USER, run_key, L"Gullix", RRF_RT_REG_SZ,
                   nullptr, command.data(), &size) != ERROR_SUCCESS ||
      CompareStringOrdinal(previous.c_str(), -1, command.c_str(), -1, TRUE) !=
          CSTR_EQUAL) {
    return;
  }

  // Keep the user's existing StartupApproved setting when changing the target.
  const auto launcher = std::filesystem::path(executable).parent_path() /
                        L"gullix_startup.exe";
  const auto updated = L"\"" + launcher.wstring() + L"\"";
  RegSetKeyValueW(HKEY_CURRENT_USER, run_key, L"Gullix", REG_SZ,
                  updated.c_str(),
                  static_cast<DWORD>((updated.size() + 1) * sizeof(wchar_t)));
}

class InstanceLock {
 public:
  InstanceLock() {
    handle_ = CreateMutexW(nullptr, FALSE, L"Global\\Gullix.Desktop.53E4B65F");
    first_ = handle_ && GetLastError() != ERROR_ALREADY_EXISTS;
  }
  ~InstanceLock() { if (handle_) CloseHandle(handle_); }
  bool first() const { return first_; }

 private:
  HANDLE handle_ = nullptr;
  bool first_ = false;
};
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const InstanceLock instance_lock;
  if (!instance_lock.first()) {
    HWND existing = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Gullix");
    if (existing) {
      ShowWindowAsync(existing, IsIconic(existing) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  MigrateStartupEntry();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 860);
  if (!window.Create(L"Gullix", origin, size)) {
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
