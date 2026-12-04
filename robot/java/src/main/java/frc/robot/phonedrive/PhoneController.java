package frc.robot.phonedrive;

import java.util.EnumSet;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.LongSupplier;
import org.wpilib.networktables.BooleanArraySubscriber;
import org.wpilib.networktables.DoubleArraySubscriber;
import org.wpilib.networktables.IntegerSubscriber;
import org.wpilib.networktables.NetworkTableEvent;
import org.wpilib.networktables.NetworkTableInstance;
import org.wpilib.networktables.NetworkTableListener;
import org.wpilib.networktables.NetworkTablesJNI;
import org.wpilib.networktables.PubSubOption;
import org.wpilib.networktables.StringSubscriber;

/**
 * Reads driver input that the PhoneDrive iPhone app publishes over NetworkTables, with the same
 * surface as {@code GenericHID} so it can replace a gamepad with a one-line change.
 *
 * <p>Safety: if the phone's heartbeat has not changed for the staleness timeout (250 ms by
 * default), {@link #isConnected()} returns false and every axis and button reads zero/false.
 * Staleness is measured by robot-side receive time, so it does not depend on how often robot code
 * calls this class or on the phone's clock.
 *
 * <p>Axes: 0 leftX, 1 leftY, 2 rightX, 3 rightY, each -1 to 1. Y is negative when the stick is
 * pushed forward, matching {@code XboxController.getLeftY()}. Buttons are numbered from 1 like
 * {@code GenericHID.getRawButton()}.
 */
public class PhoneController implements AutoCloseable {
  public static final int AXIS_COUNT = 4;
  public static final int MAX_BUTTONS = 12;
  public static final long DEFAULT_TIMEOUT_MICROS = 250_000;

  /** Axis indexes. */
  public enum Axis {
    LEFT_X(0),
    LEFT_Y(1),
    RIGHT_X(2),
    RIGHT_Y(3);

    public final int value;

    Axis(int value) {
      this.value = value;
    }
  }

  private final DoubleArraySubscriber axes;
  private final BooleanArraySubscriber buttons;
  private final IntegerSubscriber heartbeat;
  private final StringSubscriber source;
  private final NetworkTableListener listener;
  private final long timeoutMicros;
  private final LongSupplier clockMicros;
  private final AtomicLong lastBeatMicros = new AtomicLong(-1);
  private final AtomicLong lastSeenBeat = new AtomicLong(0);

  /** Reads /PhoneDrive/* from the default NetworkTables instance. */
  public PhoneController() {
    this(NetworkTableInstance.getDefault(), "/PhoneDrive", DEFAULT_TIMEOUT_MICROS, null);
  }

  /**
   * Full constructor.
   *
   * @param inst NetworkTables instance
   * @param prefix topic prefix, "/PhoneDrive" for the app
   * @param timeoutMicros staleness timeout
   * @param clockMicros clock in microseconds, or null for NetworkTables time (for tests)
   */
  public PhoneController(
      NetworkTableInstance inst, String prefix, long timeoutMicros, LongSupplier clockMicros) {
    this.timeoutMicros = timeoutMicros;
    // NetworkTablesJNI.now() counts nanoseconds as of WPILib 2027.
    this.clockMicros = clockMicros != null ? clockMicros : () -> NetworkTablesJNI.now() / 1000;
    axes = inst.getDoubleArrayTopic(prefix + "/axes").subscribe(new double[0]);
    buttons = inst.getBooleanArrayTopic(prefix + "/buttons").subscribe(new boolean[0]);
    heartbeat =
        inst.getIntegerTopic(prefix + "/heartbeat")
            .subscribe(0, PubSubOption.periodic(0.01), PubSubOption.KEEP_DUPLICATES);
    source = inst.getStringTopic(prefix + "/source").subscribe("");
    // Stamp each heartbeat with robot-side receive time on the listener thread.
    listener =
        NetworkTableListener.createListener(
            heartbeat,
            EnumSet.of(NetworkTableEvent.Kind.VALUE_ALL),
            event -> {
              lastSeenBeat.set(heartbeat.get());
              lastBeatMicros.set(this.clockMicros.getAsLong());
            });
  }

  /** Microseconds since the last heartbeat, or -1 if none has arrived. */
  public long getMicrosSinceHeartbeat() {
    // Backstop for a missed listener event: a heartbeat value we have not seen yet is fresh now.
    long beat = heartbeat.get();
    if (lastSeenBeat.getAndSet(beat) != beat) {
      lastBeatMicros.set(clockMicros.getAsLong());
    }
    long last = lastBeatMicros.get();
    return last < 0 ? -1 : clockMicros.getAsLong() - last;
  }

  /** True while heartbeats arrive within the staleness timeout. */
  public boolean isConnected() {
    long since = getMicrosSinceHeartbeat();
    return since >= 0 && since <= timeoutMicros;
  }

  /** Axis value clamped to [-1, 1]; 0 if out of range, missing or stale. */
  public double getRawAxis(int axis) {
    if (axis < 0 || axis >= AXIS_COUNT || !isConnected()) {
      return 0.0;
    }
    double[] values = axes.get();
    if (axis >= values.length || !Double.isFinite(values[axis])) {
      return 0.0;
    }
    return Math.max(-1.0, Math.min(1.0, values[axis]));
  }

  /** Button state, 1-based; false if out of range, missing or stale. */
  public boolean getRawButton(int button) {
    if (button < 1 || button > MAX_BUTTONS || !isConnected()) {
      return false;
    }
    boolean[] values = buttons.get();
    return button - 1 < values.length && values[button - 1];
  }

  public double getLeftX() {
    return getRawAxis(Axis.LEFT_X.value);
  }

  public double getLeftY() {
    return getRawAxis(Axis.LEFT_Y.value);
  }

  public double getRightX() {
    return getRawAxis(Axis.RIGHT_X.value);
  }

  public double getRightY() {
    return getRawAxis(Axis.RIGHT_Y.value);
  }

  /** Buttons in the phone's current layout (12 for a game controller); 0 if not connected. */
  public int getButtonCount() {
    return isConnected() ? Math.min(buttons.get().length, MAX_BUTTONS) : 0;
  }

  /** "touch" or "gamepad"; empty if not connected. */
  public String getSource() {
    return isConnected() ? source.get() : "";
  }

  /** Last heartbeat value received (0 before the first). */
  public long getHeartbeat() {
    return heartbeat.get();
  }

  @Override
  public void close() {
    listener.close();
    axes.close();
    buttons.close();
    heartbeat.close();
    source.close();
  }
}
