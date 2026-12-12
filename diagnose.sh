#!/bin/sh
# Non-root snapshot of everything that matters for the 400 MHz problem,
# optionally followed by an all-core load test in the current profile.
#   ./diagnose.sh          snapshot only
#   ./diagnose.sh load     snapshot + 12 s load test
#   ./diagnose.sh compare  load test in balanced, then performance (changes the profile!)

W() { echo $(( $(cat "$1" 2>/dev/null || echo 0) / 1000000 )); }
freq() { awk '/MHz/{s+=$4;n++} END{printf "%.0f", s/n}' /proc/cpuinfo; }
pkgtemp() {
    for z in /sys/class/thermal/thermal_zone*; do
        [ "$(cat "$z/type")" = x86_pkg_temp ] && { echo $(( $(cat "$z/temp") / 1000 )); return; }
    done; echo "?"
}
MMIO=/sys/class/powercap/intel-rapl-mmio:0
MSR=/sys/class/powercap/intel-rapl:0

snapshot() {
    ac=0; for ps in /sys/class/power_supply/*; do
        [ "$(cat "$ps/type" 2>/dev/null)" = Mains ] && [ "$(cat "$ps/online")" = 1 ] && ac=1; done
    echo "model:      $(cat /sys/class/dmi/id/product_version 2>/dev/null) ($(cat /sys/class/dmi/id/product_name 2>/dev/null)), BIOS $(cat /sys/class/dmi/id/bios_version 2>/dev/null)"
    echo "power:      AC=$ac  battery=$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -1)%"
    echo "profile:    $(cat /sys/firmware/acpi/platform_profile)  (ppd: $(powerprofilesctl get 2>/dev/null))"
    echo "limits:     firmware/MMIO PL1=$(W $MMIO/constraint_0_power_limit_uw)W PL2=$(W $MMIO/constraint_1_power_limit_uw)W | MSR PL1=$(W $MSR/constraint_0_power_limit_uw)W PL2=$(W $MSR/constraint_1_power_limit_uw)W"
    echo "pstate:     governor=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor) EPP=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference) max=$(( $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq) / 1000 ))MHz no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null)"
    echo "now:        avg $(freq) MHz, pkg $(pkgtemp) C, load $(cut -d' ' -f1-3 /proc/loadavg)"
    state=$(systemctl is-enabled cpu-profile-sync.service 2>/dev/null)
    [ "$state" = not-found ] || [ -z "$state" ] && state="not installed"
    echo "fix:        $state"
}

loadtest() {
    n=$(nproc)
    for i in $(seq 1 "$n"); do timeout 12 sh -c 'while :; do :; done' & done
    line=""; for t in $(seq 1 12); do sleep 1; line="$line $(freq)"; done
    wait 2>/dev/null
    echo "load test [$(cat /sys/firmware/acpi/platform_profile)]: MHz/s:$line  -> pkg $(pkgtemp) C"
}

snapshot
case "$1" in
    load) echo; loadtest ;;
    compare)
        for p in balanced performance; do
            echo; powerprofilesctl set $p; sleep 4; loadtest; sleep 8
        done
        echo; echo "Profile left on performance - run 'cpu-profile-sync' or replug to restore the automatic choice." ;;
esac
