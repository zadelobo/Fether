// Stand-in robot program for Fether's protocol check. It links mrclib, the
// library WPILib uses to talk to the Systemcore daemon, and starts mrclib's
// simulated system server: the same Driver Station server (UDP 1110, TCP 1740)
// that WPILib's halsim_ds_socket uses in simulation. Whatever mrclib decodes
// from the Driver Station is printed as one JSON object per line on stdout, so
// a runner can compare it with what fether-cli sent.
//
//   probe_robot [seconds]   (default 30)
#include <chrono>
#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>

#include "mrclib/ApiVersion.h"
#include "mrclib/Console.h"
#include "mrclib/DsComms.h"
#include "mrclib/DsCommsControl.h"
#include "mrclib/MrcLib.h"
#include "mrclib/MrcString.h"
#include "mrclib/SimSystemServer.h"

static void emit(const std::string& s) {
  std::fputs(s.c_str(), stdout);
  std::fputc('\n', stdout);
  std::fflush(stdout);
}

static double now() {
  using namespace std::chrono;
  return duration<double>(steady_clock::now().time_since_epoch()).count();
}

static void writeLine(const char* text) {
  MRC_String s;
  MRC_InitString(&s, text);
  MRC_Console_WriteLine(&s);
}

int main(int argc, char** argv) {
  double seconds = argc > 1 ? std::atof(argv[1]) : 30;
  char buf[4096];

  MRC_Status api = MRC_CHECK_API_VERSION();
  std::snprintf(buf, sizeof buf,
                "{\"ev\":\"api\",\"header_version\":%d,\"min_version\":%d,\"status\":%d}",
                MRC_API_VERSION, MRC_MIN_API_VERSION, api);
  emit(buf);
  if (api != MRC_STATUS_SUCCESS) return 3;

  MRC_Status st = MRC_SimSystemServer_Initialize();
  MRC_Status sub = MRC_InitializeAllSubscribers();
  MRC_Status app = MRC_InitializeMainRobotApp();
  MRC_Bool ready = MRC_DsComms_WaitForSystemServer(10000);
  MRC_DsCommsControl_SetHasUserCode(1);
  MRC_DsCommsControl_SetHasUserCodeReady(1);
  std::snprintf(buf, sizeof buf,
                "{\"ev\":\"ready\",\"sim\":%d,\"subscribers\":%d,\"app\":%d,\"server_ready\":%d}",
                st, sub, app, ready);
  emit(buf);
  if (!ready) return 4;

  std::string lastControl, lastJoy, lastDesc;
  double start = now(), nextTick = 0;
  int tick = 0;
  bool dsSeen = false;
  while (now() - start < seconds) {
    MRC_ControlData cd{};
    MRC_Joysticks js{};
    if (MRC_DsComms_GetControlDataWithJoysticks(&cd, &js) == MRC_STATUS_SUCCESS) {
      uint32_t f = cd.controlFlags;
      // Console output starts once a Driver Station is attached, so the first
      // lines are not printed into an empty room.
      if (!dsSeen && ((f >> 5) & 1)) {
        dsSeen = true;
        nextTick = now() + 0.5;
      }
      // Mirror what WPILib reports back, so the status packet carries the
      // code's view of the control word as it would on a robot.
      MRC_DsCommsControl_SetOpModeTrace(f & 0x7);
      std::snprintf(buf, sizeof buf,
                    "\"flags\":%" PRIu32 ",\"enabled\":%u,\"mode\":%u,\"estop\":%u,"
                    "\"fms\":%u,\"ds\":%u,\"watchdog\":%u,\"supports_opmodes\":%u,"
                    "\"timed_match\":%u,\"opmode\":%" PRIu64,
                    f, f & 1, (f >> 1) & 3, (f >> 3) & 1, (f >> 4) & 1, (f >> 5) & 1,
                    (f >> 6) & 1, (f >> 7) & 1, (f >> 13) & 1, cd.currentOpMode);
      std::string c = buf;
      if (c != lastControl) {
        lastControl = c;
        std::snprintf(buf, sizeof buf, "{\"ev\":\"control\",\"t\":%.3f,%s}", now() - start,
                      c.c_str());
        emit(buf);
      }
      std::string j = "\"count\":" + std::to_string(js.count) + ",\"sticks\":[";
      for (int i = 0; i < js.count && i < MRCLIB_MAX_JOYSTICKS; i++) {
        const MRC_Joystick& k = js.joysticks[i];
        if (i) j += ",";
        j += "{\"axes_mask\":" + std::to_string(k.availableAxes) + ",\"axes\":[";
        for (int a = 0; a < MRCLIB_MAX_AXES; a++) {
          if (a) j += ",";
          j += std::to_string(k.axes[a]);
        }
        j += "],\"buttons_mask\":" + std::to_string(k.availableButtons) +
             ",\"buttons\":" + std::to_string(k.buttons) +
             ",\"povs_mask\":" + std::to_string(k.availablePovs) +
             ",\"touchpads\":" + std::to_string(k.touchpadCount) + "}";
      }
      j += "]";
      if (j != lastJoy) {
        lastJoy = j;
        std::snprintf(buf, sizeof buf, "{\"ev\":\"joysticks\",\"t\":%.3f,", now() - start);
        emit(std::string(buf) + j + "}");
      }
    }
    MRC_JoystickDescriptors d{};
    if (MRC_DsComms_GetJoystickDescriptors(&d) == MRC_STATUS_SUCCESS) {
      std::string s = "\"count\":" + std::to_string(d.count) + ",\"descriptors\":[";
      for (int i = 0; i < d.count && i < MRCLIB_MAX_JOYSTICKS; i++) {
        const MRC_JoystickDescriptor& k = d.descriptors[i];
        if (i) s += ",";
        std::string name(k.name, k.nameLength);
        for (auto& ch : name)
          if (ch == '"' || ch == '\\' || (unsigned char)ch < 0x20) ch = '?';
        s += "{\"gamepad\":" + std::to_string(k.isGamepad) +
             ",\"type\":" + std::to_string(k.gamepadType) +
             ",\"outputs\":" + std::to_string(k.supportedOutputs) + ",\"name\":\"" + name + "\"}";
      }
      s += "]";
      if (s != lastDesc) {
        lastDesc = s;
        std::snprintf(buf, sizeof buf, "{\"ev\":\"descriptors\",\"t\":%.3f,", now() - start);
        emit(std::string(buf) + s + "}");
      }
    }
    if (dsSeen && now() >= nextTick) {
      nextTick += 1;
      std::snprintf(buf, sizeof buf, "probe tick %d", ++tick);
      writeLine(buf);
      if (tick % 3 == 1) {
        MRC_String msg, loc, stack;
        MRC_InitString(&msg, "probe warning");
        MRC_InitString(&loc, "probe_robot.cpp");
        MRC_InitString(&stack, "");
        MRC_Console_WriteError(0, 1, &msg, &loc, &stack);
      }
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
  emit("{\"ev\":\"done\"}");
  std::_Exit(0);
}
