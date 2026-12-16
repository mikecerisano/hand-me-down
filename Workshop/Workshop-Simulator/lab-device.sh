# Sourced from the guarded lab scripts. Only create a disposable device when needed.
mkdir -p Checks
case "$kind" in
 phone) type=iPhone-17;;
 duo) type=iPhone-Duo;;
 pad) type=iPad-Pro-11-inch-M5-12GB;;
 *) exit 2;;
esac
name="HandMeDown-Workshop-Lab-$kind"
idfile="Checks/$kind.udid"
runtime=27-0; if [[ "$kind" == "duo" ]];then runtime=27-1; fi
if [[ ! -f "$idfile" ]];then
 new=$(xcrun simctl create "$name" "com.apple.CoreSimulator.SimDeviceType.$type" com.apple.CoreSimulator.SimRuntime.iOS-$runtime)
 echo "$new" >"$idfile"
fi
id=$(cat "$idfile")
xcrun simctl list devices available | grep -F "$name ($id) (Shutdown)"
