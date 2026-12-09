package frc.robot.fether;

import java.util.ArrayDeque;
import java.util.Deque;
import java.util.EnumSet;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.DoubleSupplier;
import java.util.function.LongSupplier;
import org.wpilib.networktables.BooleanArraySubscriber;
import org.wpilib.networktables.BooleanSubscriber;
import org.wpilib.networktables.DoubleArraySubscriber;
import org.wpilib.networktables.DoublePublisher;
import org.wpilib.networktables.IntegerSubscriber;
import org.wpilib.networktables.NetworkTableEvent;
import org.wpilib.networktables.NetworkTableInstance;
import org.wpilib.networktables.NetworkTableListener;
import org.wpilib.networktables.NetworkTablesJNI;
import org.wpilib.networktables.PubSubOption;
import org.wpilib.networktables.StringArrayPublisher;
import org.wpilib.networktables.StringPublisher;
import org.wpilib.networktables.StringSubscriber;
import org.wpilib.system.RobotController;

/**
 * Reads driver input that the Fether iPhone app publishes over NetworkTables, with the same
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
 *
 * <p>Enable / mode: the real WPILib Driver Station cannot enable the robot in this setup (the
 * Systemcore DS protocol is not public), so the phone drives those decisions instead. {@link
 * #isEnabled()} is true only while the phone is connected, fresh, and its enabled topic is true.
 * {@link #getRawAxis(int)} and {@link #getRawButton(int)} read zero/false unless {@link
 * #isEnabled()}. {@link #getMode()} / {@link #isTeleop()} / {@link #isAutonomous()} reflect the
 * phone's requested mode. The robot's current honored state is echoed back to the phone on
 * {@code <prefix>/robot/state}, and {@link #logDebug}/{@link #logInfo}/{@link #logWarn}/{@link
 * #logError} append to a 50-entry ring buffer republished on {@code <prefix>/robot/log}; the
 * library itself logs connect/disconnect, enable/disable, and mode changes.
 */
public class FetherController implements AutoCloseable {
  public static final int AXIS_COUNT = 4;
  public static final int MAX_BUTTONS = 12;
  public static final long DEFAULT_TIMEOUT_MICROS = 250_000;
  public static final int LOG_RING_SIZE = 50;
  /** {@code robot/battery} is republished at most this often. */
  public static final long BATTERY_PERIOD_MICROS = 500_000;

  /** Severity of a {@code robot/log} entry. */
  public enum LogLevel {
    DEBUG,
    INFO,
    WARN,
    ERROR
  }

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
  private final IntegerSubscriber pov;
  private final IntegerSubscriber heartbeat;
  private final StringSubscriber source;
  private final BooleanSubscriber enabledSub;
  private final StringSubscriber modeSub;
  private final StringPublisher robotStatePub;
  private final StringArrayPublisher robotLogPub;
  private final DoublePublisher robotBatteryPub;
  private final NetworkTableListener listener;
  private final long timeoutMicros;
  private final LongSupplier clockMicros;
  private final AtomicLong lastBeatMicros = new AtomicLong(-1);
  private final AtomicLong lastSeenBeat = new AtomicLong(0);

  // All fields below are only touched from evaluateState()/log(), which are both synchronized on
  // this, so the NT listener thread and robot-code callers never race.
  private boolean connected;
  private boolean enabled;
  private String mode = "";
  private boolean prevConnected;
  private boolean prevEnabled;
  private String prevMode = "";
  private String lastPublishedState;
  private final Deque<String> logRing = new ArrayDeque<>();
  private long logSeq;
  private DoubleSupplier voltage = RobotController::getBatteryVoltage;
  private long lastBatteryMicros = -1;

  /** Reads /Fether/* from the default NetworkTables instance. */
  public FetherController() {
    this(NetworkTableInstance.getDefault(), "/Fether", DEFAULT_TIMEOUT_MICROS, null);
  }

