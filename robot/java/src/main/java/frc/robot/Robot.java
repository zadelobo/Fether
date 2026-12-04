package frc.robot;

import frc.robot.phonedrive.CommandPhoneController;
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
 * PhoneDrive example: arcade drive from the phone's left stick (forward) and right stick (turn).
 * Hold button 1 for half speed. Connection state, motor outputs and a simulated pose are published
 * under /PhoneDriveDemo for Elastic or AdvantageScope.
 */
public class Robot extends TimedRobot {
  private final CommandPhoneController phone = new CommandPhoneController();

  private double leftOutput;
  private double rightOutput;
  private final DifferentialDrive drive =
      new DifferentialDrive(v -> leftOutput = v, v -> rightOutput = v);

  // Simulated pose: x, y (m), heading (deg).
  private double x;
  private double y;
  private double headingDeg;

  private final BooleanPublisher connectedPub;
  private final StringPublisher sourcePub;
  private final DoublePublisher heartbeatAgePub;
  private final DoubleArrayPublisher outputsPub;
  private final DoubleArrayPublisher posePub;

  public Robot() {
    var nt = NetworkTableInstance.getDefault();
    connectedPub = nt.getBooleanTopic("/PhoneDriveDemo/PhoneConnected").publish();
    sourcePub = nt.getStringTopic("/PhoneDriveDemo/InputSource").publish();
    heartbeatAgePub = nt.getDoubleTopic("/PhoneDriveDemo/HeartbeatAgeMs").publish();
    outputsPub = nt.getDoubleArrayTopic("/PhoneDriveDemo/MotorOutputs").publish();
    posePub = nt.getDoubleArrayTopic("/PhoneDriveDemo/RobotPose").publish();

    phone.button(2).onTrue(Commands.print("Phone button 2 pressed"));
    phone.connected().onFalse(Commands.print("Phone input lost: outputs zeroed"));
  }

  @Override
  public void robotPeriodic() {
    CommandScheduler.getInstance().run();

    connectedPub.set(phone.isConnected());
    sourcePub.set(phone.getSource());
    long age = phone.getMicrosSinceHeartbeat();
    heartbeatAgePub.set(age < 0 ? -1.0 : age / 1000.0);
    outputsPub.set(new double[] {leftOutput, rightOutput});
    posePub.set(new double[] {x, y, headingDeg});
  }

  @Override
  public void teleopPeriodic() {
    // A stale or missing phone reads all zeros, so this stops the robot by itself.
    double scale = phone.getRawButton(1) ? 0.5 : 1.0;
    drive.arcadeDrive(-phone.getLeftY() * scale, -phone.getRightX() * scale);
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
