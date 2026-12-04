// Command-based wrapper. Needs the Commands V2 vendordep.
#pragma once

#include "phonedrive/PhoneController.hpp"
#include "wpi/commands2/button/Trigger.hpp"

namespace phonedrive {

/**
 * PhoneController plus command-based Triggers, like CommandXboxController.
 * A stale phone reads every button false, so bound commands end cleanly.
 */
class CommandPhoneController : public PhoneController {
 public:
  using PhoneController::PhoneController;

  /** Trigger for a 1-based button, polled on the scheduler's default loop. */
  wpi::cmd::Trigger Button(int button) const {
    return wpi::cmd::Trigger([this, button] { return GetRawButton(button); });
  }

  /** True while the phone is connected and fresh. */
  wpi::cmd::Trigger Connected() const {
    return wpi::cmd::Trigger([this] { return IsConnected(); });
  }
};

}  // namespace phonedrive
