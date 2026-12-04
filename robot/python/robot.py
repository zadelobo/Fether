"""PhoneDrive example: arcade drive from the phone's left stick (forward) and
right stick (turn). Hold button 1 for half speed. Connection state, motor
outputs and a simulated pose are published under /PhoneDriveDemo for Elastic or
AdvantageScope."""

import math

import commands2
import commands2.cmd
import ntcore
import wpilib

from phonedrive import CommandPhoneController


class MyRobot(wpilib.TimedRobot):
    def __init__(self) -> None:
        super().__init__()
        self.phone = CommandPhoneController()

        self.left_output = 0.0
        self.right_output = 0.0
        self.drive = wpilib.DifferentialDrive(self._set_left, self._set_right)

        # Simulated pose: x, y (m), heading (deg).
        self.x = self.y = self.heading_deg = 0.0

        nt = ntcore.NetworkTableInstance.get_default()
        self.connected_pub = nt.get_boolean_topic("/PhoneDriveDemo/PhoneConnected").publish()
        self.source_pub = nt.get_string_topic("/PhoneDriveDemo/InputSource").publish()
        self.age_pub = nt.get_double_topic("/PhoneDriveDemo/HeartbeatAgeMs").publish()
        self.outputs_pub = nt.get_double_array_topic("/PhoneDriveDemo/MotorOutputs").publish()
        self.pose_pub = nt.get_double_array_topic("/PhoneDriveDemo/RobotPose").publish()

        self.phone.button(2).on_true(commands2.cmd.print_("Phone button 2 pressed"))
        self.phone.connected().on_false(commands2.cmd.print_("Phone input lost: outputs zeroed"))

    def _set_left(self, value: float) -> None:
        self.left_output = value

    def _set_right(self, value: float) -> None:
        self.right_output = value

    def robot_periodic(self) -> None:
        commands2.CommandScheduler.get_instance().run()

        self.connected_pub.set(self.phone.is_connected())
        self.source_pub.set(self.phone.get_source())
        age = self.phone.get_micros_since_heartbeat()
        self.age_pub.set(-1.0 if age < 0 else age / 1000.0)
        self.outputs_pub.set([self.left_output, self.right_output])
        self.pose_pub.set([self.x, self.y, self.heading_deg])

    def teleop_periodic(self) -> None:
        # A stale or missing phone reads all zeros, so this stops the robot by itself.
        scale = 0.5 if self.phone.get_raw_button(1) else 1.0
        self.drive.arcade_drive(-self.phone.get_left_y() * scale, -self.phone.get_right_x() * scale)

    def disabled_init(self) -> None:
        self.drive.stop_motor()

    def simulation_periodic(self) -> None:
        # Crude kinematics so the pose moves in sim: 3 m/s top speed, 0.6 m track.
        max_speed, track_width, dt = 3.0, 0.6, 0.02
        vl = self.left_output * max_speed
        vr = self.right_output * max_speed
        v = (vl + vr) / 2
        omega = (vr - vl) / track_width
        heading = math.radians(self.heading_deg)
        self.x += v * math.cos(heading) * dt
        self.y += v * math.sin(heading) * dt
        self.heading_deg = math.remainder(self.heading_deg + math.degrees(omega * dt), 360.0)
