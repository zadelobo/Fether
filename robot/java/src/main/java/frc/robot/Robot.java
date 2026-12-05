package frc.robot;

import frc.robot.fether.CommandFetherController;
import org.wpilib.command2.Command;
import org.wpilib.command2.CommandScheduler;
import org.wpilib.command2.Commands;
import org.wpilib.drive.DifferentialDrive;
import org.wpilib.framework.TimedRobot;
import org.wpilib.networktables.BooleanPublisher;
import org.wpilib.networktables.DoubleArrayPublisher;
import org.wpilib.networktables.DoublePublisher;
import org.wpilib.networktables.NetworkTableInstance;
import org.wpilib.networktables.StringPublisher;

/**
 * Fether example: arcade drive from the phone's left stick (forward) and right stick (turn).
 * Hold button 1 for half speed. Connection state, motor outputs and a simulated pose are published
 * under /FetherDemo for Elastic or AdvantageScope.
 *
 * <p>The target Systemcore setup cannot be enabled by a real Driver Station, so WPILib's own
 * enabled state and {@code teleopPeriodic}/{@code autonomousPeriodic} never run here. Instead the
 * phone's own enable/mode/e-stop drive everything from {@link #robotPeriodic()}.
 */
public class Robot extends TimedRobot {
  private final CommandFetherController phone = new CommandFetherController();

  private double leftOutput;
  private double rightOutput;
  private final DifferentialDrive drive =
      new DifferentialDrive(v -> leftOutput = v, v -> rightOutput = v);

  // Demo autonomous: drive forward at 0.3 for 2 s, then stop.
  // ignoringDisable(true): WPILib itself is never enabled by a real DS here (the phone enables
  // the robot instead), so CommandScheduler would otherwise cancel this the instant it starts.
  private final Command autoDriveForward =
      Commands.sequence(
              Commands.run(() -> drive.arcadeDrive(0.3, 0.0)).withTimeout(2.0),
              Commands.runOnce(drive::stopMotor))
          .ignoringDisable(true);

  // Simulated pose: x, y (m), heading (deg).
  private double x;
  private double y;
  private double headingDeg;

  private final BooleanPublisher connectedPub;
  private final BooleanPublisher enabledPub;
  private final StringPublisher modePub;
  private final StringPublisher sourcePub;
  private final DoublePublisher heartbeatAgePub;
  private final DoubleArrayPublisher outputsPub;
  private final DoubleArrayPublisher posePub;

  public Robot() {
    var nt = NetworkTableInstance.getDefault();
    connectedPub = nt.getBooleanTopic("/FetherDemo/PhoneConnected").publish();
    enabledPub = nt.getBooleanTopic("/FetherDemo/PhoneEnabled").publish();
    modePub = nt.getStringTopic("/FetherDemo/PhoneMode").publish();
    sourcePub = nt.getStringTopic("/FetherDemo/InputSource").publish();
    heartbeatAgePub = nt.getDoubleTopic("/FetherDemo/HeartbeatAgeMs").publish();
    outputsPub = nt.getDoubleArrayTopic("/FetherDemo/MotorOutputs").publish();
    posePub = nt.getDoubleArrayTopic("/FetherDemo/RobotPose").publish();

    // Every bound command needs ignoringDisable(true): WPILib is never enabled by a real DS in
    // this setup, so CommandScheduler would otherwise cancel these the instant they start.
    phone
        .button(2)
        .onTrue(
            Commands.runOnce(() -> phone.logInfo("Phone button 2 pressed")).ignoringDisable(true));
    phone
        .connected()
        .onFalse(Commands.print("Phone input lost: outputs zeroed").ignoringDisable(true));
    phone
        .autonomous()
        .onTrue(
            Commands.runOnce(() -> phone.logInfo("autonomous demo: drive forward 2 s"))
                .ignoringDisable(true));
    phone.autonomous().whileTrue(autoDriveForward);
  }

  @Override
  public void robotPeriodic() {
    CommandScheduler.getInstance().run();

    if (phone.isTeleop()) {
      // A stale or missing phone reads all zeros, so this stops the robot by itself.
      double scale = phone.getRawButton(1) ? 0.5 : 1.0;
      drive.arcadeDrive(-phone.getLeftY() * scale, -phone.getRightX() * scale);
    } else if (!phone.isEnabled()) {
      // Disabled or e-stopped: stop immediately, same as disabledInit used to.
      drive.stopMotor();
    }
    // Autonomous mode drives (and stops) itself via autoDriveForward, scheduled above.

    connectedPub.set(phone.isConnected());
    enabledPub.set(phone.isEnabled());
    modePub.set(phone.getMode());
    sourcePub.set(phone.getSource());
    long age = phone.getMicrosSinceHeartbeat();
    heartbeatAgePub.set(age < 0 ? -1.0 : age / 1000.0);
    outputsPub.set(new double[] {leftOutput, rightOutput});
    posePub.set(new double[] {x, y, headingDeg});
  }

  @Override
  public void disabledInit() {
    drive.stopMotor();
  }

  @Override
  public void simulationPeriodic() {
    // Crude kinematics so the pose moves in sim: 3 m/s top speed, 0.6 m track.
    final double maxSpeed = 3.0;
    final double trackWidth = 0.6;
    final double dt = 0.02; // default TimedRobot period
    double vl = leftOutput * maxSpeed;
    double vr = rightOutput * maxSpeed;
    double v = (vl + vr) / 2;
    double omega = (vr - vl) / trackWidth;
    double heading = Math.toRadians(headingDeg);
    x += v * Math.cos(heading) * dt;
    y += v * Math.sin(heading) * dt;
    headingDeg = Math.IEEEremainder(headingDeg + Math.toDegrees(omega * dt), 360.0);
  }
}
