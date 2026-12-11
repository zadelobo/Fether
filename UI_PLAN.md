# Fether UI rewrite

The old drive screen, control bar, button grid, layout editor and sheets are being replaced. The FetherCore networking, safety model and robot libraries stay as they are, apart from the additions listed below.

## Decisions

| Topic | Decision |
| --- | --- |
| Orientation | Portrait and landscape. Landscape = **Controller**. Portrait = **Panel**. Rotating never changes enable state. |
| Visual direction | **A. Graphite Instrument**: graphite ground, Geist / Geist Mono, outline controls that fill with ink when pressed. Color is reserved for state, so the glow is the only color on the controller. No system List/Form/TabView/sheets. |
| Controller layout | Fixed gamepad from the mock: D-pad (left), L2/L1 and R2/R1 pills (center top), two square stick pads (center), ABXY diamond (right). Custom layouts, `LayoutStore` UI and the layout editor are removed. |
| Button indices | Same 12-button Xbox order as `GamepadManager`: A, B, X, Y, LB(L1), RB(R1), Back, Start, L3, R3, LT(L2), RT(R2). Touch sends Back, Start, L3 and R3 as false. L2/R2 are buttons, not axes. |
| Sticks | The square pad is the touch zone. Where the thumb lands becomes neutral and the knob follows it. Returns to center on release. |
| Dead zone | A single global setting (was per layout). |
| Physical controller | Always drives when connected (`preferTouch` is removed). The controller graphic becomes a live mirror of its input. Touch comes back when it disconnects, with a brief "Controller lost" notice. It drives in both orientations. |
| Enable gesture (Controller) | **3-finger swipe up anywhere** to enable. The glow follows the swipe, commits at about 45% of screen height, and releasing earlier cancels. **3-finger tap or 3-finger swipe down** disables. No IMU. System 3-finger undo gestures are turned off. |
| Glow | Edge vignette about 15% deep. **Blue**: offline (steady) or connecting (slow pulse). **Red**: connected and disabled. **Amber**: enable requested, robot hasn't confirmed. **Green**: enabled and confirmed. Shape-coded marks keep state readable without color. |
| Haptics | Enable = rising double tap. Disable = one heavy thud. Gesture progress ticks as you swipe. Control-press haptics can be turned off; enable/disable haptics can't. |
| Learning the gesture | A first-run animated coach overlay (replayable from Settings), plus a "3-finger swipe up to enable" caption while connected and disabled. The caption hides after the first enable in each session. |
| Controller status | Bottom-left blank area: link mark + ping + battery voltage. Bottom-right blank area: TELEOP/AUTO word + controller icon when a physical controller is driving. |
| Panel structure | Custom three-tab bar: **Drive / Log / Settings**. |
| Drive tab | Large Enable/Disable (**tap either way**; Enable is inactive while offline), Teleop/Auto switch (teleop by default; changing mode while enabled disables, as now), connection and robot-state readout, physical controller name and a compact live mirror. |
| Log tab | The existing log (robot + app lines, level filters, clear), redrawn in Theme. |
| Settings tab | Host presets + custom host (lenient validation, inline error), driver name, dead zone, control-press haptics on/off, replay gesture tutorial, About (app version, wire-protocol version). |

## Wire / robot library change (battery)

> Superseded: the NT4 topics and robot libraries were removed when the phone switched to the Driver Station protocol. Battery now comes from the robot's Driver Station status replies (see README, Driver Station protocol).

- New topic `/Fether/robot/battery` (`double`, volts), published by the robot from `RobotController.getBatteryVoltage()` each period.
- C++, Java and Python `FetherController` publish it, with tests. FetherCore subscribes and `AppModel.robotBattery` exposes it. The chip shows "—" when the robot doesn't publish it (older libraries).
- Bands: at or above 12.0 V normal ink; 11.0 to 12.0 V amber; below 11.0 V scarlet with a warning mark.
- README wire table: add the battery row and change `/Fether/buttons` from "layout order" to the fixed order.

## Build order
0. Commit the current uncommitted work as is (e-stop removal, Theme restyle).
1. **Foundation**: allow portrait in Info.plist; rework `Theme` tokens; remove the layout model from `AppModel`, `preferTouch` and the old views; add the fixed touch-gamepad input model.
2. **Controller screen**: gamepad view per the mock, re-centering sticks, live mirror for physical controllers, glow, status chips.
3. **Enable gesture**: 3-finger recognizer (UIKit gesture bridge so it coexists with stick touches), progress glow, haptics, caption and coach overlay.
4. **Panel**: custom tab bar, Drive / Log / Settings.
5. **Battery**: FetherCore + C++/Java/Python libraries + tests + README.
6. **Verify**: FetherCore/C++/Java tests; run in Simulator on iPhone SE and Pro Max, both orientations, large text; screenshot each state (offline, connecting, disabled, pending, enabled; touch and gamepad); review with `ios-ui-craft` and `swiftui-specialist`; one commit per step.

## Open risks
- Three-finger touches alongside active stick touches: iOS caps simultaneous touches (about 5 on iPhone). Swiping with a thumb still on a stick should work; a two-thumbs-plus-three-fingers combination will not.
- An enable gesture during a live drive means taking at least one hand off a control. That's acceptable, because enabling happens before driving starts.
