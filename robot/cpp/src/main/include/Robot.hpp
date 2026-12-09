#pragma once

#include "fether/CommandFetherController.hpp"
#include "wpi/drive/DifferentialDrive.hpp"
#include "wpi/framework/TimedRobot.hpp"
#include "wpi/nt/BooleanTopic.hpp"
#include "wpi/nt/DoubleArrayTopic.hpp"
#include "wpi/nt/DoubleTopic.hpp"
#include "wpi/nt/StringTopic.hpp"

/**
 * Fether example: arcade drive from the phone's left stick (forward) and
 * right stick (turn). Hold button 1 for half speed.
 *
 * The target Systemcore setup has no public DS protocol, so WPILib's own
 * enable/teleop/autonomous never engage from a real Driver Station: the
 * robot is enabled only while the phone is connected, fresh, and its enabled
 * topic is true. The phone's own enabled/mode topics drive everything
 * instead, and RobotPeriodic (not TeleopPeriodic) does the driving. A demo
 * autonomous mode, bound to m_phone.Autonomous(), drives forward briefly then stops.
 *
 * Connection state, motor outputs and a simulated pose are published under
 * /FetherDemo for Elastic or AdvantageScope.
 */
class Robot : public wpi::TimedRobot {
 public:
  Robot();
  void RobotPeriodic() override;
  void DisabledInit() override;
  void SimulationPeriodic() override;

 private:
  fether::CommandFetherController m_phone;

  double m_leftOutput = 0;
  double m_rightOutput = 0;
  wpi::DifferentialDrive m_drive{[this](double v) { m_leftOutput = v; },
                                 [this](double v) { m_rightOutput = v; }};

  // Simulated pose: x, y (m), heading (deg).
  double m_x = 0, m_y = 0, m_headingDeg = 0;

  wpi::nt::BooleanPublisher m_connectedPub;
  wpi::nt::StringPublisher m_sourcePub;
  wpi::nt::DoublePublisher m_heartbeatAgePub;
  wpi::nt::DoubleArrayPublisher m_outputsPub;
  wpi::nt::DoubleArrayPublisher m_posePub;
  wpi::nt::BooleanPublisher m_phoneEnabledPub;
  wpi::nt::StringPublisher m_phoneModePub;
};
