#pragma once

#include "phonedrive/CommandPhoneController.hpp"
#include "wpi/drive/DifferentialDrive.hpp"
#include "wpi/framework/TimedRobot.hpp"
#include "wpi/nt/BooleanTopic.hpp"
#include "wpi/nt/DoubleArrayTopic.hpp"
#include "wpi/nt/DoubleTopic.hpp"
#include "wpi/nt/StringTopic.hpp"

/**
 * PhoneDrive example: arcade drive from the phone's left stick (forward) and
 * right stick (turn). Hold button 1 for half speed. Connection state, motor
 * outputs and a simulated pose are published under /PhoneDriveDemo for Elastic
 * or AdvantageScope.
 */
class Robot : public wpi::TimedRobot {
 public:
  Robot();
  void RobotPeriodic() override;
  void TeleopPeriodic() override;
  void DisabledInit() override;
  void SimulationPeriodic() override;

 private:
  phonedrive::CommandPhoneController m_phone;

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
};
