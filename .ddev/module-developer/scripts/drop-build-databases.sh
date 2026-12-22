#!/usr/bin/env bash
#ddev-generated

# Drop the variant build databases (variant_<module>__<variant>, see "Build
# databases" in variants.sh) from the project's db server when the add-on is
# removed. Run on the HOST by a `removal_actions` entry in install.yaml (from
# the project's .ddev/ directory, while the add-on's files are still there),
# so it must work with macOS's bash 3.2. It runs before the volume is
# removed, which may stop the project.
#
# The databases live on the db server, not in the module-developer volume, so
# removing the volume leaves them behind; `ddev delete` removes them with the
# rest of the project's database. They are dropped with the add-on's own
# ddev_module_developer_variant_db_drop_all, in the web container (`ddev
# exec`), which knows the db server's engine and revokes their grants too. A
# stopped project has no containers to reach the db server through, so then
# the script only says how to drop them later. It never fails the removal.

PROJECT="${DDEV_SITENAME:-}"
[ -n "${PROJECT}" ] || exit 0

running() {
  [ "$(docker inspect -f '{{.State.Running}}' "ddev-${PROJECT}-$1" 2>/dev/null)" = "true" ]
}

# A project without a database (omit_containers: [db]) has none to drop.
if ! docker inspect "ddev-${PROJECT}-db" >/dev/null 2>&1 && running web; then
  exit 0
fi

if running web && running db; then
  lib=/mnt/ddev_config/module-developer/lib
  if out="$(ddev exec "source ${lib}/init.sh && source ${lib}/ci-versions.sh && source ${lib}/variants.sh && ddev_module_developer_variant_db_drop_all" 2>&1)"; then
    if [ -n "${out}" ]; then
      printf '%s\n' "${out}"
    else
      echo "No variant build databases to drop."
    fi
    exit 0
  fi
  echo "Couldn't drop the variant build databases: ${out}"
fi

echo "Variant build databases (variant_<module>__<variant>) on the project's db"
echo "server, if 'ddev checks' or 'ddev variants run' made any, were not dropped:"
echo "the project isn't running. 'ddev delete' removes them with the project's"
echo "database; or, with the project started, list them with"
echo "  ddev mysql -uroot -proot -e \"SHOW DATABASES LIKE 'variant\\_%'\""
echo "and drop each with DROP DATABASE."
exit 0
