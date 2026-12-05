// Command-based wrapper. Needs the Commands V2 vendordep.
#pragma once

#include "fether/FetherController.hpp"
#include "wpi/commands2/button/Trigger.hpp"

namespace fether {

/**
 * FetherController plus command-based Triggers, like CommandXboxController.
 * A stale phone reads every button false, so bound commands end cleanly.
 */
class CommandFetherController : public FetherController {
 public:
  using FetherController::FetherController;

  /** Trigger for a 1-based button, polled on the scheduler's default loop. */
  wpi::cmd::Trigger Button(int button) const {
    return wpi::cmd::Trigger([this, button] { return GetRawButton(button); });
  }

  /** True while the phone is connected and fresh. */
  wpi::cmd::Trigger Connected() const {
    return wpi::cmd::Trigger([this] { return IsConnected(); });
  }

  /** True while connected, the phone's enabled topic is true, and not estopped. */
  wpi::cmd::Trigger Enabled() const {
    return wpi::cmd::Trigger([this] { return IsEnabled(); });
  }

  /** True while IsEnabled() and the phone is requesting teleop mode. */
  wpi::cmd::Trigger Teleop() const {
    return wpi::cmd::Trigger([this] { return IsTeleop(); });
  }

  /** True while IsEnabled() and the phone is requesting auto mode. */
  wpi::cmd::Trigger Autonomous() const {
    return wpi::cmd::Trigger([this] { return IsAutonomous(); });
  }

  /** True while latched by a fresh estop report. */
  wpi::cmd::Trigger Estopped() const {
    return wpi::cmd::Trigger([this] { return IsEstopped(); });
  }
};

}  // namespace fether
