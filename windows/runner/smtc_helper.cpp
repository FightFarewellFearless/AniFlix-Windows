#include "smtc_helper.h"

#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.foundation.h>
#include <windows.media.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>

#include <string>

namespace {

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

using ABI::Windows::Foundation::ITypedEventHandler;
using ABI::Windows::Media::ISystemMediaTransportControls;
using ABI::Windows::Media::ISystemMediaTransportControlsButtonPressedEventArgs;
using ABI::Windows::Media::ISystemMediaTransportControlsDisplayUpdater;
using ABI::Windows::Media::IMusicDisplayProperties;
using ABI::Windows::Media::MediaPlaybackStatus;
using ABI::Windows::Media::MediaPlaybackStatus_Closed;
using ABI::Windows::Media::MediaPlaybackStatus_Paused;
using ABI::Windows::Media::MediaPlaybackStatus_Playing;
using ABI::Windows::Media::MediaPlaybackType_Music;
using ABI::Windows::Media::SystemMediaTransportControls;
using ABI::Windows::Media::SystemMediaTransportControlsButton;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Next;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Pause;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Play;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Previous;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Stop;
using ABI::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return {};
  }
  int size_needed = MultiByteToWideChar(
      CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), nullptr, 0);
  if (size_needed <= 0) {
    return {};
  }
  std::wstring result(static_cast<size_t>(size_needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      result.data(), size_needed);
  return result;
}

}  // namespace

struct SmtcHelper::Impl {
  HWND hwnd = nullptr;
  bool init_attempted = false;
  bool initialized = false;
  EventRegistrationToken button_token{};
  bool has_button_token = false;
  ComPtr<ISystemMediaTransportControls> smtc;
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> updater;
};

SmtcHelper::SmtcHelper() : impl_(new Impl()) {}

SmtcHelper::~SmtcHelper() {
  Dispose();
  delete impl_;
  impl_ = nullptr;
}

bool SmtcHelper::EnsureInitialized(HWND hwnd) {
  if (!impl_) return false;
  if (impl_->initialized) return true;
  if (impl_->init_attempted) return false;
  impl_->init_attempted = true;
  impl_->hwnd = hwnd;

  if (hwnd == nullptr) {
    return false;
  }

  // Ensure WinRT is initialized on this thread (safe if already initialized).
  RoInitialize(RO_INIT_SINGLETHREADED);

  ComPtr<ISystemMediaTransportControlsInterop> interop;
  HRESULT hr = RoGetActivationFactory(
      HStringReference(
          RuntimeClass_Windows_Media_SystemMediaTransportControls)
          .Get(),
      IID_PPV_ARGS(&interop));
  if (FAILED(hr) || !interop) {
    return false;
  }

  hr = interop->GetForWindow(hwnd, IID_PPV_ARGS(&impl_->smtc));
  if (FAILED(hr) || !impl_->smtc) {
    return false;
  }

  impl_->smtc->get_DisplayUpdater(&impl_->updater);

  auto handler = Callback<
      ITypedEventHandler<SystemMediaTransportControls*,
                         SystemMediaTransportControlsButtonPressedEventArgs*>>(
      [hwnd](ISystemMediaTransportControls*,
             ISystemMediaTransportControlsButtonPressedEventArgs* args)
          -> HRESULT {
        if (!args || !hwnd || !::IsWindow(hwnd)) {
          return S_OK;
        }
        SystemMediaTransportControlsButton button;
        if (SUCCEEDED(args->get_Button(&button))) {
          ::PostMessageW(hwnd, kSmtcButtonMessage,
                         static_cast<WPARAM>(button), 0);
        }
        return S_OK;
      });

  if (SUCCEEDED(impl_->smtc->add_ButtonPressed(handler.Get(),
                                               &impl_->button_token))) {
    impl_->has_button_token = true;
  }

  impl_->initialized = true;
  return true;
}

void SmtcHelper::UpdateMetadata(HWND hwnd,
                                bool enabled,
                                const std::string& title,
                                const std::string& subtitle,
                                bool playing,
                                bool can_next,
                                bool can_prev) {
  if (!enabled) {
    Clear();
    return;
  }

  if (!EnsureInitialized(hwnd) || !impl_->smtc) {
    return;
  }

  impl_->smtc->put_IsEnabled(TRUE);
  impl_->smtc->put_IsPlayEnabled(TRUE);
  impl_->smtc->put_IsPauseEnabled(TRUE);
  impl_->smtc->put_IsStopEnabled(TRUE);
  impl_->smtc->put_IsNextEnabled(can_next ? TRUE : FALSE);
  impl_->smtc->put_IsPreviousEnabled(can_prev ? TRUE : FALSE);

  MediaPlaybackStatus status =
      playing ? MediaPlaybackStatus_Playing : MediaPlaybackStatus_Paused;
  impl_->smtc->put_PlaybackStatus(status);

  if (impl_->updater) {
    impl_->updater->put_Type(MediaPlaybackType_Music);
    ComPtr<IMusicDisplayProperties> music_props;
    if (SUCCEEDED(impl_->updater->get_MusicProperties(&music_props)) &&
        music_props) {
      std::wstring wtitle = Utf8ToWide(title);
      std::wstring wsub = Utf8ToWide(subtitle.empty() ? "AniFlix" : subtitle);
      music_props->put_Title(HStringReference(wtitle.c_str()).Get());
      music_props->put_Artist(HStringReference(wsub.c_str()).Get());
    }
    impl_->updater->Update();
  }
}

void SmtcHelper::Clear() {
  if (!impl_ || !impl_->initialized || !impl_->smtc) {
    return;
  }
  impl_->smtc->put_PlaybackStatus(MediaPlaybackStatus_Closed);
  impl_->smtc->put_IsEnabled(FALSE);
  if (impl_->updater) {
    impl_->updater->ClearAll();
    impl_->updater->Update();
  }
}

void SmtcHelper::Dispose() {
  if (!impl_) return;
  if (impl_->initialized && impl_->smtc) {
    if (impl_->has_button_token) {
      impl_->smtc->remove_ButtonPressed(impl_->button_token);
      impl_->has_button_token = false;
    }
    impl_->smtc->put_PlaybackStatus(MediaPlaybackStatus_Closed);
    impl_->smtc->put_IsEnabled(FALSE);
  }
  impl_->updater.Reset();
  impl_->smtc.Reset();
  impl_->initialized = false;
  impl_->hwnd = nullptr;
}

const char* SmtcHelper::ButtonIdFromWParam(WPARAM wparam) {
  auto btn = static_cast<SystemMediaTransportControlsButton>(wparam);
  switch (btn) {
    case SystemMediaTransportControlsButton_Play:
      return "play";
    case SystemMediaTransportControlsButton_Pause:
      return "pause";
    case SystemMediaTransportControlsButton_Stop:
      return "stop";
    case SystemMediaTransportControlsButton_Next:
      return "next";
    case SystemMediaTransportControlsButton_Previous:
      return "previous";
    default:
      return nullptr;
  }
}
