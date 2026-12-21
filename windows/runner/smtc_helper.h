#ifndef RUNNER_SMTC_HELPER_H_
#define RUNNER_SMTC_HELPER_H_

#include <windows.h>

#include <string>

constexpr UINT kSmtcButtonMessage = WM_APP + 101;

class SmtcHelper {
 public:
  SmtcHelper();
  ~SmtcHelper();

  void UpdateMetadata(HWND hwnd,
                      bool enabled,
                      const std::string& title,
                      const std::string& subtitle,
                      bool playing,
                      bool can_next,
                      bool can_prev);

  void Clear();
  void Dispose();

  static const char* ButtonIdFromWParam(WPARAM wparam);

 private:
  bool EnsureInitialized(HWND hwnd);

  struct Impl;
  Impl* impl_ = nullptr;
};

#endif  // RUNNER_SMTC_HELPER_H_
