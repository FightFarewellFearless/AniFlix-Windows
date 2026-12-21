#include "flutter_window.h"

#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <wrl/client.h>

#include <algorithm>
#include <cctype>
#include <optional>
#include <string>
#include <vector>

#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr ULONG_PTR kOpenCbzCopyDataId = 0x414E4946;  // 'ANIF'

constexpr wchar_t kGpuPrefsRegPath[] =
    L"Software\\Microsoft\\DirectX\\UserGpuPreferences";

std::string WideToUtf8(const std::wstring& wstr) {
  if (wstr.empty()) {
    return {};
  }
  int size_needed = WideCharToMultiByte(
      CP_UTF8, 0, wstr.c_str(), static_cast<int>(wstr.size()), nullptr, 0,
      nullptr, nullptr);
  if (size_needed <= 0) {
    return {};
  }
  std::string result(static_cast<size_t>(size_needed), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wstr.c_str(), static_cast<int>(wstr.size()),
                      result.data(), size_needed, nullptr, nullptr);
  return result;
}

std::string ToLowerAscii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return value;
}

std::wstring GetCurrentExePath() {
  std::vector<wchar_t> buffer(MAX_PATH);
  while (true) {
    DWORD len = GetModuleFileNameW(nullptr, buffer.data(),
                                   static_cast<DWORD>(buffer.size()));
    if (len == 0) {
      return {};
    }
    if (len < buffer.size()) {
      return std::wstring(buffer.data(), len);
    }
    buffer.resize(buffer.size() * 2);
  }
}

std::string ReadGpuPreference(const std::wstring& exe_path) {
  if (exe_path.empty()) {
    return "default";
  }
  wchar_t value_buf[256] = {};
  DWORD value_size = sizeof(value_buf);
  LSTATUS status = RegGetValueW(HKEY_CURRENT_USER, kGpuPrefsRegPath,
                                exe_path.c_str(), RRF_RT_REG_SZ, nullptr,
                                value_buf, &value_size);
  if (status != ERROR_SUCCESS) {
    return "default";
  }
  std::string pref = ToLowerAscii(WideToUtf8(std::wstring(value_buf)));
  if (pref.find("gpupreference=2") != std::string::npos) {
    return "high_performance";
  }
  if (pref.find("gpupreference=1") != std::string::npos) {
    return "power_saving";
  }
  return "default";
}

bool SetHighPerformanceGpuPreference(const std::wstring& exe_path,
                                     bool enable) {
  if (exe_path.empty()) {
    return false;
  }
  HKEY hkey = nullptr;
  LSTATUS create_status = RegCreateKeyExW(
      HKEY_CURRENT_USER, kGpuPrefsRegPath, 0, nullptr, REG_OPTION_NON_VOLATILE,
      KEY_SET_VALUE, nullptr, &hkey, nullptr);
  if (create_status != ERROR_SUCCESS) {
    return false;
  }

  bool ok = false;
  if (enable) {
    const wchar_t* reg_val = L"GpuPreference=2;";
    DWORD bytes = static_cast<DWORD>((wcslen(reg_val) + 1) * sizeof(wchar_t));
    LSTATUS set_status =
        RegSetValueExW(hkey, exe_path.c_str(), 0, REG_SZ,
                       reinterpret_cast<const BYTE*>(reg_val), bytes);
    ok = (set_status == ERROR_SUCCESS);
  } else {
    LSTATUS del_status = RegDeleteValueW(hkey, exe_path.c_str());
    ok = (del_status == ERROR_SUCCESS || del_status == ERROR_FILE_NOT_FOUND);
  }

  RegCloseKey(hkey);
  return ok;
}

