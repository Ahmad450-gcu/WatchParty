#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <app_links/app_links_plugin_c_api.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Makes watchparty:// invitations open this app, for this Windows user only.
void RegisterInviteLinks() {
  wchar_t exe[MAX_PATH] = {};
  const DWORD length = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (length == 0 || length == MAX_PATH) return;
  const std::wstring root = L"Software\\Classes\\watchparty";
  const auto set = [](const std::wstring& key, const wchar_t* name,
                      const std::wstring& value) {
    ::RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ,
                      value.c_str(),
                      static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
  };
  set(root, nullptr, L"URL:WatchParty invitation");
  set(root, L"URL Protocol", L"");
  set(root + L"\\shell\\open\\command", nullptr,
      L"\"" + std::wstring(exe) + L"\" \"%1\"");
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Only one copy runs. A second start hands its invitation to the first.
  // Debug builds may run several copies, to test a room on one computer.
#ifdef NDEBUG
  if (SendAppLinkToInstance()) return EXIT_SUCCESS;
  RegisterInviteLinks();
#else
  if (__argc > 1 && SendAppLinkToInstance()) return EXIT_SUCCESS;
  (void)&RegisterInviteLinks;
#endif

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
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"WatchParty", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // The window, Flutter and its plugins have all shut down by now. Leaving the
  // usual way also runs the embedded browser plugin's leftover static cleanup,
  // which hangs for eight seconds and then crashes inside Windows.
  ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  return EXIT_SUCCESS;
}
