#!/usr/bin/env bash
#ddev-generated

# Remove the project's module-developer Docker volume when the add-on is
# removed. Run on the HOST by the `removal_actions` entry in install.yaml
# (from the project's .ddev/ directory, before the add-on's files are
# deleted), so it must work with macOS's bash 3.2.
#
# Docker won't remove a volume while any container, running or stopped, still
# references it, and the project's web container does until the project is
# stopped or restarted without the add-on. When that's the case:
#
# - With a terminal, ask on /dev/tty (DDEV captures an action's stdout and
#   shows it only when the action ends, so a prompt on stdout would be
#   invisible): stop the project now and remove the volume, retry (after
#   stopping it yourself), or leave it. Leaving it is the default.
# - Without one (CI, scripts), leave it.
#
# A volume that's left behind is reported with the command that removes it;
# `ddev delete` removes it too. This script never fails the removal.

VOLUME="${DDEV_SITENAME:-}-module-developer"
PROJECT="${DDEV_SITENAME:-}"

if [ -z "${PROJECT}" ]; then
  echo "DDEV_SITENAME is not set; not removing the module-developer volume."
  exit 0
fi

# Interactive only when /dev/tty can actually be opened for reading and
# writing (it can't without a controlling terminal).
TTY=""
if { : </dev/tty >/dev/tty; } 2>/dev/null; then
  TTY=/dev/tty
fi

say() {
  if [ -n "${TTY}" ]; then
    printf '%s\n' "$*" >"${TTY}"
  else
    printf '%s\n' "$*"
  fi
}

volume_exists() {
  docker volume inspect "${VOLUME}" >/dev/null 2>&1
}

try_remove() {
  docker volume rm "${VOLUME}" >/dev/null 2>&1
}

# Containers that still reference the volume, as "name (state)".
users() {
  docker ps -a --filter "volume=${VOLUME}" --format '{{.Names}} ({{.State}})' 2>/dev/null \
    | paste -sd ',' - | sed 's/,/, /g'
}

leave() {
  say "Left Docker volume ${VOLUME} in place. To remove it once the project is"
  say "stopped or restarted ('ddev restart' no longer mounts it), run:"
  say "  docker volume rm ${VOLUME}"
  say "'ddev delete' also removes it."
}

volume_exists || exit 0

if try_remove; then
  say "Removed Docker volume ${VOLUME}."
  exit 0
fi

in_use="$(users)"
if [ -z "${in_use}" ]; then
  # Not a container holding it: report Docker's own error.
  say "Could not remove Docker volume ${VOLUME}: $(docker volume rm "${VOLUME}" 2>&1)"
  leave
  exit 0
fi

say "Docker volume ${VOLUME} is still in use by: ${in_use}"

if [ -z "${TTY}" ]; then
  leave
  exit 0
fi

while :; do
  printf '%s' "[s]top project '${PROJECT}' now and remove the volume, [r]etry (after stopping it yourself), or [l]eave it? [l] " >"${TTY}"
  answer=""
  read -r answer <"${TTY}" || answer="l"
  case "${answer}" in
    s | S | stop)
      say "Stopping ${PROJECT}..."
      if ! ddev stop "${PROJECT}" >/dev/null 2>&1; then
        say "'ddev stop ${PROJECT}' failed."
        leave
        exit 0
      fi
      if try_remove; then
        say "Removed Docker volume ${VOLUME}. The project is stopped; start it with 'ddev start'."
      else
        say "Docker volume ${VOLUME} still could not be removed (in use by: $(users))."
        leave
      fi
      exit 0
      ;;
    r | R | retry)
      if try_remove; then
        say "Removed Docker volume ${VOLUME}."
        exit 0
      fi
      say "Still in use by: $(users)"
      ;;
    "" | l | L | leave)
      leave
      exit 0
      ;;
    *)
      say "Please answer s, r or l."
      ;;
  esac
done
