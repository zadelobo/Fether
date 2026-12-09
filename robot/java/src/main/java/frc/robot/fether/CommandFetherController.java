package frc.robot.fether;

import java.util.function.LongSupplier;
import org.wpilib.command2.button.Trigger;
import org.wpilib.networktables.NetworkTableInstance;

/**
 * {@link FetherController} plus command-based Triggers, like {@code CommandXboxController}. Needs
 * the Commands V2 vendordep. A stale phone reads every button false, so bound commands end
 * cleanly.
 *
 * <p>On a target where the phone, not a real Driver Station, is what enables the robot (see
 * {@link FetherController}), WPILib itself stays disabled, so {@code CommandScheduler} cancels any
 * bound command that isn't marked {@code runsWhenDisabled}. Every command bound to a Trigger
 * here &mdash; including {@link #button(int)} &mdash; must end with {@code .ignoringDisable(true)}
 * or it will never run (or will be cancelled the instant it starts).
 */
public class CommandFetherController extends FetherController {
  public CommandFetherController() {
    super();
  }

  public CommandFetherController(
      NetworkTableInstance inst, String prefix, long timeoutMicros, LongSupplier clockMicros) {
    super(inst, prefix, timeoutMicros, clockMicros);
  }

  /** Trigger for a 1-based button, polled on the scheduler's default loop. */
  public Trigger button(int button) {
    return new Trigger(() -> getRawButton(button));
  }

  /** Trigger for a D-pad angle (0, 45, ... 315); diagonals do not trigger the cardinals. */
  public Trigger pov(int angle) {
    return new Trigger(() -> getPOV() == angle);
  }

  public Trigger povUp() {
    return pov(0);
  }

  public Trigger povRight() {
    return pov(90);
  }

  public Trigger povDown() {
    return pov(180);
  }

  public Trigger povLeft() {
    return pov(270);
  }

  /** True while the phone is connected and fresh. */
  public Trigger connected() {
    return new Trigger(this::isConnected);
  }

  /** True while {@link #isEnabled()}. */
  public Trigger enabled() {
    return new Trigger(this::isEnabled);
  }

  /** True while {@link #isTeleop()}. */
  public Trigger teleop() {
    return new Trigger(this::isTeleop);
  }

  /** True while {@link #isAutonomous()}. */
  public Trigger autonomous() {
    return new Trigger(this::isAutonomous);
  }
}
