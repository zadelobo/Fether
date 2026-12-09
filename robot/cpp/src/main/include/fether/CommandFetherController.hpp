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

  /** Trigger for a D-pad angle (0, 45, ... 315); diagonals do not trigger the cardinals. */
  wpi::cmd::Trigger POV(int angle) const {
    return wpi::cmd::Trigger([this, angle] { return GetPOV() == angle; });
  }
  wpi::cmd::Trigger POVUp() const { return POV(0); }
  wpi::cmd::Trigger POVRight() const { return POV(90); }
  wpi::cmd::Trigger POVDown() const { return POV(180); }
  wpi::cmd::Trigger POVLeft() const { return POV(270); }

  /** True while the phone is connected and fresh. */
  wpi::cmd::Trigger Connected() const {
    return wpi::cmd::Trigger([this] { return IsConnected(); });
  }

  /** True while connected and the phone's enabled topic is true. */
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
};

}  // namespace fether
