package frc.robot.fether;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.concurrent.atomic.AtomicLong;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.wpilib.networktables.BooleanArrayPublisher;
import org.wpilib.networktables.BooleanPublisher;
import org.wpilib.networktables.DoubleArrayPublisher;
import org.wpilib.networktables.DoubleSubscriber;
import org.wpilib.networktables.IntegerPublisher;
import org.wpilib.networktables.NetworkTableInstance;
import org.wpilib.networktables.StringArraySubscriber;
import org.wpilib.networktables.StringPublisher;
import org.wpilib.networktables.StringSubscriber;

class FetherControllerTest {
  private NetworkTableInstance inst;
  private DoubleArrayPublisher axes;
  private BooleanArrayPublisher buttons;
  private IntegerPublisher heartbeat;
  private IntegerPublisher povTopic;
  private StringPublisher source;
  private BooleanPublisher enabledTopic;
  private StringPublisher modeTopic;
  private StringSubscriber robotStateSub;
  private StringArraySubscriber robotLogSub;
  private long beat;
  private final AtomicLong now = new AtomicLong(1_000_000);
  private FetherController controller;

  @BeforeEach
  void setUp() {
    inst = NetworkTableInstance.create();
    axes = inst.getDoubleArrayTopic("/Fether/axes").publish();
    buttons = inst.getBooleanArrayTopic("/Fether/buttons").publish();
    heartbeat = inst.getIntegerTopic("/Fether/heartbeat").publish();
    povTopic = inst.getIntegerTopic("/Fether/pov").publish();
    source = inst.getStringTopic("/Fether/source").publish();
    enabledTopic = inst.getBooleanTopic("/Fether/enabled").publish();
    modeTopic = inst.getStringTopic("/Fether/mode").publish();
    robotStateSub = inst.getStringTopic("/Fether/robot/state").subscribe("");
    robotLogSub = inst.getStringArrayTopic("/Fether/robot/log").subscribe(new String[0]);
    controller =
        new FetherController(
            inst, "/Fether", FetherController.DEFAULT_TIMEOUT_MICROS, now::get);
    // Keep tests off the HAL; the battery test installs its own reading.
    controller.setBatteryVoltageSupplier(() -> 12.5);
  }

  @AfterEach
  void tearDown() {
    controller.close();
    robotStateSub.close();
    robotLogSub.close();
    enabledTopic.close();
    modeTopic.close();
    inst.close();
  }

  /**
   * Sends a heartbeat (with axes/buttons already set, if any) and waits for it to land. Forces a
   * synchronous {@code evaluateState()} via {@code isConnected()} before returning, so callers
   * that only look at the directly-subscribed {@code robot/state}/{@code robot/log} topics (and
   * never call a {@link FetherController} getter themselves) don't race the listener thread.
   */
  private void beatAndWait() throws InterruptedException {
    now.incrementAndGet();
    heartbeat.set(++beat);
    waitForLanding();
    controller.isConnected();
  }

  /** The clock is frozen while waiting, so a stamp from this send reads as 0 µs old. */
  private void sendAndWait(double[] a, boolean[] b) throws InterruptedException {
    now.incrementAndGet();
    axes.set(a);
    buttons.set(b);
    heartbeat.set(++beat);
    waitForLanding();
  }

  /**
   * Waits for the just-sent heartbeat to land, then sleeps a little longer so a slow/duplicate
   * listener dispatch for this same beat finishes draining before the test moves the fake clock
   * again. The listener is guarded against re-stamping an already-seen beat, but giving it room
   * to run keeps these tests from depending on exactly how that race resolves.
   */
  private void waitForLanding() throws InterruptedException {
    for (int i = 0; i < 400; i++) {
      if (controller.getHeartbeat() == beat && controller.getMicrosSinceHeartbeat() == 0) {
        Thread.sleep(50);
        return;
      }
      Thread.sleep(5);
    }
    throw new AssertionError(
        "heartbeat never landed: hb=" + controller.getHeartbeat() + " beat=" + beat
            + " since=" + controller.getMicrosSinceHeartbeat());
  }

