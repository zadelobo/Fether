#include "Robot.hpp"

#include <cmath>
#include <numbers>

#include "wpi/units/time.hpp"

#include "wpi/commands2/CommandScheduler.hpp"
#include "wpi/commands2/Commands.hpp"
#include "wpi/nt/NetworkTableInstance.hpp"

using namespace wpi::units::literals;

Robot::Robot() {
  auto nt = wpi::nt::NetworkTableInstance::GetDefault();
  m_connectedPub = nt.GetBooleanTopic("/FetherDemo/PhoneConnected").Publish();
  m_sourcePub = nt.GetStringTopic("/FetherDemo/InputSource").Publish();
  m_heartbeatAgePub = nt.GetDoubleTopic("/FetherDemo/HeartbeatAgeMs").Publish();
  m_outputsPub = nt.GetDoubleArrayTopic("/FetherDemo/MotorOutputs").Publish();
  m_posePub = nt.GetDoubleArrayTopic("/FetherDemo/RobotPose").Publish();
  m_phoneEnabledPub = nt.GetBooleanTopic("/FetherDemo/PhoneEnabled").Publish();
  m_phoneModePub = nt.GetStringTopic("/FetherDemo/PhoneMode").Publish();

  m_phone.Button(2).OnTrue(wpi::cmd::RunOnce(
      [this] { m_phone.LogInfo("Phone button 2 pressed"); })
                                .IgnoringDisable(true));
  m_phone.Connected().OnFalse(wpi::cmd::RunOnce([this] {
    m_phone.LogWarn("Phone input lost: outputs zeroed");
  }).IgnoringDisable(true));

  // Demo autonomous: drive forward at 0.3 for 2 s, then stop. WPILib's own
  // AutonomousPeriodic never runs here (see Robot.hpp), so this is bound to
  // the phone's own mode topic instead of the scheduler's normal mode hooks.
  // WPILib itself stays disabled (the phone enables), and the scheduler cancels
  // commands that do not run when disabled, so this needs IgnoringDisable(true).
  m_phone.Autonomous().WhileTrue(
      wpi::cmd::Sequence(
          wpi::cmd::Run([this] { m_drive.ArcadeDrive(0.3, 0.0); }).WithTimeout(2_s),
          wpi::cmd::RunOnce([this] { m_drive.StopMotor(); }))
          .IgnoringDisable(true));
}

void Robot::RobotPeriodic() {
  wpi::cmd::CommandScheduler::GetInstance().Run();

  // Real DS enable can't reach this robot (see Robot.hpp), so drive here
  // instead of TeleopPeriodic: arcade drive while the phone requests teleop
  // and is enabled, otherwise stop. The demo autonomous command above drives
  // on its own while the phone requests auto.
  if (m_phone.IsTeleop()) {
    double scale = m_phone.GetRawButton(1) ? 0.5 : 1.0;
    m_drive.ArcadeDrive(-m_phone.GetLeftY() * scale, -m_phone.GetRightX() * scale);
  } else if (!m_phone.IsAutonomous()) {
    m_drive.StopMotor();
  }

  m_connectedPub.Set(m_phone.IsConnected());
  m_sourcePub.Set(m_phone.GetSource());
  int64_t age = m_phone.GetMicrosSinceHeartbeat();
  m_heartbeatAgePub.Set(age < 0 ? -1.0 : age / 1000.0);
  m_outputsPub.Set(std::vector<double>{m_leftOutput, m_rightOutput});
  m_posePub.Set(std::vector<double>{m_x, m_y, m_headingDeg});
  m_phoneEnabledPub.Set(m_phone.IsEnabled());
  m_phoneModePub.Set(m_phone.GetMode());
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
