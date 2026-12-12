# ideapad-cpu-fix

Fixes the CPU getting stuck at **400 MHz** on a Lenovo IdeaPad 5 14ITL05
(82FE, i7-1165G7, BIOS FKCN51WW) under Linux. It happens often after waking from sleep
or under heavy load, and lasts until a reboot. Temperatures stay low (< 50 °C), so it
is **not** thermal throttling.

## Tested on

One laptop so far: IdeaPad 5 14ITL05 (82FE), i7-1165G7, BIOS FKCN51WW (V3.14), on Ubuntu
with kernel 7.0.0-44, systemd 255, power-profiles-daemon 0.21, thermald 2.5.6 and
intel_pstate. Diagnosed in December 2026.

Other Lenovo laptops with the same symptoms may have the same firmware behaviour, but the
limit check (step 3 under [Fix](#fix)) uses this model's values. Run `./diagnose.sh` to see
yours. If they differ, every run cycles profiles for about 2 minutes and then logs a
`WARNING`, though it still sets the right profile in the end. Adjust the thresholds in
`landed()` in `cpu-profile-sync`. `install.sh` warns on other models. Reports from other
models are welcome as issues, with the output of `./diagnose.sh compare`.

## Cause

The firmware (EC/BIOS) sets the CPU power limits from the platform profile
(`/sys/firmware/acpi/platform_profile`, set by power-profiles-daemon or the GNOME power
menu). Three things go wrong:

1. **Performance on battery clamps the CPU to 400 MHz under load.** Lenovo's Windows
   software only offers this mode on AC, but Linux allows it on battery. 8 threads at 100 %:

   | Profile | Power | PL1 / PL2 | All-core under load |
   |---|---|---|---|
   | performance | battery | 35 / 50 W | **400 MHz flat** |
   | balanced | battery | 27 / 50 W | 3.1 GHz steady |
   | performance | AC | 35 / 50 W | 4.1 GHz steady (61 °C) |
   | balanced | AC | 27 / 50 W | ~3.9 GHz |

2. **After a wake the limits can stay stuck at PL1 3 W / PL2 15 W.** That's the MMIO
   limits (`/sys/class/powercap/intel-rapl-mmio:0`); the MSR limits read higher
   (35 / 50 W or 200 / 50 W), but the CPU obeys the lower one. Only writing a platform
   profile again clears it, which is why a reboot helped.

3. **The firmware applies a profile's limits slowly and in steps**, up to ~5 s
   (power-saver went 27 → 18 → 9 W). Switching again before it's done can leave a mix of
   two profiles, e.g. balanced with **27 / 15 W** (~2.5 GHz instead of 3.1). Settled values,
   the same on AC and battery: power-saver 9/50, balanced 27/50, performance 35/50 W.

Ruled out: thermals, thermald (`--adaptive`), the cpufreq governor and EPP (`powersave` +
EPP `performance` is normal for intel_pstate), turbo being disabled (`no_turbo=0`), and
battery health (94 %, 113 cycles).

## Fix

`cpu-profile-sync` runs at boot, after every wake from sleep, and when the charger is
plugged in or removed. Each run:

1. Picks **performance on AC, balanced on battery** (avoids 1).
2. Switches to a different profile first and waits 7 s, so the firmware really re-applies
   its limits (clears 2) and finishes before the next switch (avoids 3).
3. Sets the target profile and checks that its own limits have landed: PL1 ≥ 33 W for
   performance, ≥ 20 W for balanced, PL2 ≥ 40 W. The via profile's values don't pass.
4. Starts over, up to 5 times, if the limits are wrong, the charger was plugged in or removed
   meanwhile, or the laptop slept during the run. A plug or wake during a run doesn't
   start a new run: systemd merges it into the one already going. Without this, opening
   the lid and closing it again within a few seconds left the CPU stuck after the next wake.
5. Logs one line, e.g. `ac=0 -> balanced (PL1=27W PL2=50W) ok`. `after retry` means the
   limits needed another try; `redone after a sleep during the run` means a sleep interrupted it.

A run takes ~15 s. It sets the profile through power-profiles-daemon, or writes
`platform_profile` directly if the daemon isn't running.

| File | Installed to | Role |
|---|---|---|
| `cpu-profile-sync` | `/usr/local/sbin/` | the script |
| `cpu-profile-sync.service` | `/etc/systemd/system/` | runs it at boot and after a wake |
| `99-cpu-profile-sync.rules` | `/etc/udev/rules.d/` | runs it on charger plug/unplug |

Needs systemd and udev; power-profiles-daemon is recommended. Installing needs root, so
read the scripts first: they're short.

```sh
git clone https://github.com/kvapca/ideapad-cpu-fix && cd ideapad-cpu-fix
sudo sh ./install.sh               # install or update, no need to uninstall first
sudo sh ./install.sh --uninstall   # removes all three files
journalctl -t cpu-profile-sync -n 5   # recent runs
./diagnose.sh load                    # all-core ~3 GHz on battery, ~4 GHz on AC
```

Choosing Performance on battery by hand brings the clamp back until the next plug, unplug
or wake; on battery Balanced is full speed anyway. Power Saver gets replaced the same way.
To unstick it by hand without installing: switch the profile in the system menu and back,
or run `./cpu-profile-sync` (no root needed).

## If it comes back

`./diagnose.sh` (no root) shows the profile, both sets of limits, pstate settings and the
current frequency. `load` adds a 12 s all-core test; `compare` runs it in balanced, then
performance.

- **MMIO PL1 a few watts** → stuck limits (2). **PL2 below PL1** → a mixed state (3). Either
  way, re-apply the profile. Right after a switch the old values can still show; wait ~5 s.
- **`WARNING: limits still look wrong` in the log** → 5 attempts didn't get the limits right.
  Check with `./diagnose.sh`.
- **400 MHz under load with normal limits and low temps** → the firmware clamp (1). Check
  the profile and the power source.
- Deeper check (root): MSR `0x64F` = core perf-limit reasons (bit 0 PROCHOT, bit 10 PL1,
  bit 11 PL2), MSR `0x1FC` bit 0 = BD PROCHOT enable:
  ```sh
  sudo modprobe msr
  sudo rdmsr -a 0x64F; sudo rdmsr -a 0x1FC
  sudo turbostat --quiet --show Busy%,Bzy_MHz,PkgWatt,PkgTmp --interval 1
  ```

## License

MIT, see [LICENSE](LICENSE).
