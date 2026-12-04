package frc.robot.phonedrive;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.concurrent.atomic.AtomicLong;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.wpilib.networktables.BooleanArrayPublisher;
import org.wpilib.networktables.DoubleArrayPublisher;
import org.wpilib.networktables.IntegerPublisher;
import org.wpilib.networktables.NetworkTableInstance;
import org.wpilib.networktables.StringPublisher;

class PhoneControllerTest {
  private NetworkTableInstance inst;
  private DoubleArrayPublisher axes;
  private BooleanArrayPublisher buttons;
  private IntegerPublisher heartbeat;
  private StringPublisher source;
  private long beat;
  private final AtomicLong now = new AtomicLong(1_000_000);
  private PhoneController controller;

  @BeforeEach
  void setUp() {
    inst = NetworkTableInstance.create();
    axes = inst.getDoubleArrayTopic("/PhoneDrive/axes").publish();
    buttons = inst.getBooleanArrayTopic("/PhoneDrive/buttons").publish();
    heartbeat = inst.getIntegerTopic("/PhoneDrive/heartbeat").publish();
    source = inst.getStringTopic("/PhoneDrive/source").publish();
    controller =
        new PhoneController(
            inst, "/PhoneDrive", PhoneController.DEFAULT_TIMEOUT_MICROS, now::get);
  }

  @AfterEach
  void tearDown() {
    controller.close();
    inst.close();
  }

  /** The clock is frozen while waiting, so a stamp from this send reads as 0 µs old. */
  private void sendAndWait(double[] a, boolean[] b) throws InterruptedException {
    now.incrementAndGet();
    axes.set(a);
    buttons.set(b);
    heartbeat.set(++beat);
    for (int i = 0; i < 400; i++) {
      if (controller.getHeartbeat() == beat && controller.getMicrosSinceHeartbeat() == 0) {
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
    sendAndWait(new double[] {3.0, -7.0, Double.NaN, 0}, new boolean[0]);
    assertEquals(1.0, controller.getRawAxis(0));
    assertEquals(-1.0, controller.getRawAxis(1));
    assertEquals(0.0, controller.getRawAxis(2));
  }

  @Test
  void watchdogZerosEverything250msAfterLastHeartbeat() throws InterruptedException {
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
    try (var real = new PhoneController(inst, "/PhoneDrive", 250_000, null)) {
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
}
