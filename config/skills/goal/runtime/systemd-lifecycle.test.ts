import { describe, expect, test } from "bun:test";

import {
  SystemdLifecycleError,
  assertUnitName,
  buildSystemdRunArgs,
  environmentNamesForUnit,
  newUnitName,
  readUnitCgroup,
} from "./systemd-lifecycle";

describe("systemd lifecycle boundaries", () => {
  test("rejects foreign unit identities", () => {
    for (const unit of ["other.service", "../work-plans-h2h-12345678.service", "work-plans-h2h-12345678.socket"]) {
      expect(() => assertUnitName(unit)).toThrow(SystemdLifecycleError);
    }
  });

  test("copies environment names only and excludes manager variables", () => {
    const names = environmentNamesForUnit({
      PATH: "/bin",
      HOME: "/home/x",
      SECRET_VALUE: "not-in-argv",
      INVOCATION_ID: "parent",
      NOTIFY_SOCKET: "/run/notify",
      LISTEN_FDS: "1",
      WORK_PLANS_H2H_ROLE: "ignored",
    } as NodeJS.ProcessEnv);
    expect(names).toContain("PATH");
    expect(names).toContain("HOME");
    expect(names).toContain("SECRET_VALUE");
    expect(names).toContain("WORK_PLANS_H2H_ROLE");
    expect(names).not.toContain("INVOCATION_ID");
    expect(names).not.toContain("NOTIFY_SOCKET");
    expect(names).not.toContain("LISTEN_FDS");
  });

  test("drops environment names systemd cannot carry", () => {
    const names = environmentNamesForUnit({
      PATH: "/bin",
      _UNDERSCORE: "1",
      "SENTRY-TRACE": "trace-id",
      "dotted.name": "x",
      "1LEADING_DIGIT": "x",
    } as NodeJS.ProcessEnv);
    expect(names).toContain("PATH");
    expect(names).toContain("_UNDERSCORE");
    expect(names).not.toContain("SENTRY-TRACE");
    expect(names).not.toContain("dotted.name");
    expect(names).not.toContain("1LEADING_DIGIT");
  });

  test("buildSystemdRunArgs refuses a name systemd would reject", () => {
    expect(() =>
      buildSystemdRunArgs({
        unit_name: newUnitName(),
        cwd: "/tmp",
        executable: "/usr/bin/true",
        argv: [],
        environment_names: ["SENTRY-TRACE"],
        stop_timeout_seconds: 30,
      }),
    ).toThrow(SystemdLifecycleError);
  });


  test("rejects invalid unit and control-group paths", async () => {
    await expect(readUnitCgroup("/user.slice/other.service", newUnitName())).rejects.toThrow(
      SystemdLifecycleError,
    );
    const unit = newUnitName();
    const missing = await readUnitCgroup(`/user.slice/${unit}`, unit);
    expect(missing.present).toBe(false);
    expect(missing.populated).toBe(false);
  });
});
