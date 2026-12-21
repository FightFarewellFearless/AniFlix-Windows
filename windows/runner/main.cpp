#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kSingleInstanceMutexName[] =
    L"Local\\AniFlix_Windows_SingleInstance_Mutex";
constexpr ULONG_PTR kOpenCbzCopyDataId = 0x414E4946;  // 'ANIF'

bool HasArg(const std::vector<std::string>& args, const std::string& target) {
  for (const auto& a : args) {
    if (a == target) return true;
  }
  return false;
}

std::string FindCbzArg(const std::vector<std::string>& args) {
  for (const auto& a : args) {
    if (a.size() >= 4) {
      std::string tail = a.substr(a.size() - 4);
      std::transform(tail.begin(), tail.end(), tail.begin(),
                     [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
      if (tail == ".cbz") {
        return a;
      }
    }
  }
  return {};
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  const bool is_restarting = HasArg(command_line_arguments, "--restarting");
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutexName);
  bool owns_mutex =
      (single_instance_mutex != nullptr && ::GetLastError() != ERROR_ALREADY_EXISTS);

  if (single_instance_mutex != nullptr && !owns_mutex) {
    if (is_restarting) {
      for (int i = 0; i < 50; ++i) {
        DWORD wait = ::WaitForSingleObject(single_instance_mutex, 100);
        if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) {
          owns_mutex = true;
          break;
        }
      }
    } else {
      HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"AniFlix");
      if (existing != nullptr) {
        if (::IsIconic(existing)) {
          ::ShowWindow(existing, SW_RESTORE);
        }
        ::SetForegroundWindow(existing);

        std::string cbz_path = FindCbzArg(command_line_arguments);
        if (!cbz_path.empty()) {
          COPYDATASTRUCT cds{};
          cds.dwData = kOpenCbzCopyDataId;
          cds.cbData = static_cast<DWORD>(cbz_path.size());
          cds.lpData = cbz_path.data();
          ::SendMessageW(existing, WM_COPYDATA, 0,
                         reinterpret_cast<LPARAM>(&cds));
        }
      }
      ::CloseHandle(single_instance_mutex);
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
  }

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"AniFlix", origin, size)) {
    if (single_instance_mutex != nullptr) {
      if (owns_mutex) ::ReleaseMutex(single_instance_mutex);
      ::CloseHandle(single_instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance_mutex != nullptr) {
    if (owns_mutex) ::ReleaseMutex(single_instance_mutex);
    ::CloseHandle(single_instance_mutex);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