  @Test
  void noPhoneReadsDisconnectedAndZero() {
    assertFalse(controller.isConnected());
    assertEquals(0.0, controller.getRawAxis(0));
    assertFalse(controller.getRawButton(1));
    assertEquals(-1, controller.getMicrosSinceHeartbeat());
    assertEquals("", controller.getSource());
  }

  @Test
  void freshInputReadsThroughWithGenericHidConventions() throws InterruptedException {
    source.set("gamepad");
    enabledTopic.set(true);
    sendAndWait(new double[] {0.25, -0.5, 1.0, -1.0}, new boolean[] {true, false, true});
    assertTrue(controller.isConnected());
    assertEquals(0.25, controller.getLeftX());
    assertEquals(-0.5, controller.getLeftY());
    assertEquals(1.0, controller.getRightX());
    assertEquals(-1.0, controller.getRightY());
    assertTrue(controller.getRawButton(1));
    assertFalse(controller.getRawButton(2));
    assertTrue(controller.getRawButton(3));
    assertEquals(3, controller.getButtonCount());
    assertEquals("gamepad", controller.getSource());
  }

  @Test
  void outOfRangeAndShortArraysReadZero() throws InterruptedException {
    enabledTopic.set(true);
    sendAndWait(new double[] {0.5}, new boolean[] {true});
    assertEquals(0.5, controller.getRawAxis(0));
    assertEquals(0.0, controller.getRawAxis(1));
    assertEquals(0.0, controller.getRawAxis(-1));
    assertEquals(0.0, controller.getRawAxis(4));
    assertFalse(controller.getRawButton(0));
    assertFalse(controller.getRawButton(2));
    assertFalse(controller.getRawButton(13));
  }

  @Test
  void axesClamp() throws InterruptedException {
    enabledTopic.set(true);
    sendAndWait(new double[] {3.0, -7.0, Double.NaN, 0}, new boolean[0]);
    assertEquals(1.0, controller.getRawAxis(0));
    assertEquals(-1.0, controller.getRawAxis(1));
    assertEquals(0.0, controller.getRawAxis(2));
  }

  @Test
  void watchdogZerosEverything250msAfterLastHeartbeat() throws InterruptedException {
    enabledTopic.set(true);
    sendAndWait(new double[] {0.8, 0.8, 0.8, 0.8}, new boolean[] {true, true});
    now.addAndGet(250_000);
    assertTrue(controller.isConnected());
    assertEquals(0.8, controller.getLeftX());

    now.addAndGet(1);
    assertFalse(controller.isConnected());
    for (int i = 0; i < 4; i++) {
      assertEquals(0.0, controller.getRawAxis(i));
    }
    assertFalse(controller.getRawButton(1));
    assertEquals(0, controller.getButtonCount());

    sendAndWait(new double[] {0.1, 0, 0, 0}, new boolean[] {false, false});
    assertTrue(controller.isConnected());
    assertEquals(0.1, controller.getLeftX());
  }

  @Test
  void realClockConnectsThenGoesStale() throws InterruptedException {
    // Guards the clock units (NetworkTablesJNI.now() is nanoseconds in 2027).
    try (var real = new FetherController(inst, "/Fether", 250_000, null)) {
      real.setBatteryVoltageSupplier(() -> 12.5);
      enabledTopic.set(true);
      axes.set(new double[] {0.5, 0, 0, 0});
      heartbeat.set(++beat);
      boolean connected = false;
      for (int i = 0; i < 100 && !connected; i++) {
        Thread.sleep(5);
        connected = real.isConnected();
      }
      assertTrue(connected);
      assertEquals(0.5, real.getLeftX());
      Thread.sleep(300);
      assertFalse(real.isConnected());
      assertEquals(0.0, real.getLeftX());
    }
  }

  @Test
  void connectedButNotEnabledReadsZero() throws InterruptedException {
    enabledTopic.set(false);
    axes.set(new double[] {0.5, 0, 0, 0});
    buttons.set(new boolean[] {true});
    beatAndWait();
    assertTrue(controller.isConnected());
    assertFalse(controller.isEnabled());
    assertEquals(0.0, controller.getLeftX());
    assertFalse(controller.getRawButton(1));
  }

