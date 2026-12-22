#!/bin/sh
# The App Store ships a language only once its translation has been
# checked. The Release configuration keeps the
# .lproj folders PINGOLIN_SHIPPED_LANGUAGES names (project.yml) and drops every
# other, so a phone in any other language reads English. ReleaseDev (TestFlight
# on the development backend) and Debug keep every language the catalogs have.
# The last build phase of the app and of each extension, before code signing;
# it fails the build if anything else is left. The same script as Track for iOS.
set -eu
[ "${CONFIGURATION:-}" = "Release" ] || exit 0
dir="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
keep=" Base ${PINGOLIN_SHIPPED_LANGUAGES:-en} "
for lproj in "$dir"/*.lproj; do
  [ -d "$lproj" ] || continue
  case "$keep" in *" $(basename "$lproj" .lproj) "*) ;; *) rm -rf "$lproj" ;; esac
done
left=""
for lproj in "$dir"/*.lproj; do
  [ -d "$lproj" ] || continue
  lang=$(basename "$lproj" .lproj)
  case "$keep" in *" $lang "*) ;; *) left="$left $lang" ;; esac
done
if [ -n "$left" ]; then
  echo "error: $(basename "$dir") still holds languages the App Store may not ship yet:$left" >&2
  exit 1
fi
echo "$(basename "$dir") ships:$(cd "$dir" && ls -d ./*.lproj 2>/dev/null | sed 's|^\./||; s|\.lproj$||' | tr '\n' ' ')"