  /**
   * Full constructor.
   *
   * @param inst NetworkTables instance
   * @param prefix topic prefix, "/Fether" for the app
   * @param timeoutMicros staleness timeout
   * @param clockMicros clock in microseconds, or null for NetworkTables time (for tests)
   */
  public FetherController(
      NetworkTableInstance inst, String prefix, long timeoutMicros, LongSupplier clockMicros) {
    this.timeoutMicros = timeoutMicros;
    // NetworkTablesJNI.now() counts nanoseconds as of WPILib 2027.
    this.clockMicros = clockMicros != null ? clockMicros : () -> NetworkTablesJNI.now() / 1000;
    axes = inst.getDoubleArrayTopic(prefix + "/axes").subscribe(new double[0]);
    buttons = inst.getBooleanArrayTopic(prefix + "/buttons").subscribe(new boolean[0]);
    pov = inst.getIntegerTopic(prefix + "/pov").subscribe(-1);
    heartbeat =
        inst.getIntegerTopic(prefix + "/heartbeat")
            .subscribe(0, PubSubOption.periodic(0.01), PubSubOption.KEEP_DUPLICATES);
    source = inst.getStringTopic(prefix + "/source").subscribe("");
    enabledSub = inst.getBooleanTopic(prefix + "/enabled").subscribe(false);
    modeSub = inst.getStringTopic(prefix + "/mode").subscribe("");
    robotStatePub = inst.getStringTopic(prefix + "/robot/state").publish();
    robotLogPub = inst.getStringArrayTopic(prefix + "/robot/log").publish();
    robotBatteryPub = inst.getDoubleTopic(prefix + "/robot/battery").publish();
    // Stamp each heartbeat with robot-side receive time on the listener thread. Guarded the same
    // way as the poll-time backstop in getMicrosSinceHeartbeat(): a delayed/duplicate dispatch of
    // an already-seen beat must not re-stamp lastBeatMicros with a later clock reading, or a
    // stale phone could look fresh again.
    listener =
        NetworkTableListener.createListener(
            heartbeat,
            EnumSet.of(NetworkTableEvent.Kind.VALUE_ALL),
            event -> {
              long beat = heartbeat.get();
              if (lastSeenBeat.getAndSet(beat) != beat) {
                lastBeatMicros.set(this.clockMicros.getAsLong());
              }
              evaluateState();
            });
    // Publishes "disabled" once, since nothing is connected yet at construction.
    evaluateState();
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
    evaluateState();
    return connected;
  }

  /**
   * True only while the phone is connected, fresh, and its enabled topic is true. Missing or
   * stale inputs are treated as not enabled (safe default).
   */
  public boolean isEnabled() {
    evaluateState();
    return enabled;
  }

  /** The phone's requested mode, "teleop" or "auto"; "" if disconnected or unrecognized. */
  public String getMode() {
    evaluateState();
    return mode;
  }

  /** True while {@link #isEnabled()} and the requested mode is "teleop". */
  public boolean isTeleop() {
    evaluateState();
    return enabled && "teleop".equals(mode);
  }

  /** True while {@link #isEnabled()} and the requested mode is "auto". */
  public boolean isAutonomous() {
    evaluateState();
    return enabled && "auto".equals(mode);
  }

  /** Axis value clamped to [-1, 1]; 0 if out of range or not {@link #isEnabled()}. */
  public double getRawAxis(int axis) {
    if (axis < 0 || axis >= AXIS_COUNT || !isEnabled()) {
      return 0.0;
    }
    double[] values = axes.get();
    if (axis >= values.length || !Double.isFinite(values[axis])) {
      return 0.0;
    }
    return Math.max(-1.0, Math.min(1.0, values[axis]));
  }

  /** Button state, 1-based; false if out of range or not {@link #isEnabled()}. */
  public boolean getRawButton(int button) {
    if (button < 1 || button > MAX_BUTTONS || !isEnabled()) {
      return false;
    }
    boolean[] values = buttons.get();
    return button - 1 < values.length && values[button - 1];
  }

