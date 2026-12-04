#include "Robot.hpp"

#include <cmath>
#include <numbers>

#include "wpi/commands2/CommandScheduler.hpp"
#include "wpi/commands2/Commands.hpp"
#include "wpi/nt/NetworkTableInstance.hpp"

Robot::Robot() {
  auto nt = wpi::nt::NetworkTableInstance::GetDefault();
  m_connectedPub = nt.GetBooleanTopic("/PhoneDriveDemo/PhoneConnected").Publish();
  m_sourcePub = nt.GetStringTopic("/PhoneDriveDemo/InputSource").Publish();
  m_heartbeatAgePub = nt.GetDoubleTopic("/PhoneDriveDemo/HeartbeatAgeMs").Publish();
  m_outputsPub = nt.GetDoubleArrayTopic("/PhoneDriveDemo/MotorOutputs").Publish();
  m_posePub = nt.GetDoubleArrayTopic("/PhoneDriveDemo/RobotPose").Publish();

  m_phone.Button(2).OnTrue(wpi::cmd::Print("Phone button 2 pressed"));
  m_phone.Connected().OnFalse(wpi::cmd::Print("Phone input lost: outputs zeroed"));
}

void Robot::RobotPeriodic() {
  wpi::cmd::CommandScheduler::GetInstance().Run();

  m_connectedPub.Set(m_phone.IsConnected());
  m_sourcePub.Set(m_phone.GetSource());
  int64_t age = m_phone.GetMicrosSinceHeartbeat();
  m_heartbeatAgePub.Set(age < 0 ? -1.0 : age / 1000.0);
  m_outputsPub.Set(std::vector<double>{m_leftOutput, m_rightOutput});
  m_posePub.Set(std::vector<double>{m_x, m_y, m_headingDeg});
}

void Robot::TeleopPeriodic() {
  // A stale or missing phone reads all zeros, so this stops the robot by itself.
  double scale = m_phone.GetRawButton(1) ? 0.5 : 1.0;
  m_drive.ArcadeDrive(-m_phone.GetLeftY() * scale, -m_phone.GetRightX() * scale);
}

void Robot::DisabledInit() {
  m_drive.StopMotor();
}

void Robot::SimulationPeriodic() {
  // Crude kinematics so the pose moves in sim: 3 m/s top speed, 0.6 m track.
  constexpr double kMaxSpeed = 3.0;
  constexpr double kTrackWidth = 0.6;
  constexpr double dt = 0.02;  // default TimedRobot period
  double vl = m_leftOutput * kMaxSpeed;
  double vr = m_rightOutput * kMaxSpeed;
  double v = (vl + vr) / 2;
  double omega = (vr - vl) / kTrackWidth;
  double heading = m_headingDeg * std::numbers::pi / 180;
  m_x += v * std::cos(heading) * dt;
  m_y += v * std::sin(heading) * dt;
  m_headingDeg = std::remainder(m_headingDeg + omega * dt * 180 / std::numbers::pi, 360.0);
}

#ifndef RUNNING_WPILIB_TESTS
int main() {
  return wpi::StartRobot<Robot>();
}
#endif
