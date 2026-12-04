package frc.robot.phonedrive;

import java.util.function.LongSupplier;
import org.wpilib.command2.button.Trigger;
import org.wpilib.networktables.NetworkTableInstance;

/**
 * {@link PhoneController} plus command-based Triggers, like {@code CommandXboxController}. Needs
 * the Commands V2 vendordep. A stale phone reads every button false, so bound commands end
 * cleanly.
 */
public class CommandPhoneController extends PhoneController {
  public CommandPhoneController() {
    super();
  }

  public CommandPhoneController(
      NetworkTableInstance inst, String prefix, long timeoutMicros, LongSupplier clockMicros) {
    super(inst, prefix, timeoutMicros, clockMicros);
  }

  /** Trigger for a 1-based button, polled on the scheduler's default loop. */
  public Trigger button(int button) {
    return new Trigger(() -> getRawButton(button));
  }

  /** True while the phone is connected and fresh. */
  public Trigger connected() {
    return new Trigger(this::isConnected);
  }
}