  /**
   * D-pad as a WPILib POV angle: 0 up, 90 right, 180 down, 270 left, diagonals in between. -1 when
   * released or not {@link #isEnabled()}.
   */
  public int getPOV() {
    if (!isEnabled()) {
      return -1;
    }
    long v = pov.get();
    return (v < 0 || v > 315 || v % 45 != 0) ? -1 : (int) v;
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

  public void logDebug(String text) {
    log(LogLevel.DEBUG, text);
  }

  public void logInfo(String text) {
    log(LogLevel.INFO, text);
  }

  public void logWarn(String text) {
    log(LogLevel.WARN, text);
  }

  public void logError(String text) {
    log(LogLevel.ERROR, text);
  }

  /**
   * Appends one entry to the robot-&gt;phone log ring buffer (newest 50 kept) and republishes the
   * whole array. Tabs and newlines in {@code text} are replaced with spaces so the
   * "{@code seq\tlevel\ttext}" wire format stays unambiguous.
   */
  private synchronized void log(LogLevel level, String text) {
    String sanitized = text.replace('\t', ' ').replace('\n', ' ').replace('\r', ' ');
    logRing.addLast(++logSeq + "\t" + level.name().toLowerCase() + "\t" + sanitized);
    while (logRing.size() > LOG_RING_SIZE) {
      logRing.removeFirst();
    }
    robotLogPub.set(logRing.toArray(new String[0]));
  }

  /** Raw connected check, independent of {@link #evaluateState()} to avoid recursion. */
  private boolean computeConnectedRaw() {
    long since = getMicrosSinceHeartbeat();
    return since >= 0 && since <= timeoutMicros;
  }

  /**
   * Replaces the battery reading published on {@code <prefix>/robot/battery} (for tests, or a robot
   * that measures voltage elsewhere). Defaults to {@code RobotController.getBatteryVoltage()}; null
   * stops publishing.
   */
  public synchronized void setBatteryVoltageSupplier(DoubleSupplier supplier) {
    voltage = supplier;
    lastBatteryMicros = -1;
  }

  private static String normalizeMode(String raw) {
    return "teleop".equals(raw) || "auto".equals(raw) ? raw : "";
  }

  /** What the robot currently honors, for {@code <prefix>/robot/state}. */
  private static String computeRobotState(boolean enabledNow, String modeNow) {
    if (!enabledNow) {
      return "disabled";
    }
    if ("teleop".equals(modeNow)) {
      return "teleop";
    }
    if ("auto".equals(modeNow)) {
      return "auto";
    }
    return "disabled";
  }

  /**
   * Recomputes connected/enabled/mode from the current topic values, logs each transition once,
   * and republishes {@code <prefix>/robot/state} on change. Idempotent: called from the heartbeat
   * listener (push) and from every public getter below (poll-time backstop), so a transition to
   * stale is always caught even if robot code never calls {@link #isConnected()} directly.
   */
  private synchronized void evaluateState() {
    boolean connectedNow = computeConnectedRaw();

    if (connectedNow != prevConnected) {
      if (connectedNow) {
        log(LogLevel.INFO, "phone connected");
      } else {
        log(LogLevel.WARN, "phone lost");
      }
      prevConnected = connectedNow;
    }

    boolean enabledNow = connectedNow && enabledSub.get(false);
    if (enabledNow != prevEnabled) {
      log(LogLevel.INFO, enabledNow ? "enabled" : "disabled");
      prevEnabled = enabledNow;
    }

    String modeNow = connectedNow ? normalizeMode(modeSub.get("")) : "";
    if (!modeNow.equals(prevMode)) {
      if (!modeNow.isEmpty()) {
        log(LogLevel.INFO, "mode changed to " + modeNow);
      }
      prevMode = modeNow;
    }

    connected = connectedNow;
    enabled = enabledNow;
    mode = modeNow;

    String state = computeRobotState(enabledNow, modeNow);
    if (!state.equals(lastPublishedState)) {
      robotStatePub.set(state);
      lastPublishedState = state;
    }

    // Battery, for the phone's status corner: only while a phone listens, at most twice a second.
    if (connectedNow && voltage != null) {
      long now = clockMicros.getAsLong();
      if (lastBatteryMicros < 0 || now - lastBatteryMicros >= BATTERY_PERIOD_MICROS) {
        robotBatteryPub.set(Math.round(voltage.getAsDouble() * 100.0) / 100.0);
        lastBatteryMicros = now;
      }
    }
  }

  @Override
  public void close() {
    listener.close();
    axes.close();
    buttons.close();
    pov.close();
    heartbeat.close();
    source.close();
    enabledSub.close();
    modeSub.close();
    robotStatePub.close();
    robotLogPub.close();
    robotBatteryPub.close();
  }
}
