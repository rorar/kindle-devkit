#!/bin/sh
# tests/emulator/ci/stop-vms.sh UNIT - stop every QEMU scope bound to UNIT.
#
# ExecStopPost of kindle-emu-nightly@.service. vm.sh starts each QEMU in a
# transient scope with BindsTo=UNIT (VM_BIND_UNIT), so systemd ends them
# with the unit anyway; this is the second net. Scopes of other runs (a
# run by hand, the other repository's timer) have another BindsTo and stay.
unit=${1:?usage: stop-vms.sh UNIT}
n=0
for scope in $(systemctl --user list-units --type=scope --state=active --plain --no-legend 'run-*.scope' | awk '{print $1}'); do
    case " $(systemctl --user show -p BindsTo --value "$scope") " in
        *" $unit "*)
            systemctl --user stop "$scope" && n=$((n + 1))
            ;;
    esac
done
echo "stop-vms: $n VM scope(s) of $unit stopped"