  @Test
  void missingEnabledTopicReadsDisabled() throws InterruptedException {
    // Nothing ever publishes a value on /Fether/enabled (older phone build): the
    // subscriber's default (false) applies, so the robot stays disabled.
    axes.set(new double[] {0.5, 0, 0, 0});
    beatAndWait();
    assertTrue(controller.isConnected());
    assertFalse(controller.isEnabled());
    assertEquals(0.0, controller.getLeftX());
  }

  @Test
  void modeDrivesTeleopAndAutonomous() throws InterruptedException {
    enabledTopic.set(true);
    modeTopic.set("teleop");
    beatAndWait();
    assertTrue(controller.isTeleop());
    assertFalse(controller.isAutonomous());
    assertEquals("teleop", controller.getMode());

    modeTopic.set("auto");
    beatAndWait();
    assertFalse(controller.isTeleop());
    assertTrue(controller.isAutonomous());
    assertEquals("auto", controller.getMode());

    modeTopic.set("bogus");
    beatAndWait();
    assertFalse(controller.isTeleop());
    assertFalse(controller.isAutonomous());
    assertEquals("", controller.getMode());
  }

  @Test
  void logRingKeepsNewest50WithSeqAndFormat() {
    for (int i = 1; i <= 55; i++) {
      controller.logInfo("msg " + i);
    }
    String[] entries = robotLogSub.get();
    assertEquals(50, entries.length);
    assertEquals("6\tinfo\tmsg 6", entries[0]);
    assertEquals("55\tinfo\tmsg 55", entries[49]);
  }

  @Test
  void logSanitizesTabsAndNewlinesAndLevels() {
    controller.logDebug("a\tb\nc");
    controller.logWarn("warn text");
    controller.logError("error text");
    String[] entries = robotLogSub.get();
    assertEquals(3, entries.length);
    assertEquals("1\tdebug\ta b c", entries[0]);
    assertEquals("2\twarn\twarn text", entries[1]);
    assertEquals("3\terror\terror text", entries[2]);
  }

  @Test
  void robotStateEchoTracksTransitions() throws InterruptedException {
    // Published once at construction, before anything is connected.
    assertEquals("disabled", robotStateSub.get());

    enabledTopic.set(true);
    modeTopic.set("teleop");
    beatAndWait();
    assertEquals("teleop", robotStateSub.get());

    modeTopic.set("auto");
    beatAndWait();
    assertEquals("auto", robotStateSub.get());

    enabledTopic.set(false);
    beatAndWait();
    assertEquals("disabled", robotStateSub.get());
  }

  @Test
  void povReadsThroughWhenEnabledAndRejectsBadAngles() throws InterruptedException {
    enabledTopic.set(true);
    povTopic.set(135);
    sendAndWait(new double[] {0, 0, 0, 0}, new boolean[] {false});
    assertEquals(135, controller.getPOV());
    povTopic.set(100);
    sendAndWait(new double[] {0, 0, 0, 0}, new boolean[] {false});
    assertEquals(-1, controller.getPOV());
    povTopic.set(90);
    enabledTopic.set(false);
    sendAndWait(new double[] {0, 0, 0, 0}, new boolean[] {false});
    assertEquals(-1, controller.getPOV());
  }

  @Test
  void batteryPublishesOnlyWhileConnectedAtMostTwiceASecond() throws InterruptedException {
    double[] volts = {12.345};
    controller.setBatteryVoltageSupplier(() -> volts[0]);
    try (DoubleSubscriber battery = inst.getDoubleTopic("/Fether/robot/battery").subscribe(-1)) {
      controller.isConnected();
      assertEquals(-1, battery.get(), "nothing published before a phone connects");

      beatAndWait();
      assertEquals(12.35, battery.get(), 1e-9, "rounded to 0.01 V");

      volts[0] = 11.2;
      now.addAndGet(100_000);
      beatAndWait();
      assertEquals(12.35, battery.get(), 1e-9, "held back within the period");

      now.addAndGet(FetherController.BATTERY_PERIOD_MICROS);
      beatAndWait();
      assertEquals(11.2, battery.get(), 1e-9, "republished once the period passes");
    }
  }
}