flutter::EncodableMap QueryGpuInfoMap() {
  flutter::EncodableList adapters_list;
  bool has_nvidia_rtx = false;
  std::string rtx_adapter_name;
  std::string primary_adapter_name;
  std::string first_hw_adapter_name;
  bool first_hw_is_rtx = false;
  bool is_running_on_rtx = false;
  int non_software_count = 0;

  // Query the actual D3D11 default hardware device used by this process
  // (Flutter engine, ANGLE, and libmpv d3d11-egl) so UserGpuPreferences
  // High-Performance routing is detected reliably on hybrid laptops.
  LUID active_luid{};
  bool has_active_luid = false;
  {
    Microsoft::WRL::ComPtr<ID3D11Device> d3d_device;
    const D3D_FEATURE_LEVEL feature_levels[] = {
        D3D_FEATURE_LEVEL_11_0,
        D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0,
    };
    if (SUCCEEDED(D3D11CreateDevice(
            nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, feature_levels,
            static_cast<UINT>(std::size(feature_levels)), D3D11_SDK_VERSION,
            d3d_device.GetAddressOf(), nullptr, nullptr))) {
      Microsoft::WRL::ComPtr<IDXGIDevice> dxgi_device;
      if (SUCCEEDED(d3d_device.As(&dxgi_device))) {
        Microsoft::WRL::ComPtr<IDXGIAdapter> active_adapter;
        if (SUCCEEDED(dxgi_device->GetAdapter(active_adapter.GetAddressOf()))) {
          DXGI_ADAPTER_DESC active_desc{};
          if (SUCCEEDED(active_adapter->GetDesc(&active_desc))) {
            active_luid = active_desc.AdapterLuid;
            has_active_luid = true;
          }
        }
      }
    }
  }

  Microsoft::WRL::ComPtr<IDXGIFactory1> factory;
  if (SUCCEEDED(CreateDXGIFactory1(__uuidof(IDXGIFactory1),
                                    reinterpret_cast<void**>(
                                        factory.GetAddressOf())))) {
    UINT index = 0;
    Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
    while (factory->EnumAdapters1(index, adapter.ReleaseAndGetAddressOf()) !=
           DXGI_ERROR_NOT_FOUND) {
      DXGI_ADAPTER_DESC1 desc{};
      if (SUCCEEDED(adapter->GetDesc1(&desc))) {
        std::string name = WideToUtf8(std::wstring(desc.Description));
        bool is_software = (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) != 0;
        bool is_nvidia = (desc.VendorId == 0x10DE);
        std::string lower_name = ToLowerAscii(name);
        bool is_rtx =
            is_nvidia && !is_software && (lower_name.find("rtx") != std::string::npos);
        int64_t dedicated_mb =
            static_cast<int64_t>(desc.DedicatedVideoMemory / (1024ULL * 1024ULL));

        bool is_primary = false;
        if (!is_software) {
          if (non_software_count == 0) {
            first_hw_adapter_name = name;
            first_hw_is_rtx = is_rtx;
          }
          if (has_active_luid) {
            is_primary =
                (desc.AdapterLuid.HighPart == active_luid.HighPart &&
                 desc.AdapterLuid.LowPart == active_luid.LowPart);
          } else if (non_software_count == 0) {
            is_primary = true;
          }
          if (is_primary) {
            primary_adapter_name = name;
            is_running_on_rtx = is_rtx;
          }
          non_software_count++;
        }

        if (is_rtx && !has_nvidia_rtx) {
          has_nvidia_rtx = true;
          rtx_adapter_name = name;
        }

        flutter::EncodableMap entry;
        entry[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
        entry[flutter::EncodableValue("vendorId")] =
            flutter::EncodableValue(static_cast<int64_t>(desc.VendorId));
        entry[flutter::EncodableValue("dedicatedMemoryMb")] =
            flutter::EncodableValue(dedicated_mb);
        entry[flutter::EncodableValue("isSoftware")] =
            flutter::EncodableValue(is_software);
        entry[flutter::EncodableValue("isNvidia")] =
            flutter::EncodableValue(is_nvidia);
        entry[flutter::EncodableValue("isRtx")] = flutter::EncodableValue(is_rtx);
        entry[flutter::EncodableValue("isPrimary")] =
            flutter::EncodableValue(is_primary);
        adapters_list.push_back(flutter::EncodableValue(entry));
      }
      index++;
    }
  }

  if (primary_adapter_name.empty() && !first_hw_adapter_name.empty()) {
    primary_adapter_name = first_hw_adapter_name;
    is_running_on_rtx = first_hw_is_rtx;
  }

  std::wstring exe_path_w = GetCurrentExePath();
  std::string exe_path_utf8 = WideToUtf8(exe_path_w);
  std::string gpu_preference = ReadGpuPreference(exe_path_w);
  bool is_hybrid_gpu = (non_software_count >= 2);

  flutter::EncodableMap result;
  result[flutter::EncodableValue("adapters")] =
      flutter::EncodableValue(adapters_list);
  result[flutter::EncodableValue("hasNvidiaRtx")] =
      flutter::EncodableValue(has_nvidia_rtx);
  result[flutter::EncodableValue("rtxAdapterName")] =
      flutter::EncodableValue(rtx_adapter_name);
  result[flutter::EncodableValue("primaryAdapterName")] =
      flutter::EncodableValue(primary_adapter_name);
  result[flutter::EncodableValue("isRunningOnRtx")] =
      flutter::EncodableValue(is_running_on_rtx);
  result[flutter::EncodableValue("isHybridGpu")] =
      flutter::EncodableValue(is_hybrid_gpu);
  result[flutter::EncodableValue("gpuPreference")] =
      flutter::EncodableValue(gpu_preference);
  result[flutter::EncodableValue("exePath")] =
      flutter::EncodableValue(exe_path_utf8);
  return result;
}

bool RestartCurrentApplication() {
  std::wstring exe_path_w = GetCurrentExePath();
  if (exe_path_w.empty()) {
    return false;
  }
  std::wstring cmd_line = L"\"" + exe_path_w + L"\" --restarting";
  std::vector<wchar_t> mutable_cmd(cmd_line.begin(), cmd_line.end());
  mutable_cmd.push_back(L'\0');

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  BOOL launched = CreateProcessW(
      exe_path_w.c_str(), mutable_cmd.data(), nullptr, nullptr, FALSE,
      DETACHED_PROCESS, nullptr, nullptr, &si, &pi);
  if (!launched) {
    return false;
  }
  CloseHandle(pi.hProcess);
  CloseHandle(pi.hThread);
  ::PostQuitMessage(0);
  return true;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  is_destroying_ = false;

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

  gpu_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "aniflix/gpu",
      &flutter::StandardMethodCodec::GetInstance());
  gpu_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "getGpuInfo") {
          result->Success(flutter::EncodableValue(QueryGpuInfoMap()));
          return;
        }
        if (call.method_name() == "setHighPerformanceGpu") {
          bool enable = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("enable"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<bool>(&it->second)) {
                enable = *val;
              }
            }
          }
          bool ok = SetHighPerformanceGpuPreference(GetCurrentExePath(), enable);
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        if (call.method_name() == "restartApp") {
          bool ok = RestartCurrentApplication();
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        result->NotImplemented();
      });

  app_instance_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "aniflix/app_instance",
          &flutter::StandardMethodCodec::GetInstance());

  smtc_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "aniflix/smtc",
          &flutter::StandardMethodCodec::GetInstance());
  smtc_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "updateMetadata") {
          bool enabled = false;
          std::string title;
          std::string subtitle;
          bool playing = false;
          bool can_next = false;
          bool can_prev = false;

          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto get_bool = [&](const char* key) -> bool {
              auto it = args->find(flutter::EncodableValue(key));
              if (it != args->end()) {
                if (const auto* v = std::get_if<bool>(&it->second)) {
                  return *v;
                }
              }
              return false;
            };
            auto get_str = [&](const char* key) -> std::string {
              auto it = args->find(flutter::EncodableValue(key));
              if (it != args->end()) {
                if (const auto* v = std::get_if<std::string>(&it->second)) {
                  return *v;
                }
              }
              return {};
            };
            enabled = get_bool("enabled");
            title = get_str("title");
            subtitle = get_str("subtitle");
            playing = get_bool("playing");
            can_next = get_bool("canNext");
            can_prev = get_bool("canPrev");
          }

          smtc_helper_.UpdateMetadata(GetHandle(), enabled, title, subtitle,
                                      playing, can_next, can_prev);
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (call.method_name() == "clear") {
          smtc_helper_.Clear();
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  is_destroying_ = true;
  smtc_helper_.Dispose();
  smtc_channel_.reset();
  app_instance_channel_.reset();
  gpu_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_ && !is_destroying_) {
    if (message == WM_DESTROY) {
      is_destroying_ = true;
    }
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_COPYDATA: {
      const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (cds != nullptr && cds->dwData == kOpenCbzCopyDataId &&
          cds->cbData > 0 && cds->lpData != nullptr) {
        std::string path(static_cast<const char*>(cds->lpData), cds->cbData);
        if (::IsIconic(hwnd)) {
          ::ShowWindow(hwnd, SW_RESTORE);
        }
        ::SetForegroundWindow(hwnd);
        if (app_instance_channel_ && !is_destroying_) {
          app_instance_channel_->InvokeMethod(
              "openCbz", std::make_unique<flutter::EncodableValue>(path));
        }
        return TRUE;
      }
      break;
    }
    case kSmtcButtonMessage: {
      if (smtc_channel_ && !is_destroying_) {
        const char* btn = SmtcHelper::ButtonIdFromWParam(wparam);
        if (btn != nullptr) {
          smtc_channel_->InvokeMethod(
              "onButtonPressed",
              std::make_unique<flutter::EncodableValue>(std::string(btn)));
        }
      }
      return 0;
    }
    case WM_FONTCHANGE:
      if (flutter_controller_ && !is_destroying_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
